import Foundation

/// Only visible slices and their labels travel from the scan worker to the UI.
public struct LiveMap: Sendable {
    public struct Item: Sendable, Identifiable {
        public let id: Int
        public let name: String
        public let path: String
        public let folder: Bool
        public let bytes: Int64
        public let color: Int
        public let ancestors: Set<Int>
    }

    public let chart: SpaceMap
    public let items: [Int: Item]
    public let largest: [Item]
    public static let empty = LiveMap(chart: SpaceMap(sectors: [], levels: 5), items: [:], largest: [])
}

/// Incremental index of the largest children in the first five levels. Never
/// re-sort a directory's entire contents or publish the mutable scanner array.
struct LiveMapBuilder {
    private static let limit = 24
    private static let levels = 5
    private var leaders = [Int: [Int]]()
    private var colors = [Int: Int]()

    private mutating func consider(_ id: Int, under parent: Int, entries: [Entry]) {
        let size = entries[id].bytes
        guard size > 0 else { return }
        if let list = leaders[parent], list.count == Self.limit,
            let last = list.last, entries[last].bytes >= size, !entries[id].isFolder
        {
            return
        }
        Self.insert(id, into: &leaders[parent, default: []], entries: entries)
    }

    private static func insert(_ id: Int, into list: inout [Int], entries: [Entry]) {
        if entries[id].isFolder, let old = list.firstIndex(of: id) { list.remove(at: old) }
        let position = list.firstIndex { entries[$0].bytes < entries[id].bytes } ?? list.endIndex
        if position < limit {
            list.insert(id, at: position)
            if list.count > limit { list.removeLast() }
        }
    }

    /// Each batch contains only the entries just read directly inside 'folder'.
    /// A folder scan can span several frames, including a very large flat folder.
    mutating func record(folder: Int, newEntries: Range<Int>, entries: inout [Entry]) {
        guard !newEntries.isEmpty else { return }
        var delta: Int64 = 0
        for child in newEntries { delta += entries[child].bytes }
        guard delta > 0 else { return }
        var lineage = [Int]()
        var node: Int? = folder
        while let id = node {
            entries[id].bytes += delta
            lineage.append(id)
            node = entries[id].parent
        }
        if lineage.count <= Self.levels {
            for child in newEntries where entries[child].bytes > 0 {
                consider(child, under: folder, entries: entries)
            }
        }
        for child in lineage.reversed().dropFirst().prefix(Self.levels) {
            if let parent = entries[child].parent { consider(child, under: parent, entries: entries) }
        }
    }

    mutating func frame(root: URL, entries: [Entry]) -> LiveMap {
        let total = Double(entries[0].bytes)
        guard total > 0 else { return .empty }
        var items = [Int: LiveMap.Item]()
        var sectors = [Sector]()
        // Reserve stable colors and keep slices in discovery order as rankings change.
        for id in (leaders[0] ?? []).sorted() where colors[id] == nil {
            colors[id] = colors.count
        }
        func draw(_ parent: Int, depth: Int, start: Double, path: String, ancestors: Set<Int>, color: Int) {
            guard depth < Self.levels, let ranked = leaders[parent] else { return }
            let visible =
                depth == 0 ? ranked.sorted() : ranked.prefix { Double(entries[$0].bytes) / total >= 0.003 }.sorted()
            var remaining = entries[parent].bytes - entries[parent].directoryBytes
            var angle = start
            for child in visible {
                let entry = entries[child]
                let hue = depth == 0 ? colors[child] ?? 0 : color
                let end = angle + Double(entry.bytes) / total
                let childPath = (path == "/" ? "/" : path + "/") + entry.name
                let chain = ancestors.union([child])
                items[child] = LiveMap.Item(
                    id: child, name: entry.displayName, path: childPath, folder: entry.isFolder,
                    bytes: entry.bytes, color: hue, ancestors: chain)
                sectors.append(
                    Sector(
                        id: child, depth: depth, start: angle, end: end, color: hue,
                        variation: child % 4, grouped: 0, bytes: entry.bytes))
                if entry.isFolder {
                    draw(child, depth: depth + 1, start: angle, path: childPath, ancestors: chain, color: hue)
                }
                remaining -= entry.bytes
                angle = end
            }
            if remaining > 0 {
                // Negative keys distinguish each folder's remainder from the folder itself.
                let key = -parent - 1
                let hue = depth == 0 ? -1 : color
                items[key] = LiveMap.Item(
                    id: key, name: "Other items", path: path, folder: false,
                    bytes: remaining, color: hue, ancestors: ancestors.union([key]))
                sectors.append(
                    Sector(
                        id: key, depth: depth, start: angle,
                        end: angle + Double(remaining) / total,
                        color: hue, variation: 0, grouped: entries[parent].children.count - visible.count,
                        bytes: remaining))
            }
        }

        draw(0, depth: 0, start: 0, path: root.path, ancestors: [], color: -1)
        let largest = (leaders[0] ?? []).compactMap { items[$0] } + [items[-1]].compactMap { $0 }
        return LiveMap(chart: SpaceMap(sectors: sectors, levels: Self.levels), items: items, largest: largest)
    }
}
