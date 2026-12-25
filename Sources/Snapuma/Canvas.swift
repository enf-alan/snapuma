import AppKit
import Combine
import SnapumaCore

/// Shows the picture and lets the user draw on it.
final class CanvasView: NSView, NSTextViewDelegate {
    private let model: EditorModel
    private let picture = CALayer()
    private let overlay: CanvasOverlay
    private var watchers: Set<AnyCancellable> = []
    private var shownVersion = -1

    /// View points per picture pixel.
    private(set) var zoom: CGFloat = 1
    private var pan = CGPoint.zero
    private var fits = true
    var insets = NSEdgeInsets(top: 60, left: 16, bottom: 84, right: 16) { didSet { layoutPicture() } }

    private enum Drag { case none, draw(UUID, CGPoint), move(CGPoint), handle(Handle), cropHandle(Handle), cropMove(CGPoint), cropNew(CGPoint), pan(CGPoint) }
    private var drag = Drag.none
    private var textView: NSTextView?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    init(model: EditorModel) {
        self.model = model
        overlay = CanvasOverlay(model: model)
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        wantsLayer = true
        picture.contentsGravity = .resize
        picture.magnificationFilter = .nearest
        picture.minificationFilter = .trilinear
        picture.shadowColor = .black; picture.shadowRadius = 14; picture.shadowOffset = CGSize(width: 0, height: 6)
        layer?.addSublayer(picture)
        overlay.canvas = self
        overlay.frame = bounds; overlay.autoresizingMask = [.width, .height]
        addSubview(overlay)
        registerForDraggedTypes([.fileURL, .png, .tiff])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .mouseMoved, .inVisibleRect], owner: self))
        model.objectWillChange.receive(on: RunLoop.main).sink { [weak self] in self?.refresh() }.store(in: &watchers)
        model.zoomRequest.receive(on: RunLoop.main).sink { [weak self] in self?.handle($0) }.store(in: &watchers)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Layout

    private var available: CGRect {
        CGRect(x: insets.left, y: insets.top, width: max(10, bounds.width - insets.left - insets.right), height: max(10, bounds.height - insets.top - insets.bottom))
    }
    var pictureFrame: CGRect {
        let s = CGSize(width: model.doc.size.width * zoom, height: model.doc.size.height * zoom), a = available
        return CGRect(x: a.midX - s.width / 2 + pan.x, y: a.midY - s.height / 2 + pan.y, width: s.width, height: s.height)
    }
    func toView(_ p: CGPoint) -> CGPoint { let f = pictureFrame; return CGPoint(x: f.minX + p.x * zoom, y: f.minY + p.y * zoom) }
    func toView(_ r: CGRect) -> CGRect { CGRect(origin: toView(r.origin), size: CGSize(width: r.width * zoom, height: r.height * zoom)) }
    func toPicture(_ p: CGPoint) -> CGPoint { let f = pictureFrame; return CGPoint(x: (p.x - f.minX) / zoom, y: (p.y - f.minY) / zoom) }

    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); layoutPicture() }

    private func layoutPicture() {
        if fits {
            zoom = Geometry.fit(model.doc.size, into: available.size, maximum: 1 / model.doc.scale)
            pan = .zero
        }
        // Keep at least a part of the picture in view.
        let w = model.doc.size.width * zoom, h = model.doc.size.height * zoom, a = available
        let mx = max(0, (w - a.width) / 2) + 40, my = max(0, (h - a.height) / 2) + 40
        pan.x = min(max(pan.x, -mx), mx); pan.y = min(max(pan.y, -my), my)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        picture.frame = pictureFrame
        picture.shadowOpacity = model.doc.imageShadow ? 0.55 : 0
        CATransaction.commit()
        placeTextView()
        overlay.needsDisplay = true
    }

    private func refresh() {
        if shownVersion != model.lowerVersion {
            shownVersion = model.lowerVersion
            CATransaction.begin(); CATransaction.setDisableActions(true)
            picture.contents = Renderer.lowerLayer(model.doc)
            CATransaction.commit()
        }
        if model.editingText != nil && textView == nil { openTextView() }
        layoutPicture()
        window?.invalidateCursorRects(for: self)
    }

    private func handle(_ r: EditorModel.ZoomRequest) {
        let middle = CGPoint(x: available.midX, y: available.midY)
        switch r {
        case .fit: fits = true; layoutPicture()
        case .original: fits = false; pan = .zero; zoom = 1 / model.doc.scale; layoutPicture()
        case .step(let f): zoomBy(f, at: middle)
        }
    }

    private func zoomBy(_ f: CGFloat, at p: CGPoint) {
        let before = toPicture(p)
        fits = false
        zoom = min(max(zoom * f, 0.02), 16)
        let after = toView(before)
        pan.x += p.x - after.x; pan.y += p.y - after.y
        layoutPicture()
    }

    override func scrollWheel(with e: NSEvent) {
        if e.modifierFlags.contains(.command) { return zoomBy(1 + e.scrollingDeltaY * 0.01, at: convert(e.locationInWindow, from: nil)) }
        let f = pictureFrame
        guard f.width > available.width || f.height > available.height else { return }
        fits = false
        pan.x += e.scrollingDeltaX; pan.y += e.scrollingDeltaY
        layoutPicture()
    }
    override func magnify(with e: NSEvent) { zoomBy(1 + e.magnification, at: convert(e.locationInWindow, from: nil)) }
    override func smartMagnify(with e: NSEvent) { handle(fits ? .original : .fit) }

    // MARK: Mouse

    private var grab: CGFloat { 7 / zoom }

    private func handleHit(_ list: [(Handle, CGPoint)], _ p: CGPoint) -> Handle? {
        list.first { hypot($0.1.x - p.x, $0.1.y - p.y) <= grab * 1.3 }?.0
    }

    private func shape(at p: CGPoint) -> Annotation? {
        if let s = model.selection, s.isLower, s.kind.isBox, s.box.contains(p) { return s }
        return model.doc.annotations.reversed().first { a in
            // Blurred areas and inserted pictures are only grabbed at the edge, so that one can draw on top of them.
            if a.kind == .blur || a.kind == .image { return a.box.insetBy(dx: -grab, dy: -grab).contains(p) && !a.box.insetBy(dx: grab, dy: grab).contains(p) }
            return Renderer.hit(a, at: p, scale: model.doc.scale, tolerance: grab * 0.6)
        }
    }

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        let v = convert(e.locationInWindow, from: nil), p = toPicture(v)
        if textView != nil { commitText(); return }

        if let crop = model.cropRect {
            if let h = handleHit(Handle.all(for: crop), p) { drag = .cropHandle(h) }
            else if crop.contains(p) && crop != model.doc.bounds { drag = .cropMove(p) }
            else { drag = .cropNew(p) }
            return
        }
        if e.modifierFlags.contains(.control) || model.toolsHidden { drag = .pan(v); return }
        if let s = model.selection, let h = handleHit(Handle.all(for: s), p) { model.begin(); drag = .handle(h); return }
        if let a = shape(at: p) {
            model.selected = a.id
            if e.clickCount == 2, a.kind == .text || a.kind == .bubble { model.begin(); model.editingText = a.id; return }
            model.begin(); drag = .move(p)
            return
        }
        let hadSelection = model.selected != nil
        model.selected = nil
        let tool = model.tool
        if tool == .text {
            // The first click beside a text only finishes with it.
            if hadSelection { return }
            var a = make(.text, p); a.start.y -= Renderer.textSize(a, scale: model.doc.scale).height / 2
            model.begin(); model.live { $0.annotations.append(a) }
            model.editingText = a.id
            return
        }
        var a = make(tool.kind, p)
        a.highlighter = tool == .pen && e.modifierFlags.contains(.command)
        if tool == .pen { a.points = [p] }
        model.begin(); model.live { $0.annotations.append(a) }
        drag = .draw(a.id, p)
    }

    private func make(_ kind: ShapeKind, _ p: CGPoint) -> Annotation {
        let s = Store.shared.settings
        var a = Annotation(kind: kind, color: s.color, size: s.size, start: p, end: p)
        a.decorated = s.decorated; a.fontName = s.fontName
        return a
    }

    override func mouseDragged(with e: NSEvent) {
        let v = convert(e.locationInWindow, from: nil), p = toPicture(v), f = e.modifierFlags
        switch drag {
        case .none: break
        case .draw(let id, let s): draw(id, from: s, to: p, f)
        case .move(let last):
            model.updateSelected { $0.translate(CGSize(width: p.x - last.x, height: p.y - last.y)) }
            drag = .move(p)
        case .handle(let h):
            model.updateSelected { a in
                // Inserted pictures keep their proportions at the corners unless ⇧ is held.
                if a.kind == .image, case let .box(x, y) = h, x != 0, y != 0, !f.contains(.shift) {
                    let r = h.resize(a.box, to: p), ratio = a.box.width / max(1, a.box.height)
                    let w = max(8, max(r.width, r.height * ratio)), hh = w / ratio
                    let fixed = CGPoint(x: x < 0 ? a.box.maxX : a.box.minX, y: y < 0 ? a.box.maxY : a.box.minY)
                    let n = Geometry.rect(fixed, CGPoint(x: fixed.x + (x < 0 ? -w : w), y: fixed.y + (y < 0 ? -hh : hh)))
                    a.start = n.origin; a.end = CGPoint(x: n.maxX, y: n.maxY)
                } else { h.apply(to: &a, point: p, constrain: f.contains(.shift) && a.kind != .image) }
            }
            // Dragging past the opposite side turns the box around; keep holding the corner under the mouse.
            if case let .box(x, y) = h, let b = model.selection?.box {
                drag = .handle(.box(x == 0 ? 0 : (abs(p.x - b.minX) < abs(p.x - b.maxX) ? -1 : 1), y == 0 ? 0 : (abs(p.y - b.minY) < abs(p.y - b.maxY) ? -1 : 1)))
            }
        case .cropHandle(let h): if let c = model.cropRect { model.cropRect = h.resize(c, to: p, keepSquare: model.cropSquare || f.contains(.shift)) }
        case .cropMove(let last):
            model.cropRect = model.cropRect?.offsetBy(dx: p.x - last.x, dy: p.y - last.y); drag = .cropMove(p)
        case .cropNew(let s):
            let r = Geometry.rect(s, model.cropSquare || f.contains(.shift) ? Geometry.square(from: s, to: p) : p)
            if r.width * zoom > 4 && r.height * zoom > 4 { model.cropRect = r }
        case .pan(let last): fits = false; pan.x += v.x - last.x; pan.y += v.y - last.y; drag = .pan(v); layoutPicture()
        }
    }

    private func draw(_ id: UUID, from s: CGPoint, to p: CGPoint, _ f: NSEvent.ModifierFlags) {
        guard let i = model.doc.annotations.firstIndex(where: { $0.id == id }) else { return }
        model.live { d in
            var a = d.annotations[i]
            switch a.kind {
            case .pen:
                a.highlighter = f.contains(.command) || a.highlighter
                if let l = a.points.last, hypot(l.x - p.x, l.y - p.y) * zoom >= 1.5 { a.points.append(p) }
            case .arrow, .bubble, .line:
                let e = f.contains(.shift) ? Geometry.snap45(from: s, to: p) : p
                let reverse = f.contains(.command) && a.kind != .line
                a.start = reverse ? e : s; a.end = reverse ? s : e
            default:
                a.start = s; a.end = f.contains(.shift) ? Geometry.square(from: s, to: p) : p
                a.filled = f.contains(.command) && a.kind != .blur
                a.dimOutside = f.contains(.option) && a.kind == .rect
            }
            d.annotations[i] = a
        }
    }

    override func flagsChanged(with e: NSEvent) {
        if case .draw(let id, let s) = drag, let w = window { draw(id, from: s, to: toPicture(convert(w.mouseLocationOutsideOfEventStream, from: nil)), e.modifierFlags) }
    }

    override func mouseUp(with e: NSEvent) {
        defer { drag = .none }
        switch drag {
        case .draw(let id, _):
            guard let a = model.doc.annotations.first(where: { $0.id == id }) else { return model.end() }
            if a.kind == .bubble {
                if hypot(a.end.x - a.start.x, a.end.y - a.start.y) * zoom < 6 { model.live { $0.annotations.removeAll { $0.id == id } }; return model.end() }
                model.editingText = id
                return
            }
            if a.isNegligible(scale: 1 / zoom) { model.live { $0.annotations.removeAll { $0.id == id } } }
            else if a.kind != .pen { model.selected = id }
            model.end()
        case .move, .handle: model.end()
        case .cropHandle, .cropMove, .cropNew: model.cropRect = model.cropRect?.integral
        default: break
        }
    }

    override func mouseMoved(with e: NSEvent) {
        let p = toPicture(convert(e.locationInWindow, from: nil))
        if model.cropRect != nil { NSCursor.crosshair.set() }
        else if model.toolsHidden { NSCursor.openHand.set() }
        else if let s = model.selection, handleHit(Handle.all(for: s), p) != nil { NSCursor.pointingHand.set() }
        else if shape(at: p) != nil { NSCursor.openHand.set() }
        else if model.tool == .text { NSCursor.iBeam.set() }
        else { NSCursor.crosshair.set() }
    }

    // MARK: Keys

    override func keyDown(with e: NSEvent) {
        let step = (e.modifierFlags.contains(.shift) ? 10.0 : 1.0) * model.doc.scale
        let nudge = { (x: Double, y: Double) in self.model.begin(); self.model.updateSelected { $0.translate(CGSize(width: x * step, height: y * step)) }; self.model.end() }
        switch e.keyCode {
        case 51, 117: return model.deleteSelected()
        case 53:
            if model.cropRect != nil { model.cropRect = nil } else if model.selected != nil { model.selected = nil } else { window?.performClose(nil) }
            return
        case 36, 76:
            if model.cropRect != nil { return model.applyCrop() }
            if let s = model.selection, s.kind == .text || s.kind == .bubble { model.begin(); model.editingText = s.id; return }
        case 123 where model.selected != nil: return nudge(-1, 0)
        case 124 where model.selected != nil: return nudge(1, 0)
        case 125 where model.selected != nil: return nudge(0, 1)
        case 126 where model.selected != nil: return nudge(0, -1)
        default: break
        }
        if e.modifierFlags.intersection([.command, .control, .option]).isEmpty, let c = e.charactersIgnoringModifiers?.lowercased() {
            if let t = EditorTool.allCases.first(where: { $0.letter == c }) { model.tool = t; return }
            if c == "c" { return model.startCrop() }
        }
        super.keyDown(with: e)
    }

    // MARK: Text

    private func openTextView() {
        guard let a = model.doc.annotations.first(where: { $0.id == model.editingText }) else { return }
        let t = NSTextView(frame: NSRect(x: 0, y: 0, width: 20, height: 20))
        t.isRichText = false; t.drawsBackground = false; t.allowsUndo = true
        t.textContainerInset = .zero; t.textContainer?.lineFragmentPadding = 0
        t.textContainer?.widthTracksTextView = false
        t.textContainer?.size = NSSize(width: 1e6, height: 1e6)
        t.isAutomaticQuoteSubstitutionEnabled = false; t.isAutomaticDashSubstitutionEnabled = false
        t.string = a.text
        t.delegate = self
        textView = t
        addSubview(t)
        placeTextView()
        window?.makeFirstResponder(t)
        t.selectAll(nil)
    }

    private func placeTextView() {
        guard let t = textView, let a = model.doc.annotations.first(where: { $0.id == model.editingText }) else { return }
        let font = Renderer.font(a, scale: model.doc.scale)
        t.font = NSFont(descriptor: font.fontDescriptor, size: font.pointSize * zoom)
        t.textColor = a.color.nsColor; t.insertionPointColor = a.color.nsColor
        var r = toView(Renderer.textRect(a, scale: model.doc.scale))
        r.size.width += 8
        t.frame = r
    }

    func textDidChange(_ n: Notification) {
        guard let t = textView, let i = model.doc.annotations.firstIndex(where: { $0.id == model.editingText }) else { return }
        model.live { $0.annotations[i].text = t.string }
        placeTextView()
    }
    func textView(_ t: NSTextView, doCommandBy s: Selector) -> Bool {
        if s == #selector(cancelOperation(_:)) { commitText(); return true }
        if s == #selector(insertNewline(_:)), NSEvent.modifierFlags.contains(.command) { commitText(); return true }
        return false
    }

    func commitText() {
        guard let t = textView else { return }
        let id = model.editingText
        textView = nil
        t.delegate = nil; t.removeFromSuperview()
        model.editingText = nil
        if let a = model.doc.annotations.first(where: { $0.id == id }) {
            if a.isNegligible(scale: model.doc.scale) { model.live { $0.annotations.removeAll { $0.id == id } } } else { model.selected = id }
        }
        model.end()
        window?.makeFirstResponder(self)
    }

    // MARK: Dropping pictures

    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation { s.draggingSource is DragMeView ? [] : .copy }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
        guard let (image, scale) = Clipboard.image(from: s.draggingPasteboard) else { return false }
        model.insert(image, scale: scale)
        return true
    }
}

/// Draws the shapes, grab points and crop frame above the picture.
final class CanvasOverlay: NSView {
    private let model: EditorModel
    weak var canvas: CanvasView?
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    init(model: EditorModel) { self.model = model; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirty: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, let canvas else { return }
        let doc = model.doc, f = canvas.pictureFrame, z = canvas.zoom
        do {
            ctx.saveGState()
            ctx.clip(to: f)
            ctx.translateBy(x: f.minX, y: f.minY); ctx.scaleBy(x: z, y: z)
            let uppers = doc.annotations.filter { !$0.isLower }
            Renderer.drawDim(uppers, canvas: doc.bounds, ctx: ctx)
            for a in uppers { Renderer.draw(a, scale: doc.scale, ctx: ctx, hideText: a.id == model.editingText) }
            ctx.restoreGState()
        }
        if let crop = model.cropRect {
            let r = canvas.toView(crop)
            let p = CGMutablePath(); p.addRect(bounds); p.addRect(r)
            ctx.setFillColor(CGColor(gray: 0, alpha: 0.5)); ctx.addPath(p); ctx.fillPath(using: .evenOdd)
            ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.35)); ctx.setLineWidth(0.5)
            for i in 1...2 {
                let x = r.minX + r.width * CGFloat(i) / 3, y = r.minY + r.height * CGFloat(i) / 3
                ctx.strokeLineSegments(between: [CGPoint(x: x, y: r.minY), CGPoint(x: x, y: r.maxY), CGPoint(x: r.minX, y: y), CGPoint(x: r.maxX, y: y)])
            }
            ctx.setStrokeColor(.white); ctx.setLineWidth(1); ctx.stroke(r)
            handles(Handle.all(for: crop).map { canvas.toView($0.1) }, ctx)
        } else if let s = model.selection, model.editingText == nil, !model.toolsHidden {
            if s.kind == .blur || s.kind == .image || s.kind == .text || s.kind == .pen {
                let box = s.kind.isBox ? s.box : Renderer.bounds(of: s, scale: doc.scale)
                ctx.setStrokeColor(NSColor.controlAccentColor.cgColor); ctx.setLineWidth(1); ctx.setLineDash(phase: 0, lengths: [4, 3])
                ctx.stroke(canvas.toView(box).insetBy(dx: -1, dy: -1)); ctx.setLineDash(phase: 0, lengths: [])
            }
            handles(Handle.all(for: s).map { canvas.toView($0.1) }, ctx)
        }
    }

    private func handles(_ points: [CGPoint], _ ctx: CGContext) {
        for p in points {
            let r = CGRect(x: p.x - 4.5, y: p.y - 4.5, width: 9, height: 9)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 2, color: CGColor(gray: 0, alpha: 0.4))
            ctx.setFillColor(.white); ctx.fillEllipse(in: r)
            ctx.restoreGState()
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor); ctx.setLineWidth(1.5); ctx.strokeEllipse(in: r)
        }
    }
}
