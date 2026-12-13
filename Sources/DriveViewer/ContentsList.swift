import SwiftUI
import DriveViewerCore

private struct Filter: Hashable {
    let folder: Int
    let query: String
    let largest: Bool
    let smallItems: Int
}

struct ContentsList: View {
    @Bindable var browser: Browser
    @State private var results = [Int]()
    @State private var loading = false
    @State private var count = 200
    @FocusState private var searching: Bool

    var body: some View {
        let filter = Filter(folder: browser.folder, query: browser.query.trimmingCharacters(in: .whitespacesAndNewlines),
                            largest: browser.largest, smallItems: browser.smallItems)
        let direct = filter.query.isEmpty && !filter.largest
        let ids = direct ? browser.current.children : results
        let offset = direct && filter.smallItems > 0 ? max(0, ids.count - filter.smallItems) : 0
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.muted)
                TextField("Search this folder and subfolders", text: $browser.query)
                    .textFieldStyle(.plain).focused($searching)
                    .onExitCommand { browser.query = ""; searching = false }
                if !browser.query.isEmpty {
                    Button { browser.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 10).frame(height: 32)
            .background(.black.opacity(0.20), in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(searching ? Color.ice : Color.divider) }
            .padding(.horizontal, 16).padding(.top, 14)
            .background(Button("") { searching = true }.keyboardShortcut("f").hidden())
            if filter.smallItems > 0 && direct {
                HStack {
                    Text("\(filter.smallItems.formatted()) smaller items").fontWeight(.medium)
                    Spacer()
                    Button("Show All") { browser.smallItems = 0 }
                }.padding(.horizontal, 18).frame(height: 52)
            } else if filter.query.isEmpty {
                Picker("Browse", selection: $browser.largest) {
                    Text("Contents").tag(false)
                    Text("Largest Files").tag(true)
                }.labelsHidden().pickerStyle(.segmented).padding(.horizontal, 16).frame(height: 52)
            } else {
                HStack {
                    Text("Search results").fontWeight(.medium)
                    Spacer()
                    Text("By size").foregroundStyle(Color.muted)
                }.padding(.horizontal, 18).frame(height: 52)
            }
            Divider()
            if !direct && loading {
                Spacer()
                ProgressView().controlSize(.small)
                Spacer()
            } else if ids.isEmpty {
                Spacer()
                Text(direct ? (browser.current.incomplete ? "Access limited" : "No items") : "No matches").foregroundStyle(Color.muted)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(offset..<min(ids.count, offset + count), id: \.self) { index in
                            let id = ids[index]
                            ItemRow(browser: browser, id: id, rank: direct ? index : nil)
                        }
                        if ids.count > offset + count {
                            Button("Show more (\((ids.count - offset - count).formatted()) remaining)") { count += 200 }
                                .padding(10)
                        } else if !direct && ids.count == 200 {
                            Text("Showing the largest 200 matches").font(.callout).foregroundStyle(Color.muted).padding()
                        }
                    }.padding(8)
                }.id(filter)
            }
        }
        .onChange(of: browser.folder) { searching = false }
        .onChange(of: browser.selected) { searching = false }
        .task(id: filter) {
            browser.hovered = nil
            count = 200
            guard !direct else { return }
            loading = true
            if !filter.query.isEmpty {
                do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
            }
            let tree = browser.tree
            let job = Task.detached(priority: .userInitiated) {
                try tree.largest(in: filter.folder, matching: filter.query)
            }
            let matches = await withTaskCancellationHandler {
                try? await job.value
            } onCancel: { job.cancel() }
            if !Task.isCancelled {
                results = matches ?? []
                loading = false
            }
        }
    }
}

struct ItemRow: View {
    let browser: Browser
    let id: Int
    let rank: Int?
    var body: some View {
        let item = browser.tree.entries[id]
        let fraction = Double(item.bytes) / Double(max(1, browser.current.bytes))
        let selected = browser.selected == id
        let hovering = browser.hovered == id
        let pending = browser.plan.covering(id, in: browser.tree)
        let color = pending == nil ? rowColor(fraction) : Color(hex: 0x585B60)
        let background = pending == nil
            ? color.opacity(selected ? 0.21 : hovering ? 0.12 : 0)
            : Color(hex: selected || hovering ? 0x323438 : 0x25272B)
        Button { browser.open(id) } label: {
            HStack(spacing: 10) {
                Image(systemName: item.icon)
                    .foregroundStyle(color)
                    .font(.system(size: 17))
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(item.displayName).strikethrough(pending != nil).lineLimit(1).truncationMode(.middle)
                            .fontWeight(.medium)
                        Spacer(minLength: 0)
                        Text(item.isTrash && item.incomplete && item.files == 0 ? "Access limited" : bytes(item.bytes))
                            .fontWeight(.semibold).monospacedDigit().fixedSize()
                    }
                    if rank == nil, let parent = item.parent {
                        Text(browser.tree.url(of: parent).path)
                            .font(.system(size: 11)).foregroundStyle(Color.muted).lineLimit(1).truncationMode(.head)
                    }
                    HStack(spacing: 8) {
                        Meter(fraction: fraction, color: color)
                        Text(browser.share(id)).font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(Color.muted).frame(width: 48, alignment: .trailing)
                    }
                }
                Image(systemName: item.isFolder ? "chevron.right" : "checkmark")
                    .font(.system(size: 10, weight: .bold)).foregroundStyle(item.isFolder ? Color.muted : Color.ice)
                    .frame(width: 10).opacity(item.isFolder || selected ? 1 : 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 9)
            .foregroundStyle(pending == nil ? Color.primary : Color(hex: 0xADB0B6))
            .background(background, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { over in
            if over { browser.hovered = id }
            else if browser.hovered == id { browser.hovered = nil }
        }
        .contextMenu {
            if item.isFolder { Button("Explore Folder") { browser.open(id) } }
            if let parent = item.parent, parent != browser.folder {
                Button("Show in Enclosing Folder") { browser.open(parent); browser.selected = id }
            }
            Button("Reveal in Finder") { browser.reveal(id) }
            Button("Copy Path") { browser.copyPath(id) }
            Divider()
            if pending == id {
                Button("Undo Pending Deletion") { browser.plan.remove(id) }
            } else if pending != nil {
                Button("Review Pending Deletions…") { browser.reviewing = true }
            } else {
                Button("Delete…", role: .destructive) { browser.requestDelete(id) }
                    .disabled(!browser.tree.canDelete(id))
            }
        }
        .help(browser.tree.url(of: id).path)
    }

    private func rowColor(_ fraction: Double) -> Color {
        if let rank { return .sector(fraction < SpaceMap.minimumShare && rank > 0 ? -1 : rank) }
        let path = browser.tree.ancestors(of: id)
        if let index = path.firstIndex(of: browser.folder), index + 1 < path.count,
           let rank = browser.current.children.prefix(667).firstIndex(of: path[index+1]) {
            return .sector(rank)
        }
        return .muted
    }
}
