import SwiftUI
import DriveViewerCore

struct Explorer: View {
    @Bindable var browser: Browser
    @State private var issues = false
    @State private var breakdown = false
    @State private var grouped: Sector?

    var body: some View {
        VStack(spacing: 0) {
            navigation
            Divider()
            GeometryReader { geo in
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        HStack(spacing: 6) {
                            Text("Space map").font(.headline)
                            Button { breakdown.toggle() } label: {
                                Label("On disk", systemImage: "info.circle")
                            }
                            .buttonStyle(.plain).foregroundStyle(Color.ice).padding(.leading, 5)
                            .popover(isPresented: $breakdown) { StorageBreakdown(browser: browser) }
                            Spacer()
                            if let id = browser.tree.trashID {
                                let trash = browser.tree.entries[id]
                                Button(trash.incomplete ? "Trash · Partial" : "Trash · \(bytes(trash.bytes))") {
                                    if trash.incomplete && trash.children.isEmpty { issues = true }
                                    else { browser.open(id) }
                                }
                                .help(browser.tree.url(of: id).path).padding(.trailing, 6)
                            }
                            Text("\(browser.levels) levels").foregroundStyle(Color.muted).monospacedDigit()
                            IconButton("minus.circle", "Show fewer levels") { browser.levels -= 1 }
                                .disabled(browser.levels == 1)
                            IconButton("plus.circle", "Show more levels") { browser.levels += 1 }
                                .disabled(browser.levels == 8)
                        }.padding(.horizontal, 20).frame(height: 56)
                        RingChart(browser: browser, grouped: $grouped).id(browser.tree.id)
                            .padding(.horizontal, 22)
                        HStack(spacing: 6) {
                            Image(systemName: "cursorarrow")
                            Text("Click a folder to explore")
                            Text("·")
                            Text(browser.folder == 0 ? "Select a file for details" : "Click the center to go up")
                        }
                        .font(.callout).foregroundStyle(Color.muted).frame(height: 46)
                    }.frame(maxWidth: .infinity)
                    Divider()
                    ContentsList(browser: browser).id(browser.tree.id)
                        .frame(width: min(500, max(355, geo.size.width * 0.37)))
                        .background(Color.panel.opacity(0.7))
                }
            }
            Divider()
            details
            Divider()
            HStack(spacing: 12) {
                FreeSpace(browser: browser)
                Divider().frame(height: 14)
                Text("\(browser.current.files.formatted()) " + (browser.current.files == 1 ? "file" : "files"))
                Text("\(browser.current.folders.formatted()) " + (browser.current.folders == 1 ? "folder" : "folders"))

                Spacer()
                if browser.tree.skipped > 0 {
                    Button { issues.toggle() } label: {
                        Label("\(browser.tree.skipped.formatted()) skipped", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }.buttonStyle(.plain)
                    .popover(isPresented: $issues) { IssuesView(tree: browser.tree) }
                }
                if browser.plan.ids.isEmpty {
                    Text(String(format: "Scanned in %.2f s", browser.tree.duration))
                }
            }.font(.callout).foregroundStyle(Color.muted).padding(.horizontal, 20).frame(height: 32)
        }
        .onChange(of: browser.folder) { grouped = nil }
        .onChange(of: grouped) { browser.overGroup = grouped != nil }
        .background(DeleteKeyHandler(browser: browser).frame(width: 0, height: 0))
        .alert(item: $browser.deletePrompt) { prompt in
            let item = browser.tree.entries[prompt.id]
            return Alert(
                title: Text("Delete “\(item.name)”?"),
                message: Text(browser.tree.url(of: prompt.id).path + "\n\nThis adds the item to pending deletions. Nothing changes on disk until you confirm Apply."),
                primaryButton: .destructive(Text("Yes")) {
                    browser.plan.stage(prompt.id, in: browser.tree)
                },
                secondaryButton: .cancel(Text("No")))
        }
        .sheet(isPresented: Binding(
            get: { browser.reviewing || browser.cleanupReport != nil },
            set: { if !$0 { browser.dismissReview() } }
        )) { DeleteReview(browser: browser) }
        .alert("Deletion unavailable", isPresented: Binding(
            get: { browser.deletionError != nil }, set: { if !$0 { browser.deletionError = nil } }
        )) { Button("OK") { browser.deletionError = nil } } message: { Text(browser.deletionError ?? "") }
    }

    private var navigation: some View {
        HStack(spacing: 4) {
            IconButton("chevron.left", "Back (⌘[)", action: browser.goBack).disabled(browser.back.isEmpty)
            IconButton("chevron.right", "Forward (⌘])", action: browser.goForward).disabled(browser.forward.isEmpty)
            IconButton("arrow.up", "Enclosing folder (⌘↑)", action: browser.up).disabled(browser.folder == 0)
            Divider().frame(height: 17).padding(.horizontal, 8)
            let path = browser.path
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    ForEach(path, id: \.self) { id in
                        if id != 0 { chevron }
                        crumb(id)
                    }
                }.fixedSize()
                HStack(spacing: 4) {
                    crumb(0)
                    if path.count > 2 {
                        chevron
                        Menu {
                            ForEach(path.dropFirst().dropLast(), id: \.self) { id in
                                Button(browser.tree.entries[id].name) { browser.open(id) }
                            }
                        } label: { Image(systemName: "ellipsis") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .accessibilityLabel("Hidden folders")
                    }
                    if browser.folder != 0 { chevron; crumb(browser.folder) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(bytes(browser.current.bytes)).font(.system(size: 16, weight: .semibold).monospacedDigit())
                .fixedSize().padding(.leading, 10)
        }.padding(.horizontal, 16).frame(height: 48)
    }

    private var chevron: some View {
        Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
            .foregroundStyle(.tertiary).padding(.horizontal, 3)
    }

    private func crumb(_ id: Int) -> some View {
        Button { browser.open(id) } label: {
            HStack(spacing: 6) {
                if id == 0 { Image(systemName: "externaldrive.fill").foregroundStyle(Color.ice) }
                Text(browser.tree.entries[id].name).lineLimit(1).truncationMode(.middle)
            }
        }
        .buttonStyle(.plain).fontWeight(id == browser.folder ? .semibold : .regular)
        .foregroundStyle(id == browser.folder ? Color.white : Color.muted)
        .help(browser.tree.url(of: id).path)
    }

    private var details: some View {
        let id = browser.focus
        let item = browser.tree.entries[id]
        let url = browser.tree.url(of: id)
        return HStack(spacing: 12) {
            Image(systemName: item.icon).font(.system(size: 22)).foregroundStyle(Color.ice)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(item.displayName).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                    if item.incomplete { Text("Partial").foregroundStyle(.orange) }
                    if item.kind == .duplicateLink { Text("Already counted").foregroundStyle(Color.muted) }
                    if item.kind == .symbolicLink { Text("Symbolic link").foregroundStyle(Color.muted) }
                    if let grouped {
                        Text("\(grouped.grouped.formatted()) smaller items").foregroundStyle(Color.muted)
                    }
                }
                HStack(spacing: 5) {
                    Text(url.path).font(.callout).lineLimit(1).truncationMode(.middle).foregroundStyle(Color.muted)
                        .help(url.path)
                    Button { browser.copyPath(id) } label: {
                        Image(systemName: "doc.on.doc").font(.callout).foregroundStyle(Color.ice)
                            .frame(width: 20, height: 18).contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Copy path").accessibilityLabel("Copy path")
                }
            }
            Spacer()
            if browser.selected != nil {
                IconButton("xmark.circle", "Clear selection") { browser.selected = nil }
            }
            if !browser.plan.ids.isEmpty {
                Button("\(browser.plan.ids.count) pending") { browser.reviewing = true }
                    .buttonStyle(.plain).foregroundStyle(.orange).help("Review or undo pending deletions")
            }
            Button("Apply") { browser.reviewing = true }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(browser.plan.ids.isEmpty || browser.applying)
                .help("Review pending deletions before applying them")
        }.padding(.horizontal, 20).frame(height: 64).background(Color.panel)
    }
}

private struct StorageBreakdown: View {
    let browser: Browser

    var body: some View {
        let tree = browser.tree
        let root = tree.entries[0]
        VStack(alignment: .leading, spacing: 10) {
            Text("Storage breakdown").font(.headline)
            if let capacity = tree.volumeCapacity, let free = browser.free {
                LabeledContent("Used on drive", value: bytes(capacity - free))
                LabeledContent("Free on drive", value: bytes(free))
                let difference = capacity - free - root.bytes
                if difference > 0 { LabeledContent("Used outside the map", value: bytes(difference)) }
                Divider()
            }
            LabeledContent("Scanned on disk", value: bytes(root.bytes)).fontWeight(.semibold)
            if let id = tree.trashID {
                let trash = tree.entries[id]
                LabeledContent("Outside Trash", value: bytes(root.bytes - trash.bytes))
                LabeledContent(trash.incomplete ? "macOS Trash (partial)" : "macOS Trash",
                               value: trash.incomplete && trash.files == 0 ? "Access limited" : bytes(trash.bytes))
                Divider()
                LabeledContent("File sizes outside Trash", value: bytes(root.fileBytes - trash.fileBytes))
                if !trash.incomplete || trash.files > 0 {
                    LabeledContent("File sizes in Trash", value: bytes(trash.fileBytes))
                }
            } else {
                LabeledContent("File sizes", value: bytes(root.fileBytes))
            }
            Text("The map counts space allocated to files and folders. Even a small file can occupy a full allocation block. Browser scans add up file sizes.")
            if root.incomplete {
                Text("Unreadable contents are excluded. For protected folders, allow Drive Viewer Full Disk Access in System Settings → Privacy & Security, then reopen and rescan.")
                    .foregroundStyle(.orange)
            }
        }.monospacedDigit().frame(width: 340).fixedSize(horizontal: false, vertical: true).padding(18)
    }
}

struct IssuesView: View {
    let tree: Snapshot
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Partial scan").font(.headline)
            Text("Drive Viewer couldn’t read \(tree.skipped.formatted()) items. Totals exclude any unreadable contents. For protected folders, allow Full Disk Access in System Settings → Privacy & Security, then reopen the app and rescan.")
            Text("First \(tree.issues.count) skipped paths").foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(tree.issues.indices, id: \.self) { i in Text(tree.issues[i]).font(.callout) }
                }.textSelection(.enabled)
            }.frame(maxHeight: 210)
        }.frame(width: 410).padding(20)
    }
}
