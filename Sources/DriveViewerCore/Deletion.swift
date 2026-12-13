import Darwin
import Foundation

/// Retain the identity seen during scanning. A path alone can point to a different
/// item if an external disk is reconnected or a file is replaced before Apply.
struct FileStamp: Sendable {
    var device: dev_t = 0
    var inode: ino_t = 0
    var modified: Int64 = 0
    var kind: mode_t = 0
    var links: nlink_t = 0

    init() {}
    init(_ s: stat) {
        device = s.st_dev
        inode = s.st_ino
        modified = Int64(s.st_mtimespec.tv_sec) &* 1_000_000_000 &+ Int64(s.st_mtimespec.tv_nsec)
        kind = s.st_mode & S_IFMT
        links = s.st_nlink
    }

    func matches(_ s: stat) -> Bool {
        let now = FileStamp(s)
        return device == now.device && inode == now.inode && kind == now.kind
            && (kind == S_IFDIR || modified == now.modified)
    }
}

public struct DeletionPlan: Sendable {
    fileprivate var snapshot: UUID?
    public private(set) var ids: [Int] = []
    public init() {}

    public func covering(_ id: Int, in tree: Snapshot) -> Int? {
        guard !ids.isEmpty else { return nil }
        return tree.ancestors(of: id).first(where: ids.contains)
    }

    public func estimate(in tree: Snapshot) -> Int64 {
        ids.reduce(0) { $0 + tree.entries[$1].bytes - tree.entries[$1].sharedBytes }
    }

    public mutating func remove(_ id: Int) { ids.removeAll { $0 == id } }

    public mutating func stage(_ id: Int, in tree: Snapshot) {
        if ids.isEmpty { snapshot = tree.id }
        guard snapshot == tree.id, tree.canDelete(id), covering(id, in: tree) == nil else { return }
        ids.removeAll { tree.ancestors(of: $0).contains(id) }
        ids.append(id)
    }
}

public struct DeletionResult: Sendable {
    public let tree: Snapshot
    public let errors: [String]
    public let removed: Set<Int>
}

private struct DeletionError: LocalizedError {
    let errorDescription: String?
    init(_ path: String, _ problem: String = "This item changed after scanning. Rescan before deleting it.") {
        errorDescription = path + "\n" + problem
    }
}

extension Snapshot {
    public func canDelete(_ id: Int) -> Bool {
        guard entries.indices.contains(id), id != 0, !entries[id].incomplete,
            entries[id].kind != .special
        else { return false }
        let path = url(of: id).path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path != home && !home.hasPrefix(path + "/")
            && ![
                "/", "/Applications", "/System", "/Library", "/Users", "/Volumes", "/private", "/usr", "/bin",
                "/sbin",
            ].contains(path)
    }

    public func availableSpace() -> Int64? {
        let url = URL(fileURLWithPath: root.path, isDirectory: true)
        var info = stat()
        guard lstat(url.path, &info) == 0, entries[0].stamp.matches(info) else { return nil }
        return (try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity).map(
            Int64.init)
    }

    /// Validate each entire requested subtree first. The second pass unlinks only
    /// scanned names, relative to checked directory handles, without following links.
    public func applying(_ plan: DeletionPlan) -> DeletionResult {
        guard plan.snapshot == self.id, !plan.ids.isEmpty else {
            return DeletionResult(tree: self, errors: ["No pending changes for this scan."], removed: [])
        }
        var removed = Set<Int>()
        var errors = [String]()
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC

        func visit(_ id: Int, parent: Int32, deleting: Bool) throws {
            let item = entries[id]
            var info = stat()
            func check() throws {
                guard fstatat(parent, item.name, &info, AT_SYMLINK_NOFOLLOW) == 0,
                    item.stamp.matches(info), item.stamp.device == entries[0].stamp.device,
                    item.kind != .special, !item.incomplete
                else {
                    throw DeletionError(url(of: id).path)
                }
            }
            try check()
            if item.isFolder {
                let fd = openat(parent, item.name, flags)
                guard fd >= 0 else { throw DeletionError(url(of: id).path, "Cannot open this folder safely.") }
                guard let directory = fdopendir(fd) else {
                    close(fd)
                    throw DeletionError(url(of: id).path)
                }
                defer { closedir(directory) }
                guard fstat(fd, &info) == 0, item.stamp.matches(info) else { throw DeletionError(url(of: id).path) }
                if !deleting {
                    var count = 0
                    errno = 0
                    while let entry = readdir(directory) {
                        let isDot = withUnsafePointer(to: &entry.pointee.d_name) {
                            $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) {
                                strcmp($0, ".") == 0 || strcmp($0, "..") == 0
                            }
                        }
                        if !isDot { count += 1 }
                        errno = 0
                    }
                    guard errno == 0, count == item.children.count else { throw DeletionError(url(of: id).path) }
                }
                for child in item.children { try visit(child, parent: fd, deleting: deleting) }
                try check()
            }
            if deleting {
                guard unlinkat(parent, item.name, item.isFolder ? AT_REMOVEDIR : 0) == 0 else {
                    let reason = String(cString: strerror(errno))
                    throw DeletionError(url(of: id).path, reason)
                }
                removed.insert(id)
            }
        }

        for id in plan.ids {
            guard canDelete(id), let parent = entries[id].parent else {
                errors.append("This item cannot be deleted.")
                continue
            }
            let physicalParent = ancestors(of: parent).dropFirst().reduce(physicalRoot ?? root) {
                $0.appendingPathComponent(entries[$1].name, isDirectory: true)
            }
            let fd = open(physicalParent.path, flags)
            guard fd >= 0 else {
                errors.append("Could not open the parent folder of " + url(of: id).path)
                continue
            }
            defer { close(fd) }
            do {
                var info = stat()
                guard fstat(fd, &info) == 0, entries[parent].stamp.matches(info) else {
                    throw DeletionError(url(of: parent).path)
                }
                try visit(id, parent: fd, deleting: false)
                try visit(id, parent: fd, deleting: true)
            } catch {
                errors.append(error.localizedDescription)
            }
        }

        return DeletionResult(tree: pruning(removed), errors: errors, removed: removed)
    }

    // Preserve IDs and rebuild only affected branches, including on partial failure.
    private func pruning(_ removed: Set<Int>) -> Snapshot {
        guard !removed.isEmpty else { return self }
        var updated = entries
        var changed = Set<Int>()
        var linkSizes = [ino_t: Int64]()
        for id in removed {
            let item = entries[id]
            if item.kind == .file && item.stamp.links > 1 { linkSizes[item.stamp.inode] = item.bytes }
            if let parent = item.parent, !removed.contains(parent) { changed.formUnion(ancestors(of: parent)) }
        }
        if !linkSizes.isEmpty {
            for id in entries.indices where entries[id].kind == .duplicateLink && !removed.contains(id) {
                if let size = linkSizes.removeValue(forKey: entries[id].stamp.inode) {
                    let item = entries[id]
                    updated[id] = Entry(
                        name: item.name, kind: .file, parent: item.parent, bytes: size,
                        files: 1, stamp: item.stamp, sharedBytes: size)
                    changed.formUnion(ancestors(of: id).dropLast())
                }
            }
        }
        for id in changed.sorted(by: >) {
            let children = entries[id].children.filter { !removed.contains($0) }.sorted {
                updated[$0].bytes == updated[$1].bytes
                    ? updated[$0].name < updated[$1].name : updated[$0].bytes > updated[$1].bytes
            }
            updated[id].children = children
            updated[id].bytes = children.reduce(0) { $0 + updated[$1].bytes }
            updated[id].sharedBytes = children.reduce(0) { $0 + updated[$1].sharedBytes }
            updated[id].files = children.reduce(0) { $0 + updated[$1].files }
            updated[id].folders = children.reduce(0) { $0 + updated[$1].folders + (updated[$1].isFolder ? 1 : 0) }
        }
        return Snapshot(
            root: root, physicalRoot: physicalRoot, entries: updated, skipped: skipped, issues: issues,
            duplicateLinks: duplicateLinks, duration: duration)
    }
}
