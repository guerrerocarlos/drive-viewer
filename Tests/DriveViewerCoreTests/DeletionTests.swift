import Foundation
import Testing
@testable import DriveViewerCore
@testable import DriveViewer

private func makeSample() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let photos = root.appendingPathComponent("Photos")
    try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
    try Data(repeating: 33, count: 65536).write(to: photos.appendingPathComponent("one.jpg"))
    try Data([2]).write(to: root.appendingPathComponent("two"))
    return root
}

@Test func queueAndApply() throws {
    let root = try makeSample()
    defer { try? FileManager.default.removeItem(at: root) }
    let tree = try Scanner.scan(root)
    let child = try #require(tree.entries.firstIndex { $0.name == "one.jpg" })
    let folder = try #require(tree.entries[child].parent)
    #expect(tree.availableSpace() != nil)
    var plan = DeletionPlan()
    plan.stage(0, in: tree)
    #expect(plan.ids.isEmpty)
    plan.stage(child, in: tree)
    plan.stage(folder, in: tree)
    plan.stage(child, in: tree)
    #expect(plan.ids == [folder])
    #expect(plan.estimate(in: tree) == tree.entries[folder].bytes)
    plan.remove(folder)
    #expect(plan.ids.isEmpty)
    #expect(FileManager.default.fileExists(atPath: tree.url(of: child).path))
    plan.stage(folder, in: tree)
    #expect(try Scanner.scan(root).applying(plan).removed.isEmpty)
    #expect(FileManager.default.fileExists(atPath: tree.url(of: child).path))
    let result = tree.applying(plan)
    #expect(result.errors.isEmpty)
    #expect(result.removed == [folder, child])
    #expect(!FileManager.default.fileExists(atPath: tree.url(of: folder).path))
    #expect(try Data(contentsOf: root.appendingPathComponent("two")) == Data([2]))
    #expect(result.tree.entries[0].folders == 0)
    #expect(result.tree.entries[0].files == 1)
    #expect(try result.tree.entries[0].bytes == Scanner.scan(root).entries[0].bytes)
}

@Test func changedFolderIsPreserved() throws {
    let root = try makeSample()
    defer { try? FileManager.default.removeItem(at: root) }
    let tree = try Scanner.scan(root)
    let folder = try #require(tree.entries.firstIndex { $0.name == "Photos" })
    var plan = DeletionPlan()
    plan.stage(folder, in: tree)
    let added = root.appendingPathComponent("Photos/extra")
    try Data([3]).write(to: added)
    let result = tree.applying(plan)
    #expect(result.errors.count == 1)
    #expect(result.removed.isEmpty)
    #expect(try Data(contentsOf: added) == Data([3]))
    try FileManager.default.removeItem(at: added)
    let original = root.appendingPathComponent("Photos/one.jpg")
    try Data([4]).write(to: original, options: .atomic)
    #expect(tree.applying(plan).removed.isEmpty)
    #expect(try Data(contentsOf: original) == Data([4]))
}

@Test func parentSwapAndSymbolicLink() throws {
    let root = try makeSample()
    defer { try? FileManager.default.removeItem(at: root) }
    let tree = try Scanner.scan(root)
    let file = try #require(tree.entries.firstIndex { $0.name == "one.jpg" })
    var plan = DeletionPlan()
    plan.stage(file, in: tree)
    let photos = root.appendingPathComponent("Photos")
    let other = root.appendingPathComponent("Other")
    try FileManager.default.moveItem(at: photos, to: other)
    try FileManager.default.createSymbolicLink(at: photos, withDestinationURL: other)
    #expect(tree.applying(plan).removed.isEmpty)
    let newTree = try Scanner.scan(root)
    let link = try #require(newTree.entries.firstIndex { $0.kind == .symbolicLink })
    var next = DeletionPlan()
    next.stage(link, in: newTree)
    #expect(newTree.applying(next).removed == [link])
    #expect(FileManager.default.fileExists(atPath: other.appendingPathComponent("one.jpg").path))
}

@MainActor @Test func applyWhileExploringPendingFolder() async throws {
    let root = try makeSample()
    defer { try? FileManager.default.removeItem(at: root) }
    let tree = try Scanner.scan(root)
    let folder = try #require(tree.entries.firstIndex { $0.name == "Photos" })
    let browser = Browser(tree: tree)
    browser.open(folder)
    browser.requestDelete(folder)
    #expect(browser.deletePrompt?.id == folder)
    #expect(browser.plan.ids.isEmpty)
    browser.deletePrompt = nil
    browser.plan.stage(folder, in: tree)
    browser.reviewing = true
    await browser.applyChanges()
    #expect(browser.deletionError == nil)
    #expect(browser.folder == 0)
    #expect(browser.free != nil)
    #expect(browser.plan.ids.isEmpty)
    #expect(!browser.reviewing && !browser.applying)
}
