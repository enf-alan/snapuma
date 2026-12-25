import AppKit
import CoreImage

/// Draws documents. Every function expects a context whose origin is at the top left.
public enum Renderer {
    static let ci = CIContext(options: [.cacheIntermediates: false])

    // MARK: Bitmaps

    public static func makeImage(size: CGSize, like: CGImage? = nil, draw: (CGContext) -> Void) -> CGImage? {
        var space = like?.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        if space.model != .rgb || !space.supportsOutput { space = CGColorSpace(name: CGColorSpace.sRGB)! }
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        let w = Int(size.width.rounded()), h = Int(size.height.rounded())
        guard w > 0, h > 0 else { return nil }
        let made = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info)
            ?? CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                         space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info)
        guard let ctx = made else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high
        draw(ctx)
        return ctx.makeImage()
    }

    public static func draw(image: CGImage, in rect: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
        ctx.restoreGState()
    }

    // MARK: Layers

    /// The picture, inserted pictures and blurred areas, in drawing order. Blur covers whatever lies under it here.
    public static func lowerLayer(_ doc: Document) -> CGImage {
        let parts = doc.annotations.filter(\.isLower)
        if parts.isEmpty && !(doc.highlightCursor && doc.cursor != nil) { return doc.base }
        var current = doc.base
        if doc.highlightCursor, let c = doc.cursor {
            current = makeImage(size: doc.size, like: doc.base) { ctx in
                draw(image: doc.base, in: doc.bounds, ctx: ctx)
                draw(cursor: c, scale: doc.scale, ctx: ctx)
            } ?? current
        }
        for part in parts {
            let under = current
            current = makeImage(size: doc.size, like: doc.base) { ctx in
                draw(image: under, in: doc.bounds, ctx: ctx)
                if part.kind == .image, let image = part.image {
                    draw(image: image, in: part.box, ctx: ctx)
                } else if part.kind == .blur, let (patch, rect) = blurPatch(of: under, rect: part.box, size: part.size, scale: doc.scale) {
                    draw(image: patch, in: rect, ctx: ctx)
                } else if part.kind == .pen {
                    draw(part, scale: doc.scale, ctx: ctx)
                }
            } ?? current
        }
        return current
    }

    static func draw(cursor c: CapturedCursor, scale: Double, ctx: CGContext) {
        let r = 22 * scale
        let tip = CGPoint(x: c.frame.minX + c.hotSpot.x, y: c.frame.minY + c.hotSpot.y)
        ctx.setFillColor(RGBA(1, 0.85, 0, 0.45).cgColor)
        ctx.fillEllipse(in: CGRect(x: tip.x - r, y: tip.y - r, width: r * 2, height: r * 2))
        draw(image: c.image, in: c.frame, ctx: ctx)
    }

    /// Averages blocks of pixels first and blurs the result, so the original text cannot be worked out again.
    static func blurPatch(of image: CGImage, rect: CGRect, size: Double, scale: Double) -> (CGImage, CGRect)? {
        let full = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let r = rect.integral.intersection(full)
        guard r.width >= 1, r.height >= 1, let crop = image.cropping(to: r) else { return nil }
        let block = max(8 * scale, (6 + size * 1.2) * scale)
        let input = CIImage(cgImage: crop)
        let out = input
            .clampedToExtent()
            .applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: block, kCIInputCenterKey: CIVector(x: 0, y: 0)])
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: block * 0.45])
            .cropped(to: input.extent)
        guard let patch = ci.createCGImage(out, from: input.extent, format: .RGBA8,
                                           colorSpace: image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!) else { return nil }
        return (patch, r)
    }

    /// Darkens everything outside the rectangles that ask for it.
    public static func drawDim(_ annotations: [Annotation], canvas: CGRect, ctx: CGContext) {
        let holes = annotations.filter { $0.kind == .rect && $0.dimOutside }
        guard !holes.isEmpty else { return }
        var path = CGPath(rect: canvas, transform: nil)
        for h in holes { path = path.subtracting(CGPath(rect: h.box, transform: nil)) }
        ctx.addPath(path)
        ctx.setFillColor(CGColor(gray: 0, alpha: 0.55))
        ctx.fillPath()
    }

    /// The finished picture with everything on it.
    public static func flatten(_ doc: Document) -> CGImage {
        let lower = lowerLayer(doc)
        let pad = doc.imageShadow ? shadowPadding(doc) : 0
        let uppers = doc.annotations.filter { !$0.isLower }
        if uppers.isEmpty && pad == 0 { return lower }
        let out = CGSize(width: doc.size.width + pad * 2, height: doc.size.height + pad * 2)
        return makeImage(size: out, like: doc.base) { ctx in
            ctx.translateBy(x: pad, y: pad)
            if pad > 0 {
                ctx.saveGState()
                // Shadow offsets ignore the flipped coordinates, so "down" is negative.
                ctx.setShadow(offset: CGSize(width: 0, height: -pad * 0.25), blur: pad * 0.7, color: CGColor(gray: 0, alpha: 0.55))
                draw(image: lower, in: doc.bounds, ctx: ctx)
                ctx.restoreGState()
            } else {
                draw(image: lower, in: doc.bounds, ctx: ctx)
            }
            ctx.clip(to: doc.bounds)
            drawDim(uppers, canvas: doc.bounds, ctx: ctx)
            for a in uppers { draw(a, scale: doc.scale, ctx: ctx) }
        } ?? lower
    }

    public static func shadowPadding(_ doc: Document) -> CGFloat { (28 * doc.scale).rounded() }

    // MARK: Shapes

    public static func lineWidth(_ a: Annotation, scale: Double) -> CGFloat {
        CGFloat((a.highlighter ? a.size * 3.5 + 8 : a.size + 0.5) * scale)
    }

    public static func fontSize(_ a: Annotation, scale: Double) -> CGFloat { CGFloat((11 + a.size * 3) * scale) }

    public static func font(_ a: Annotation, scale: Double) -> NSFont {
        let size = fontSize(a, scale: scale)
        return (a.fontName.isEmpty ? nil : NSFont(name: a.fontName, size: size)) ?? .systemFont(ofSize: size, weight: .semibold)
    }

    static func attributes(_ a: Annotation, scale: Double, outline: Bool) -> [NSAttributedString.Key: Any] {
        let f = font(a, scale: scale)
        guard outline else { return [.font: f, .foregroundColor: a.color.nsColor] }
        return [.font: f, .foregroundColor: outlineColor(a).nsColor, .strokeColor: outlineColor(a).nsColor, .strokeWidth: -14]
    }

    static func outlineColor(_ a: Annotation) -> RGBA { a.color.luminance > 0.82 ? RGBA(0, 0, 0, 0.75) : RGBA(1, 1, 1) }

    public static func textSize(_ a: Annotation, scale: Double) -> CGSize {
        let s = NSAttributedString(string: a.text.isEmpty ? " " : a.text, attributes: attributes(a, scale: scale, outline: false))
        let r = s.boundingRect(with: CGSize(width: 1e6, height: 1e6), options: [.usesLineFragmentOrigin, .usesFontLeading])
        return CGSize(width: ceil(r.width), height: ceil(r.height))
    }

    /// Where the text of a text or text-with-arrow shape sits.
    public static func textRect(_ a: Annotation, scale: Double) -> CGRect {
        let s = textSize(a, scale: scale)
        guard a.kind == .bubble else { return CGRect(origin: a.start, size: s) }
        // The text sits behind the arrow's tail, on the side away from the head.
        let dx = a.end.x - a.start.x, dy = a.end.y - a.start.y, gap = 4 * scale
        if abs(dx) >= abs(dy) {
            let x = dx >= 0 ? a.start.x - s.width - gap : a.start.x + gap
            return CGRect(x: x, y: a.start.y - s.height / 2, width: s.width, height: s.height)
        }
        let y = dy >= 0 ? a.start.y - s.height - gap : a.start.y + gap
        return CGRect(x: a.start.x - s.width / 2, y: y, width: s.width, height: s.height)
    }

    /// A slim tail that widens towards a solid head.
    static func arrowPath(from s: CGPoint, to e: CGPoint, width w: CGFloat) -> CGPath {
        let length = max(hypot(e.x - s.x, e.y - s.y), 0.001)
        let ux = (e.x - s.x) / length, uy = (e.y - s.y) / length
        let head = min(length * 0.75, w * 4.2 + 6), wing = head * 0.52, neck = head * 0.82
        func at(_ along: CGFloat, _ side: CGFloat) -> CGPoint {
            CGPoint(x: s.x + ux * along - uy * side, y: s.y + uy * along + ux * side)
        }
        let p = CGMutablePath()
        p.move(to: at(0, w * 0.18))
        p.addLine(to: at(length - neck, w * 0.62))
        p.addLine(to: at(length - head, wing))
        p.addLine(to: e)
        p.addLine(to: at(length - head, -wing))
        p.addLine(to: at(length - neck, -w * 0.62))
        p.addLine(to: at(0, -w * 0.18))
        p.closeSubpath()
        return p
    }

    /// Joins the points with curves through their midpoints.
    static func penPath(_ pts: [CGPoint]) -> CGPath {
        let p = CGMutablePath()
        guard let first = pts.first else { return p }
        p.move(to: first)
        if pts.count == 1 { p.addLine(to: CGPoint(x: first.x + 0.01, y: first.y)); return p }
        for i in 1..<pts.count {
            let a = pts[i - 1], b = pts[i]
            p.addQuadCurve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), control: a)
        }
        p.addLine(to: pts[pts.count - 1])
        return p
    }

    public static func draw(_ a: Annotation, scale: Double, ctx: CGContext, hideText: Bool = false) {
        let w = lineWidth(a, scale: scale)
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        let outline = CGFloat(1.5 * scale)
        let shadow = { ctx.setShadow(offset: CGSize(width: 0, height: -1.5 * scale), blur: 5 * scale, color: CGColor(gray: 0, alpha: 0.5)) }

        func paint(_ path: CGPath, fill: Bool) {
            if a.decorated && !a.highlighter {
                ctx.saveGState()
                shadow()
                ctx.setStrokeColor(outlineColor(a).cgColor)
                ctx.setLineWidth(fill ? outline * 2 : w + outline * 2)
                ctx.addPath(path); ctx.strokePath()
                ctx.restoreGState()
            }
            if fill {
                ctx.setFillColor(a.color.cgColor); ctx.addPath(path); ctx.fillPath()
            } else {
                ctx.setStrokeColor(a.color.cgColor); ctx.setLineWidth(w); ctx.addPath(path); ctx.strokePath()
            }
        }

        switch a.kind {
        case .arrow:
            paint(arrowPath(from: a.start, to: a.end, width: w), fill: true)
        case .line:
            let p = CGMutablePath(); p.move(to: a.start); p.addLine(to: a.end)
            paint(p, fill: false)
        case .rect:
            let r = min(CGFloat(2 * scale), a.box.width / 2, a.box.height / 2)
            paint(CGPath(roundedRect: a.box, cornerWidth: r, cornerHeight: r, transform: nil), fill: a.filled)
        case .ellipse:
            paint(CGPath(ellipseIn: a.box, transform: nil), fill: a.filled)
        case .pen:
            if a.highlighter {
                ctx.setBlendMode(.multiply)
                ctx.setAlpha(0.45)
                ctx.beginTransparencyLayer(auxiliaryInfo: nil)
                paint(penPath(a.points), fill: false)
                ctx.endTransparencyLayer()
            } else { paint(penPath(a.points), fill: false) }
        case .text, .bubble:
            if a.kind == .bubble && hypot(a.end.x - a.start.x, a.end.y - a.start.y) > 4 * scale {
                paint(arrowPath(from: a.start, to: a.end, width: w), fill: true)
            }
            guard !hideText, !a.text.isEmpty else { return }
            let rect = textRect(a, scale: scale)
            let previous = NSGraphicsContext.current
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
            if a.decorated {
                ctx.saveGState(); shadow()
                (a.text as NSString).draw(with: rect, options: options, attributes: attributes(a, scale: scale, outline: true))
                ctx.restoreGState()
            }
            (a.text as NSString).draw(with: rect, options: options, attributes: attributes(a, scale: scale, outline: false))
            NSGraphicsContext.current = previous
        case .blur, .image:
            break // part of the lower layer
        }
    }

    // MARK: Geometry for picking and moving

    public static func bounds(of a: Annotation, scale: Double) -> CGRect {
        let w = lineWidth(a, scale: scale)
        switch a.kind {
        case .text: return textRect(a, scale: scale)
        case .bubble: return textRect(a, scale: scale).union(a.box.insetBy(dx: -w * 2, dy: -w * 2))
        case .pen:
            guard let f = a.points.first else { return .zero }
            return a.points.reduce(CGRect(origin: f, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }.insetBy(dx: -w, dy: -w)
        case .arrow: return a.box.insetBy(dx: -w * 2.5, dy: -w * 2.5)
        default: return a.box.insetBy(dx: -w, dy: -w)
        }
    }

    /// True when `p` touches the visible part of the shape. An empty rectangle is only touched on its border.
    public static func hit(_ a: Annotation, at p: CGPoint, scale: Double, tolerance: Double) -> Bool {
        let w = lineWidth(a, scale: scale) + tolerance * 2
        func stroked(_ path: CGPath) -> Bool {
            path.copy(strokingWithWidth: w, lineCap: .round, lineJoin: .round, miterLimit: 10).contains(p)
        }
        switch a.kind {
        case .arrow, .line:
            let l = CGMutablePath(); l.move(to: a.start); l.addLine(to: a.end)
            return stroked(l) || (a.kind == .arrow && arrowPath(from: a.start, to: a.end, width: lineWidth(a, scale: scale)).contains(p))
        case .rect: return a.filled ? a.box.insetBy(dx: -w / 2, dy: -w / 2).contains(p) : stroked(CGPath(rect: a.box, transform: nil))
        case .ellipse:
            let e = CGPath(ellipseIn: a.box, transform: nil)
            return stroked(e) || (a.filled && e.contains(p))
        case .pen: return stroked(penPath(a.points))
        case .text: return textRect(a, scale: scale).insetBy(dx: -tolerance, dy: -tolerance).contains(p)
        case .bubble:
            let l = CGMutablePath(); l.move(to: a.start); l.addLine(to: a.end)
            return textRect(a, scale: scale).insetBy(dx: -tolerance, dy: -tolerance).contains(p) || stroked(l)
        case .blur, .image: return a.box.contains(p)
        }
    }
}
