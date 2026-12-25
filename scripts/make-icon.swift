// Draws the app icon: swift scripts/make-icon.swift <out.icns>
import AppKit

func draw(_ px: Int) -> Data {
    let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let g = NSGraphicsContext(bitmapImageRep: r)!; NSGraphicsContext.current = g
    let c = g.cgContext, s = CGFloat(px) / 1024
    c.scaleBy(x: s, y: s)
    let plate = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -10 * s), blur: 24 * s, color: CGColor(gray: 0, alpha: 0.35))
    NSColor.black.setFill(); plate.fill()
    c.restoreGState()
    c.saveGState(); plate.addClip()
    NSGradient(colors: [NSColor(srgbRed: 1, green: 0.62, blue: 0.25, alpha: 1), NSColor(srgbRed: 0.96, green: 0.27, blue: 0.36, alpha: 1), NSColor(srgbRed: 0.42, green: 0.16, blue: 0.62, alpha: 1)])!.draw(in: plate.bounds, angle: -60)
    NSGradient(colors: [NSColor(white: 1, alpha: 0.34), NSColor(white: 1, alpha: 0)])!.draw(in: NSRect(x: 100, y: 560, width: 824, height: 364), angle: -90)
    c.restoreGState()
    // Viewfinder corners.
    c.setLineWidth(58); c.setLineCap(.round); c.setLineJoin(.round); c.setStrokeColor(.white)
    c.setShadow(offset: CGSize(width: 0, height: -8 * s), blur: 18 * s, color: CGColor(gray: 0, alpha: 0.28))
    let a: CGFloat = 292, b: CGFloat = 732, l: CGFloat = 118, k: CGFloat = 60
    for (x, y, dx, dy) in [(a, a, 1, 1), (b, a, -1, 1), (a, b, 1, -1), (b, b, -1, -1)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
        c.move(to: CGPoint(x: x, y: y + dy * l))
        c.addArc(tangent1End: CGPoint(x: x, y: y), tangent2End: CGPoint(x: x + dx * l, y: y), radius: k)
        c.addLine(to: CGPoint(x: x + dx * l, y: y)); c.strokePath()
    }
    // Glass lens.
    let lens = NSBezierPath(ovalIn: NSRect(x: 402, y: 402, width: 220, height: 220))
    NSColor(white: 1, alpha: 0.92).setFill(); lens.fill()
    c.setShadow(offset: .zero, blur: 0)
    c.saveGState(); lens.addClip()
    NSGradient(colors: [NSColor(srgbRed: 1, green: 0.8, blue: 0.62, alpha: 0.9), NSColor(white: 1, alpha: 0)])!.draw(in: lens.bounds, angle: 70)
    c.restoreGState()
    NSGraphicsContext.restoreGraphicsState()
    return r.representation(using: .png, properties: [:])!
}
let out = URL(fileURLWithPath: CommandLine.arguments[1]), set = FileManager.default.temporaryDirectory.appendingPathComponent("snapuma-\(UUID().uuidString).iconset")
try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for p in [16, 32, 128, 256, 512] {
    try! draw(p).write(to: set.appendingPathComponent("icon_\(p)x\(p).png"))
    try! draw(p * 2).write(to: set.appendingPathComponent("icon_\(p)x\(p)@2x.png"))
}
let t = Process(); t.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil"); t.arguments = ["-c", "icns", set.path, "-o", out.path]
try! t.run(); t.waitUntilExit(); try? FileManager.default.removeItem(at: set); exit(t.terminationStatus)
