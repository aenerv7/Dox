// swift Tools/DrawIcons.swift <输出目录>。用同一套轮廓生成 App 和菜单栏资源。
import AppKit

private let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
private let iconset = output.appendingPathComponent("AppIcon.iconset")
private enum Style { case app, menu }

private func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor {
    NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
}

// 插头的线缆取代系统 Wi-Fi 图标底部的圆点，小尺寸下仍能区分。
private func drawMark(_ ink: NSColor) {
    ink.setStroke()
    ink.setFill()
    for radius: CGFloat in [35, 23] {
        let arc = NSBezierPath()
        arc.appendArc(withCenter: NSPoint(x: 50, y: 43), radius: radius,
                      startAngle: 42, endAngle: 138)
        arc.lineWidth = 6.8
        arc.lineCapStyle = .round
        arc.stroke()
    }
    NSBezierPath(roundedRect: NSRect(x: 41, y: 33, width: 18, height: 19), xRadius: 4, yRadius: 4).fill()
    NSBezierPath(roundedRect: NSRect(x: 46.7, y: 23, width: 6.6, height: 15), xRadius: 3, yRadius: 3).fill()
}

private func render(_ pixels: Int, _ style: Style, _ file: URL) throws {
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0), let graphics = NSGraphicsContext(bitmapImageRep: bitmap) else {
        throw CocoaError(.coderInvalidValue)
    }
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = graphics
    let ctx = graphics.cgContext
    ctx.scaleBy(x: CGFloat(pixels)/100, y: CGFloat(pixels)/100)
    ctx.clear(CGRect(x: 0, y: 0, width: 100, height: 100))
    switch style {
    case .app:
        let tile = NSBezierPath(roundedRect: NSRect(x: 7, y: 7, width: 86, height: 86), xRadius: 19, yRadius: 19)
        NSGradient(starting: rgb(0.07, 0.58, 0.58), ending: rgb(0.02, 0.20, 0.40))?.draw(in: tile, angle: -65)
        drawMark(.white)
    case .menu:
        // 菜单栏没有色块；单独调整留白，让 18pt 的模板占满可用空间。
        ctx.translateBy(x: 50, y: 50)
        ctx.scaleBy(x: 1.48, y: 1.48)
        ctx.translateBy(x: -50, y: -50)
        drawMark(.black)
    }
    graphics.flushGraphics()
    guard let data = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
    try data.write(to: file)
}

try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try render(points * scale, .app, iconset.appendingPathComponent(name))
    }
}
for scale in 1...2 {
    try render(18 * scale, .menu, output.appendingPathComponent("MenuTemplate\(scale == 2 ? "@2x" : "").png"))
}
