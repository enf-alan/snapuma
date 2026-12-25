import AppKit

/// Snapuma's mark: a puma's paw inside the corners of a capture frame. Drawn on a 1024 × 1024 field, y down.
/// `scripts/make-icon.swift` builds the app icon from the same shapes.
enum Paw {
    static let paw: NSBezierPath = {
        let p = NSBezierPath()
        for (x, y, degrees) in [(364, 476, -26), (454, 374, -9), (570, 374, 9), (660, 476, 26)] as [(CGFloat, CGFloat, CGFloat)] {
            let toe = NSBezierPath(ovalIn: NSRect(x: -49, y: -76, width: 98, height: 152))
            var t = AffineTransform(translationByX: x, byY: y); t.rotate(byDegrees: degrees)
            toe.transform(using: t); p.append(toe)
        }
        // The right half of the pad; the left one mirrors it.
        let half = NSBezierPath()
        half.move(to: NSPoint(x: 512, y: 508))
        half.curve(to: NSPoint(x: 632, y: 602), controlPoint1: NSPoint(x: 572, y: 508), controlPoint2: NSPoint(x: 604, y: 554))
        half.curve(to: NSPoint(x: 640, y: 714), controlPoint1: NSPoint(x: 668, y: 642), controlPoint2: NSPoint(x: 684, y: 698))
        half.curve(to: NSPoint(x: 562, y: 706), controlPoint1: NSPoint(x: 610, y: 726), controlPoint2: NSPoint(x: 590, y: 708))
        half.curve(to: NSPoint(x: 512, y: 700), controlPoint1: NSPoint(x: 544, y: 704), controlPoint2: NSPoint(x: 530, y: 700))
        half.close()
        let other = half.copy() as! NSBezierPath
        var mirror = AffineTransform(translationByX: 1024, byY: 0); mirror.scale(x: -1, y: 1)
        other.transform(using: mirror)
        p.append(half); p.append(other.reversed)
        return p
    }()

    static func corners(inset i: CGFloat, length l: CGFloat, radius r: CGFloat, width: CGFloat) -> NSBezierPath {
        let p = NSBezierPath(), far = 1024 - i
        for (x, y, dx, dy) in [(i, i, 1, 1), (far, i, -1, 1), (i, far, 1, -1), (far, far, -1, -1)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
            p.move(to: NSPoint(x: x, y: y + dy * l))
            p.line(to: NSPoint(x: x, y: y + dy * r))
            p.curve(to: NSPoint(x: x + dx * r, y: y), controlPoint1: NSPoint(x: x, y: y + dy * r * 0.45), controlPoint2: NSPoint(x: x + dx * r * 0.45, y: y))
            p.line(to: NSPoint(x: x + dx * l, y: y))
        }
        p.lineWidth = width; p.lineCapStyle = .round
        return p
    }

    /// For the menu bar: one color, bolder corners, so that it stays clear at 18 points.
    static func menuBarIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            let c = NSGraphicsContext.current!.cgContext
            c.scaleBy(x: 18 / 1024, y: 18 / 1024)
            NSColor.black.set()
            corners(inset: 85, length: 200, radius: 130, width: 90).stroke()
            c.translateBy(x: 512, y: 512); c.scaleBy(x: 1.32, y: 1.32); c.translateBy(x: -512, y: -510)
            paw.fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Snapuma"
        return image
    }
}
