import AppKit
import Combine
import SnapumaCore
import SwiftUI
import UniformTypeIdentifiers

/// The picture opened last. It survives closing the editor and restarting the app.
enum Latest {
    static var model: EditorModel?
    private static var file: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Snapuma", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return dir.appendingPathComponent("latest.png")
    }
    static func store(_ m: EditorModel) {
        model = m
        let doc = m.doc, url = file
        DispatchQueue.global(qos: .utility).async {
            try? ImageEncoder.encode(Renderer.flatten(doc), scale: doc.scale, format: .png, quality: 1)?.data.write(to: url, options: .atomic)
        }
    }
    static func open() -> EditorModel? {
        if let model { return model }
        guard let d = try? Data(contentsOf: file), let r = ImageEncoder.decode(d) else { return nil }
        return EditorModel(doc: Document(base: r.image, scale: r.scale), name: FilenameTemplate.expand(Store.shared.settings.filenameTemplate))
    }
}

final class EditorWindow: NSWindowController, NSWindowDelegate, NSToolbarDelegate, NSMenuItemValidation {
    static private(set) var open: [EditorWindow] = []
    let model: EditorModel
    let canvas: CanvasView
    private var watcher: AnyCancellable?

    static func show(_ shot: Shot, name: String? = nil) {
        let s = Store.shared.settings
        var doc = Document(base: shot.image, scale: shot.scale, cursor: shot.cursor)
        doc.highlightCursor = s.highlightCursor && shot.cursor != nil
        doc.imageShadow = s.imageShadow
        show(EditorModel(doc: doc, name: name ?? FilenameTemplate.expand(s.filenameTemplate, window: shot.windowTitle, type: s.imageFormat.rawValue)))
    }

    static func show(_ model: EditorModel, activate: Bool = true) {
        if let w = open.first(where: { $0.model === model }) { w.present(activate); return }
        // A picture nobody has drawn on makes room for the new one, as a single editor window would.
        for w in open where !w.model.isEdited { w.close() }
        Latest.store(model)
        let w = EditorWindow(model)
        open.append(w)
        w.present(activate)
    }

    private init(_ model: EditorModel) {
        self.model = model
        canvas = CanvasView(model: model)
        let screen = NSScreen.underMouse.visibleFrame, d = model.doc
        let size = NSSize(width: min(max(d.size.width / d.scale + 32, 860), screen.width * 0.9), height: min(max(d.size.height / d.scale + 150, 460), screen.height * 0.9))
        let w = NSWindow(contentRect: NSRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2, width: size.width, height: size.height),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init(window: w)
        w.title = model.name; w.titleVisibility = .hidden
        w.minSize = NSSize(width: 860, height: 380)
        w.isReleasedWhenClosed = false
        w.tabbingMode = .disallowed
        w.collectionBehavior = [.fullScreenPrimary, .moveToActiveSpace]
        w.delegate = self

        let bar = NSHostingView(rootView: EditorBar(model: model) { [weak self] in self?.openExternal(nil) })
        bar.sizingOptions = [.intrinsicContentSize]
        let content = NSView()
        for v in [canvas, bar] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; content.addSubview(v) }
        NSLayoutConstraint.activate([
            canvas.leadingAnchor.constraint(equalTo: content.leadingAnchor), canvas.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            canvas.topAnchor.constraint(equalTo: content.topAnchor), canvas.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            bar.leadingAnchor.constraint(equalTo: content.leadingAnchor), bar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        w.useGlass(content: content)
        let t = NSToolbar(identifier: "editor")
        t.delegate = self; t.displayMode = .iconOnly; t.allowsUserCustomization = false
        t.centeredItemIdentifiers = [.name]
        w.toolbar = t; w.toolbarStyle = .unified
        watcher = model.$name.sink { [weak w] in w?.title = $0 }
        w.makeFirstResponder(canvas)
        updateInsets()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func present(_ activate: Bool) {
        if activate { NSApp.comeForward(); window?.makeKeyAndOrderFront(nil) } else { window?.orderBack(nil) }
        updateInsets()
    }
    private func updateInsets() {
        guard let w = window else { return }
        canvas.insets.top = max(12, (w.contentView?.bounds.height ?? 0) - w.contentLayoutRect.maxY + 10)
    }
    func windowDidResize(_ n: Notification) { updateInsets() }
    func windowDidResignKey(_ n: Notification) { copyEdits() }
    func windowWillClose(_ n: Notification) {
        canvas.commitText()
        copyEdits(announce: true)
        Latest.store(model)
        Self.open.removeAll { $0 === self }
    }

    // MARK: Toolbar

    func toolbarAllowedItemIdentifiers(_ t: NSToolbar) -> [NSToolbarItem.Identifier] { [.history, .camera, .flexibleSpace, .name, .flexibleSpace, .copy, .save] }
    func toolbarDefaultItemIdentifiers(_ t: NSToolbar) -> [NSToolbarItem.Identifier] { toolbarAllowedItemIdentifiers(t) }

    func toolbar(_ t: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar: Bool) -> NSToolbarItem? {
        func item(_ symbol: String, _ title: String, _ key: String, _ action: Selector) -> NSToolbarItem {
            let i = NSToolbarItem(itemIdentifier: id)
            i.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title); i.label = title; i.toolTip = "\(title) (\(key))"
            i.target = self; i.action = action; i.isBordered = true
            return i
        }
        switch id {
        case .history:
            let g = NSToolbarItemGroup(itemIdentifier: id)
            let parts = [("undo", "arrow.uturn.backward", "Undo", "⌘Z", #selector(undoEdit(_:))), ("redo", "arrow.uturn.forward", "Redo", "⇧⌘Z", #selector(redoEdit(_:)))]
            g.subitems = parts.map { p in
                let i = NSToolbarItem(itemIdentifier: .init(p.0))
                i.image = NSImage(systemSymbolName: p.1, accessibilityDescription: p.2); i.label = p.2; i.toolTip = "\(p.2) (\(p.3))"
                i.target = self; i.action = p.4; i.isBordered = true
                return i
            }
            return g
        case .camera: return item("plus.viewfinder", "Add screenshot", "⇧⌘+", #selector(addScreenshot(_:)))
        case .copy: return item("doc.on.doc", "Copy image", "⌘C", #selector(copyImage(_:)))
        case .save:
            let i = NSToolbarItem(itemIdentifier: id)
            i.title = "Save"; i.label = "Save"; i.toolTip = "Save (⌘S)"; i.target = self; i.action = #selector(saveImage(_:)); i.isBordered = true
            i.style = .prominent
            return i
        case .name:
            let i = NSToolbarItem(itemIdentifier: id)
            i.view = NSHostingView(rootView: NameField(model: model)); i.label = "File name"
            return i
        default: return nil
        }
    }

    // MARK: Actions (also used by the menu bar)

    func validateMenuItem(_ i: NSMenuItem) -> Bool {
        switch i.action {
        case #selector(undoEdit(_:)): model.canUndo || typing?.canUndo == true
        case #selector(redoEdit(_:)): model.canRedo || typing?.canRedo == true
        case #selector(wipe(_:)): !model.doc.annotations.isEmpty
        case #selector(addPrevious(_:)): AppController.shared.previousArea != nil
        case #selector(pasteImage(_:)): Clipboard.image() != nil
        default: true
        }
    }

    /// While text is being typed, undo belongs to the typing.
    private var typing: UndoManager? { (window?.firstResponder as? NSTextView)?.undoManager }
    @objc func undoEdit(_ s: Any?) { if let u = typing, u.canUndo { u.undo() } else { canvas.commitText(); model.undo() } }
    @objc func redoEdit(_ s: Any?) { if let u = typing, u.canRedo { u.redo() } else { canvas.commitText(); model.redo() } }
    @objc func wipe(_ s: Any?) { model.wipe() }
    @objc func copyImage(_ s: Any?) {
        canvas.commitText()
        let file = Store.shared.settings.copyPath ? model.encoded().flatMap { TempFiles.write($0, name: model.name) } : nil
        Clipboard.copy(Renderer.flatten(model.doc), scale: model.doc.scale, fileURL: file)
        model.markClean(); model.markCopied()
        Toast.shared.show("Image copied to clipboard")
    }
    /// Leaving the editor puts the edited picture on the clipboard, ready to paste. Without new edits the clipboard is left alone.
    func copyEdits(announce: Bool = false) {
        guard Store.shared.settings.copiesSnaps, model.needsCopy else { return }
        Clipboard.copyLater(model.doc, name: model.name, format: model.format)
        model.markCopied()
        if announce { Toast.shared.show("Image copied to clipboard") }
    }
    @objc func copyAndClose(_ s: Any?) { copyImage(s); close() }
    @objc func pasteImage(_ s: Any?) { if let (i, scale) = Clipboard.image() { model.insert(i, scale: scale) } }
    @objc func zoomIn(_ s: Any?) { model.zoomRequest.send(.step(1.25)) }
    @objc func zoomOut(_ s: Any?) { model.zoomRequest.send(.step(0.8)) }
    @objc func zoomOriginal(_ s: Any?) { model.zoomRequest.send(.original) }
    @objc func zoomFit(_ s: Any?) { model.zoomRequest.send(.fit) }
    @objc func toggleTools(_ s: Any?) { model.toolsHidden.toggle() }
    @objc func rotateRight(_ s: Any?) { model.rotate(clockwise: true) }
    @objc func rotateLeft(_ s: Any?) { model.rotate(clockwise: false) }
    @objc func pickTool(_ s: NSMenuItem) { model.tool = EditorTool.allCases[s.tag] }
    @objc func startCrop(_ s: Any?) { model.startCrop() }
    @objc func thinner(_ s: Any?) { model.begin(); model.setSize(Store.shared.settings.size - 1); model.end() }
    @objc func thicker(_ s: Any?) { model.begin(); model.setSize(Store.shared.settings.size + 1); model.end() }

    @objc func addScreenshot(_ s: Any?) {
        window?.orderOut(nil)
        AppController.shared.pickShot { [weak self] shot in
            guard let self else { return }
            if let shot { self.model.insert(shot.image, scale: shot.scale) }
            self.present(true)
        }
    }
    @objc func addPrevious(_ s: Any?) {
        guard let area = AppController.shared.previousArea else { return }
        window?.orderOut(nil)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            do { let shot = try await Capture.area(area); self.model.insert(shot.image, scale: shot.scale) }
            catch { Toast.shared.show(error.localizedDescription, isError: true) }
            self.present(true)
        }
    }
    @objc func insertImage(_ s: Any?) {
        guard let window else { return }
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        p.beginSheetModal(for: window) { r in
            guard r == .OK, let u = p.url else { return }
            guard let d = try? Data(contentsOf: u), let i = ImageEncoder.decode(d) else { return Toast.shared.show("“\(u.lastPathComponent)” is not a readable picture", isError: true) }
            self.model.insert(i.image, scale: i.scale)
        }
    }
    @objc func openExternal(_ s: Any?) {
        canvas.commitText()
        guard let url = model.encoded().flatMap({ TempFiles.write($0, name: model.name) }) else { return }
        NSWorkspace.shared.open([url], withApplicationAt: URL(fileURLWithPath: Store.shared.settings.externalEditor), configuration: .init()) { _, e in
            if let e { onMain { Toast.shared.show(e.localizedDescription, isError: true) } }
        }
    }
    @objc func printImage(_ s: Any?) {
        guard let window else { return }
        let i = Renderer.flatten(model.doc), size = NSSize(width: Double(i.width) / model.doc.scale, height: Double(i.height) / model.doc.scale)
        let v = NSImageView(frame: NSRect(origin: .zero, size: size))
        v.image = NSImage(cgImage: i, size: size)
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.horizontalPagination = .fit; info.verticalPagination = .fit
        info.orientation = size.width > size.height ? .landscape : .portrait
        NSPrintOperation(view: v, printInfo: info).runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }

    @objc func saveImage(_ s: Any?) {
        canvas.commitText()
        guard let window else { return }
        let options = SaveOptions(model: model)
        let p = NSSavePanel()
        p.nameFieldStringValue = FilenameTemplate.sanitize(model.name)
        p.canCreateDirectories = true
        p.isExtensionHidden = false
        p.accessoryView = NSHostingView(rootView: SaveOptionsView(options: options))
        p.accessoryView?.frame.size = p.accessoryView!.fittingSize
        options.apply = { [weak p] in p?.allowedContentTypes = [$0] }
        options.refresh()
        p.beginSheetModal(for: window) { r in
            guard r == .OK, let url = p.url else { return }
            p.orderOut(nil)
            self.write(to: url, options)
        }
    }
    /// A saved picture is done, so its window goes away. If saving fails, it stays.
    func write(to url: URL, _ options: SaveOptions) {
        guard let e = model.encoded(format: options.format, quality: options.quality, shrink: options.shrink) else { return Toast.shared.show("The picture could not be saved", isError: true) }
        do {
            try e.data.write(to: url, options: .atomic)
            model.name = url.deletingPathExtension().lastPathComponent
            model.markClean()
            copyEdits()
            Toast.shared.show("Image saved") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            close()
        } catch { if let window { NSAlert(error: error).beginSheetModal(for: window) } }
    }
}

extension NSToolbarItem.Identifier {
    static let history = Self("history"), camera = Self("camera"), name = Self("name"), copy = Self("copy"), save = Self("save")
}

private struct NameField: View {
    @ObservedObject var model: EditorModel
    var body: some View {
        HStack(spacing: 0) {
            TextField("File name", text: $model.name).textFieldStyle(.plain).multilineTextAlignment(.center).padding(.leading, 12)
            FormatMenu(model: model)
        }
        .frame(width: 440, height: 28)
    }
}

private struct FormatMenu: View {
    @ObservedObject var model: EditorModel
    var body: some View {
        Menu(model.format == .auto ? "auto" : model.format == .png ? ".png" : ".jpg") {
            Picker("", selection: $model.format) { ForEach(ImageFormat.allCases) { Text($0.title).tag($0) } }.pickerStyle(.inline).labelsHidden()
        }
        .menuStyle(.button).buttonStyle(.plain).padding(.horizontal, 10).frame(height: 28).fixedSize().tip("File format")
    }
}

/// Format, quality and the resulting file size, shown inside the save dialog.
final class SaveOptions: ObservableObject {
    let model: EditorModel
    @Published var format: ImageFormat { didSet { refresh() } }
    @Published var quality: Double { didSet { refresh() } }
    @Published var shrink: Bool { didSet { refresh() } }
    @Published var size = ""
    var apply: (UTType) -> Void = { _ in }
    private var run = 0
    private let flat: CGImage

    init(model: EditorModel) {
        self.model = model; format = model.format; quality = Store.shared.settings.jpegQuality; shrink = Store.shared.settings.shrinkRetina
        flat = Renderer.flatten(model.doc)
    }
    func refresh() {
        run += 1
        let r = run, f = format, q = quality, s = shrink, scale = model.doc.scale, image = flat
        if f != .auto { apply(f == .png ? .png : .jpeg) }
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.1) {
            guard self.run == r, let e = ImageEncoder.encode(image, scale: scale, format: f, quality: q, shrinkTo1x: s) else { return }
            let text = ByteCountFormatter.string(fromByteCount: Int64(e.data.count), countStyle: .file) + " (\(e.type == .png ? "PNG" : "JPEG"))"
            onMain { if self.run == r { self.size = text; self.apply(e.type) } }
        }
    }
}

private struct SaveOptionsView: View {
    @ObservedObject var options: SaveOptions
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if options.model.doc.scale > 1 { Toggle("Shrink Retina snaps to normal size", isOn: $options.shrink) }
            HStack(spacing: 12) {
                Picker("Format", selection: $options.format) { ForEach(ImageFormat.allCases) { Text($0.title).tag($0) } }.fixedSize()
                Slider(value: $options.quality, in: 0.1...1).frame(width: 120).disabled(options.format == .png).accessibilityLabel("JPEG quality")
                Text("\(Int(options.quality * 100))%").monospacedDigit().frame(width: 40, alignment: .trailing).foregroundStyle(options.format == .png ? .secondary : .primary)
                Text(options.size).monospacedDigit().frame(minWidth: 110, alignment: .leading)
            }
        }
        .padding(14)
    }
}
