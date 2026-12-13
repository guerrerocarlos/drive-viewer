import DriveViewerCore
import SwiftUI

struct RingChart: View {
    let browser: Browser
    @Binding var grouped: Sector?
    @State private var map: SpaceMap?
    @State private var motion: MapMotion?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var overCenter = false
    @State private var pointing: Int?

    var body: some View {
        GeometryReader { geo in
            let diameter = min(geo.size.width, geo.size.height)
            let radius = diameter / 2
            let focus = browser.focus
            let ancestors = Set(browser.tree.ancestors(of: focus))
            ZStack {
                if browser.current.bytes == browser.current.directoryBytes {
                    ContentUnavailableView(
                        browser.current.incomplete ? "No readable data" : "No allocated space",
                        systemImage: "folder",
                        description: Text(
                            browser.current.children.isEmpty
                                ? "There are no visible items here." : "See the items in the list."))
                } else if let map {
                    if let motion {
                        TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { time in
                            let phase = motion.phase(at: time.date)
                            Canvas(rendersAsynchronously: true) { context, _ in
                                motion.draw(&context, radius: radius, phase: phase)
                            }
                        }.allowsHitTesting(false)
                    } else {
                        rings(map, radius: radius, focus: focus, ancestors: ancestors)
                    }
                    hub(radius, focus: focus)
                }
            }
            .frame(width: diameter, height: diameter)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .onChange(of: [browser.folder, browser.levels], initial: true) { old, new in
            let next = currentMap
            motion = nil
            if let map, !reduceMotion, old[1] == new[1], old[0] != new[0] {
                motion = MapMotion(previous: map, next: next, from: old[0], to: new[0])
            }
            map = next
            grouped = nil
        }
        .onChange(of: browser.plan.ids) {
            motion = nil
            grouped = nil
            map = currentMap
        }
        .task(id: motion?.start) {
            guard motion != nil else { return }
            do { try await Task.sleep(for: .milliseconds(490)) } catch { return }
            motion = nil
        }
    }

    private var currentMap: SpaceMap {
        SpaceMap(snapshot: browser.tree, folder: browser.folder, levels: browser.levels, pending: Set(browser.plan.ids))
    }

    private func hub(_ radius: CGFloat, focus: Int) -> some View {
        Button(action: browser.up) {
            VStack(spacing: 3) {
                Image(systemName: overCenter && browser.folder != 0 ? "arrow.up" : browser.tree.entries[focus].icon)
                    .font(.system(size: max(12, radius * 0.061))).foregroundStyle(Color.ice)
                Text(
                    overCenter && browser.folder != 0
                        ? "Go up" : (grouped == nil ? browser.tree.entries[focus].displayName : "Small items")
                )
                .font(.system(size: max(11, radius * 0.047), weight: .medium))
                .lineLimit(1).truncationMode(.middle).foregroundStyle(Color.muted)
                Text(bytes(grouped?.bytes ?? browser.tree.entries[focus].bytes))
                    .font(.system(size: radius * 0.083, weight: .bold, design: .rounded))
                    .minimumScaleFactor(0.6).lineLimit(1)
            }.frame(width: radius * 0.49)
                .frame(width: radius * 0.58, height: radius * 0.58)
                .background(overCenter && browser.folder != 0 ? Color.panel : Color.base, in: Circle())
                .contentShape(Circle())
        }.buttonStyle(.plain).onHover { overCenter = $0 }
    }

    private func rings(_ map: SpaceMap, radius: CGFloat, focus: Int, ancestors: Set<Int>) -> some View {
        let folder = browser.folder
        let group = grouped
        return Canvas(rendersAsynchronously: true) { context, _ in
            drawMap(
                &context, map: map, radius: radius, focus: focus, folder: folder, group: group, ancestors: ancestors
            )
        }
        .contentShape(Circle())
        .onContinuousHover { phase in
            switch phase {
            case .active(let point):
                let sector = map.hit(x: Double(point.x / radius) - 1, y: Double(point.y / radius) - 1)
                pointing = sector?.id
                browser.hovered = sector?.id
                grouped = (sector?.grouped ?? 0) > 0 ? sector : nil
            case .ended:
                if browser.hovered == pointing { browser.hovered = nil }
                pointing = nil
                grouped = nil
            }
        }
        .onTapGesture { point in
            if let sector = map.hit(x: Double(point.x / radius) - 1, y: Double(point.y / radius) - 1) {
                browser.explore(sector)
            }
        }
        .accessibilityLabel("Space map. Use the contents list to explore folders and files.")
    }

}

private struct MapMotion {
    let start = Date()
    let outer: SpaceMap
    let inner: SpaceMap
    let origin: Sector
    let reverse: Bool

    init?(previous: SpaceMap, next: SpaceMap, from: Int, to: Int) {
        if let sector = previous.sectors.first(where: { $0.id == to && $0.grouped == 0 }) {
            outer = previous
            inner = next
            origin = sector
            reverse = false
        } else if let sector = next.sectors.first(where: { $0.id == from && $0.grouped == 0 }) {
            outer = next
            inner = previous
            origin = sector
            reverse = true
        } else {
            return nil
        }
    }

    func phase(at date: Date) -> Double {
        let elapsed = min(1, max(0, date.timeIntervalSince(start) / 0.48))
        return reverse ? 1 - elapsed : elapsed
    }

    func draw(_ context: inout GraphicsContext, radius: CGFloat, phase: Double) {
        // Fade siblings first, then unwrap the selected arc as its descendants move inward.
        let t = min(1, max(0, (phase - 0.16) / 0.84))
        let zoom = t * t * (3 - 2 * t)
        let fade = max(0, 1 - phase * 3.5)
        if fade > 0 {
            var background = context
            background.opacity = fade
            drawMap(&background, map: outer, radius: radius)
        }
        let step = radius * (1 - SpaceMap.hole) / Double(outer.levels)
        let offset = origin.start * (1 - zoom)
        let span = (origin.end - origin.start) * (1 - zoom) + zoom
        if zoom < 1 {
            let r = radius * SpaceMap.hole + step * (Double(origin.depth) + 0.5) * (1 - zoom)
            var arc = Path()
            arc.addArc(
                center: CGPoint(x: radius, y: radius), radius: r,
                startAngle: .degrees(offset * 360 - 90), endAngle: .degrees((offset + span) * 360 - 90),
                clockwise: false)
            context.stroke(
                arc, with: .color((origin.queued ? Color.queued : .sector(origin.color)).opacity(1 - zoom)),
                lineWidth: (step - 2.4) * (1 - zoom))
        }
        var foreground = context
        foreground.opacity = min(1, phase * 4)
        foreground.clip(to: Path(ellipseIn: CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)))
        drawMap(
            &foreground, map: inner, radius: radius, offset: offset, span: span,
            shift: (Double(origin.depth) + 1) * (1 - zoom))
    }
}

func drawMap(
    _ context: inout GraphicsContext, map: SpaceMap, radius: CGFloat,
    focus: Int = -1, folder: Int = -1, group: Sector? = nil, ancestors: Set<Int> = [],
    offset: Double = 0, span: Double = 1, shift: Double = 0,
    growth: LiveGrowth? = nil, fraction: Double = 1
) {
    let center = CGPoint(x: radius, y: radius)
    let step = radius * (1 - SpaceMap.hole) / Double(map.levels)
    for i in 0..<map.levels {
        let r = radius * SpaceMap.hole + step * (Double(i) + 0.5)
        let circle = Path(ellipseIn: CGRect(x: radius - r, y: radius - r, width: 2 * r, height: 2 * r))
        context.stroke(circle, with: .color(.white.opacity(0.035)), lineWidth: step - 3)
    }
    for s in map.sectors {
        let r = radius * SpaceMap.hole + step * (Double(s.depth) + 0.5 + shift)
        if r - step / 2 >= radius { continue }
        let initial = growth?.origins[s.id]
        let start = s.start + ((initial?.lowerBound ?? s.start) - s.start) * (1 - fraction)
        let end = s.end + ((initial?.upperBound ?? s.end) - s.end) * (1 - fraction)
        guard end > start else { continue }
        let gap = min((end - start) * span * 0.16, 1.1 / (2 * .pi * r))
        var arc = Path()
        arc.addArc(
            center: center, radius: r,
            startAngle: .degrees((offset + start * span + gap) * 360 - 90),
            endAngle: .degrees((offset + end * span - gap) * 360 - 90), clockwise: false)
        let active = s.grouped == 0 || s.id < 0 ? ancestors.contains(s.id) : s == group
        var layer = context
        let shade: Double = s.depth == 0 ? 1 : 0.95 - Double(s.variation) * 0.095 - Double(s.depth) * 0.045
        if !s.queued { layer.opacity *= (focus == folder && group == nil) || active ? shade : shade * 0.43 }
        let style = StrokeStyle(lineWidth: step - 2.4, dash: s.grouped == 0 ? [] : [3, 2])
        layer.stroke(arc, with: .color(s.queued ? .queued : .sector(s.color)), style: style)
        if active {
            context.stroke(arc, with: .color(.white.opacity(s.id == focus ? 0.37 : 0.14)), style: style)
        }
    }
}
