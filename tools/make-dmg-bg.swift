import Cocoa

// 生成 DMG 窗口背景（App 在左 → Applications 在右的箭头引导）
// 用法: swift make-dmg-bg.swift <输出目录>
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

func render(scale: CGFloat) -> Data? {
    let w = 660 * scale, hgt = 420 * scale
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(w), pixelsHigh: Int(hgt),
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                     isPlanar: false, colorSpaceName: .deviceRGB,
                                     bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    rep.size = NSSize(width: w, height: hgt)
    NSGraphicsContext.saveGraphicsState()
    guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.current = ctx
    ctx.imageInterpolation = .high

    // 背景：极浅灰，深色模式下也不刺眼
    NSColor(calibratedRed: 0.965, green: 0.969, blue: 0.976, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: w, height: hgt).fill()

    // 箭头（两个图标之间，水平居中偏上）
    let y = hgt * 0.44
    let x0 = w * 0.40, x1 = w * 0.60
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: x0, y: y))
    arrow.line(to: NSPoint(x: x1 - 14 * scale, y: y))
    // 箭头头部
    arrow.move(to: NSPoint(x: x1 - 26 * scale, y: y + 11 * scale))
    arrow.line(to: NSPoint(x: x1, y: y))
    arrow.line(to: NSPoint(x: x1 - 26 * scale, y: y - 11 * scale))
    NSColor(calibratedRed: 0.72, green: 0.75, blue: 0.80, alpha: 1).setStroke()
    arrow.lineWidth = 3 * scale
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    arrow.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

if let d1 = render(scale: 1) {
    try? d1.write(to: URL(fileURLWithPath: (outDir as NSString).appendingPathComponent("bg.png")))
}
if let d2 = render(scale: 2) {
    try? d2.write(to: URL(fileURLWithPath: (outDir as NSString).appendingPathComponent("bg@2x.png")))
}
print("bg → \(outDir)")
