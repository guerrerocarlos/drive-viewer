import DriveViewerCore
import SwiftUI

struct RingChart: View {
    let browser: Browser
    @Binding var grouped: Sector?
    @State private var map: SpaceMap?
    @State private var overCenter = false
    @State private var pointing: Int?

    var body: some View {
        GeometryReader { geo in
            let diameter = min(geo.size.width, geo.size.height)
            let radius = diameter / 2
            let focus = browser.focus
            let ancestors = Set(browser.tree.ancestors(of: focus))
            ZStack {
                if browser.current.bytes == 0 {
                    ContentUnavailableView(
                        browser.current.incomplete ? "No readable data" : "No allocated space",
                        systemImage: "folder",
                        description: Text(
                            browser.current.children.isEmpty
                                ? "There are no visible items here." : "See the items in the list."))
                } else if let map {
                    rings(map, radius: radius, focus: focus, ancestors: ancestors)
                    hub(radius, focus: focus)
                }
            }
            .frame(width: diameter, height: diameter)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .onChange(of: [browser.folder, browser.levels], initial: true) {
            map = SpaceMap(snapshot: browser.tree, folder: browser.folder, levels: browser.levels)
            grouped = nil
        }
    }

    private func hub(_ radius: CGFloat, focus: Int) -> some View {
        Button(action: browser.up) {
            VStack(spacing: 3) {
                Image(systemName: overCenter && browser.folder != 0 ? "arrow.up" : browser.tree.entries[focus].icon)
                    .font(.system(size: max(12, radius * 0.061))).foregroundStyle(Color.ice)
                Text(overCenter && browser.folder != 0 ? "Go up" : (grouped == nil ? browser.tree.entries[focus].name : "Small items"))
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
            draw(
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

    private nonisolated func draw(
        _ context: inout GraphicsContext, map: SpaceMap, radius: CGFloat,
        focus: Int, folder: Int, group: Sector?, ancestors: Set<Int>
    ) {
        let center = CGPoint(x: radius, y: radius)
        let step = radius * (1 - SpaceMap.hole) / Double(map.levels)
        for i in 0..<map.levels {
            let r = radius * SpaceMap.hole + step * (Double(i) + 0.5)
            let circle = Path(ellipseIn: CGRect(x: radius - r, y: radius - r, width: 2 * r, height: 2 * r))
            context.stroke(circle, with: .color(.white.opacity(0.035)), lineWidth: step - 3)
        }
        for s in map.sectors {
            let r = radius * SpaceMap.hole + step * (Double(s.depth) + 0.5)
            let gap = min((s.end - s.start) * 0.16, 1.1 / (2 * .pi * r))
            var arc = Path()
            arc.addArc(
                center: center, radius: r,
                startAngle: .degrees((s.start + gap) * 360 - 90),
                endAngle: .degrees((s.end - gap) * 360 - 90), clockwise: false)
            let active = s.grouped == 0 ? ancestors.contains(s.id) : s == group
            var layer = context
            let shade: Double = s.depth == 0 ? 1 : 0.95 - Double(s.variation) * 0.095 - Double(s.depth) * 0.045
            layer.opacity = (focus == folder && group == nil) || active ? shade : shade * 0.43
            let style = StrokeStyle(lineWidth: step - 2.4, dash: s.grouped == 0 ? [] : [3, 2])
            layer.stroke(arc, with: .color(.sector(s.color)), style: style)
            if active {
                context.stroke(arc, with: .color(.white.opacity(s.id == focus ? 0.37 : 0.14)), style: style)
            }
        }
    }
}
