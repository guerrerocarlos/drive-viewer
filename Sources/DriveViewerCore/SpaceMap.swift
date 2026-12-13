import Foundation

/// Angles are fractions of a turn, clockwise from twelve o'clock.
public struct Sector: Sendable, Equatable {
    public let id: Int
    public let depth: Int
    public let start: Double
    public let end: Double
    public let color: Int
    public let variation: Int
    public let grouped: Int
    public let bytes: Int64
    public internal(set) var queued = false
}

public struct SpaceMap: Sendable {
    public let sectors: [Sector]
    public let levels: Int
    public static let hole = 0.30
    public static let minimumShare = 0.0015

    init(sectors: [Sector], levels: Int) {
        self.sectors = sectors
        self.levels = levels
    }

    public init(snapshot: Snapshot, folder: Int, levels: Int, pending: Set<Int> = []) {
        let levels = min(8, max(1, levels))
        self.levels = levels
        var result = [Sector]()
        let focus = snapshot.entries[folder]
        let total = Double(focus.bytes - focus.directoryBytes)
        func draw(_ id: Int, depth: Int, start: Double, color: Int, variation: Int, queued: Bool) {
            guard depth < levels, total > 0 else { return }
            let entry = snapshot.entries[id]
            let end = start + Double(entry.bytes - entry.directoryBytes) / total
            var angle = start
            var remaining = entry.bytes - entry.directoryBytes
            for (index, child) in entry.children.enumerated() {
                let item = snapshot.entries[child]
                guard item.bytes > 0 else { break }
                let size = Double(item.bytes) / total
                // Bound the work even when a folder contains millions of tiny files.
                if size < Self.minimumShare && index > 0 {
                    result.append(Sector(id: id, depth: depth, start: angle, end: end,
                                         color: depth == 0 ? -1 : color, variation: 0,
                                         grouped: entry.children.count - index, bytes: remaining, queued: queued))
                    break
                }
                let staged = queued || pending.contains(child)
                let hue = depth == 0 ? index : color
                let shade = (variation + index) % 4
                result.append(Sector(id: child, depth: depth, start: angle, end: angle + size,
                                     color: hue, variation: shade, grouped: 0, bytes: item.bytes, queued: staged))
                if item.isFolder && size >= Self.minimumShare {
                    draw(child, depth: depth + 1, start: angle, color: hue, variation: shade, queued: staged)
                }
                remaining -= item.bytes
                angle += size
            }
        }
        draw(folder, depth: 0, start: 0, color: 0, variation: 0,
             queued: snapshot.ancestors(of: folder).contains(where: pending.contains))
        sectors = result
    }

    public func hit(x: Double, y: Double) -> Sector? {
        let radius = hypot(x, y)
        guard radius >= Self.hole, radius < 1 else { return nil }
        let depth = Int((radius - Self.hole) * Double(levels) / (1 - Self.hole))
        let turn = atan2(x, -y) / (2 * .pi)
        let angle = turn < 0 ? turn + 1 : turn
        return sectors.first { $0.depth == depth && $0.start <= angle && angle < $0.end }
    }
}
