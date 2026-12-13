import Foundation
import SwiftUI
import Testing
@testable import DriveViewerCore
@testable import DriveViewer

@MainActor
@Test func browsingAndHistory() throws {
    let tree = Snapshot(root: URL(fileURLWithPath: "/example"), entries: [
        Entry(name: "root", kind: .folder, parent: nil, bytes: 10_002, children: [1, 2]),
        Entry(name: "folder", kind: .folder, parent: 0, bytes: 10_001, children: [3, 4]),
        Entry(name: "tiny", kind: .file, parent: 0, bytes: 1),
        Entry(name: "large", kind: .file, parent: 1, bytes: 10_000),
        Entry(name: "small", kind: .file, parent: 1, bytes: 1)
    ], skipped: 0, issues: [], duplicateLinks: 0, duration: 0)
    let browser = Browser(tree: tree)
    let map = SpaceMap(snapshot: tree, folder: 0, levels: 4)
    let group = try #require(map.sectors.first { $0.grouped > 0 && $0.depth == 1 })
    browser.explore(group)
    #expect(browser.folder == 1)
    #expect(browser.smallItems == 1)
    #expect(browser.share(1, group: group) == "<0.1%")
    browser.open(4)
    #expect(browser.focus == 4)
    browser.hovered = 3
    #expect(browser.focus == 3)
    browser.goBack()
    #expect(browser.focus == 0)
    #expect(browser.smallItems == 0)
    browser.goForward()
    #expect(browser.path == [0, 1])
    browser.up()
    #expect(browser.folder == 0)
    browser.query = "folder"
    browser.open(1)
    #expect(browser.query.isEmpty)
    #expect(browser.forward.isEmpty)
}

@MainActor
@Test func balanceFollowsWholeScanAndRestoresNestedSelections() throws {
    let tree = Snapshot(root: URL(fileURLWithPath: "/example"), entries: [
        Entry(name: "root", kind: .folder, parent: nil, bytes: 423_000_000_000, children: [1, 2]),
        Entry(name: "folder", kind: .folder, parent: 0, bytes: 400_000_000_000, children: [3, 4]),
        Entry(name: "other", kind: .file, parent: 0, bytes: 23_000_000_000),
        Entry(name: "keep", kind: .file, parent: 1, bytes: 396_870_000_000),
        Entry(name: "remove", kind: .file, parent: 1, bytes: 3_130_000_000)
    ], skipped: 0, issues: [], duplicateLinks: 0, duration: 0)
    let browser = Browser(tree: tree)
    let initial = ScanBalance(total: 423_000_000_000, deduction: nil)
    #expect(browser.balance == initial)
    browser.open(1)
    browser.open(4)
    browser.hovered = 3
    #expect(browser.displayedPath == [0, 1, 4])
    #expect(browser.pathTarget == 4)
    browser.plan.stage(4, in: tree)
    #expect(browser.balance.total == initial.total)
    #expect(browser.balance.deduction == 3_130_000_000)
    #expect(browser.balance.remaining == 419_870_000_000)
    browser.up()
    #expect(browser.displayedPath == [0])
    #expect(browser.balance.remaining == 419_870_000_000)
    browser.plan.stage(2, in: tree)
    browser.plan.stage(1, in: tree)
    #expect(browser.plan.ids == [2, 1])
    #expect(browser.balance.remaining == 0)
    for folder in [0, 1] {
        let map = SpaceMap(snapshot: tree, folder: folder, levels: 5, pending: Set(browser.plan.ids))
        #expect(!map.sectors.isEmpty && map.sectors.allSatisfy(\.queued))
    }
    browser.plan.undo()
    #expect(browser.plan.ids == [4, 2])
    browser.plan.undo()
    #expect(browser.plan.ids == [4])
    let map = SpaceMap(snapshot: tree, folder: 1, levels: 5, pending: Set(browser.plan.ids))
    #expect(map.sectors.filter(\.queued).map(\.id) == [4])
    #expect(browser.balance.remaining == 419_870_000_000)
    browser.plan = DeletionPlan()
    #expect(browser.balance == initial)
    #expect(browser.balance.remaining == nil)
}

@MainActor
@Test func zeroSavingsStillShowsTheEquation() {
    let tree = Snapshot(root: URL(fileURLWithPath: "/example"), entries: [
        Entry(name: "root", kind: .folder, parent: nil, bytes: 4096, children: [1]),
        Entry(name: "shared", kind: .file, parent: 0, bytes: 4096, sharedBytes: 4096)
    ], skipped: 0, issues: [], duplicateLinks: 0, duration: 0)
    let browser = Browser(tree: tree)
    browser.plan.stage(1, in: tree)
    #expect(browser.balance.deduction == 0)
    #expect(browser.balance.remaining == 4096)
}

@Test func increasingByteCountsRollDownAcrossUnitChanges() {
    // The transition compares raw byte counts, even when 999 KB becomes 1 MB.
    for amount: Int64 in [0, 999_000, 1_000_000] {
        #expect(ContentTransition.rollingBytes(amount) == .numericText(value: -Double(amount)))
    }
}
