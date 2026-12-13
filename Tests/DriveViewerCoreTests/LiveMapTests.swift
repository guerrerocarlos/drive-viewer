import Foundation
import Testing

@testable import DriveViewer
@testable import DriveViewerCore

@Test func liveGrowthAndAccounting() throws {
    let root = URL(fileURLWithPath: "/Example")
    var builder = LiveMapBuilder()
    var entries = [
        Entry(name: "Example", kind: .folder, parent: nil, children: [1, 2]),
        Entry(name: "Photos", kind: .folder, parent: 0),
        Entry(name: "Notes", kind: .file, parent: 0, bytes: 40),
    ]
    builder.record(folder: 0, newEntries: 1..<3, entries: &entries)
    let first = builder.frame(root: root, entries: entries)
    #expect(first.chart.sectors.count == 1)
    #expect(first.chart.sectors[0].end == 1)
    entries[1].children.append(3)
    entries.append(Entry(name: "A.jpg", kind: .file, parent: 1, bytes: 60))
    builder.record(folder: 1, newEntries: 3..<4, entries: &entries)
    let second = builder.frame(root: root, entries: entries)
    #expect(second.largest.map(\.id) == [1, 2])
    #expect(second.items[3]?.path == "/Example/Photos/A.jpg")
    #expect(second.items[3]?.ancestors == [1, 3])
    #expect(second.items[2]?.color == first.items[2]?.color)
    #expect(second.chart.hit(x: 0, y: -0.48)?.id == 3)
    let growth = LiveGrowth(previous: first.chart, next: second.chart)
    #expect(growth.origins[1] == 0...0)
    #expect(growth.origins[2] == 0...1)
    #expect(growth.origins[3] == 0...0)
    entries[1].children.append(4)
    entries.append(Entry(name: "B.jpg", kind: .file, parent: 1, bytes: 100))
    builder.record(folder: 1, newEntries: 4..<5, entries: &entries)
    let last = builder.frame(root: root, entries: entries)
    #expect(last.largest.map(\.bytes) == [160, 40])
    #expect(last.chart.sectors[0].end == 0.8)
    #expect(entries[0].bytes == 200)
    #expect(first.largest[0].bytes == 40)
}

@Test func liveMapBoundsAndRemainder() throws {
    var builder = LiveMapBuilder()
    var entries = [Entry(name: "root", kind: .folder, parent: nil, children: Array(1...5000))]
    for id in 1...5000 {
        entries.append(Entry(name: String(id), kind: .file, parent: 0, bytes: Int64(id)))
    }
    builder.record(folder: 0, newEntries: 1..<entries.count, entries: &entries)
    let map = builder.frame(root: URL(fileURLWithPath: "/"), entries: entries)
    #expect(map.largest.count == 25)
    #expect(map.largest.first?.bytes == 5000)
    #expect(map.chart.sectors.last?.grouped == 4976)
    #expect(map.chart.sectors.last?.end == 1)
    #expect(map.largest.reduce(Int64(0)) { $0 + $1.bytes } == 5000 * 5001 / 2)
    #expect(map.items.count == map.chart.sectors.count)
}

@Test func liveMapRollsDeepFilesIntoVisibleAncestors() {
    var builder = LiveMapBuilder()
    var entries = (0..<12).map {
        Entry(name: "folder", kind: .folder, parent: $0 == 0 ? nil : $0 - 1, children: [$0 + 1])
    }
    entries.append(Entry(name: "file", kind: .file, parent: 11, bytes: 55))
    builder.record(folder: 11, newEntries: 12..<13, entries: &entries)
    let map = builder.frame(root: URL(fileURLWithPath: "/"), entries: entries)
    #expect(map.chart.sectors.count == 5)
    #expect(map.chart.sectors.allSatisfy { $0.bytes == 55 && $0.end == 1 })
    #expect(entries[0].bytes == 55)
}
