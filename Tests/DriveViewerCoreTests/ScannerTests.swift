import Foundation
import Testing
@testable import DriveViewerCore

private func fixture(_ body: (URL) throws -> Void) throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: base) }
    try body(base)
}

@Test func treeAndLinks() throws {
    try fixture { base in
        let fm = FileManager.default
        let folder = base.appendingPathComponent("Photos 📷.app", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        let file = folder.appendingPathComponent(".hidden")
        try Data(repeating: 57, count: 65536).write(to: file)
        try fm.linkItem(at: file, to: folder.appendingPathComponent("copy"))
        try fm.createSymbolicLink(at: folder.appendingPathComponent("loop"), withDestinationURL: base)
        try Data().write(to: base.appendingPathComponent("empty"))
        let tree = try Scanner.scan(base)
        #expect(tree.entries.count == 6)
        #expect(tree.entries[0].files == 4)
        #expect(tree.entries[0].folders == 1)
        #expect(tree.duplicateLinks == 1)
        #expect(tree.skipped == 0)
        let dir = try #require(tree.entries[0].children.first)
        #expect(tree.entries[dir].name == folder.lastPathComponent)
        #expect(tree.entries[dir].files == 3)
        #expect(tree.entries[dir].bytes == tree.entries[0].bytes)
        var original = stat(), symlink = stat()
        #expect(lstat(file.path, &original) == 0)
        #expect(lstat(folder.appendingPathComponent("loop").path, &symlink) == 0)
        #expect(tree.entries[0].bytes == (original.st_blocks + symlink.st_blocks) * 512)
        let match = try #require(try tree.largest(in: 0, matching: "HIDDEN").first)
        #expect(tree.url(of: match).path == file.resolvingSymlinksInPath().path)
        #expect(tree.ancestors(of: match) == [0, dir, match])
        #expect(try tree.largest(in: 0).count == 2)
    }
}

@Test func mapAndRanking() throws {
    try fixture { base in
        let sub = base.appendingPathComponent("folder")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: false)
        try Data(repeating: 1, count: 16384).write(to: sub.appendingPathComponent("large"))
        try Data(repeating: 2, count: 4096).write(to: base.appendingPathComponent("small"))
        let tree = try Scanner.scan(base)
        let map = SpaceMap(snapshot: tree, folder: 0, levels: 2)
        #expect(map.sectors.count == 3)
        #expect(map.sectors.last?.end == 1)
        #expect(map.hit(x: 0, y: 0) == nil)
        #expect(map.hit(x: 0, y: -1.1) == nil)
        #expect(map.hit(x: 0.5, y: 0)?.id == tree.entries[0].children.first)
        let big = try #require(try tree.largest(in: 0, limit: 1).first)
        #expect(tree.entries[big].name == "large")
        #expect(map.hit(x: 0, y: -0.8)?.id == big)
    }
}

@Test func emptyAndMissing() throws {
    try fixture { base in
        let tree = try Scanner.scan(base)
        #expect(tree.entries[0].bytes == 0)
        #expect(SpaceMap(snapshot: tree, folder: 0, levels: 4).sectors.isEmpty)
        #expect(throws: (any Error).self) { try Scanner.scan(base.appendingPathComponent("missing")) }
    }
}

@Test func cancellation() async throws {
    let task = Task.detached {
        withUnsafeCurrentTask { $0?.cancel() }
        return try Scanner.scan(FileManager.default.temporaryDirectory)
    }
    await #expect(throws: CancellationError.self) { try await task.value }
}

@Test func sparseFileUsesAllocatedBlocks() throws {
    try fixture { base in
        let file = base.appendingPathComponent("sparse")
        try Data([1]).write(to: file)
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: 100_000_000)
        try handle.close()
        var info = stat()
        #expect(lstat(file.path, &info) == 0)
        let tree = try Scanner.scan(base)
        #expect(tree.entries[0].bytes == info.st_blocks * 512)
        #expect(tree.entries[0].bytes < info.st_size)
        #expect(throws: (any Error).self) { try Scanner.scan(file) }
    }
}

@Test func unreadableFolderIsReported() throws {
    guard geteuid() != 0 else { return }
    try fixture { base in
        let restricted = base.appendingPathComponent("restricted")
        try FileManager.default.createDirectory(at: restricted, withIntermediateDirectories: false)
        try Data([1]).write(to: restricted.appendingPathComponent("unreadable"))
        #expect(chmod(restricted.path, 0) == 0)
        defer { chmod(restricted.path, 0o700) }
        let tree = try Scanner.scan(base)
        #expect(tree.entries[0].incomplete)
        #expect(tree.skipped == 1)
        #expect(tree.issues.first?.contains("restricted") == true)
        #expect(tree.entries[0].files == 0)
        #expect(throws: (any Error).self) { try Scanner.scan(restricted) }
    }
}

@Test func wideFolderAndGroupedMap() throws {
    var root = Entry(name: "root", kind: .folder, parent: nil)
    root.children = Array(1...10001)
    root.bytes = 110_000
    var entries = [root, Entry(name: "largest", kind: .file, parent: 0, bytes: 100_000)]
    for index in 0..<10000 {
        entries.append(Entry(name: "Image-\(index)", kind: .file, parent: 0, bytes: 1))
    }
    let tree = Snapshot(root: URL(fileURLWithPath: "/"), entries: entries, skipped: 0, issues: [],
                        duplicateLinks: 0, duration: 0)
    let map = SpaceMap(snapshot: tree, folder: 0, levels: 5)
    #expect(map.sectors.count == 2)
    let group = try #require(map.hit(x: -0.1, y: -0.36))
    #expect(group.grouped == 10_000)
    #expect(group.bytes == 10_000)
    #expect(group.id == 0)
    #expect(try tree.largest(in: 0, matching: "image").count == 200)
    #expect(try tree.largest(in: 0, matching: "image-9999") == [10001])
    #expect(try tree.largest(in: 0, limit: 2) == [1, 2])
}

@Test func trashIsCountedOnceAndKeepsItsPath() throws {
    try fixture { base in
        let folder = base.appendingPathComponent(".Trashes/501")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("test")
        try Data([1, 2, 3]).write(to: file)
        try Data([4]).write(to: base.appendingPathComponent("keep"))
        let tree = try Scanner.scan(base)
        let id = try #require(tree.trashID)
        #expect(tree.entries[id].displayName == "macOS Trash")
        #expect(tree.url(of: id).lastPathComponent == ".Trashes")
        #expect(!tree.canDelete(id))
        #expect(tree.entries[id].fileBytes == 3)
        #expect(tree.entries[0].fileBytes == 4)
        #expect(try tree.largest(in: 0, matching: "macOS Trash") == [id])
        var allocated: Int64 = 0
        for url in [folder.deletingLastPathComponent(), folder, file] {
            var info = stat()
            #expect(lstat(url.path, &info) == 0)
            allocated += info.st_blocks * 512
        }
        #expect(tree.entries[id].bytes == allocated)
        #expect(tree.entries[0].files == 2)
    }
}
