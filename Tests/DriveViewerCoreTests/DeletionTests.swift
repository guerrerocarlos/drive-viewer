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
    #expect(plan.ids == [child])
    plan.undo()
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
    #expect(result.tree.entries[0].fileBytes == 1)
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

private func setLock(_ file: URL, _ locked: Bool) throws {
    try FileManager.default.setAttributes([.immutable: locked], ofItemAtPath: file.path)
}

private func isLocked(_ file: URL) throws -> Bool {
    try FileManager.default.attributesOfItem(atPath: file.path)[.immutable] as? Bool == true
}

@MainActor @Test func lockedFileReviewCancelAndSkip() async throws {
    let root = try makeSample()
    let locked = root.appendingPathComponent("Photos/one.jpg")
    let other = root.appendingPathComponent("Photos/other")
    defer { try? setLock(locked, false); try? FileManager.default.removeItem(at: root) }
    try Data([1]).write(to: other)
    let tree = try Scanner.scan(root)
    // Lock after scanning to ensure preflight uses the live filesystem.
    try setLock(locked, true)
    let photo = try #require(tree.entries.firstIndex { $0.name == "one.jpg" })
    let folder = try #require(tree.entries[photo].parent)
    let browser = Browser(tree: tree)
    browser.open(folder)
    browser.plan.stage(folder, in: tree)
    browser.reviewing = true
    await browser.applyChanges()
    #expect(browser.lockReview?.ids == [photo])
    #expect(try isLocked(locked))
    #expect(try Data(contentsOf: other) == Data([1]))
    browser.dismissReview()
    #expect(browser.lockReview == nil)
    #expect(browser.plan.ids == [folder])
    browser.reviewing = true
    await browser.applyChanges()
    await browser.applyChanges(.skip)
    let report = try #require(browser.cleanupReport)
    #expect(report.errors.count == 1)
    #expect(report.errors.first?.contains("one.jpg") == true)
    #expect(report.refresh != nil)
    #expect(report.files == 1 && report.folders == 0)
    #expect(report.freeChange != nil)
    #expect(try isLocked(locked))
    #expect(!FileManager.default.fileExists(atPath: other.path))
    #expect(browser.tree.entries[0].files == 2)
    #expect(browser.tree.entries.allSatisfy { $0.name != "other" })
    #expect(browser.plan.ids.isEmpty)
}

@MainActor @Test func explicitUnlockForReviewedFilesOnly() async throws {
    let root = try makeSample()
    let locked = root.appendingPathComponent("Photos/one.jpg")
    let late = root.appendingPathComponent("Photos/late")
    defer {
        try? setLock(locked, false)
        try? setLock(late, false)
        try? FileManager.default.removeItem(at: root)
    }
    try Data([4]).write(to: late)
    try setLock(locked, true)
    let tree = try Scanner.scan(root)
    let photo = try #require(tree.entries.firstIndex { $0.name == "one.jpg" })
    let folder = try #require(tree.entries[photo].parent)
    let browser = Browser(tree: tree)
    browser.plan.stage(folder, in: tree)
    browser.reviewing = true
    await browser.applyChanges()
    #expect(browser.lockReview?.ids == [photo])
    try setLock(late, true)
    await browser.applyChanges(.unlock)
    #expect(!FileManager.default.fileExists(atPath: locked.path))
    #expect(try isLocked(late))
    #expect(browser.cleanupReport?.errors.count == 1)
    #expect(browser.cleanupReport?.files == 1)
    #expect(try Data(contentsOf: root.appendingPathComponent("two")) == Data([2]))
}

@Test func lockedHardLinkAndReplacementAreNeverUnlocked() throws {
    let root = try makeSample()
    let locked = root.appendingPathComponent("Photos/one.jpg")
    let linked = root.appendingPathComponent("linked")
    defer {
        try? setLock(locked, false)
        try? setLock(linked, false)
        try? FileManager.default.removeItem(at: root)
    }
    try setLock(locked, true)
    let tree = try Scanner.scan(root)
    let photo = try #require(tree.entries.firstIndex { $0.name == "one.jpg" })
    var plan = DeletionPlan()
    plan.stage(photo, in: tree)
    let approval = tree.lockedFiles(in: plan)
    #expect(approval.ids == [photo])
    try setLock(locked, false)
    try FileManager.default.moveItem(at: locked, to: linked)
    try Data([5]).write(to: locked)
    try setLock(locked, true)
    #expect(tree.applying(plan, locks: .unlock(approval)).removed.isEmpty)
    #expect(try isLocked(locked))
    try setLock(locked, false)
    try FileManager.default.removeItem(at: locked)
    try FileManager.default.linkItem(at: linked, to: locked)
    try setLock(locked, true)
    #expect(tree.applying(plan, locks: .unlock(approval)).removed.isEmpty)
    #expect(try isLocked(linked))
    let newer = try Scanner.scan(root)
    var next = DeletionPlan()
    next.stage(try #require(newer.entries.firstIndex { $0.name == "one.jpg" }), in: newer)
    #expect(newer.lockedFiles(in: next).ids.isEmpty)
    #expect(newer.applying(next, locks: .unlock(approval)).removed.isEmpty)
    #expect(try isLocked(linked))
}

@Test func skipRemainsEffectiveAfterExternalUnlock() throws {
    let root = try makeSample()
    let photo = root.appendingPathComponent("Photos/one.jpg")
    defer { try? setLock(photo, false); try? FileManager.default.removeItem(at: root) }
    try setLock(photo, true)
    let tree = try Scanner.scan(root)
    var plan = DeletionPlan()
    plan.stage(try #require(tree.entries.firstIndex { $0.name == "Photos" }), in: tree)
    let review = tree.lockedFiles(in: plan)
    try setLock(photo, false)
    let result = tree.applying(plan, locks: .skip(review))
    #expect(result.removed.isEmpty)
    #expect(result.errors.count == 1)
    #expect(FileManager.default.fileExists(atPath: photo.path))
}

@Test func progressFollowsNestedFoldersAndIndividualFiles() async throws {
    let root = try makeSample()
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root.appendingPathComponent("Photos/Nested"), withIntermediateDirectories: true)
    let tree = try Scanner.scan(root)
    let photos = try #require(tree.entries.firstIndex { $0.name == "Photos" })
    let nested = try #require(tree.entries.firstIndex { $0.name == "Nested" })
    let individual = try #require(tree.entries.firstIndex { $0.name == "two" })
    var plan = DeletionPlan()
    plan.stage(photos, in: tree)
    plan.stage(individual, in: tree)
    let (updates, sink) = AsyncStream<DeletionProgress>.makeStream()
    let result = tree.applying(plan) { sink.yield($0) }
    sink.finish()
    var checking = [Int](), deleting = [Int]()
    for await step in updates {
        if step.deleting { deleting.append(step.id) } else { checking.append(step.id) }
    }
    #expect(checking == [photos, nested, photos, individual])
    #expect(deleting == checking)
    #expect(result.errors.isEmpty)
    #expect(result.tree.entries[0].bytes == 0)
}
