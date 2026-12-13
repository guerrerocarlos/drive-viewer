import SwiftUI
import DriveViewerCore

struct Workspace: View {
    let model: Viewer
    @State private var dropping = false
    @State private var info = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if let browser = model.browser, !model.running {
                    Button { model.home() } label: {
                        Label("Drives", systemImage: "externaldrive.fill")
                    }.buttonStyle(.plain).foregroundStyle(Color.ice)
                    Divider().frame(height: 16)
                    IconButton("folder.badge.plus", "Scan another folder (⌘O)", action: model.choose)
                    IconButton("arrow.clockwise", "Rescan (⌘R)", action: model.rescan)
                    Spacer()
                    Button { browser.reveal() } label: {
                        Label("Reveal in Finder", systemImage: "magnifyingglass")
                    }.help("Reveal selection or current folder in Finder (⇧⌘F)")
                } else {
                    Spacer()
                    Text("v" + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"))
                        .font(.callout).foregroundStyle(Color.muted)
                }
                IconButton("info.circle", "About Drive Viewer") { info.toggle() }
                    .popover(isPresented: $info) { InfoView() }
            }
            .padding(.leading, 90).padding(.trailing, 16).frame(height: 48)
            .overlay { Text("Drive Viewer").font(.system(size: 14, weight: .semibold)) }
            Rectangle().fill(Color.divider).frame(height: 1)
            if let url = model.destination {
                ScanView(model: model, url: url)
            } else if let browser = model.browser {
                Explorer(browser: browser).id(ObjectIdentifier(browser))
            } else {
                DrivePicker(model: model)
            }
        }
        .background(Color.base)
        .ignoresSafeArea(.container, edges: .top)
        .dropDestination(for: URL.self) { urls, _ in
            guard !model.running, let url = urls.first, url.isFileURL else { return false }
            model.scan(url)
            return true
        } isTargeted: { dropping = $0 }
        .overlay {
            if dropping && !model.running {
                RoundedRectangle(cornerRadius: 14).stroke(Color.ice, lineWidth: 3).padding(6)
                    .allowsHitTesting(false)
            }
        }
        .onAppear { model.refresh() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in model.refresh() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in model.refresh() }
        .alert("Couldn’t scan this location", isPresented: Binding(
            get: { model.error != nil }, set: { if !$0 { model.error = nil } }
        )) { Button("OK") { model.error = nil } } message: { Text(model.error ?? "") }
    }
}

struct InfoView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Reading the space map").font(.headline)
            Text("Each ring shows another level of folders and files. Wider slices use more disk space. Click a striped slice to list its smaller items.")
            Text("Point to inspect, click a folder to explore, or click the center to go up. Select a file to reveal it in Finder.")
            Text("Press Delete on a file or folder to queue it. Use Apply to review the list, undo changes or permanently delete the items.")
            Text("Scans read metadata, including hidden items and package contents. Links to other locations and separate drives aren’t followed. Hard-linked data counts once.")
            Text("Totals show allocated file blocks. Shared APFS data, snapshots, filesystem overhead and unreadable folders can make them differ from drive usage.").foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true).frame(width: 300).padding(20)
    }
}

struct DrivePicker: View {
    let model: Viewer

    var body: some View {
        HStack(spacing: 54) {
            VStack(spacing: 10) {
                Emblem().frame(width: 268, height: 268).padding(.bottom, 15)
                Text("Drive Viewer").font(.system(size: 34, weight: .bold, design: .rounded))
                Text("Explore disk usage, folder by folder.").font(.system(size: 15)).foregroundStyle(Color.muted)
            }.frame(width: 315)
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Local drives").font(.system(size: 22, weight: .semibold))
                    Spacer()
                    IconButton("arrow.clockwise", "Refresh drives", action: model.refresh)
                }
                ScrollView {
                    VStack(spacing: 12) {
                        ForEach(model.drives) { drive in
                            DriveCard(drive: drive) { model.scan(drive.id) }
                        }
                    }
                }
                .frame(height: CGFloat(min(3, max(1, model.drives.count))) * 116 - 12)
                .scrollBounceBehavior(.basedOnSize)
                .overlay {
                    if model.drives.isEmpty { Text("No local drives found").foregroundStyle(Color.muted) }
                }
                Button(action: model.choose) {
                    HStack(spacing: 10) {
                        Image(systemName: "folder.badge.plus").font(.system(size: 17))
                        Text("Choose Folder…").fontWeight(.medium)
                        Spacer()
                        Text("⌘O").foregroundStyle(Color.muted)
                    }
                    .padding(.horizontal, 18).frame(height: 50)
                    .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.divider, style: StrokeStyle(lineWidth: 1, dash: [5, 4])) }
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
                Text("Or drop a folder anywhere in this window.").font(.callout).foregroundStyle(Color.muted)
                    .frame(maxWidth: .infinity)
            }.frame(minWidth: 390, maxWidth: 460)
        }
        .padding(.horizontal, 48).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RadialGradient(colors: [Color(hex: 0x1C293E), Color.base], center: UnitPoint(x: 0.28, y: 0.40), startRadius: 10, endRadius: 410))
    }
}

struct DriveCard: View {
    let drive: Drive
    let action: () -> Void
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: drive.id.path == "/" ? "internaldrive.fill" : "externaldrive.fill")
                .symbolRenderingMode(.hierarchical).font(.system(size: 30))
                .foregroundStyle(Color.ice)
            VStack(alignment: .leading, spacing: 8) {
                Text(drive.name).font(.system(size: 16, weight: .semibold))
                    .lineLimit(1).truncationMode(.middle)
                if drive.capacity > 0 {
                    Meter(fraction: 1 - Double(drive.free) / Double(drive.capacity), color: .sector(0))
                    Text("\(bytes(drive.free)) free of \(bytes(drive.capacity))")
                        .font(.callout).foregroundStyle(Color.muted).lineLimit(1)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button("Scan", action: action).buttonStyle(.borderedProminent).controlSize(.large)
                .tint(Color(hex: 0x266CD9)).help("Scan \(drive.id.path)")
        }
        .padding(.horizontal, 20).frame(height: 104)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.divider) }
    }
}

struct ScanView: View {
    let model: Viewer
    let url: URL
    @State private var spinning = false
    var body: some View {
        VStack(spacing: 16) {
            Emblem().frame(width: 170, height: 170)
                .rotationEffect(.degrees(spinning ? 360 : 0))
                .onAppear { withAnimation(.linear(duration: 14).repeatForever(autoreverses: false)) { spinning = true } }
                .padding(.bottom, 12)
            Text(model.stopping ? "Stopping…" : "Scanning " + (model.drives.first { $0.id.path == url.path }?.name ?? url.lastPathComponent))
                .lineLimit(1).truncationMode(.middle).font(.title.weight(.semibold))
            let p = model.progress
            Text("\(p.files.formatted()) files   ·   \(p.folders.formatted()) folders   ·   \(bytes(p.bytes))")
                .font(.system(size: 16).monospacedDigit()).foregroundStyle(Color.ice)
            Text(p.path.isEmpty ? url.path : p.path).lineLimit(1).truncationMode(.middle).foregroundStyle(Color.muted)
            Button("Stop Scan", action: model.stop).controlSize(.large).disabled(model.stopping).padding(.top, 12)
        }.padding(48).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Decorative version of the map for the drive picker.
struct Emblem: View {
    var body: some View {
        Canvas { context, size in
            let r = size.width / 2
            let center = CGPoint(x: r, y: r)
            let stops = [0.0, 0.28, 0.48, 0.65, 0.79, 0.91, 1.0]
            for level in 0..<4 {
                for i in 0..<6 {
                    let count = [1, 2, 4, 8][level]
                    let span = (stops[i+1] - stops[i]) / Double(count)
                    for j in 0..<count {
                        if level > 1 && (i + j * 3) % 7 == 0 { continue }
                        let start = stops[i] + Double(j) * span
                        let radius = r * (0.395 + Double(level) * 0.17)
                        var path = Path()
                        path.addArc(center: center, radius: radius, startAngle: .degrees(start * 360 - 89),
                                    endAngle: .degrees((start + span) * 360 - 91), clockwise: false)
                        context.stroke(path, with: .color(Color.sector(i).opacity(1 - Double(level) * 0.11 - Double(j % 2) * 0.17)), lineWidth: r * 0.145)
                    }
                }
            }
        }
        .shadow(color: Color.ice.opacity(0.13), radius: 18)
        .overlay { GeometryReader { geo in
            Image(systemName: "internaldrive.fill").resizable().scaledToFit()
                .frame(width: geo.size.width * 0.23).foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } }.accessibilityHidden(true)
    }
}
