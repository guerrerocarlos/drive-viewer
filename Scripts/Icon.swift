import AppKit

// Draw in a 1024-point, bottom-left-origin coordinate system.
func drawIcon() {
    let plate = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824),
                             xRadius: 186, yRadius: 186)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.32)
    shadow.shadowOffset = NSSize(width: 0, height: -12)
    shadow.shadowBlurRadius = 24
    shadow.set()
    NSColor.black.setFill()
    plate.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: NSColor(srgbRed: 0.24, green: 0.28, blue: 0.36, alpha: 1),
               ending: NSColor(srgbRed: 0.035, green: 0.055, blue: 0.105, alpha: 1))!
        .draw(in: plate, angle: -90)
    plate.lineWidth = 5
    NSColor.white.withAlphaComponent(0.22).setStroke()
    plate.stroke()

    let center = NSPoint(x: 512, y: 512)
    let hues = [0x49C6FA, 0x807AFF, 0xF285AB, 0xFFAB63, 0x43D6B1, 0xE0C766]
    let stops = [0.0, 100, 183, 236, 288, 326, 360]
    for ring in 0..<3 {
        for i in hues.indices {
            let color = NSColor(srgbRed: CGFloat(hues[i] >> 16) / 255,
                                green: CGFloat(hues[i] >> 8 & 255) / 255,
                                blue: CGFloat(hues[i] & 255) / 255, alpha: 1)
            let count = 1 << ring
            let span = (stops[i+1] - stops[i]) / CGFloat(count)
            for j in 0..<count {
                let start = 90 - stops[i] - CGFloat(j) * span
                let arc = NSBezierPath()
                arc.appendArc(withCenter: center, radius: CGFloat(157 + ring * 87), startAngle: start - 1.6,
                              endAngle: start - span + 1.6, clockwise: true)
                color.withAlphaComponent(1 - CGFloat(j % 2) * 0.22 - CGFloat(ring) * 0.05).setStroke()
                arc.lineWidth = 74
                arc.stroke()
            }
        }
    }
    NSColor.white.setFill()
    NSBezierPath(roundedRect: NSRect(x: 427, y: 466, width: 170, height: 92), xRadius: 26, yRadius: 26).fill()
    NSColor.darkGray.setFill()
    NSBezierPath(ovalIn: NSRect(x: 545, y: 496, width: 32, height: 32)).fill()
}
for size in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let factor = CGFloat(pixels) / 1024
        NSGraphicsContext.current!.cgContext.scaleBy(x: factor, y: factor)
        drawIcon()
        NSGraphicsContext.restoreGraphicsState()
        let file = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try bitmap.representation(using: .png, properties: [:])!
            .write(to: URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(file))
    }
}
