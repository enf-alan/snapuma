// Draws the app icon. Usage: scripts/make-icon.sh
import AppKit

@main enum MakeIcon {
    static func draw(_ px: Int) -> Data {
        let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let c = NSGraphicsContext(bitmapImageRep: r)!.cgContext, s = CGFloat(px) / 1024
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        c.translateBy(x: 0, y: CGFloat(px)); c.scaleBy(x: s, y: -s)
        let plate = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -10 * s), blur: 24 * s, color: CGColor(gray: 0, alpha: 0.35))
        NSColor.black.setFill(); plate.fill()
        c.restoreGState()
        NSGradient(starting: NSColor(srgbRed: 0.97, green: 0.70, blue: 0.40, alpha: 1), ending: NSColor(srgbRed: 0.85, green: 0.37, blue: 0.15, alpha: 1))!.draw(in: plate, angle: 90)
        c.setShadow(offset: CGSize(width: 0, height: -8 * s), blur: 22 * s, color: CGColor(gray: 0, alpha: 0.25))
        c.beginTransparencyLayer(auxiliaryInfo: nil)
        NSColor.white.set()
        // At 16 pixels only the paw is readable.
        let tiny = px <= 16, zoom: CGFloat = tiny ? 1.7 : 1.08
        if !tiny { Paw.corners(inset: 212, length: 120, radius: 64, width: px <= 32 ? 56 : 40).stroke() }
        c.translateBy(x: 512, y: 512); c.scaleBy(x: zoom, y: zoom); c.translateBy(x: -512, y: -510)
        Paw.paw.fill()
        c.endTransparencyLayer()
        return r.representation(using: .png, properties: [:])!
    }

    static func main() throws {
        let set = URL(fileURLWithPath: CommandLine.arguments[1])
        for p in [16, 32, 128, 256, 512] {
            try draw(p).write(to: set.appendingPathComponent("icon_\(p)x\(p).png"))
            try draw(p * 2).write(to: set.appendingPathComponent("icon_\(p)x\(p)@2x.png"))
        }
        // The menu bar icon too, to look at it large.
        if CommandLine.arguments.count > 2 {
            let i = Paw.menuBarIcon(), r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 36, pixelsHigh: 36, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
            i.draw(in: NSRect(x: 0, y: 0, width: 36, height: 36))
            try r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
        }
    }
}
