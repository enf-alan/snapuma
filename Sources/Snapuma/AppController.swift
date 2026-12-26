import AppKit
import SnapumaCore
import SwiftUI
import UniformTypeIdentifiers

/// The menu bar icon and everything that can be started from it or with a shortcut.
final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate, NSDraggingDestination {
    static let shared = AppController()
    private var status: NSStatusItem!
    private(set) var previousArea: Area? {
        get { UserDefaults.standard.array(forKey: "previousArea").flatMap { ($0 as? [Double]).flatMap { $0.count == 5 ? Area(displayID: UInt32($0[0]), rect: CGRect(x: $0[1], y: $0[2], width: $0[3], height: $0[4])) : nil } } }
        set { if let a = newValue { UserDefaults.standard.set([Double(a.displayID), a.rect.minX, a.rect.minY, a.rect.width, a.rect.height], forKey: "previousArea") } }
    }
    private var countdown: FloatingPanel?

    /// True while an update must not restart the app.
    var isBusy: Bool { AreaSelector.shared.isActive || Recorder.shared.isActive || countdown != nil || NSApp.windows.contains { $0.isVisible && $0.styleMask.contains(.titled) } }

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.mainMenu = MainMenu.make()
        #if DEBUG
        if Demo.run() { return }
        #endif
        TempFiles.clear()
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = Paw.menuBarIcon()
        status.button?.toolTip = "Snapuma"
        let menu = NSMenu(); menu.delegate = self
        status.menu = menu
        status.button?.window?.registerForDraggedTypes([.fileURL, .png, .tiff])
        status.button?.window?.delegate = self
        Toast.shared.anchor = { [weak self] in self?.status.button?.window?.frame }
        HotKeyCenter.shared.handler = { [weak self] in self?.perform($0) }
        HotKeyCenter.shared.start()
        Updater.shared.start()
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { n in
            if (n.object as? NSWindow)?.styleMask.contains(.titled) == true { FocusReturn.windowClosed() }
        }
        if !Capture.allowed { PermissionWindow.show() }
    }

    func application(_ app: NSApplication, open urls: [URL]) { urls.forEach(open) }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply {
        // Finish a running recording first instead of losing it.
        guard Recorder.shared.isRunning else { return .terminateNow }
        Recorder.shared.stop()
        return .terminateCancel
    }
    func applicationWillTerminate(_ n: Notification) {
        EditorWindow.open.forEach { $0.copyEdits() }
        Clipboard.finish()
    }
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows: Bool) -> Bool {
        // Opening the app again from Applications: show that it runs.
        if !hasVisibleWindows { PreferencesWindow.show() }
        return false
    }

    // Pictures dropped on the menu bar icon.
    func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation { .copy }
    func performDragOperation(_ s: NSDraggingInfo) -> Bool {
        if let urls = s.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty { urls.forEach(open); return true }
        guard let (i, scale) = Clipboard.image(from: s.draggingPasteboard) else { return false }
        EditorWindow.show(Shot(image: i, scale: scale))
        return true
    }

    // MARK: Menu

    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        func add(_ title: String, _ symbol: String, _ action: HotKeyAction, enabled: Bool = true) {
            let i = NSMenuItem(title: title, action: enabled ? #selector(menuAction(_:)) : nil, keyEquivalent: "")
            i.target = self; i.representedObject = action.rawValue
            i.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            if let k = Store.shared.settings.hotKey(action), k.keyName.count == 1 { i.keyEquivalent = k.keyName.lowercased(); i.keyEquivalentModifierMask = k.eventFlags }
            m.addItem(i)
        }
        if Recorder.shared.isActive {
            add("Pause or Resume Recording", "playpause", .recordPause)
            add("Finish Recording", "stop.fill", .recordStop)
            m.addItem(.separator())
        }
        add("Capture Area", "rectangle.dashed", .captureArea)
        add("Capture Fullscreen", "display", .captureFullscreen)
        add("Capture Previous Area", "arrow.counterclockwise", .capturePrevious, enabled: previousArea != nil)
        add("Record Video", "record.circle", .recordVideo, enabled: !Recorder.shared.isActive)
        m.addItem(.separator())
        m.addItem(item("Open…", "folder", #selector(openPanel)))
        add("Open from Clipboard", "clipboard", .openClipboard)
        add("Open Latest Image", "photo", .openLatest)
        m.addItem(.separator())
        m.addItem(item("Check for Updates…", "arrow.down.circle", #selector(checkUpdates)))
        m.addItem(item("Settings…", "gearshape", #selector(preferences)))
        m.addItem(item("Help", "questionmark.circle", #selector(help)))
        m.addItem(.separator())
        m.addItem(item("Quit Snapuma", "power", #selector(NSApplication.terminate(_:)), NSApp))
    }
    private func item(_ t: String, _ symbol: String, _ a: Selector, _ target: AnyObject? = nil) -> NSMenuItem {
        let i = NSMenuItem(title: t, action: a, keyEquivalent: ""); i.target = target ?? self
        i.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        return i
    }

    @objc private func menuAction(_ s: NSMenuItem) {
        guard let a = (s.representedObject as? String).flatMap(HotKeyAction.init) else { return }
        // Let the menu fade away before a picture is taken.
        onMain(after: 0.25) { self.perform(a) }
    }
    @objc func preferences() { PreferencesWindow.show() }
    @objc func checkUpdates() { Updater.shared.check() }
    @objc func help() { NSWorkspace.shared.open(URL(string: "https://github.com/enf-alan/snapuma#readme")!) }
    @objc func openPanel() {
        NSApp.comeForward()
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image, .movie]; p.allowsMultipleSelection = true
        if p.runModal() == .OK { p.urls.forEach(open) }
    }

    // MARK: Actions

    func perform(_ a: HotKeyAction) {
        switch a {
        case .openLatest:
            guard let m = Latest.open() else { return Toast.shared.show("There is no latest image yet", isError: true) }
            return EditorWindow.show(m)
        case .openClipboard:
            guard let (i, s) = Clipboard.image() else { return Toast.shared.show("The clipboard contains no image", isError: true) }
            return EditorWindow.show(Shot(image: i, scale: s))
        case .recordPause: return Recorder.shared.recordOrPause()
        case .recordStop: return Recorder.shared.stop()
        case .recordArrow: return Recorder.shared.toggleDrawing(.arrow)
        case .recordRect: return Recorder.shared.toggleDrawing(.rect)
        case .recordFullscreen: return Recorder.shared.toggleFullscreen()
        default: break
        }
        guard Capture.allowed else { return PermissionWindow.show() }
        guard !AreaSelector.shared.isActive, countdown == nil else { return }
        switch a {
        case .captureArea: select(frozen: false)
        case .captureFrozenArea: select(frozen: true)
        case .captureFullscreen: fullscreen()
        case .captureFullscreenDelayed: let s = NSScreen.underMouse; wait(on: s) { self.fullscreen(s) }
        case .recordVideo:
            guard !Recorder.shared.isActive else { return }
            Recorder.shared.open(nil)
        case .capturePrevious:
            guard let p = previousArea else { return Toast.shared.show("Capture an area first", isError: true) }
            take(title: Capture.title(under: p)) { try await Capture.area(p) }
        case .capturePreviousAdd:
            guard let p = previousArea else { return Toast.shared.show("Capture an area first", isError: true) }
            guard let w = EditorWindow.open.last else { return perform(.capturePrevious) }
            Task { @MainActor in
                do { let s = try await Capture.area(p); w.model.insert(s.image, scale: s.scale); w.window?.makeKeyAndOrderFront(nil); NSApp.comeForward() }
                catch { Toast.shared.show(error.localizedDescription, isError: true) }
            }
        default: break
        }
    }

    private func select(frozen: Bool) {
        AreaSelector.shared.begin(frozen: frozen) { [weak self] r in
            guard let self, let r else { return }
            if case .area(let a) = r.selection { self.previousArea = a }
            if r.video {
                return Recorder.shared.open(r.selection.area, title: r.selection.title, start: true)
            }
            if frozen {
                switch r.selection {
                case .area(let a), .screen(let a): if var s = AreaSelector.shared.frozenShot(a) { s.windowTitle = r.selection.title; return self.deliver(s) }
                default: break
                }
            }
            let go = { self.take(r.selection) }
            guard r.delayed else { return go() }
            self.wait(on: NSScreen.with(id: r.selection.area.displayID) ?? .underMouse, go)
        }
    }

    private func take(_ s: Selection) {
        take(title: s.title) { try await self.shot(of: s, shadow: Store.shared.settings.windowShadow) }
    }
    private func shot(of s: Selection, shadow: Bool) async throws -> Shot {
        switch s {
        case .area(let a), .screen(let a): try await Capture.area(a)
        case .window(let id, _, _): try await Capture.window(id, shadow: shadow)
        case .page(let id, let r, _, _): try await Capture.part(r, of: id)
        }
    }

    /// Lets the user pick one more picture for the open editor.
    func pickShot(_ done: @escaping (Shot?) -> Void) {
        guard Capture.allowed, !AreaSelector.shared.isActive else { return done(nil) }
        onMain(after: 0.25) {
            AreaSelector.shared.begin { r in
                guard let r else { return done(nil) }
                Task { @MainActor in
                    if case .area(let a) = r.selection { self.previousArea = a }
                    do { done(try await self.shot(of: r.selection, shadow: false)) } catch { Toast.shared.show(error.localizedDescription, isError: true); done(nil) }
                }
            }
        }
    }

    private func fullscreen(_ screen: NSScreen = .underMouse) {
        let cursor = Capture.cursor(on: screen)
        take(title: "") { var s = try await Capture.display(screen.displayID); s.cursor = cursor; return s }
    }

    private func take(title: String, _ work: @escaping () async throws -> Shot) {
        Task { @MainActor in
            do {
                var s = try await work()
                if s.windowTitle.isEmpty { s.windowTitle = title }
                self.deliver(s)
            } catch { Toast.shared.show("The screen could not be captured: \(error.localizedDescription)", isError: true) }
        }
    }

    private func wait(on screen: NSScreen, _ then: @escaping () -> Void) {
        let n = Store.shared.settings.delaySeconds
        let v = NSHostingView(rootView: Countdown(seconds: n) { [weak self] finished in
            self?.countdown?.close(); self?.countdown = nil
            // One frame later, so that the bubble is really gone.
            if finished { onMain(after: 0.1, then) }
        })
        let p = FloatingPanel(content: v)
        let s = v.fittingSize, f = screen.visibleFrame
        p.setFrame(NSRect(x: f.maxX - s.width - 12, y: f.maxY - s.height - 4, width: s.width, height: s.height), display: true)
        p.orderFrontRegardless()
        countdown = p
    }

    /// What happens with a finished snap, as chosen in the settings.
    func deliver(_ shot: Shot) {
        let s = Store.shared.settings
        if s.soundEffects { NSSound(contentsOfFile: "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif", byReference: true)?.play() }
        let name = FilenameTemplate.expand(s.filenameTemplate, window: shot.windowTitle, type: s.imageFormat.rawValue)
        if s.autosave || s.afterCapture == .save { save(shot, name: name, announce: s.afterCapture != .editor) }
        // Edits still waiting in an open editor go first, so that they never replace the newer snap.
        EditorWindow.open.forEach { $0.copyEdits() }
        if s.copySnaps && s.afterCapture != .copy { Clipboard.copySnap(shot.image, scale: shot.scale) }
        switch s.afterCapture {
        case .editor: EditorWindow.show(shot, name: name)
        case .copy: remember(shot, name); Clipboard.copy(shot.image, scale: shot.scale); Toast.shared.show("Image copied to clipboard") { self.perform(.openLatest) }
        case .save: remember(shot, name)
        }
    }
    private func remember(_ s: Shot, _ name: String) { Latest.store(EditorModel(doc: Document(base: s.image, scale: s.scale, cursor: s.cursor), name: name)) }

    private func save(_ shot: Shot, name: String, announce: Bool) {
        let s = Store.shared.settings
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let dir = Settings.folderURL(s.saveFolder)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                guard let e = ImageEncoder.encode(shot.image, scale: shot.scale, format: s.imageFormat, quality: s.jpegQuality, shrinkTo1x: s.shrinkRetina) else { throw CaptureError.empty }
                let url = FilenameTemplate.freeURL(folder: dir, name: name, ext: e.fileExtension)
                try e.data.write(to: url)
                if announce { onMain { Toast.shared.show("Image saved") { NSWorkspace.shared.activateFileViewerSelecting([url]) } } }
            } catch { onMain { Toast.shared.show("The picture could not be saved: \(error.localizedDescription)", isError: true) } }
        }
    }

    func open(_ url: URL) {
        let s = Store.shared.settings
        let name = s.applyTemplateToOpened ? FilenameTemplate.expand(s.filenameTemplate) : url.deletingPathExtension().lastPathComponent
        if let t = UTType(filenameExtension: url.pathExtension), t.conforms(to: .movie) { return VideoWindow.show(url, name: name) }
        guard let d = try? Data(contentsOf: url), let r = ImageEncoder.decode(d) else { return Toast.shared.show("“\(url.lastPathComponent)” is not a readable picture", isError: true) }
        EditorWindow.show(Shot(image: r.image, scale: r.scale), name: name)
    }
}

private struct Countdown: View {
    let seconds: Int
    let done: (Bool) -> Void
    @LocalState private var left = 0
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    var body: some View {
        HStack(spacing: 10) {
            Text("\(left)").font(.title2.weight(.semibold).monospacedDigit()).contentTransition(.numericText()).frame(minWidth: 28)
            Text("Snap in \(left) s")
            BarButton(symbol: "xmark", title: "Cancel") { done(false) }
        }
        .padding(.leading, 12).padding(6).glassEffect(.regular, in: .capsule).padding(10).fixedSize()
        .onAppear { left = seconds }
        .onReceive(timer) { _ in withAnimation { left -= 1 }; if left <= 0 { done(true) } }
    }
}
