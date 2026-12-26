import CoreGraphics

/// What a click takes while selecting an area.
public enum ClickTarget: Equatable {
    /// A part of the window with this index, for example the page in a browser.
    case page(Int, CGRect)
    case window(Int)
    case screen
}

public enum Geometry {
    /// Finds the target under the pointer. `windows` runs from front to back, `pages` holds the page areas of each of them,
    /// `menuBar` is the strip at the top of the display. All in the same coordinates, counted from the top.
    public static func target(at p: CGPoint, windows: [CGRect], pages: [[CGRect]], menuBar: CGRect) -> ClickTarget {
        let inBar = menuBar.contains(p)
        // Over the menu bar only a full screen window counts, not the small helpers other apps put there.
        guard let i = windows.firstIndex(where: { $0.contains(p) && (!inBar || ($0.minY <= menuBar.minY && $0.height > menuBar.height * 2)) }) else { return .screen }
        guard i < pages.count, let page = pages[i].map({ $0.intersection(windows[i]) }).first(where: { $0.contains(p) }),
              page.width < windows[i].width - 1 || page.height < windows[i].height - 1 else { return .window(i) }
        return .page(i, page)
    }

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
