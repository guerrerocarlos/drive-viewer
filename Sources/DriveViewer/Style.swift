import SwiftUI
import DriveViewerCore

extension ContentTransition {
    static func rollingBytes(_ bytes: Int64) -> Self {
        // SwiftUI rolls increasing values up. Reverse only the animation input.
        .numericText(value: -Double(bytes))
    }
}

extension Color {
    init(hex: Int) {
        self.init(red: Double(hex >> 16) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
    static let base = Color(hex: 0x10131B)
    static let panel = Color(hex: 0x191D28)
    static let muted = Color(hex: 0xA0ABBF)
    static let divider = Color.white.opacity(0.10)
    static let ice = Color(hex: 0x77DFFF)
    static let queued = Color(hex: 0x484B50)
    static let savings = Color(hex: 0x58E69B)
    static let applyGreen = Color(hex: 0x52DF94)
    static let palette = [0x49C6FA, 0x807AFF, 0xF285AB, 0xFFAB63, 0x43D6B1, 0xE0C766,
                          0xBF80EF, 0x5992FF, 0x69D5D9, 0xF47670].map(Color.init(hex:))

    static func sector(_ index: Int) -> Color {
        index < 0 ? .muted : palette[index % palette.count]
    }
}

@MainActor
func copyToPasteboard(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}

func bytes(_ n: Int64) -> String {
    if n < 1000 { return "\(n) B" }
    var value = Double(n)
    var index = 0
    while value >= 1000 && index < 5 { value /= 1000; index += 1 }
    let unit = ["B", "KB", "MB", "GB", "TB", "PB"][index]
    return value.formatted(.number.precision(.fractionLength(0...2))) + " " + unit
}

extension Entry {
    var icon: String {
        switch kind {
        case .folder: incomplete ? "folder.badge.questionmark" : "folder.fill"
        case .file: "doc.fill"
        case .symbolicLink: "link"
        case .duplicateLink: "square.on.square"
        case .special: "gearshape"
        }
    }
}

struct IconButton: View {
    let icon: String
    let title: String
    let action: () -> Void
    @State private var over = false
    @Environment(\.isEnabled) var enabled

    init(_ icon: String, _ title: String, action: @escaping () -> Void) {
        self.icon = icon
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 15, weight: .medium))
                .frame(width: 30, height: 30)
                .foregroundStyle(enabled ? Color.white.opacity(0.85) : Color.muted.opacity(0.35))
                .background(.white.opacity(over && enabled ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }.accessibilityLabel(title).help(title)
    }
}

struct Meter: View {
    let fraction: Double
    let color: Color
    var body: some View {
        GeometryReader { geo in
            Capsule().fill(.white.opacity(0.09))
                .overlay(alignment: .leading) {
                    Capsule().fill(color).frame(width: geo.size.width * min(1, max(0, fraction)))
                }
        }
        .frame(height: 4)
    }
}
