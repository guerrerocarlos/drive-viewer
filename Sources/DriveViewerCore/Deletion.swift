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
    // Preserve the order of earlier selections when undoing a parent folder.
    private var history: [(id: Int, replaced: [Int])] = []
    public private(set) var ids: [Int] = []
    public init() {}

    public func covering(_ id: Int, in tree: Snapshot) -> Int? {
        guard !ids.isEmpty else { return nil }
        return tree.ancestors(of: id).first(where: ids.contains)
    }

    public func estimate(in tree: Snapshot) -> Int64 {
        ids.reduce(0) { $0 + tree.entries[$1].bytes - tree.entries[$1].sharedBytes }
    }

    public mutating func remove(_ id: Int) {
        guard ids.contains(id) else { return }
        history.removeAll { $0.id == id }
        let hidden = Set(history.flatMap(\.replaced))
        ids = history.map(\.id).filter { !hidden.contains($0) }
    }

    public mutating func undo() {
        if let last = ids.last { remove(last) }
    }

    public mutating func stage(_ id: Int, in tree: Snapshot) {
        if ids.isEmpty { snapshot = tree.id }
        guard snapshot == tree.id, tree.canDelete(id), covering(id, in: tree) == nil else { return }
        let replaced = ids.filter { tree.ancestors(of: $0).contains(id) }
        history.append((id, replaced))
        let hidden = Set(replaced)
        ids.removeAll { hidden.contains($0) }
        ids.append(id)
    }
}

/// A review is valid only for the exact snapshot and staged selection it inspected.
public struct LockedFiles: Sendable {
    fileprivate let snapshot: UUID
    fileprivate let selection: [Int]
    public let ids: [Int]
    fileprivate init(_ snapshot: UUID, _ selection: [Int], _ ids: [Int]) {
        self.snapshot = snapshot
        self.selection = selection
        self.ids = ids
    }
}

public enum LockDecision: Sendable {
    case unlock(LockedFiles)
    case skip(LockedFiles)
}

public struct DeletionProgress: Sendable {
    public let id: Int
    public let deleting: Bool
}

public struct DeletionResult: Sendable {
    public let tree: Snapshot
    public let errors: [String]
    public let removed: Set<Int>
}

private struct DeletionError: LocalizedError {
    let errorDescription: String?
    init(_ path: String, _ problem: String = "This item changed after scanning. Left in place.") {
        errorDescription = path + "\n" + problem
    }
}

extension Snapshot {
    public func canDelete(_ id: Int) -> Bool {
        guard entries.indices.contains(id), id != 0, !entries[id].incomplete, !entries[id].isTrash,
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

    public func lockedFiles(
        in plan: DeletionPlan, progress: @Sendable (DeletionProgress) -> Void = { _ in }
    ) -> LockedFiles {
        perform(plan, inspecting: true, progress: progress).review
    }

    public func applying(
        _ plan: DeletionPlan, locks: LockDecision? = nil,
        progress: @Sendable (DeletionProgress) -> Void = { _ in }
    ) -> DeletionResult {
        perform(plan, inspecting: false, locks: locks, progress: progress).result
    }

    // Both inspection and deletion use the same no-follow, descriptor-relative checks.
    private func perform(
        _ plan: DeletionPlan, inspecting: Bool, locks: LockDecision? = nil,
        progress: @Sendable (DeletionProgress) -> Void
    ) -> (result: DeletionResult, review: LockedFiles) {
        var locked = [Int]()
        var approved = Set<Int>()
        var preserved = Set<Int>()
        func invalid(_ message: String) -> (DeletionResult, LockedFiles) {
            (DeletionResult(tree: self, errors: [message], removed: []), LockedFiles(id, plan.ids, []))
        }
        if let locks {
            let review: LockedFiles
            switch locks {
            case .unlock(let files):
                review = files
                approved = Set(files.ids)
            case .skip(let files):
                review = files
                preserved = Set(files.ids)
            }
            guard review.snapshot == id, review.selection == plan.ids else {
                return invalid("The selection changed. Review it again.")
            }
        }
        guard plan.snapshot == id, !plan.ids.isEmpty else {
            return invalid("No pending changes for this scan.")
        }
        var removed = Set<Int>()
        var errors = [String]()
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC

        let userLock = UInt32(UF_IMMUTABLE)
        let protectedFlags = UInt32(SF_IMMUTABLE | SF_APPEND | UF_APPEND)
        func eligible(_ item: Entry, _ info: stat) -> Bool {
            item.kind == .file && item.stamp.links == 1 && info.st_nlink == 1
                && info.st_flags & userLock != 0 && info.st_flags & protectedFlags == 0
        }

        // Keep the verified inode open through removal so a failure can restore
        // its lock even if another process moves the file in the meantime.
        func unlockAndRemove(_ id: Int, parent: Int32) throws {
            let item = entries[id]
            let fd = openat(parent, item.name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { throw DeletionError(url(of: id).path, "Cannot safely open this locked file.") }
            defer { close(fd) }
            var original = stat()
            guard fstat(fd, &original) == 0, item.stamp.matches(original), eligible(item, original) else {
                throw DeletionError(url(of: id).path)
            }
            guard fchflags(fd, original.st_flags & ~userLock) == 0 else {
                throw DeletionError(url(of: id).path, "Could not unlock this file. " + String(cString: strerror(errno)))
            }
            var current = stat()
            let matches = fstatat(parent, item.name, &current, AT_SYMLINK_NOFOLLOW) == 0
                && item.stamp.matches(current) && current.st_nlink == 1
            if !matches || unlinkat(parent, item.name, 0) != 0 {
                var reason = matches ? String(cString: strerror(errno)) : "File changed during removal."
                if fchflags(fd, original.st_flags) != 0 {
                    reason += " Could not restore the lock. Check this file in Finder."
                }
                throw DeletionError(url(of: id).path, reason)
            }
        }

        func visit(_ id: Int, parent: Int32, deleting: Bool) throws {
            let item = entries[id]
            if item.isFolder { progress(DeletionProgress(id: id, deleting: deleting)) }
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
            if inspecting && eligible(item, info) { locked.append(id) }
            if deleting && (preserved.contains(id) || info.st_flags & protectedFlags != 0 ||
                (info.st_flags & userLock != 0 && (!approved.contains(id) || !eligible(item, info)))) {
                throw DeletionError(url(of: id).path, "Locked or protected. Left in place.")
            }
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
                let before = errors.count
                for child in item.children {
                    defer {
                        if entries[child].isFolder { progress(DeletionProgress(id: id, deleting: deleting)) }
                    }
                    do { try visit(child, parent: fd, deleting: deleting) }
                    catch {
                        // Keep the original whole-subtree validation for changed items.
                        if !deleting && !inspecting { throw error }
                        errors.append(error.localizedDescription)
                    }
                }
                if errors.count != before { return } // A child remains. Keep its ancestors.

                try check()
            }
            if deleting {
                if info.st_flags & userLock != 0 && approved.contains(id) && eligible(item, info) {
                    try unlockAndRemove(id, parent: parent)
                } else if unlinkat(parent, item.name, item.isFolder ? AT_REMOVEDIR : 0) != 0 {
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
                if !entries[id].isFolder { progress(DeletionProgress(id: id, deleting: false)) }
                try visit(id, parent: fd, deleting: false)
                if !inspecting {
                    if !entries[id].isFolder { progress(DeletionProgress(id: id, deleting: true)) }
                    try visit(id, parent: fd, deleting: true)
                }
            } catch {
                errors.append(error.localizedDescription)
            }
        }

        return (DeletionResult(tree: pruning(removed), errors: errors, removed: removed), LockedFiles(id, plan.ids, locked))
    }

    // Preserve IDs and rebuild only affected branches, including on partial failure.
    private func pruning(_ removed: Set<Int>) -> Snapshot {
        guard !removed.isEmpty else { return self }
        var updated = entries
        var changed = Set<Int>()
        var linkSizes = [ino_t: (allocated: Int64, logical: Int64)]()
        for id in removed {
            let item = entries[id]
            if item.kind == .file && item.stamp.links > 1 { linkSizes[item.stamp.inode] = (item.bytes, item.fileBytes) }
            if let parent = item.parent, !removed.contains(parent) { changed.formUnion(ancestors(of: parent)) }
        }
        if !linkSizes.isEmpty {
            for id in entries.indices where entries[id].kind == .duplicateLink && !removed.contains(id) {
                if let size = linkSizes.removeValue(forKey: entries[id].stamp.inode) {
                    let item = entries[id]
                    updated[id] = Entry(
                        name: item.name, kind: .file, parent: item.parent, bytes: size.allocated,
                        fileBytes: size.logical, files: 1, stamp: item.stamp, sharedBytes: size.allocated)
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
            updated[id].bytes = children.reduce(entries[id].directoryBytes) { $0 + updated[$1].bytes }
            updated[id].fileBytes = children.reduce(0) { $0 + updated[$1].fileBytes }
            updated[id].sharedBytes = children.reduce(0) { $0 + updated[$1].sharedBytes }
            updated[id].files = children.reduce(0) { $0 + updated[$1].files }
            updated[id].folders = children.reduce(0) { $0 + updated[$1].folders + (updated[$1].isFolder ? 1 : 0) }
        }
        return Snapshot(
            root: root, physicalRoot: physicalRoot, trashID: trashID.flatMap { removed.contains($0) ? nil : $0 },
            volumeCapacity: volumeCapacity, entries: updated, skipped: skipped, issues: issues,
            duplicateLinks: duplicateLinks, duration: duration)
    }
}
