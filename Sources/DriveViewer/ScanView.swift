import DriveViewerCore
import SwiftUI

struct ScanView: View {
    let model: Viewer
    let url: URL
    @State private var pinned: Int?
    @State private var hovered: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var name: String {
        model.drives.first { $0.id.path == url.path }?.name ?? url.lastPathComponent
    }

    var body: some View {
        let progress = model.progress
        let map = progress.preview
        let focus = (pinned ?? hovered).flatMap { map.items[$0] }
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ProgressView().controlSize(.small)
                Text(model.stopping ? "Stopping…" : progress.finishing ? "Finishing scan…" : "Scanning " + name)
                    .font(.system(size: 16, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Stop Scan", action: model.stop).disabled(model.stopping)
            }.padding(.horizontal, 20).frame(height: 48)
            Divider()
            GeometryReader { geo in
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        HStack(spacing: 7) {
                            Circle().fill(.mint).frame(width: 7, height: 7)
                            Text("Live space map").font(.headline)
                            Spacer()
                            Text(bytes(progress.bytes) + " found").foregroundStyle(Color.ice).monospacedDigit()
                                .contentTransition(.numericText(value: Double(progress.bytes)))
                                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: progress.bytes)
                        }.padding(.horizontal, 20).frame(height: 56)
                        LiveRings(map: map, total: progress.bytes, focus: focus, hovered: $hovered, pinned: $pinned)
                            .padding(.horizontal, 22)
                        HStack(spacing: 7) {
                            Image(systemName: pinned == nil ? "cursorarrow" : "pin.fill")
                            Text(
                                pinned == nil
                                    ? "Point to inspect · Click to pin a slice"
                                    : "Pinned · Click the center to unpin")
                        }
                        .font(.callout).foregroundStyle(Color.muted).frame(height: 46)
                    }.frame(maxWidth: .infinity)
                    Divider()
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Largest so far").font(.headline).padding(.horizontal, 18).frame(height: 56)
                        Divider()
                        ScrollView {
                            VStack(spacing: 3) {
                                ForEach(map.largest) { item in
                                    row(
                                        item, total: progress.bytes,
                                        active: focus?.ancestors.contains(item.id) == true)
                                }
                            }
                            .padding(8)
                            .animation(
                                reduceMotion ? nil : .easeInOut(duration: 0.18), value: map.largest.map(\.id))
                        }
                        .overlay {
                            if map.largest.isEmpty { Text("Looking for files…").foregroundStyle(Color.muted) }
                        }
                    }
                    .frame(width: min(500, max(355, geo.size.width * 0.37)))
                    .background(Color.panel.opacity(0.7))
                }
            }
            Divider()
            HStack(spacing: 12) {
                Image(systemName: pinned == nil ? "folder.fill" : "pin.fill")
                    .font(.system(size: 21)).foregroundStyle(Color.ice)
                VStack(alignment: .leading, spacing: 4) {
                    Text(focus?.name ?? (progress.finishing ? "Organizing results" : "Reading folder"))
                        .fontWeight(.semibold).lineLimit(1)
                    Text(focus?.path ?? (progress.path.isEmpty ? url.path : progress.path))
                        .font(.callout).lineLimit(1).truncationMode(.middle).foregroundStyle(Color.muted)
                }
                Spacer()
                if pinned != nil {
                    IconButton("xmark.circle", "Unpin") {
                        pinned = nil
                        hovered = nil
                    }
                }
            }.padding(.horizontal, 20).frame(height: 64).background(Color.panel)
            Divider()
            HStack(spacing: 14) {
                Text("\(progress.files.formatted()) files")
                Text("\(progress.folders.formatted()) folders")
                Spacer()
                if progress.skipped > 0 { Text("\(progress.skipped.formatted()) skipped").foregroundStyle(.orange) }
                Text("Sizes update during the scan")
            }.font(.callout).monospacedDigit().foregroundStyle(Color.muted).padding(.horizontal, 20).frame(
                height: 32)
        }
        .onChange(of: progress.files) {
            if let pinned, map.items[pinned] == nil { self.pinned = nil }
            if let hovered, map.items[hovered] == nil { self.hovered = nil }
        }
    }

    private func row(_ item: LiveMap.Item, total: Int64, active: Bool) -> some View {
        let color = Color.sector(item.color)
        let share = Double(item.bytes) / Double(max(1, total))
        return Button {
            pinned = pinned == item.id ? nil : item.id
        } label: {
            HStack(spacing: 10) {
                Image(
                    systemName: item.id < 0 ? "square.stack.3d.up.fill" : item.folder ? "folder.fill" : "doc.fill"
                )
                .font(.system(size: 17)).foregroundStyle(color).frame(width: 22)
                VStack(spacing: 7) {
                    HStack {
                        Text(item.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(bytes(item.bytes)).monospacedDigit().fontWeight(.semibold).fixedSize()
                    }
                    Meter(fraction: share, color: color)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: share)
                }
                Image(systemName: "pin.fill").foregroundStyle(color).opacity(pinned == item.id ? 1 : 0)
            }
            .padding(10)
            .background(color.opacity(active ? 0.15 : 0), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { over in
            if over { hovered = item.id } else if hovered == item.id { hovered = nil }
        }
        .help(item.path)
    }
}

struct LiveGrowth {
    let origins: [Int: ClosedRange<Double>]

    init(previous: SpaceMap, next: SpaceMap) {
        let old = Dictionary(uniqueKeysWithValues: previous.sectors.map { ($0.id, $0.start...$0.end) })
        var anchors = Array(repeating: 0.0, count: next.levels + 1)
        var result = [Int: ClosedRange<Double>]()
        // A new child grows from the edge of its nearest visible sibling, or
        // its parent's starting angle when this is the first child.
        for slice in next.sectors {
            let anchor = anchors[slice.depth]
            let range = old[slice.id] ?? (anchor...anchor)
            result[slice.id] = range
            anchors[slice.depth] = range.upperBound
            anchors[slice.depth + 1] = range.lowerBound
        }
        origins = result
    }
}

private struct LiveRings: View {
    let map: LiveMap
    let total: Int64
    let focus: LiveMap.Item?
    @Binding var hovered: Int?
    @Binding var pinned: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var previous = LiveMap.empty.chart
    @State private var growth: LiveGrowth?
    @State private var frame = 0.0

    var body: some View {
        GeometryReader { geo in
            let diameter = min(geo.size.width, geo.size.height)
            let radius = diameter / 2
            ZStack {
                GrowingChart(chart: map.chart, focus: focus, growth: growth, target: frame, position: frame)
                    .contentShape(Circle())
                    .onContinuousHover { phase in
                        if case .active(let point) = phase {
                            hovered = hit(point, radius: radius)
                        } else {
                            hovered = nil
                        }
                    }
                    .onTapGesture { point in
                        let id = hit(point, radius: radius)
                        pinned = pinned == id ? nil : id
                    }
                Button {
                    pinned = nil
                    hovered = nil
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: pinned != nil ? "pin.fill" : "internaldrive.fill").foregroundStyle(
                            Color.ice)
                        Text(focus?.name ?? "Found").lineLimit(1).truncationMode(.middle)
                            .font(.system(size: max(11, radius * 0.047))).foregroundStyle(Color.muted)
                        Text(bytes(focus?.bytes ?? total))
                            .font(.system(size: radius * 0.083, weight: .bold, design: .rounded))
                            .minimumScaleFactor(0.6).lineLimit(1)
                    }
                    .frame(width: radius * 0.49)
                    .frame(width: radius * 0.58, height: radius * 0.58)
                    .contentShape(Circle())
                }.buttonStyle(.plain)
            }
            .frame(width: diameter, height: diameter)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .onChange(of: total, initial: true) {
            growth = reduceMotion ? nil : LiveGrowth(previous: previous, next: map.chart)
            previous = map.chart
            if !reduceMotion {
                withAnimation(.easeOut(duration: 0.19)) { frame += 1 }
            }
        }
    }

    private func hit(_ point: CGPoint, radius: Double) -> Int? {
        map.chart.hit(x: Double(point.x) / radius - 1, y: Double(point.y) / radius - 1)?.id
    }
}

private struct GrowingChart: View, Animatable {
    let chart: SpaceMap
    let focus: LiveMap.Item?
    let growth: LiveGrowth?
    let target: Double
    nonisolated var position: Double
    nonisolated var animatableData: Double {
        get { position }
        set { position = newValue }
    }

    var body: some View {
        Canvas(rendersAsynchronously: true) { context, size in
            drawMap(
                &context, map: chart, radius: size.width / 2, focus: focus?.id ?? 0, folder: 0,
                ancestors: focus?.ancestors ?? [], growth: growth, fraction: min(1, max(0, 1 + position - target)))
        }
    }
}
