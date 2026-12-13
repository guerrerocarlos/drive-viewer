import SwiftUI
import DriveViewerCore

@main
struct DriveViewerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = Viewer()

    var body: some Scene {
        Window("Drive Viewer", id: "main") {
            Workspace(model: model)
                .preferredColorScheme(.dark)
                .task { await ApplicationsShortcut.add(automatic: true) }
                .frame(minWidth: 880, minHeight: 580)
                .onAppear {
                    if let index = CommandLine.arguments.firstIndex(of: "--scan"),
                       index + 1 < CommandLine.arguments.count {
                        model.scan(URL(fileURLWithPath: CommandLine.arguments[index + 1], isDirectory: true))
                    }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1120, height: 740)
        .commands {
            CommandGroup(after: .appInfo) {
                if ApplicationsShortcut.current != nil {
                    Button("Add to Applications") {
                        Task { await ApplicationsShortcut.add(automatic: false) }
                    }
                }
            }
            CommandGroup(replacing: .newItem) {
                Button("Choose Folder…") { model.choose() }.keyboardShortcut("o")
                    .disabled(model.running)
                Button("Show Drives") { model.home() }.keyboardShortcut("d")
                    .disabled(model.running)
                Button("Rescan") { model.rescan() }.keyboardShortcut("r")
                    .disabled(model.running || model.browser == nil)
                Button("Stop Scan") { model.stop() }.keyboardShortcut(".")
                    .disabled(model.destination == nil)
            }
            CommandMenu("Navigate") {
                Button("Back") { model.browser?.goBack() }.keyboardShortcut("[")
                    .disabled(model.running || model.browser?.back.isEmpty != false)
                Button("Forward") { model.browser?.goForward() }.keyboardShortcut("]")
                    .disabled(model.running || model.browser?.forward.isEmpty != false)
                Button("Enclosing Folder") { model.browser?.up() }.keyboardShortcut(.upArrow)
                    .disabled(model.running || (model.browser?.folder ?? 0) == 0)
                Button("Reveal in Finder") { model.browser?.reveal() }.keyboardShortcut("f", modifiers: [.command, .shift])
                    .disabled(model.running || model.browser == nil)
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct Drive: Identifiable, Sendable {
    let id: URL
    let name: String
    let capacity: Int64
    let free: Int64

    static func mounted() -> [Drive] {
        let keys: Set<URLResourceKey> = [.volumeIsLocalKey, .volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys),
                                                        options: .skipHiddenVolumes) ?? []
        return urls.compactMap { url in
            guard let info = try? url.resourceValues(forKeys: keys), info.volumeIsLocal == true else { return nil }
            return Drive(id: url, name: info.volumeName ?? url.lastPathComponent,
                         capacity: Int64(info.volumeTotalCapacity ?? 0), free: Int64(info.volumeAvailableCapacity ?? 0))
        }.sorted { $0.id.path < $1.id.path }
    }
}

@MainActor @Observable
final class Viewer {
    var drives = [Drive]()
    var browser: Browser?
    var progress = ScanProgress()
    var destination: URL?
    var error: String?
    var stopping = false
    private var worker: Task<Snapshot, Error>?
    private var runID = UUID()
    var running: Bool { destination != nil || browser?.applying == true }

    private func mayLeaveScan() -> Bool {
        guard !running else { return false }
        guard let browser, !browser.plan.ids.isEmpty else { return true }
        let alert = NSAlert()
        alert.messageText = "Discard pending deletions?"
        alert.informativeText = "Leaving this scan will clear the list. Nothing will be deleted."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Discard")
        guard alert.runModal() == .alertSecondButtonReturn else { return false }
        browser.plan = DeletionPlan()
        return true
    }

    func refresh() {
        Task {
            drives = await Task.detached(priority: .utility) { Drive.mounted() }.value
        }
    }

    func home() {
        guard mayLeaveScan() else { return }
        browser = nil
        refresh()
    }

    func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = false
        panel.prompt = "Scan"
        if panel.runModal() == .OK, let url = panel.url { scan(url) }
    }

    func rescan() {
        if let url = browser?.tree.root { scan(url) }
    }

    func scan(_ url: URL) {
        guard mayLeaveScan() else { return }
        let id = UUID()
        runID = id
        progress = ScanProgress()
        destination = url
        let task = Task.detached(priority: .userInitiated) {
            try Scanner.scan(url) { update in
                Task { @MainActor in
                    if self.runID == id && self.destination != nil { self.progress = update }
                }
            }
        }
        worker = task
        Task {
            defer {
                destination = nil
                worker = nil
                stopping = false
            }
            do {
                let tree = try await task.value
                if !stopping { browser = Browser(tree: tree) }
            } catch is CancellationError {
                // Keep the previous snapshot when cancelling a rescan.
            } catch {
                self.error = "\(url.path)\n\n\(error.localizedDescription)\n\nChoose a local drive or a folder you can read."
            }
        }
    }

    func stop() {
        stopping = true
        worker?.cancel()
    }
}

struct CleanupReport {
    let files: Int
    let folders: Int
    let freeChange: Int64?
    let errors: [String]
    let refresh: String?
}

@MainActor @Observable
final class Browser {
    var tree: Snapshot
    var plan = DeletionPlan()
    var free: Int64?
    var applying = false
    var reviewing = false
    var deletePrompt: DeletePrompt?
    var deletionError: String?
    var lockReview: LockedFiles?
    var cleanupReport: CleanupReport?
    var activity = ""
    var activityPath = ""
    var overGroup = false

    func updateSpace() async {
        let snapshot = tree
        let available = await Task.detached(priority: .utility) { snapshot.availableSpace() }.value
        if tree.id == snapshot.id && !applying { free = available }
    }

    func requestDelete(_ id: Int) {
        guard !applying, !reviewing, cleanupReport == nil, deletePrompt == nil else { return }
        guard tree.canDelete(id) else {
            deletionError = "The scan root, protected locations, special files and incompletely scanned folders cannot be deleted."
            return
        }
        if plan.covering(id, in: tree) != nil { reviewing = true; return }
        deletePrompt = DeletePrompt(id: id)
    }

    func dismissReview() {
        guard !applying else { return }
        lockReview = nil
        cleanupReport = nil
        reviewing = false
    }

    enum LockChoice { case skip, unlock }

    func applyChanges(_ choice: LockChoice? = nil) async {
        guard reviewing, !plan.ids.isEmpty, !applying, (choice == nil) == (lockReview == nil) else { return }
        applying = true
        defer { applying = false }
        let original = tree
        let changes = plan
        // Coalesce folder transitions before building paths or updating SwiftUI.
        let (updates, sink) = AsyncStream<DeletionProgress>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let reader = Task {
            for await update in updates {
                guard !Task.isCancelled else { return }
                activity = update.deleting ? "Deleting…" : "Checking…"
                activityPath = original.url(of: update.id).path
                try? await Task.sleep(for: .milliseconds(60))
            }
        }
        defer { reader.cancel(); sink.finish(); activityPath = "" }
        activityPath = original.url(of: changes.ids[0]).path
        if choice == nil {
            activity = "Checking for locked files…"
            let locks = await Task.detached(priority: .userInitiated) {
                original.lockedFiles(in: changes) { sink.yield($0) }
            }.value
            if !locks.ids.isEmpty {
                lockReview = locks
                return
            }
        }
        activity = "Applying changes…"
        let decision = lockReview.map { files -> LockDecision in
            choice == .unlock ? .unlock(files) : .skip(files)
        }
        let (result, available, delta, files) = await Task.detached(priority: .userInitiated) {
            let before = original.availableSpace()
            let result = original.applying(changes, locks: decision) { sink.yield($0) }
            let after = original.availableSpace()
            let delta = before.flatMap { start in after.map { $0 - start } }
            let files = result.removed.count { !original.entries[$0].isFolder }
            return (result, after, delta, files)
        }.value

        reader.cancel()
        var refreshed: Snapshot?
        var refreshNote: String?
        if !result.errors.isEmpty {
            activity = "Rescanning remaining items…"
            activityPath = original.root.path
            do {
                let scan = try await Task.detached(priority: .userInitiated) {
                    try Scanner.scan(original.root)
                }.value
                refreshed = scan
                refreshNote = scan.skipped == 0 ? "Rescanned remaining items." : "Rescanned with \(scan.skipped) skipped items."
            } catch {
                refreshNote = "Could not refresh the scan. " + error.localizedDescription
            }
        }
        lockReview = nil
        plan = DeletionPlan()
        if let refreshed {
            back.removeAll()
            forward.removeAll()
            move(0)
            tree = refreshed
        } else {
            let destination = path.last { !result.removed.contains($0) } ?? 0
            back.removeAll { result.removed.contains($0) }
            forward.removeAll { result.removed.contains($0) }
            move(destination)
            tree = result.tree
        }
        free = available
        cleanupReport = CleanupReport(files: files, folders: result.removed.count - files,
            freeChange: delta, errors: result.errors, refresh: refreshNote)
        reviewing = false
    }

    var folder = 0
    var back = [Int]()
    var forward = [Int]()
    var selected: Int?
    var hovered: Int?
    var smallItems = 0
    var query = ""
    var largest = false
    var levels = 5
    var focus: Int { hovered ?? selected ?? folder }
    var path: [Int] { tree.ancestors(of: folder) }
    var pathTarget: Int { selected ?? folder }
    var displayedPath: [Int] { tree.ancestors(of: pathTarget) }
    var balance: ScanBalance {
        ScanBalance(total: tree.entries[0].bytes, deduction: plan.ids.isEmpty ? nil : plan.estimate(in: tree))
    }
    var current: Entry { tree.entries[folder] }

    init(tree: Snapshot) { self.tree = tree }

    private func move(_ id: Int) {
        selected = nil
        hovered = nil
        smallItems = 0
        query = ""
        largest = false
        folder = id
    }

    func open(_ id: Int) {
        if !tree.entries[id].isFolder {
            selected = selected == id ? nil : id
        } else if id != folder {
            back.append(folder)
            forward.removeAll()
            move(id)
        }
    }

    func explore(_ sector: Sector) {
        if sector.grouped == 0 {
            open(sector.id)
        } else {
            if sector.id == folder { move(folder) } else { open(sector.id) }
            smallItems = sector.grouped
        }
    }

    func up() {
        if let parent = current.parent { open(parent) }
    }

    func goBack() {
        if let id = back.popLast() {
            forward.append(folder)
            move(id)
        }
    }

    func goForward() {
        if let id = forward.popLast() {
            back.append(folder)
            move(id)
        }
    }

    func reveal(_ id: Int? = nil) {
        NSWorkspace.shared.activateFileViewerSelecting([tree.url(of: id ?? selected ?? folder)])
    }

    func copyPath(_ id: Int) { copyToPasteboard(tree.url(of: id).path) }

    func share(_ id: Int, group: Sector? = nil) -> String {
        guard current.bytes > 0 else { return "0%" }
        let percent = Double(group?.bytes ?? tree.entries[id].bytes) * 100 / Double(current.bytes)
        if percent > 0 && percent < 0.1 { return "<0.1%" }
        return String(format: "%.1f%%", percent)
    }
}
