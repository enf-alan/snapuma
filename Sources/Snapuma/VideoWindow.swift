import AVFoundation
import AppKit
import Combine
import SnapumaCore
import SwiftUI
import UniformTypeIdentifiers

final class VideoModel: ObservableObject {
    let url: URL, scale: Double
    let player: AVPlayer
    @Published var name: String
    @Published var format: VideoFormat
    @Published var duration = 0.0
    @Published var now = 0.0
    @Published var from = 0.0
    @Published var to = 0.0
    @Published var playing = false
    @Published var busy = false
    /// True once the clip was saved, copied or dragged somewhere, or when it was a file of the user's to begin with.
    var kept = false
    private var observer: Any?
    private var cached: (key: String, url: URL)?

    init(url: URL, name: String, scale: Double) {
        self.url = url; self.name = name; self.scale = scale
        format = Store.shared.settings.videoFormat
        player = AVPlayer(url: url)
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in
            guard let self else { return }
            now = t.seconds
            if playing && now >= to - 0.01 { player.pause(); playing = false }
        }
        Task { @MainActor in
            self.duration = (try? await AVURLAsset(url: url).load(.duration).seconds) ?? 0
            self.to = self.duration
        }
    }
    deinit { observer.map(player.removeTimeObserver) }

    func toggle() {
        if playing { player.pause(); playing = false; return }
        if now >= to - 0.05 || now < from { seek(from) }
        player.play(); playing = true
    }
    func seek(_ s: Double) {
        now = min(max(s, 0), duration)
        player.seek(to: CMTime(seconds: now, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }
    var range: CMTimeRange? {
        guard from > 0.02 || to < duration - 0.02 else { return nil }
        return CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 600), end: CMTime(seconds: to, preferredTimescale: 600))
    }

    /// The chosen part in the chosen format. Asking twice for the same thing does not convert twice.
    @MainActor func export() async throws -> URL {
        let s = Store.shared.settings, key = "\(from)|\(to)|\(format)|\(s.gifFPS)|\(s.gifQuality)|\(name)"
        if let c = cached, c.key == key, FileManager.default.fileExists(atPath: c.url.path) { return c.url }
        busy = true; defer { busy = false }
        let dir = TempFiles.folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let out = dir.appendingPathComponent("\(FilenameTemplate.sanitize(name)).\(format.rawValue)")
        try await VideoExport.export(url, range: range, format: format, gifFPS: s.gifFPS, gifScale: s.gifQuality, pointScale: scale, to: out)
        cached = (key, out)
        return out
    }
}

/// Plays a recording, trims it and hands it on.
final class VideoWindow: NSWindowController, NSWindowDelegate {
    private static var open: [VideoWindow] = []
    let model: VideoModel

    static func time(_ s: Double) -> String { let n = Int(s.isFinite ? s : 0); return String(format: "%02d:%02d", n / 60, n % 60) }

    static func show(_ url: URL, name: String, scale: Double = 1, activate: Bool = true) {
        let w = VideoWindow(url, name: name, scale: scale)
        w.model.kept = !url.path.hasPrefix(TempFiles.folder.path)
        open.append(w)
        if activate { NSApp.comeForward(); w.window?.makeKeyAndOrderFront(nil) } else { w.window?.orderBack(nil) }
        // Space should play, not type into the name.
        onMain { w.window?.makeFirstResponder(nil) }
        let s = Store.shared.settings
        if s.autosaveVideo { w.autosave(to: Settings.folderURL(s.videoFolder)) }
    }

    private init(_ url: URL, name: String, scale: Double) {
        model = VideoModel(url: url, name: name, scale: scale)
        let v = NSScreen.underMouse.visibleFrame, size = NSSize(width: min(1000, v.width * 0.8), height: min(680, v.height * 0.8))
        let w = NSWindow(contentRect: NSRect(x: v.midX - size.width / 2, y: v.midY - size.height / 2, width: size.width, height: size.height),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init(window: w)
        w.title = name; w.titleVisibility = .hidden; w.minSize = NSSize(width: 640, height: 400)
        w.isReleasedWhenClosed = false; w.delegate = self; w.isMovableByWindowBackground = true
        w.collectionBehavior = [.fullScreenPrimary, .moveToActiveSpace]
        w.useGlass(content: NSHostingView(rootView: VideoView(model: model, save: { [weak self] in self?.saveImage(nil) }, copy: { [weak self] in self?.copyImage(nil) })))
    }
    required init?(coder: NSCoder) { fatalError() }
    func windowShouldClose(_ w: NSWindow) -> Bool {
        guard !model.kept else { return true }
        let a = Self.discardAlert(name: model.name, seconds: model.duration, file: model.url)
        a.beginSheetModal(for: w) { r in
            if r == .alertFirstButtonReturn { self.saveImage(nil) }
            if r == .alertThirdButtonReturn { self.model.kept = true; w.close() }
        }
        return false
    }
    /// Names the recording that would be lost.
    private static func discardAlert(name: String, seconds: Double, file: URL) -> NSAlert {
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) }
        let a = NSAlert()
        a.messageText = "Delete this recording?"
        a.informativeText = "“\(name.count > 120 ? name.prefix(120) + "…" : name)”\n\(time(seconds)) long\(size.map { ", \($0)" } ?? ""), not saved yet"
        a.addButton(withTitle: "Save…"); a.addButton(withTitle: "Cancel"); a.addButton(withTitle: "Delete").hasDestructiveAction = true
        return a
    }
    func windowWillClose(_ n: Notification) { model.player.pause(); Self.open.removeAll { $0 === self } }

    private func autosave(to folder: URL) {
        Task { @MainActor in
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let made = try await model.export(), target = FilenameTemplate.freeURL(folder: folder, name: FilenameTemplate.sanitize(model.name), ext: model.format.rawValue)
                try FileManager.default.copyItem(at: made, to: target)
                model.kept = true
                Toast.shared.show("Video saved") { NSWorkspace.shared.activateFileViewerSelecting([target]) }
            } catch { Toast.shared.show(error.localizedDescription, isError: true) }
        }
    }

    // Same names as in the image editor, so ⌘S and ⌘C reach whichever window is in front.
    @objc func copyImage(_ s: Any?) {
        Task { @MainActor in
            do {
                let u = try await model.export()
                NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects([u as NSURL])
                model.kept = true
                Toast.shared.show("Video copied to clipboard")
            } catch { Toast.shared.show(error.localizedDescription, isError: true) }
        }
    }
    @objc func saveImage(_ s: Any?) {
        guard let window else { return }
        let p = NSSavePanel()
        p.nameFieldStringValue = FilenameTemplate.sanitize(model.name)
        p.allowedContentTypes = [model.format == .gif ? .gif : model.format == .mp4 ? .mpeg4Movie : .quickTimeMovie]
        p.canCreateDirectories = true
        p.beginSheetModal(for: window) { r in
            guard r == .OK, let target = p.url else { return }
            Task { @MainActor in
                do {
                    let made = try await self.model.export()
                    if FileManager.default.fileExists(atPath: target.path) { _ = try FileManager.default.replaceItemAt(target, withItemAt: self.copy(of: made)) }
                    else { try FileManager.default.copyItem(at: made, to: target) }
                    self.model.kept = true
                    Toast.shared.show("Video saved") { NSWorkspace.shared.activateFileViewerSelecting([target]) }
                } catch { NSAlert(error: error).beginSheetModal(for: window) { _ in } }
            }
        }
    }
    private func copy(of u: URL) throws -> URL {
        let c = u.deletingLastPathComponent().appendingPathComponent("copy-\(UUID().uuidString).\(u.pathExtension)")
        try FileManager.default.copyItem(at: u, to: c)
        return c
    }
}

private struct PlayerView: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> NSView {
        let v = NSView(), l = AVPlayerLayer(player: player)
        l.videoGravity = .resizeAspect
        v.layer = l; v.wantsLayer = true
        return v
    }
    func updateNSView(_ v: NSView, context: Context) {}
}

private struct VideoView: View {
    @ObservedObject var model: VideoModel
    let save: () -> Void, copy: () -> Void
    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                Spacer().frame(width: 70)
                HStack(spacing: 0) {
                    TextField("File name", text: $model.name).textFieldStyle(.plain).multilineTextAlignment(.center)
                    Picker("", selection: $model.format) { ForEach(VideoFormat.allCases) { Text(".\($0.rawValue)").tag($0) } }.labelsHidden().buttonStyle(.plain).fixedSize()
                }
                .padding(.horizontal, 12).frame(height: 32).glassEffect(.regular, in: .capsule)
                if model.busy { ProgressView().controlSize(.small) }
                BarButton(symbol: "doc.on.doc", title: "Copy video", detail: "⌘C", action: copy).glassEffect(.regular, in: .capsule)
                Button("Save", action: save).buttonStyle(.glassProminent).tip("Save", "⌘S")
            }
            .disabled(model.busy)
            PlayerView(player: model.player).onTapGesture { model.toggle() }
            HStack(spacing: 10) {
                BarButton(symbol: model.playing ? "pause.fill" : "play.fill", title: model.playing ? "Pause" : "Play") { model.toggle() }.keyboardShortcut(.space, modifiers: [])
                TrimBar(model: model)
                Text("\(VideoWindow.time(model.now)) / \(VideoWindow.time(model.to - model.from))").font(.callout.monospacedDigit())
                VideoDrag(model: model).frame(width: 92, height: 30)
            }
            .padding(6).glassEffect(.regular, in: .rect(cornerRadius: 16))
        }
        .padding([.horizontal, .bottom], 12).padding(.top, 6).ignoresSafeArea()
    }
}

/// The time line: drag the yellow ends to trim, anywhere else to look around.
private struct TrimBar: View {
    @ObservedObject var model: VideoModel
    var body: some View {
        GeometryReader { g in
            let w = g.size.width - 20, d = max(model.duration, 0.01)
            let x = { (s: Double) in 10 + w * s / d }
            let at = { (p: CGFloat) in min(max((p - 10) / w, 0), 1) * d }
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.15)).frame(height: 6).padding(.horizontal, 10)
                Capsule().fill(Color.accentColor).frame(width: max(0, x(model.to) - x(model.from)), height: 6).offset(x: x(model.from))
                Circle().fill(.white).shadow(radius: 1.5).frame(width: 14, height: 14).offset(x: x(model.now) - 7)
                end("Start of the clip", x(model.from) - 8).gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("bar")).onChanged { model.from = min(at($0.location.x), model.to - 0.1).clamped; model.seek(model.from) })
                end("End of the clip", x(model.to)).gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("bar")).onChanged { model.to = max(at($0.location.x), model.from + 0.1); model.seek(model.to) })
            }
            .frame(maxHeight: .infinity).contentShape(.rect)
            .coordinateSpace(.named("bar"))
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("bar")).onChanged { model.seek(at($0.location.x)) })
        }
        .frame(height: 30)
    }
    private func end(_ title: String, _ x: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 3).fill(.yellow).frame(width: 8, height: 22).contentShape(.rect.inset(by: -6)).offset(x: x).tip(title, "Drag to trim")
    }
}
private extension Double { var clamped: Double { max(0, self) } }

/// Converting takes a moment, so the file is promised and written when it is dropped.
private struct VideoDrag: NSViewRepresentable {
    let model: VideoModel
    func makeNSView(context: Context) -> VideoDragView { VideoDragView(model) }
    func updateNSView(_ v: VideoDragView, context: Context) {}
}
final class VideoDragView: NSView, NSDraggingSource, NSFilePromiseProviderDelegate {
    private let model: VideoModel
    private let work = OperationQueue()
    init(_ m: VideoModel) {
        model = m
        super.init(frame: .zero)
        let l = NSHostingView(rootView: Label("Drag me", systemImage: "hand.draw").font(.system(size: 12, weight: .medium)))
        l.translatesAutoresizingMaskIntoConstraints = false
        addSubview(l)
        NSLayoutConstraint.activate([l.centerXAnchor.constraint(equalTo: centerXAnchor), l.centerYAnchor.constraint(equalTo: centerYAnchor)])
        toolTip = "Drag this into another app or a folder"
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ p: NSPoint) -> NSView? { frame.contains(p) ? self : nil }
    override var mouseDownCanMoveWindow: Bool { false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func mouseDown(with e: NSEvent) {}
    override func mouseDragged(with e: NSEvent) {
        let type: UTType = model.format == .gif ? .gif : model.format == .mp4 ? .mpeg4Movie : .quickTimeMovie
        // An untouched MP4 already exists as a file, which more apps accept than a promise.
        let writer: NSPasteboardWriting = model.format == .mp4 && model.range == nil && renamed != nil ? renamed! as NSURL : NSFilePromiseProvider(fileType: type.identifier, delegate: self)
        let item = NSDraggingItem(pasteboardWriter: writer), p = convert(e.locationInWindow, from: nil)
        item.setDraggingFrame(NSRect(x: p.x - 24, y: p.y - 24, width: 48, height: 48), contents: NSWorkspace.shared.icon(for: type))
        beginDraggingSession(with: [item], event: e, source: self)
    }
    /// The recording under its proper name; a hard link costs no space.
    private var renamed: URL? {
        let dir = TempFiles.folder.appendingPathComponent(UUID().uuidString, isDirectory: true), u = dir.appendingPathComponent("\(FilenameTemplate.sanitize(model.name)).mp4")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (try? FileManager.default.linkItem(at: model.url, to: u)) == nil ? nil : u
    }
    func draggingSession(_ s: NSDraggingSession, sourceOperationMaskFor c: NSDraggingContext) -> NSDragOperation { .copy }
    func draggingSession(_ s: NSDraggingSession, endedAt p: NSPoint, operation: NSDragOperation) { if !operation.isEmpty { model.kept = true } }
    func filePromiseProvider(_ p: NSFilePromiseProvider, fileNameForType t: String) -> String { "\(FilenameTemplate.sanitize(model.name)).\(model.format.rawValue)" }
    func operationQueue(for p: NSFilePromiseProvider) -> OperationQueue { work }
    func filePromiseProvider(_ p: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler done: @escaping (Error?) -> Void) {
        Task { do { try FileManager.default.copyItem(at: try await model.export(), to: url); done(nil) } catch { done(error) } }
    }
}
