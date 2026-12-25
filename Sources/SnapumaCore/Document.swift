import AppKit

/// A colour that can be stored in settings.
public struct RGBA: Codable, Equatable, Hashable, Sendable {
    public var r, g, b, a: Double
    public init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }
    public init(_ color: NSColor) {
        let c = color.usingColorSpace(.sRGB) ?? .red
        self.init(c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent)
    }
    public var cgColor: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
    public var nsColor: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
    public var luminance: Double { 0.2126 * r + 0.7152 * g + 0.0722 * b }
    public var hex: String {
        String(format: "#%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
    }
    public func with(alpha: Double) -> RGBA { RGBA(r, g, b, alpha) }

    /// The nine quick colours of the options panel, in display order.
    public static let palette: [RGBA] = [
        RGBA(0.93, 0.11, 0.10), RGBA(0.13, 0.42, 0.85), RGBA(1.0, 0.50, 0.0), RGBA(0, 0, 0), RGBA(1, 1, 1),
        RGBA(0.90, 0.10, 0.75), RGBA(0.33, 0.87, 0.05), RGBA(1.0, 0.90, 0.0), RGBA(0.55, 0.55, 0.57),
    ]
}

public enum ShapeKind: String, Codable, Sendable {
    case arrow, rect, line, ellipse, pen, text, bubble, blur, image

    /// Shapes described by a box (their handles sit on the corners and edges).
    public var isBox: Bool { [.rect, .ellipse, .blur, .image].contains(self) }
    /// Shapes described by two end points.
    public var isSegment: Bool { [.arrow, .line, .bubble].contains(self) }
}

/// One thing drawn on top of a picture. Coordinates are picture pixels with the origin at the top left.
public struct Annotation: Identifiable, Equatable {
    public var id = UUID()
    public var kind: ShapeKind
    public var color: RGBA
    /// Thickness on the 1…20 scale of the toolbar slider.
    public var size: Double
    public var start: CGPoint
    public var end: CGPoint
    public var points: [CGPoint] = []
    public var text = ""
    public var fontName = ""
    public var filled = false
    public var highlighter = false
    public var dimOutside = false
    /// White outline and soft shadow, so the shape stays visible on any background.
    public var decorated = false
    public var image: CGImage?

    public init(kind: ShapeKind, color: RGBA, size: Double, start: CGPoint, end: CGPoint) {
        self.kind = kind; self.color = color; self.size = size; self.start = start; self.end = end
    }

    public var box: CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
    }

    /// Drawn into the picture itself, below all other shapes. A highlighter belongs here because it must mix with the picture's colours.
    public var isLower: Bool { kind == .image || kind == .blur || (kind == .pen && highlighter) }

    public mutating func translate(_ d: CGSize) {
        start.x += d.width; start.y += d.height
        end.x += d.width; end.y += d.height
        points = points.map { CGPoint(x: $0.x + d.width, y: $0.y + d.height) }
    }

    /// Scales around the picture's origin; used when the whole picture is resized.
    public mutating func scale(x: Double, y: Double) {
        func s(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * x, y: p.y * y) }
        start = s(start); end = s(end); points = points.map(s)
        size *= (x * y).squareRoot()
    }

    /// Too small to be meant: a click without a drag.
    public func isNegligible(scale: Double) -> Bool {
        switch kind {
        case .text: return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .bubble: return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && hypot(end.x - start.x, end.y - start.y) < 4 * scale
        case .pen: return points.isEmpty
        case .arrow, .line: return hypot(end.x - start.x, end.y - start.y) < 3 * scale
        default: return box.width < 3 * scale || box.height < 3 * scale
        }
    }
}

/// The mouse pointer as it was at capture time. It is kept apart from the picture so it can be shown or hidden later.
public struct CapturedCursor: Equatable {
    public var image: CGImage
    public var frame: CGRect
    public var hotSpot: CGPoint
    public init(image: CGImage, frame: CGRect, hotSpot: CGPoint) {
        self.image = image; self.frame = frame; self.hotSpot = hotSpot
    }
}

public struct Document: Equatable {
    public var base: CGImage
    /// Pixels per point: 2 for a Retina capture.
    public var scale: Double
    public var annotations: [Annotation] = []
    public var cursor: CapturedCursor?
    public var highlightCursor = false
    public var imageShadow = false

    public init(base: CGImage, scale: Double, cursor: CapturedCursor? = nil) {
        self.base = base; self.scale = max(1, scale); self.cursor = cursor
    }

    public var size: CGSize { CGSize(width: base.width, height: base.height) }
    public var bounds: CGRect { CGRect(origin: .zero, size: size) }

    /// Cuts to `rect`. A rect that reaches outside the picture adds transparent space there.
    public func cropped(to rect: CGRect) -> Document {
        let r = rect.integral
        guard r.width >= 1, r.height >= 1,
              let image = Renderer.makeImage(size: r.size, like: base, draw: { ctx in
                  Renderer.draw(image: base, in: CGRect(origin: CGPoint(x: -r.minX, y: -r.minY), size: size), ctx: ctx)
              }) else { return self }
        var out = self
        out.base = image
        let shift = CGSize(width: -r.minX, height: -r.minY)
        for i in out.annotations.indices { out.annotations[i].translate(shift) }
        out.cursor?.frame.origin.x -= r.minX
        out.cursor?.frame.origin.y -= r.minY
        // Drop what is now completely outside, so nothing hidden travels along.
        out.annotations.removeAll { !Renderer.bounds(of: $0, scale: scale).intersects(CGRect(origin: .zero, size: r.size)) }
        return out
    }

    public func resized(to newSize: CGSize) -> Document {
        let w = max(1, newSize.width.rounded()), h = max(1, newSize.height.rounded())
        let sx = w / size.width, sy = h / size.height
        guard let image = Renderer.makeImage(size: CGSize(width: w, height: h), like: base, draw: { ctx in
            Renderer.draw(image: base, in: CGRect(x: 0, y: 0, width: w, height: h), ctx: ctx)
        }) else { return self }
        var out = self
        out.base = image
        for i in out.annotations.indices { out.annotations[i].scale(x: sx, y: sy) }
        if let c = cursor {
            out.cursor?.frame = CGRect(x: c.frame.minX * sx, y: c.frame.minY * sy, width: c.frame.width * sx, height: c.frame.height * sy)
            out.cursor?.hotSpot = CGPoint(x: c.hotSpot.x * sx, y: c.hotSpot.y * sy)
        }
        return out
    }

    /// Turns by 90°. The drawings become part of the picture, because text cannot stay editable sideways.
    public func rotated(clockwise: Bool) -> Document {
        var plain = self
        plain.imageShadow = false
        let flat = Renderer.flatten(plain)
        let w = size.width, h = size.height
        guard let image = Renderer.makeImage(size: CGSize(width: h, height: w), like: base, draw: { ctx in
            if clockwise { ctx.translateBy(x: h, y: 0); ctx.rotate(by: .pi / 2) }
            else { ctx.translateBy(x: 0, y: w); ctx.rotate(by: -.pi / 2) }
            Renderer.draw(image: flat, in: CGRect(x: 0, y: 0, width: w, height: h), ctx: ctx)
        }) else { return self }
        var out = Document(base: image, scale: scale)
        out.imageShadow = imageShadow
        return out
    }
}
