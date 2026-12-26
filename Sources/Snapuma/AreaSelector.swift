import AppKit
import SnapumaCore
import SwiftUI
import Vision

enum Selection {
    case area(Area)
    case window(CGWindowID, Area, String)
    /// The page in a browser window: its place in the window, its place on the display, the window's title.
    case page(CGWindowID, CGRect, Area, String)
    case screen(Area)

    var area: Area {
        switch self { case .area(let a), .window(_, let a, _), .page(_, _, let a, _), .screen(let a): a }
    }
    /// For the file name.
    var title: String {
        switch self { case .area(let a): Capture.title(under: a); case .window(_, _, let t), .page(_, _, _, let t): t; case .screen: "" }
    }
}

struct SelectionResult {
    var selection: Selection
    var video = false
    var delayed = false
}

final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Puts a crosshair over every display and waits until the user picks an area or a window.
final class AreaSelector {
    static let shared = AreaSelector()
    private var panels: [OverlayPanel] = []
    private var done: ((SelectionResult?) -> Void)?
    /// Still pictures of the displays: what the magnifier reads and, in frozen mode, what the user sees.
    fileprivate(set) var stills: [CGDirectDisplayID: Shot] = [:]
    fileprivate var windows: [Capture.WindowInfo] = []
    fileprivate var pages: [CGWindowID: [CGRect]] = [:]
    private var round = 0
    private(set) var frozen = false
    fileprivate var videoOnly = false
    var isActive: Bool { !panels.isEmpty }

    func begin(frozen: Bool = false, videoOnly: Bool = false, done: @escaping (SelectionResult?) -> Void) {
        guard !isActive else { return }
        self.done = done; self.frozen = frozen; self.videoOnly = videoOnly
        stills = [:]
        windows = Capture.windowsOnScreen(); pages = [:]
        round += 1
        if Store.shared.settings.selectPages {
            let now = round
            BrowserPages.find(in: windows) { [weak self] in
                guard let self, round == now, self.done != nil else { return }
                pages = $0
                panels.forEach { ($0.contentView as? SelectorView)?.refreshInfo() }
            }
        }
        if frozen {
            Task { @MainActor in
                for s in NSScreen.screens { self.stills[s.displayID] = try? await Capture.display(s.displayID) }
                if self.done != nil { self.open() }
            }
        } else {
            open()
            Task { @MainActor in
                for s in NSScreen.screens {
                    let shot = try? await Capture.display(s.displayID)
                    if self.isActive { self.stills[s.displayID] = shot }
                }
                self.panels.forEach { ($0.contentView as? SelectorView)?.refreshInfo() }
            }
        }
    }

    private func open() {
        for screen in NSScreen.screens {
            let p = OverlayPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.level = .screenSaver
            p.isOpaque = false
            // Fully clear windows let clicks through.
            p.backgroundColor = NSColor(white: 0, alpha: 0.004)
            p.hasShadow = false
            p.isReleasedWhenClosed = false
            p.hidesOnDeactivate = false
            p.ignoresMouseEvents = false
            p.acceptsMouseMovedEvents = true
            p.animationBehavior = .none
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            p.contentView = SelectorView(screen: screen, owner: self)
            p.setFrame(screen.frame, display: true)
            p.orderFrontRegardless()
            panels.append(p)
        }
        let here = NSScreen.underMouse
        (panels.first { $0.frame == here.frame } ?? panels.first)?.makeKeyAndOrderFront(nil)
        NSCursor.crosshair.set()
    }

    func finish(_ result: SelectionResult?) {
        guard let done else { return }
        self.done = nil
        panels.forEach { $0.orderOut(nil); $0.contentView = nil; $0.close() }
        panels = []
        NSCursor.arrow.set()
        done(result)
        if !frozen { stills = [:] }
    }

    /// Cuts the selection out of the frozen picture.
    func frozenShot(_ area: Area) -> Shot? {
        defer { stills = [:] }
        guard let s = stills[area.displayID] else { return nil }
        let r = CGRect(x: area.rect.minX * s.scale, y: area.rect.minY * s.scale, width: area.rect.width * s.scale, height: area.rect.height * s.scale).integral
        return s.image.cropping(to: r).map { Shot(image: $0, scale: s.scale) }
    }
}

/// The crosshair, selection frame, magnifier and hints on one display. Uses layers so that it stays smooth at 4K.
final class SelectorView: NSView {
    private let screen: NSScreen
    private unowned let owner: AreaSelector
    private let still = CALayer(), dim = CAShapeLayer(), frameLine = CAShapeLayer(), windowBox = CAShapeLayer()
    private let crossH = CALayer(), crossV = CALayer()
    private let info = SelectorInfo()
    private lazy var infoView = NSHostingView(rootView: SelectorInfoView(info: info))
    private var start: CGPoint?, end: CGPoint?
    private var movingFrom: CGPoint?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    init(screen: NSScreen, owner: AreaSelector) {
        self.screen = screen; self.owner = owner
        super.init(frame: NSRect(origin: .zero, size: screen.frame.size))
        wantsLayer = true
        if owner.frozen, let shot = owner.stills[screen.displayID] { still.contents = shot.image }
        still.frame = bounds
        dim.fillRule = .evenOdd
        dim.fillColor = CGColor(gray: 0, alpha: 0.32)
        frameLine.fillColor = nil; frameLine.lineWidth = 1
        windowBox.lineWidth = 2
        for l in [crossH, crossV] { l.backgroundColor = CGColor(gray: 0.5, alpha: 0.75) }
        for l in [still, dim, windowBox, crossH, crossV, frameLine] {
            l.actions = ["position": NSNull(), "bounds": NSNull(), "path": NSNull(), "hidden": NSNull(), "contents": NSNull(), "strokeColor": NSNull(), "fillColor": NSNull()]
            l.contentsScale = screen.backingScaleFactor
            layer?.addSublayer(l)
        }
        addSubview(infoView)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect, .cursorUpdate], owner: self))
        update()
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Input

    private var mouse: CGPoint {
        let m = NSEvent.mouseLocation
        return CGPoint(x: min(max(m.x - screen.frame.minX, 0), bounds.width), y: min(max(screen.frame.maxY - m.y, 0), bounds.height))
    }
    private var isHere: Bool { NSMouseInRect(NSEvent.mouseLocation, screen.frame, false) }
    private var video: Bool { owner.videoOnly || NSEvent.modifierFlags.contains(.option) }

    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }
    override func mouseEntered(with event: NSEvent) { window?.makeKey(); update() }
    override func mouseExited(with event: NSEvent) { update() }
    override func mouseMoved(with event: NSEvent) { update() }
    override func flagsChanged(with event: NSEvent) { if start != nil { drag() } else { update() } }
    override func rightMouseDown(with event: NSEvent) { owner.finish(nil) }

    override func mouseDown(with event: NSEvent) { start = mouse; end = mouse; update() }
    override func mouseDragged(with event: NSEvent) { drag() }

    private func drag() {
        guard let s = start, let e = end else { return }
        let m = mouse
        if let from = movingFrom {
            // Space held: the whole frame follows the mouse but stays on the display.
            let r = Geometry.rect(s, e)
            let dx = min(max(m.x - from.x, -r.minX), bounds.width - r.maxX), dy = min(max(m.y - from.y, -r.minY), bounds.height - r.maxY)
            start = CGPoint(x: s.x + dx, y: s.y + dy); end = CGPoint(x: e.x + dx, y: e.y + dy)
            movingFrom = m
        } else {
            end = NSEvent.modifierFlags.contains(.shift) ? Geometry.square(from: s, to: m) : m
        }
        update()
    }

    override func mouseUp(with event: NSEvent) {
        guard let s = start, let e = end else { return }
        let flags = event.modifierFlags
        let r = Geometry.rect(s, e).intersection(bounds).integral
        start = nil; end = nil; movingFrom = nil
        if r.width >= 4 && r.height >= 4 {
            finish(.area(Area(displayID: screen.displayID, rect: r)), flags)
        } else { finish(underMouse(), flags) }
    }

    private func finish(_ s: Selection, _ flags: NSEvent.ModifierFlags) {
        owner.finish(SelectionResult(selection: s, video: owner.videoOnly || flags.contains(.option), delayed: flags.contains(.command)))
    }

    override func keyDown(with event: NSEvent) {
        let command = event.modifierFlags.contains(.command)
        switch event.keyCode {
        case 53: owner.finish(nil)
        case 49: if start != nil && movingFrom == nil { movingFrom = mouse }
        case 8 where command: copyColor()
        case 0 where command: copyText()
        default: break // ignore everything else, without the error beep
        }
    }
    override func keyUp(with event: NSEvent) { if event.keyCode == 49 { movingFrom = nil } }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.isKeyWindow == true, event.type == .keyDown else { return false }
        keyDown(with: event); return true
    }

    private func copyColor() {
        guard let hex = info.hex else { return }
        owner.finish(nil)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(hex, forType: .string)
        Toast.shared.show("Color \(hex) copied", symbol: "eyedropper.full")
    }

    /// Reads a QR code; without one, the text in the selection.
    private func copyText() {
        guard let shot = owner.stills[screen.displayID] else { return }
        let r = start.flatMap { s in end.map { Geometry.rect(s, $0) } }.flatMap { $0.width > 8 ? $0 : nil }
        let px = r.map { CGRect(x: $0.minX * shot.scale, y: $0.minY * shot.scale, width: $0.width * shot.scale, height: $0.height * shot.scale) }
        let image = px.flatMap { shot.image.cropping(to: $0) } ?? shot.image
        owner.finish(nil)
        TextReader.copy(from: image, wholeText: r != nil)
    }

    // MARK: Drawing

    /// What a click would take now.
    private func underMouse() -> Selection {
        let p = NSScreen.flip(CGRect(origin: NSEvent.mouseLocation, size: .zero)).origin
        let all = NSScreen.flip(screen.frame), bar = CGRect(x: all.minX, y: all.minY, width: all.width, height: screen.frame.maxY - screen.visibleFrame.maxY)
        let here = { (r: CGRect) in Area(displayID: self.screen.displayID, rect: self.screen.local(NSScreen.flip(r)).intersection(self.bounds)) }
        switch Geometry.target(at: p, windows: owner.windows.map(\.frame), pages: owner.windows.map { owner.pages[$0.id] ?? [] }, menuBar: bar) {
        case .page(let i, let r): let w = owner.windows[i]; return .page(w.id, r.offsetBy(dx: -w.frame.minX, dy: -w.frame.minY), here(r), w.title)
        case .window(let i): let w = owner.windows[i]; return .window(w.id, here(w.frame), w.title)
        case .screen: return .screen(Area(displayID: screen.displayID, rect: bounds))
        }
    }

    func refreshInfo() { update() }

    private func update() {
        let set = Store.shared.settings, here = isHere, m = mouse
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let accent = video ? NSColor.systemRed : NSColor.controlAccentColor
        crossH.isHidden = !here; crossV.isHidden = !here
        crossH.frame = CGRect(x: 0, y: m.y, width: bounds.width, height: 1)
        crossV.frame = CGRect(x: m.x, y: 0, width: 1, height: bounds.height)

        var rect: CGRect?
        if let s = start, let e = end { let r = Geometry.rect(s, e); if r.width >= 4 || r.height >= 4 { rect = r } }
        let path = CGMutablePath()
        if let rect { path.addRect(bounds); path.addRect(rect) }
        dim.path = rect == nil ? nil : path
        frameLine.path = rect.map { CGPath(rect: $0.insetBy(dx: -0.5, dy: -0.5), transform: nil) }
        frameLine.strokeColor = accent.cgColor

        let target = here && rect == nil && set.highlightWindow ? underMouse() : nil
        windowBox.path = target.map { t in
            let b = t.area.rect, round: CGFloat = if case .window = t { 10 } else { 0 }
            return CGPath(roundedRect: b.insetBy(dx: 1, dy: 1), cornerWidth: min(round, b.width / 2 - 1), cornerHeight: min(round, b.height / 2 - 1), transform: nil)
        }
        windowBox.strokeColor = accent.cgColor
        windowBox.fillColor = accent.withAlphaComponent(0.12).cgColor

        infoView.isHidden = !here || !(set.showMagnifier || set.showHints)
        guard here else { return }
        updateMagnifier(at: m, size: rect?.size, on: set.showMagnifier)
        info.hints = set.showHints && rect == nil
        info.videoOnly = owner.videoOnly
        info.mode = owner.videoOnly ? nil : video ? "Record video" : NSEvent.modifierFlags.contains(.command) ? "Snap after \(set.delaySeconds) s" : nil
        infoView.layoutSubtreeIfNeeded()
        let size = infoView.fittingSize
        var o = CGPoint(x: m.x + 18, y: m.y + 18)
        if o.x + size.width > bounds.width { o.x = m.x - size.width - 18 }
        if o.y + size.height > bounds.height { o.y = m.y - size.height - 18 }
        infoView.frame = NSRect(origin: CGPoint(x: max(4, o.x), y: max(4, o.y)), size: size)
    }

    private func updateMagnifier(at m: CGPoint, size: CGSize?, on: Bool) {
        info.label = size.map { "\(Int($0.width)) × \(Int($0.height))" } ?? "\(Int(m.x)) × \(Int(m.y))"
        guard let shot = owner.stills[screen.displayID] else { info.zoom = nil; info.hex = nil; return }
        let x = min(Int(m.x * shot.scale), shot.image.width - 1), y = min(Int(m.y * shot.scale), shot.image.height - 1), n = 8
        // 17 × 17 pixels around the pointer; outside the display stays black.
        let zoom = Renderer.makeImage(size: CGSize(width: 2 * n + 1, height: 2 * n + 1), like: shot.image) { ctx in
            ctx.interpolationQuality = .none
            let part = CGRect(x: x - n, y: y - n, width: 2 * n + 1, height: 2 * n + 1).intersection(CGRect(x: 0, y: 0, width: shot.image.width, height: shot.image.height))
            if let c = shot.image.cropping(to: part) { Renderer.draw(image: c, in: part.offsetBy(dx: CGFloat(n - x), dy: CGFloat(n - y)), ctx: ctx) }
        }
        info.zoom = on ? zoom : nil
        info.hex = zoom.flatMap { NSBitmapImageRep(cgImage: $0).colorAt(x: n, y: n) }.map { RGBA($0).hex }
    }
}

final class SelectorInfo: ObservableObject {
    @Published var zoom: CGImage?
    @Published var hex: String?
    @Published var label = ""
    @Published var hints = true
    @Published var videoOnly = false
    @Published var mode: String?
}

private struct SelectorInfoView: View {
    @ObservedObject var info: SelectorInfo

    private var lines: [(String, String)] {
        info.videoOnly
            ? [("Drag", "record an area"), ("Click", "record a window, page or screen"), ("⇧", "square"), ("Space", "move the area"), ("Esc", "cancel")]
            : [("Drag", "snap an area"), ("Click", "snap a window, page or screen"), ("⌥", "record video instead"), ("⌘", "snap after a delay"), ("⇧", "square"),
               ("Space", "move the area"), ("⌘C", "copy the color"), ("⌘A", "copy QR code or text"), ("Esc", "cancel")]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let zoom = info.zoom {
                VStack(spacing: 0) {
                    Image(decorative: zoom, scale: 1).interpolation(.none).resizable().frame(width: 119, height: 119)
                        .overlay { Rectangle().strokeBorder(.white, lineWidth: 1).frame(width: 9, height: 9).shadow(color: .black, radius: 1) }
                    HStack { Text(info.label); Spacer(minLength: 4); Text(info.hex ?? "") }
                        .font(.system(size: 9, weight: .medium).monospacedDigit()).padding(.horizontal, 6).frame(width: 119, height: 18)
                }
                .foregroundStyle(.white).background(.black.opacity(0.75)).clipShape(.rect(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.35), lineWidth: 1) }
            }
            if let mode = info.mode {
                Text(mode).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 9).padding(.vertical, 4).background(.red.opacity(0.85), in: .capsule)
            }
            if info.hints {
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 2) {
                    ForEach(lines, id: \.0) { key, what in GridRow { Text(key).fontWeight(.semibold); Text(what).opacity(0.85) } }
                }
                .font(.system(size: 11)).foregroundStyle(.white).padding(10)
                .background(.black.opacity(0.62), in: .rect(cornerRadius: 12))
            }
        }
        .fixedSize()
    }
}

enum TextReader {
    static func copy(from image: CGImage, wholeText: Bool) {
        DispatchQueue.global(qos: .userInitiated).async {
            let codes = VNDetectBarcodesRequest(), words = VNRecognizeTextRequest()
            words.recognitionLevel = .accurate
            words.automaticallyDetectsLanguage = true
            let handler = VNImageRequestHandler(cgImage: image)
            try? handler.perform([codes])
            var found = (codes.results ?? []).compactMap(\.payloadStringValue).joined(separator: "\n")
            let isCode = !found.isEmpty
            if !isCode && wholeText {
                try? handler.perform([words])
                found = (words.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
            }
            onMain {
                guard !found.isEmpty else { return Toast.shared.show(wholeText ? "No QR code or text found" : "No QR code found", isError: true) }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(found, forType: .string)
                Toast.shared.show(isCode ? "QR code text copied" : "Text copied", symbol: "text.viewfinder")
            }
        }
    }
}
