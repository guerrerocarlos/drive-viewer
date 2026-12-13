import Darwin
import Foundation

public struct Entry: Sendable {
    public enum Kind: Sendable { case folder, file, symbolicLink, duplicateLink, special }
    public let name: String
    public let kind: Kind
    public let parent: Int?
    public internal(set) var bytes: Int64 = 0
    public internal(set) var fileBytes: Int64 = 0
    public internal(set) var directoryBytes: Int64 = 0
    public internal(set) var isTrash = false
    public var displayName: String { isTrash ? "macOS Trash" : name }
    public internal(set) var files = 0
    public internal(set) var folders = 0
    public internal(set) var children: [Int] = []
    public internal(set) var incomplete = false
    var stamp = FileStamp()
    var sharedBytes: Int64 = 0
    public var isFolder: Bool { kind == .folder }
}

public struct ScanProgress: Sendable {
    public var files = 0
    public var folders = 0
    public var bytes: Int64 = 0
    public var skipped = 0
    public var path = ""
    public var preview = LiveMap.empty
    public var finishing = false
    public init() {}
}

public struct Snapshot: Sendable {
    public let id = UUID()
    public let root: URL
    var physicalRoot: URL? = nil
    public internal(set) var trashID: Int? = nil
    public internal(set) var volumeCapacity: Int64? = nil
    public let entries: [Entry]
    public let skipped: Int
    public let issues: [String]
    public let duplicateLinks: Int
    public let duration: TimeInterval

    public func ancestors(of id: Int) -> [Int] {
        var path = [id]
        while let parent = entries[path.last!].parent { path.append(parent) }
        return path.reversed()
    }

    public func url(of id: Int) -> URL {
        ancestors(of: id).dropFirst().reduce(root) { url, i in
            url.appendingPathComponent(entries[i].name, isDirectory: entries[i].isFolder)
        }
    }

    /// Return the largest matching descendants. Only the best 'limit' items are retained.
    public func largest(in folder: Int, matching query: String = "", limit: Int = 200) throws -> [Int] {
        guard limit > 0 else { return [] }
        var result = [Int]()
        var stack = [folder]
        while let id = stack.popLast() {
            try Task.checkCancellation()
            for (index, child) in entries[id].children.enumerated() {
                if index.isMultiple(of: 1024) { try Task.checkCancellation() }
                let item = entries[child]
                // Children are ordered by total size, so smaller subtrees can't qualify.
                if result.count == limit && item.bytes <= entries[result[limit - 1]].bytes { break }
                if item.isFolder { stack.append(child) }
                if query.isEmpty {
                    guard item.kind == .file else { continue }
                } else if !item.name.localizedCaseInsensitiveContains(query)
                    && !(item.isTrash && item.displayName.localizedCaseInsensitiveContains(query)) {
                    continue
                }
                let position = result.firstIndex { entries[$0].bytes < item.bytes } ?? result.endIndex
                result.insert(child, at: position)
                if result.count > limit { result.removeLast() }
            }
        }
        return result
    }
}

public enum Scanner {
    public static func scan(_ location: URL, progress: @Sendable (ScanProgress) -> Void = { _ in }) throws -> Snapshot {
        let start = ProcessInfo.processInfo.systemUptime
        let root = location.standardizedFileURL.resolvingSymlinksInPath()
        guard root.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        let info = try root.resourceValues(forKeys: [
            .volumeIsLocalKey, .volumeNameKey, .isDirectoryKey, .volumeURLKey, .volumeTotalCapacityKey,
        ])
        guard info.volumeIsLocal != false else { throw CocoaError(.fileReadUnsupportedScheme) }
        guard info.isDirectory == true else { throw POSIXError(.ENOTDIR) }
        var rootStat = stat()
        guard lstat(root.path, &rootStat) == 0 else { throw errorForErrno() }

        // Foundation keeps aliases like /var even after resolving symlinks.
        // Record the physical scan root for no-follow operations at Apply time.
        let physicalRoot = realpath(root.path, nil).map { pointer in
            defer { free(pointer) }
            return URL(fileURLWithPath: String(cString: pointer), isDirectory: true)
        }
        let startup = root.path == "/"
        let name = startup ? info.volumeName ?? "Startup Disk" : root.lastPathComponent
        var entries = [Entry(name: name, kind: .folder, parent: nil)]
        entries[0].stamp = FileStamp(rootStat)
        let capacity = info.volume?.path == root.path ? info.volumeTotalCapacity.map(Int64.init) : nil
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var trashID: Int?
        var totals = ScanProgress()
        var issues = [String]()
        var linked = Set<ino_t>()
        var duplicateLinks = 0
        var pending = [(0, root.path)]
        var visited = Set<ino_t>()
        var lastUpdate = start
        var live = LiveMapBuilder()

        func skip(_ path: String, _ error: Error, parent: Int) {
            entries[parent].incomplete = true
            totals.skipped += 1
            if issues.count < 40 { issues.append("\(path) — \(error.localizedDescription)") }
        }

        // Iterative traversal keeps just one directory open, even on very deep trees.
        while let (id, path) = pending.popLast() {
            try Task.checkCancellation()
            let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else {
                let error = errorForErrno()
                if id == 0 { throw error }
                skip(path, error, parent: id)
                continue
            }
            guard let directory = fdopendir(fd) else {
                let error = errorForErrno()
                close(fd)
                if id == 0 { throw error }
                skip(path, error, parent: id)
                continue
            }
            defer { closedir(directory) }
            if startup {
                var current = stat()
                guard fstat(fd, &current) == 0 else {
                    skip(path, errorForErrno(), parent: id)
                    continue
                }
                // The startup volume exposes some directories under two paths via firmlinks.
                guard visited.insert(current.st_ino).inserted else { continue }
            }
            totals.path = path
            var batchStart = entries.count
            var first = true
            while true {
                if first || entries.count.isMultiple(of: 32) {
                    try Task.checkCancellation()
                    let now = ProcessInfo.processInfo.systemUptime
                    if now - lastUpdate >= 0.20 {
                        live.record(folder: id, newEntries: batchStart..<entries.count, entries: &entries)
                        batchStart = entries.count
                        totals.preview = live.frame(root: root, entries: entries)
                        progress(totals)
                        lastUpdate = now
                    }
                    first = false
                }
                errno = 0
                guard let item = readdir(directory) else {
                    if errno != 0 {
                        let error = errorForErrno()
                        if id == 0 { throw error }
                        skip(path, error, parent: id)
                    }
                    break
                }
                let length = Int(item.pointee.d_namlen)
                var metadata = stat()
                let name = withUnsafePointer(to: &item.pointee.d_name) {
                    $0.withMemoryRebound(to: CChar.self, capacity: length + 1) { raw -> String? in
                        if raw[0] == 46 && (length == 1 || (length == 2 && raw[1] == 46)) { return nil }
                        let name = String(cString: raw)
                        if fstatat(fd, raw, &metadata, AT_SYMLINK_NOFOLLOW) != 0 {
                            let error = errorForErrno()
                            skip(join(path, name), error, parent: id)
                            return nil
                        }
                        return name
                    }
                }
                guard let name, metadata.st_dev == rootStat.st_dev else { continue }

                let kind: Entry.Kind
                switch metadata.st_mode & S_IFMT {
                case S_IFDIR:
                    if startup && visited.contains(metadata.st_ino) { continue }
                    kind = .folder
                    let childPath = join(path, name)
                    if startup && childPath == "/System/Volumes/Data" {
                        // Prefer normal Finder paths before walking the backing volume.
                        pending.insert((entries.count, childPath), at: 0)
                    } else {
                        pending.append((entries.count, childPath))
                    }
                    totals.folders += 1
                case S_IFREG:
                    if metadata.st_nlink > 1 && !linked.insert(metadata.st_ino).inserted {
                        kind = .duplicateLink
                        duplicateLinks += 1
                    } else {
                        kind = .file
                    }
                case S_IFLNK: kind = .symbolicLink
                default: kind = .special
                }
                var child = Entry(name: name, kind: kind, parent: id)
                child.stamp = FileStamp(metadata)
                // Directory blocks can be substantial on drives with large allocation units.
                // The selected root itself stays outside the sum of its contents.
                if kind != .duplicateLink { child.bytes = max(0, metadata.st_blocks) * 512 }
                totals.bytes += child.bytes
                if child.isFolder {
                    child.directoryBytes = child.bytes
                    if (id == 0 && name == ".Trashes") || (name == ".Trash" && path == home) {
                        child.isTrash = true
                        trashID = entries.count
                    }
                } else {
                    child.files = 1
                    if kind != .duplicateLink { child.fileBytes = max(0, metadata.st_size) }
                    if kind == .file && metadata.st_nlink > 1 { child.sharedBytes = child.bytes }
                    totals.files += 1
                }
                entries[id].children.append(entries.count)
                entries.append(child)
            }
            live.record(folder: id, newEntries: batchStart..<entries.count, entries: &entries)
        }

        totals.preview = live.frame(root: root, entries: entries)
        totals.finishing = true
        progress(totals)

        // Bytes have already been accumulated by batch. Finish counts and sort bottom-up.
        for id in entries.indices.reversed() {
            if id.isMultiple(of: 1024) { try Task.checkCancellation() }
            let item = entries[id]
            if let parent = item.parent {
                entries[parent].fileBytes += item.fileBytes
                entries[parent].sharedBytes += item.sharedBytes
                entries[parent].files += item.files
                entries[parent].folders += item.folders + (item.isFolder ? 1 : 0)
                if item.incomplete { entries[parent].incomplete = true }
            }
            if item.children.count > 1 {
                let sorted = item.children.sorted { a, b in
                    if entries[a].bytes == entries[b].bytes { return entries[a].name < entries[b].name }
                    return entries[a].bytes > entries[b].bytes
                }
                entries[id].children = sorted
            }
        }
        return Snapshot(root: root, physicalRoot: physicalRoot, trashID: trashID, volumeCapacity: capacity,
                        entries: entries, skipped: totals.skipped, issues: issues,
                        duplicateLinks: duplicateLinks, duration: ProcessInfo.processInfo.systemUptime - start)
    }

    private static func join(_ path: String, _ name: String) -> String {
        path == "/" ? "/" + name : path + "/" + name
    }

    private static func errorForErrno() -> Error {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
