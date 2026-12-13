import Foundation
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
