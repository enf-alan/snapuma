import AVFoundation
import AppKit
import Combine
import SnapumaCore
import SwiftUI

/// The recording frame on screen, its controls, the webcam bubble and drawing on the picture.
final class Recorder: ObservableObject {
    static let shared = Recorder()
    enum Phase { case off, ready, starting, recording, paused, finishing }
    @Published private(set) var phase = Phase.off
    @Published private(set) var size = CGSize.zero
    @Published private(set) var isFullscreen = false
    @Published private(set) var seconds = 0.0
    @Published var drawing: ShapeKind? { didSet { drawPanel?.ignoresMouseEvents = drawing == nil } }
    @Published private(set) var hasDrawings = false
    var isActive: Bool { phase != .off }
    var isRunning: Bool { phase == .recording || phase == .paused }

    private var framePanel: FloatingPanel?, controls: FloatingPanel?, webcam: FloatingPanel?, drawPanel: FloatingPanel?
    private var region: RegionView? { framePanel?.contentView as? RegionView }
    private var engine: RecordEngine?
    private var timer: Timer?
    private var windowed: CGRect?
    private var watcher: AnyCancellable?
    private var name = ""

    /// Shows the frame around `area`; `start` begins at once.
    func open(_ area: Area?, title: String = "", start: Bool = false) {
        guard phase == .off else { return }
        let screen = area.flatMap { NSScreen.with(id: $0.displayID) } ?? .underMouse
        let r = area.map { screen.global($0.rect) } ?? screen.frame.insetBy(dx: screen.frame.width / 8, dy: screen.frame.height / 8)
        name = FilenameTemplate.expand(Store.shared.settings.filenameTemplate, window: title, type: Store.shared.settings.videoFormat.rawValue)
        let view = RegionView(recorder: self)
        let p = FloatingPanel(content: view, level: .floating, takesKeys: true)
        p.setFrame(r.insetBy(dx: -RegionView.margin, dy: -RegionView.margin), display: true)
        p.delegate = view
        framePanel = p
        phase = .ready
        frameChanged()
        p.makeKeyAndOrderFront(nil)
        watcher = Store.shared.$settings.map(\.cameraID).removeDuplicates().sink { [weak self] id in onMain { self?.updateWebcam(id) } }
        if start { record() }
    }

    fileprivate var rect: CGRect { framePanel?.frame.insetBy(dx: RegionView.margin, dy: RegionView.margin) ?? .zero }
    private var screen: NSScreen { NSScreen.screens.max { a, b in area(a) < area(b) } ?? .underMouse }
    private func area(_ s: NSScreen) -> CGFloat { let i = s.frame.intersection(rect); return i.isNull ? 0 : i.width * i.height }

    fileprivate func frameChanged() {
        size = rect.size
        isFullscreen = NSScreen.screens.contains { $0.frame == rect }
    }
    func setSize(_ s: CGSize) {
        guard phase == .ready, let p = framePanel else { return }
        let f = screen.frame, w = min(max(s.width, 60), f.width), h = min(max(s.height, 60), f.height)
        let r = CGRect(x: min(rect.minX, f.maxX - w), y: max(rect.maxY - h, f.minY), width: w, height: h)
        p.setFrame(r.insetBy(dx: -RegionView.margin, dy: -RegionView.margin), display: true)
        frameChanged()
    }
    func toggleFullscreen() {
        guard phase == .ready, let p = framePanel else { return }
        let target = isFullscreen ? (windowed ?? screen.frame.insetBy(dx: screen.frame.width / 8, dy: screen.frame.height / 8)) : screen.frame
        if !isFullscreen { windowed = rect }
        p.setFrame(target.insetBy(dx: -RegionView.margin, dy: -RegionView.margin), display: true)
        frameChanged()
    }

    // MARK: Recording

    func recordOrPause() {
        switch phase {
        case .off: AppController.shared.perform(.recordVideo)
        case .ready: record()
        case .recording: engine?.setPaused(true); phase = .paused
        case .paused: engine?.setPaused(false); phase = .recording
        default: break
        }
    }

    private func record() {
        guard phase == .ready, let p = framePanel else { return }
        phase = .starting
        let screen = screen, r = rect.intersection(screen.frame).integral
        let area = Area(displayID: screen.displayID, rect: screen.local(r))
        Task { @MainActor in
            var s = Store.shared.settings
            if !s.microphoneID.isEmpty, await !AVCaptureDevice.requestAccess(for: .audio) {
                s.microphoneID = ""
                Toast.shared.show("No access to the microphone. Recording without it.", isError: true)
            }
            p.ignoresMouseEvents = true
            p.level = .statusBar
            self.showControls(around: r, on: screen)
            self.showDrawing(over: r)
            try? await Task.sleep(for: .milliseconds(120))
            let e = RecordEngine()
            e.failed = { [weak self] error in
                Toast.shared.show("Recording ended: \(error.localizedDescription)", isError: true)
                self?.stop()
            }
            do {
                let keep = Set([self.webcam, self.drawPanel].compactMap { $0 }.map { CGWindowID($0.windowNumber) })
                try await e.start(area: area, keep: keep, settings: s)
                self.engine = e
                self.phase = .recording
                self.timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.seconds = self?.engine?.elapsed ?? 0 }
            } catch {
                self.close()
                Toast.shared.show("Recording could not start: \(error.localizedDescription)", isError: true)
            }
        }
    }

    func stop() {
        guard phase == .recording || phase == .paused, let e = engine else { return }
        phase = .finishing
        Task { @MainActor in
            do {
                let url = try await e.stop()
                let scale = e.scale, name = self.name
                self.close()
                VideoWindow.show(url, name: name, scale: scale)
            } catch { self.close(); Toast.shared.show(error.localizedDescription, isError: true) }
        }
    }

    func cancel() {
        if (phase == .recording || phase == .paused) && seconds >= 1 {
            let wasRunning = phase == .recording
            if wasRunning { recordOrPause() }
            let a = NSAlert()
            a.messageText = "Delete this recording?"
            a.informativeText = "“\(name)”\n\(VideoWindow.time(seconds)) long, not saved yet"
            a.addButton(withTitle: "Keep Recording"); a.addButton(withTitle: "Delete").hasDestructiveAction = true
            a.window.level = .popUpMenu
            NSApp.comeForward()
            guard a.runModal() == .alertSecondButtonReturn else { if wasRunning { recordOrPause() }; return }
        }
        let e = engine
        close()
        if let e { Task { await e.cancel() } }
    }

    private func close() {
        timer?.invalidate(); timer = nil
        watcher = nil
        [framePanel, controls, drawPanel].forEach { $0?.close() }
        updateWebcam("")
        framePanel = nil; controls = nil; drawPanel = nil; engine = nil
        drawing = nil; hasDrawings = false; seconds = 0; windowed = nil
        phase = .off
    }

    // MARK: Helper windows

    private func showControls(around r: CGRect, on screen: NSScreen) {
        let v = NSHostingView(rootView: RecordControls(recorder: self))
        let p = FloatingPanel(content: v, level: .popUpMenu)
        let s = v.fittingSize, f = screen.visibleFrame
        // Below the frame; above it when there is no room; inside when it fills the display.
        var y = r.minY - s.height - 4
        if y < f.minY { y = r.maxY + 4 }
        if y + s.height > f.maxY { y = max(r.minY, f.minY) + 12 }
        p.setFrame(NSRect(x: min(max(r.midX - s.width / 2, f.minX + 4), f.maxX - s.width - 4), y: y, width: s.width, height: s.height), display: true)
        p.isMovableByWindowBackground = true
        p.orderFrontRegardless()
        controls = p
    }

    private func showDrawing(over r: CGRect) {
        let v = DrawView(recorder: self)
        let p = FloatingPanel(content: v, level: .statusBar)
        p.ignoresMouseEvents = true
        p.setFrame(r, display: true)
        p.orderFrontRegardless()
        drawPanel = p
    }
    fileprivate func drew() { hasDrawings = true }
    func clearDrawings() { (drawPanel?.contentView as? DrawView)?.clear(); hasDrawings = false }
    func toggleDrawing(_ k: ShapeKind) { if phase == .recording || phase == .paused { drawing = drawing == k ? nil : k } }

    private func updateWebcam(_ id: String) {
        webcam?.close(); webcam = nil
        guard !id.isEmpty, isActive else { return }
        Task { @MainActor in
            guard await AVCaptureDevice.requestAccess(for: .video), let device = AVCaptureDevice(uniqueID: id), self.isActive,
                  let v = WebcamView(device: device) else {
                return Toast.shared.show("The webcam cannot be used. Check Camera in Privacy & Security.", isError: true)
            }
            let p = FloatingPanel(content: v, level: .statusBar)
            let d = min(200, self.rect.height / 3)
            p.setFrame(NSRect(x: self.rect.maxX - d - 20, y: self.rect.minY + 20, width: d, height: d), display: true)
            p.isMovableByWindowBackground = true
            p.orderFrontRegardless()
            self.webcam = p
        }
    }
}

/// The frame before and during a recording: drag inside to move it, drag its edge to resize it.
final class RegionView: NSView, NSWindowDelegate {
    static let margin: CGFloat = 8
    private unowned let recorder: Recorder
    private var watcher: AnyCancellable?
    private var edge: Handle?, last = NSPoint.zero, startFrame = NSRect.zero
    private let panel: NSHostingView<RecordSetup>

    init(recorder: Recorder) {
        self.recorder = recorder
        panel = NSHostingView(rootView: RecordSetup(recorder: recorder))
        super.init(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        panel.sizingOptions = [.intrinsicContentSize]
        panel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(panel)
        NSLayoutConstraint.activate([panel.centerXAnchor.constraint(equalTo: centerXAnchor), panel.centerYAnchor.constraint(equalTo: centerYAnchor)])
        watcher = recorder.$phase.receive(on: RunLoop.main).sink { [weak self] p in self?.panel.isHidden = p != .ready; self?.needsDisplay = true }
    }
    required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); needsDisplay = true }

    private var inner: CGRect { bounds.insetBy(dx: Self.margin, dy: Self.margin) }

    override func draw(_ r: NSRect) {
        let ready = recorder.phase == .ready
        if ready { NSColor(white: 0, alpha: 0.35).setFill(); inner.fill() }
        (ready ? NSColor.white : recorder.phase == .paused ? .systemYellow : .systemRed).setStroke()
        let b = NSBezierPath(rect: inner.insetBy(dx: -1.5, dy: -1.5)); b.lineWidth = 2; b.stroke()
        guard ready else { return }
        for (_, p) in Handle.all(for: inner) {
            let d = NSBezierPath(ovalIn: NSRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10))
            NSColor.white.setFill(); d.fill(); NSColor.controlAccentColor.setStroke(); d.lineWidth = 1.5; d.stroke()
        }
    }

    private func edge(at p: NSPoint) -> Handle? {
        let g: CGFloat = 12, r = inner
        let x = abs(p.x - r.minX) < g ? -1 : abs(p.x - r.maxX) < g ? 1 : 0, y = abs(p.y - r.minY) < g ? -1 : abs(p.y - r.maxY) < g ? 1 : 0
        return x == 0 && y == 0 ? nil : .box(x, y)
    }
    override func mouseDown(with e: NSEvent) {
        window?.makeKey()
        edge = edge(at: convert(e.locationInWindow, from: nil)); last = NSEvent.mouseLocation; startFrame = window?.frame ?? .zero
    }
    override func mouseDragged(with e: NSEvent) {
        guard recorder.phase == .ready, let w = window else { return }
        let m = NSEvent.mouseLocation, dx = m.x - last.x, dy = m.y - last.y
        var f = startFrame
        if case let .box(x, y) = edge {
            if x > 0 { f.size.width += dx } else if x < 0 { f.origin.x += dx; f.size.width -= dx }
            if y > 0 { f.size.height += dy } else if y < 0 { f.origin.y += dy; f.size.height -= dy }
            let least = 60 + Self.margin * 2
            if f.width < least { if x < 0 { f.origin.x = startFrame.maxX - least }; f.size.width = least }
            if f.height < least { if y < 0 { f.origin.y = startFrame.maxY - least }; f.size.height = least }
        } else { f.origin.x += dx; f.origin.y += dy }
        w.setFrame(f, display: true)
        recorder.frameChanged()
    }
    override func resetCursorRects() {
        addCursorRect(inner, cursor: .openHand)
        let g: CGFloat = 12, r = inner
        addCursorRect(NSRect(x: r.minX - g, y: r.minY, width: g * 2, height: r.height), cursor: .resizeLeftRight)
        addCursorRect(NSRect(x: r.maxX - g, y: r.minY, width: g * 2, height: r.height), cursor: .resizeLeftRight)
        addCursorRect(NSRect(x: r.minX, y: r.minY - g, width: r.width, height: g * 2), cursor: .resizeUpDown)
        addCursorRect(NSRect(x: r.minX, y: r.maxY - g, width: r.width, height: g * 2), cursor: .resizeUpDown)
    }
    override func keyDown(with e: NSEvent) {
        switch e.keyCode {
        case 53: recorder.cancel()
        case 36, 76: recorder.recordOrPause()
        default: super.keyDown(with: e)
        }
    }
}

struct RecordSetup: View {
    @ObservedObject var recorder: Recorder
    @LocalState private var settings = false
    @LocalState private var w = ""
    @LocalState private var h = ""
    private func apply() { if let a = Double(w), let b = Double(h) { recorder.setSize(CGSize(width: a, height: b)) }; sync() }
    private func sync() { w = "\(Int(recorder.size.width))"; h = "\(Int(recorder.size.height))" }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                BarButton(symbol: "xmark", title: "Cancel recording", detail: "Esc") { recorder.cancel() }
                Button { recorder.recordOrPause() } label: { Label("Record", systemImage: "record.circle").padding(.horizontal, 6) }
                    .buttonStyle(.glassProminent).tint(.red).controlSize(.large)
                BarButton(symbol: "gearshape", title: "Recording settings") { settings.toggle() }
                    .popover(isPresented: $settings, arrowEdge: .bottom) { RecordSettings().padding(16).frame(width: 300) }
                BarButton(symbol: recorder.isFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                          title: recorder.isFullscreen ? "Switch to windowed mode" : "Switch to full screen") { recorder.toggleFullscreen() }
            }
            HStack(spacing: 4) {
                TextField("", text: $w).frame(width: 52).accessibilityLabel("Width")
                Text("×")
                TextField("", text: $h).frame(width: 52).accessibilityLabel("Height")
            }
            .multilineTextAlignment(.center).textFieldStyle(.roundedBorder).font(.callout.monospacedDigit()).onSubmit(apply)
        }
        .padding(12).glassEffect(.regular, in: .rect(cornerRadius: 20)).fixedSize()
        .onAppear(perform: sync).onChange(of: recorder.size) { sync() }
    }
}

struct RecordSettings: View {
    @ObservedObject var store = Store.shared
    private var mics: [AVCaptureDevice] { AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices }
    private var cameras: [AVCaptureDevice] { AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera], mediaType: .video, position: .unspecified).devices }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Record computer sound", isOn: $store.settings.recordSystemAudio)
            Picker("Microphone", selection: $store.settings.microphoneID) { Text("Off").tag(""); ForEach(mics, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) } }
            Picker("Webcam", selection: $store.settings.cameraID) { Text("Off").tag(""); ForEach(cameras, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) } }
            Divider()
            Toggle("Show mouse clicks", isOn: $store.settings.showClicks)
            Toggle("Show mouse pointer", isOn: $store.settings.recordCursor)
            Divider()
            Picker("Quality", selection: $store.settings.videoQuality) { ForEach(VideoQuality.allCases) { Text($0.title).tag($0) } }
            Picker("Frames per second", selection: $store.settings.videoFPS) { ForEach([10, 15, 24, 30, 60], id: \.self) { Text("\($0)").tag($0) } }
        }
    }
}

struct RecordControls: View {
    @ObservedObject var recorder: Recorder
    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(recorder.phase == .paused ? .yellow : .red).frame(width: 9, height: 9).padding(.leading, 6)
            Text(VideoWindow.time(recorder.seconds)).font(.system(size: 13, weight: .medium).monospacedDigit()).frame(width: 52)
            if recorder.phase == .finishing || recorder.phase == .starting { ProgressView().controlSize(.small).frame(width: 170, height: 30) } else {
                BarButton(symbol: recorder.phase == .paused ? "play.fill" : "pause.fill", title: recorder.phase == .paused ? "Resume" : "Pause") { recorder.recordOrPause() }
                BarButton(symbol: "stop.fill", title: "Finish recording") { recorder.stop() }
                Divider().frame(height: 18)
                BarButton(symbol: "arrow.up.right", title: "Draw arrow", active: recorder.drawing == .arrow) { recorder.toggleDrawing(.arrow) }
                BarButton(symbol: "rectangle", title: "Draw rectangle", active: recorder.drawing == .rect) { recorder.toggleDrawing(.rect) }
                if recorder.hasDrawings { BarButton(symbol: "eraser", title: "Clear drawings") { recorder.clearDrawings() } }
                Divider().frame(height: 18)
                BarButton(symbol: "xmark", title: "Cancel recording") { recorder.cancel() }
            }
        }
        .padding(5).glassEffect(.regular, in: .rect(cornerRadius: 16)).padding(8)
        .frame(width: 330)
    }
}

/// Arrows and rectangles drawn while recording. They become part of the movie.
final class DrawView: NSView {
    private unowned let recorder: Recorder
    private var shapes: [Annotation] = []
    override var isFlipped: Bool { true }
    init(recorder: Recorder) { self.recorder = recorder; super.init(frame: NSRect(x: 0, y: 0, width: 10, height: 10)) }
    required init?(coder: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    func clear() { shapes = []; needsDisplay = true }
    override func mouseDown(with e: NSEvent) {
        guard let k = recorder.drawing else { return }
        let p = convert(e.locationInWindow, from: nil), s = Store.shared.settings
        var a = Annotation(kind: k, color: s.color, size: max(4, s.size), start: p, end: p); a.decorated = s.decorated
        shapes.append(a)
    }
    override func mouseDragged(with e: NSEvent) {
        guard !shapes.isEmpty, recorder.drawing != nil else { return }
        let p = convert(e.locationInWindow, from: nil), i = shapes.count - 1, s = shapes[i].start
        shapes[i].end = !e.modifierFlags.contains(.shift) ? p : shapes[i].kind == .rect ? Geometry.square(from: s, to: p) : Geometry.snap45(from: s, to: p)
        needsDisplay = true
    }
    override func mouseUp(with e: NSEvent) {
        if shapes.last?.isNegligible(scale: 1) == true { shapes.removeLast() }
        if !shapes.isEmpty { recorder.drew() }
        needsDisplay = true
    }
    override func draw(_ r: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        // A clear window lets clicks through where nothing is drawn.
        if recorder.drawing != nil { c.setFillColor(CGColor(gray: 0, alpha: 0.004)); c.fill(bounds) }
        for s in shapes { Renderer.draw(s, scale: 1, ctx: c) }
    }
}

final class WebcamView: NSView {
    private let session = AVCaptureSession()
    init?(device: AVCaptureDevice) {
        guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else { return nil }
        super.init(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        session.addInput(input)
        let l = AVCaptureVideoPreviewLayer(session: session)
        l.videoGravity = .resizeAspectFill
        if l.connection?.isVideoMirroringSupported == true { l.connection?.automaticallyAdjustsVideoMirroring = false; l.connection?.isVideoMirrored = true }
        l.masksToBounds = true; l.borderColor = .white; l.borderWidth = 3
        layer = l; wantsLayer = true
        DispatchQueue.global(qos: .userInitiated).async { [session] in session.startRunning() }
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { let s = session; DispatchQueue.global().async { s.stopRunning() } }
    override func layout() { super.layout(); layer?.cornerRadius = bounds.width / 2 }
    override var mouseDownCanMoveWindow: Bool { true }
}
