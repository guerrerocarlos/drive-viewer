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

@MainActor @Observable
final class Browser {
    var tree: Snapshot
    var plan = DeletionPlan()
    var free: Int64?
    var applying = false
    var reviewing = false
    var deletePrompt: DeletePrompt?
    var deletionError: String?
    var overGroup = false

    func updateSpace() async {
        let snapshot = tree
        let available = await Task.detached(priority: .utility) { snapshot.availableSpace() }.value
        if tree.id == snapshot.id && !applying { free = available }
    }

    func requestDelete(_ id: Int) {
        guard !applying, !reviewing, deletePrompt == nil else { return }
        guard tree.canDelete(id) else {
            deletionError = "The scan root, protected locations, special files and incompletely scanned folders cannot be deleted."
            return
        }
        if plan.covering(id, in: tree) != nil { reviewing = true; return }
        deletePrompt = DeletePrompt(id: id)
    }

    func applyChanges() async {
        guard reviewing, !plan.ids.isEmpty, !applying else { return }
        applying = true
        let original = tree
        let changes = plan
        let (result, available) = await Task.detached(priority: .userInitiated) {
            let result = original.applying(changes)
            return (result, result.tree.availableSpace())
        }.value
        let destination = path.last { !result.removed.contains($0) } ?? 0
        back.removeAll { result.removed.contains($0) }
        forward.removeAll { result.removed.contains($0) }
        move(destination)
        tree = result.tree
        plan = DeletionPlan()
        free = available
        applying = false
        reviewing = false
        if !result.errors.isEmpty {
            deletionError = "Removed \(result.removed.count) files and folders. Some items could not be deleted. Rescan to check the drive.\n\n" + result.errors.prefix(5).joined(separator: "\n\n")
        }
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

    func copyPath(_ id: Int) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(tree.url(of: id).path, forType: .string)
    }

    func share(_ id: Int, group: Sector? = nil) -> String {
        guard current.bytes > 0 else { return "0%" }
        let percent = Double(group?.bytes ?? tree.entries[id].bytes) * 100 / Double(current.bytes)
        if percent > 0 && percent < 0.1 { return "<0.1%" }
        return String(format: "%.1f%%", percent)
    }
}
