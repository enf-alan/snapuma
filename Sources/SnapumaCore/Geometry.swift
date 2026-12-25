import CoreGraphics

public enum Geometry {
    /// Keeps the drag direction but makes both sides equally long.
    public static func square(from s: CGPoint, to e: CGPoint) -> CGPoint {
        let side = max(abs(e.x - s.x), abs(e.y - s.y))
        return CGPoint(x: s.x + (e.x < s.x ? -side : side), y: s.y + (e.y < s.y ? -side : side))
    }

    /// Turns the end point to the nearest multiple of 45°.
    public static func snap45(from s: CGPoint, to e: CGPoint) -> CGPoint {
        let dx = e.x - s.x, dy = e.y - s.y, length = hypot(dx, dy)
        let angle = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
        return CGPoint(x: s.x + cos(angle) * length, y: s.y + sin(angle) * length)
    }

    public static func rect(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// The largest zoom, up to `maximum`, at which `content` fits into `area`.
    public static func fit(_ content: CGSize, into area: CGSize, maximum: Double = 1) -> Double {
        guard content.width > 0, content.height > 0 else { return 1 }
        return max(0.02, min(maximum, area.width / content.width, area.height / content.height))
    }
}

/// The grab points of a selected shape.
public enum Handle: Equatable {
    case start, end
    /// -1, 0 or 1 for left/middle/right and top/middle/bottom.
    case box(Int, Int)

    public static func all(for a: Annotation) -> [(Handle, CGPoint)] {
        if a.kind.isSegment { return [(.start, a.start), (.end, a.end)] }
        return a.kind.isBox ? all(for: a.box) : []
    }

    public static func all(for r: CGRect) -> [(Handle, CGPoint)] {
        var out: [(Handle, CGPoint)] = []
        for y in -1...1 { for x in -1...1 where !(x == 0 && y == 0) {
            out.append((.box(x, y), CGPoint(x: r.midX + CGFloat(x) * r.width / 2, y: r.midY + CGFloat(y) * r.height / 2)))
        } }
        return out
    }

    /// Moves this grab point of `r` to `p`; the opposite side stays where it is.
    public func resize(_ r: CGRect, to p: CGPoint, keepSquare: Bool = false) -> CGRect {
        guard case let .box(x, y) = self else { return r }
        var a = r.origin, b = CGPoint(x: r.maxX, y: r.maxY)
        if x < 0 { a.x = p.x } else if x > 0 { b.x = p.x }
        if y < 0 { a.y = p.y } else if y > 0 { b.y = p.y }
        if keepSquare && x != 0 && y != 0 {
            let fixed = CGPoint(x: x < 0 ? b.x : a.x, y: y < 0 ? b.y : a.y)
            return Geometry.rect(fixed, Geometry.square(from: fixed, to: p))
        }
        return Geometry.rect(a, b)
    }

    public func apply(to a: inout Annotation, point p: CGPoint, constrain: Bool) {
        switch self {
        case .start: a.start = constrain ? Geometry.snap45(from: a.end, to: p) : p
        case .end: a.end = constrain ? Geometry.snap45(from: a.start, to: p) : p
        case .box:
            let r = resize(a.box, to: p, keepSquare: constrain)
            a.start = r.origin; a.end = CGPoint(x: r.maxX, y: r.maxY)
        }
    }
}
