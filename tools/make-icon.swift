import Cocoa

// 生成 AppIcon.iconset（纯本地绘制，无外部资源）
// 用法: swift make-icon.swift <输出目录>

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let iconset = (outDir as NSString).appendingPathComponent("AppIcon.iconset")
try? FileManager.default.createDirectory(atPath: iconset, withIntermediateDirectories: true)

func render(_ size: Int) -> Data? {
    let s = CGFloat(size)
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                     isPlanar: false, colorSpaceName: .deviceRGB,
                                     bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    rep.size = NSSize(width: s, height: s)
    NSGraphicsContext.saveGraphicsState()
    guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.current = ctx
    ctx.imageInterpolation = .high

    // 圆角底
    let r = s * 0.225
    let bg = NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: s, height: s), xRadius: r, yRadius: r)
    let grad = NSGradient(starting: NSColor(calibratedRed: 0.106, green: 0.125, blue: 0.149, alpha: 1),
                          ending: NSColor(calibratedRed: 0.043, green: 0.051, blue: 0.063, alpha: 1))!
    grad.draw(in: bg, angle: -90)

    // 极细内描边
    NSColor(calibratedRed: 0.21, green: 0.25, blue: 0.30, alpha: 0.9).setStroke()
    bg.lineWidth = max(1, s * 0.006)
    bg.stroke()

    // 盾牌
    let w = s * 0.52, hgt = s * 0.60
    let ox = (s - w) / 2, oy = (s - hgt) / 2 + s * 0.02
    let shield = NSBezierPath()
    shield.move(to: NSPoint(x: ox + w * 0.5, y: oy + hgt))
    shield.curve(to: NSPoint(x: ox + w, y: oy + hgt * 0.80),
                 controlPoint1: NSPoint(x: ox + w * 0.70, y: oy + hgt * 0.96),
                 controlPoint2: NSPoint(x: ox + w * 0.88, y: oy + hgt * 0.90))
    shield.line(to: NSPoint(x: ox + w, y: oy + hgt * 0.42))
    shield.curve(to: NSPoint(x: ox + w * 0.5, y: oy),
                 controlPoint1: NSPoint(x: ox + w, y: oy + hgt * 0.20),
                 controlPoint2: NSPoint(x: ox + w * 0.72, y: oy + hgt * 0.06))
    shield.curve(to: NSPoint(x: ox, y: oy + hgt * 0.42),
                 controlPoint1: NSPoint(x: ox + w * 0.28, y: oy + hgt * 0.06),
                 controlPoint2: NSPoint(x: ox, y: oy + hgt * 0.20))
    shield.line(to: NSPoint(x: ox, y: oy + hgt * 0.80))
    shield.curve(to: NSPoint(x: ox + w * 0.5, y: oy + hgt),
                 controlPoint1: NSPoint(x: ox + w * 0.12, y: oy + hgt * 0.90),
                 controlPoint2: NSPoint(x: ox + w * 0.30, y: oy + hgt * 0.96))
    shield.close()

    let accent = NSColor(calibratedRed: 0.207, green: 0.690, blue: 0.541, alpha: 1)
    accent.setFill()
    shield.fill()
    NSColor(calibratedRed: 0.06, green: 0.10, blue: 0.09, alpha: 0.9).setStroke()
    shield.lineWidth = max(1, s * 0.012)
    shield.stroke()

    // 斜杠（"关掉"）
    let slash = NSBezierPath()
    slash.move(to: NSPoint(x: ox + w * 0.26, y: oy + hgt * 0.18))
    slash.line(to: NSPoint(x: ox + w * 0.74, y: oy + hgt * 0.82))
    NSColor(calibratedRed: 0.055, green: 0.10, blue: 0.09, alpha: 1).setStroke()
    slash.lineWidth = max(1.5, s * 0.055)
    slash.lineCapStyle = .round
    slash.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

let entries: [(String, Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024)
]

for (name, size) in entries {
    if let data = render(size) {
        try? data.write(to: URL(fileURLWithPath: (iconset as NSString).appendingPathComponent(name)))
    }
}
print("iconset → \(iconset)")
