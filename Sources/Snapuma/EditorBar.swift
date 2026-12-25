import AppKit
import SnapumaCore
import SwiftUI

extension View {
    /// A tooltip, unless the user switched tooltips off.
    func tip(_ title: String, _ detail: String = "") -> some View {
        help(Store.shared.settings.showTooltips ? (detail.isEmpty ? title : "\(title)\n\(detail)") : "").accessibilityLabel(title)
    }
}

struct BarButton: View {
    let symbol: String, title: String
    var detail = ""
    var active = false
    var action: () -> Void
    @LocalState private var over = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .medium))
                .frame(width: 32, height: 30)
                .foregroundStyle(active ? Color.white : .primary)
                .background(active ? Color.accentColor : over ? Color.primary.opacity(0.1) : .clear, in: .rect(cornerRadius: 9))
                .contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { over = $0 }.tip(title, detail)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// The floating tool bar at the bottom of the editor.
struct EditorBar: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var store = Store.shared
    let openExternal: () -> Void
    @LocalState private var showStyle = false
    @LocalState private var showResize = false

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                if model.cropRect != nil { CropBar(model: model) }
                else if model.toolsHidden { BarButton(symbol: "eye", title: "Show all tools", detail: "⌃H") { model.toolsHidden = false }.capsule() }
                else { style; tools; picture }
                Spacer(minLength: 0)
                HStack(spacing: 2) {
                    BarButton(symbol: "arrow.up.forward.app", title: "Open in \(externalName)", detail: "⌘E", action: openExternal)
                    DragMe(model: model).frame(width: 92, height: 30)
                }.capsule()
            }
        }
        .padding(.horizontal, 14).padding(.bottom, 14)
    }

    private var externalName: String { (store.settings.externalEditor as NSString).lastPathComponent.replacingOccurrences(of: ".app", with: "") }

    private var style: some View {
        HStack(spacing: 8) {
            Button { showStyle.toggle() } label: {
                RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: store.settings.color.nsColor))
                    .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.7), lineWidth: 1.5) }
                    .frame(width: 26, height: 20).padding(4).contentShape(.rect)
            }
            .buttonStyle(.plain).tip("Color and style").popover(isPresented: $showStyle, arrowEdge: .bottom) { StylePanel(model: model) }
            Circle().fill(.secondary).frame(width: 5, height: 5)
            Slider(value: Binding(get: { store.settings.size }, set: { model.setSize($0) }), in: 1...20) { model.begin(); if !$0 { model.end() } }
                .controlSize(.small).frame(width: 84).tip("Thickness and text size", "⌘[ and ⌘]")
            Circle().fill(.secondary).frame(width: 12, height: 12)
        }
        .padding(.trailing, 6).capsule()
    }

    private var tools: some View {
        HStack(spacing: 2) {
            ForEach(EditorTool.allCases) { t in
                if t == .text || t == .blur { Divider().frame(height: 18).padding(.horizontal, 3) }
                BarButton(symbol: t.symbol, title: "\(t.title) (\(t.letter.uppercased()))", detail: t.hint, active: model.tool == t) { model.tool = t }
            }
            BarButton(symbol: "crop", title: "Crop (C)") { model.startCrop() }
        }.capsule()
    }

    private var picture: some View {
        HStack(spacing: 2) {
            BarButton(symbol: "arrow.up.left.and.arrow.down.right", title: "Resize") { showResize = true }
                .popover(isPresented: $showResize, arrowEdge: .bottom) { ResizePanel(size: model.doc.size) { model.resize(to: $0); showResize = false } }
            BarButton(symbol: "rotate.right", title: "Rotate clockwise", detail: "Hold ⌘ to rotate counterclockwise") {
                model.rotate(clockwise: !NSEvent.modifierFlags.contains(.command))
            }
            BarButton(symbol: "eye.slash", title: "Hide all tools", detail: "⌃H") { model.toolsHidden = true }
        }.capsule()
    }
}

private extension View {
    func capsule() -> some View { padding(4).glassEffect(.regular, in: .rect(cornerRadius: 14)) }
}

struct StylePanel: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var store = Store.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow { ForEach(RGBA.palette.prefix(5), id: \.self, content: swatch) }
                GridRow {
                    ForEach(RGBA.palette.suffix(4), id: \.self, content: swatch)
                    ColorPicker("", selection: Binding(get: { Color(nsColor: store.settings.color.nsColor) }, set: { model.setColor(RGBA(NSColor($0))) }), supportsOpacity: false)
                        .labelsHidden().tip("Other color")
                }
            }
            Divider()
            Toggle("Shadow and outline", isOn: Binding(get: { store.settings.decorated }, set: { model.setDecorated($0) }))
            Toggle("Image shadow", isOn: Binding(get: { model.doc.imageShadow }, set: { model.setImageShadow($0) }))
            Toggle("Highlight cursor", isOn: Binding(get: { model.doc.highlightCursor }, set: { model.setHighlightCursor($0) }))
                .disabled(model.doc.cursor == nil).help(model.doc.cursor == nil ? "Only for fullscreen snaps with the pointer in them" : "")
            Divider()
            OpacitySlider()
        }
        .padding(14).fixedSize()
    }

    private func swatch(_ c: RGBA) -> some View {
        Button { model.setColor(c) } label: {
            RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: c.nsColor)).frame(width: 30, height: 22)
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(store.settings.color == c ? Color.accentColor : .primary.opacity(0.25), lineWidth: store.settings.color == c ? 2.5 : 1) }
        }
        .buttonStyle(.plain).accessibilityLabel(c.hex)
    }
}

/// How solid the windows are, as in a see-through terminal.
struct OpacitySlider: View {
    @ObservedObject var store = Store.shared
    var body: some View {
        HStack {
            Text("Window opacity")
            Slider(value: $store.settings.windowOpacity, in: 0.2...1).frame(minWidth: 90)
            Text("\(Int((store.settings.windowOpacity * 100).rounded()))%").monospacedDigit().frame(width: 40, alignment: .trailing)
        }
    }
}

struct CropBar: View {
    @ObservedObject var model: EditorModel
    var body: some View {
        let r = model.cropRect ?? .zero
        HStack(spacing: 10) {
            Text("\(Int(r.width)) × \(Int(r.height))").monospacedDigit().frame(minWidth: 90)
            Toggle("Square", isOn: Binding(get: { model.cropSquare }, set: { on in
                model.cropSquare = on
                if on, let c = model.cropRect { let s = min(c.width, c.height); model.cropRect = CGRect(x: c.midX - s / 2, y: c.midY - s / 2, width: s, height: s).integral }
            })).toggleStyle(.checkbox)
            Button("Cancel") { model.cropRect = nil }.buttonStyle(.glass)
            Button("Crop") { model.applyCrop() }.buttonStyle(.glassProminent)
        }
        .padding(.leading, 10).capsule()
    }
}

struct ResizePanel: View {
    let size: CGSize
    let done: (CGSize) -> Void
    @LocalState private var w = ""
    @LocalState private var h = ""
    @LocalState private var keep = true
    private var result: CGSize? {
        guard let a = Int(w), let b = Int(h), (1...20000).contains(a), (1...20000).contains(b) else { return nil }
        return CGSize(width: a, height: b)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("Width", text: Binding(get: { w }, set: { w = $0; if keep, let v = Double($0) { h = "\(max(1, Int((v * size.height / size.width).rounded())))" } })).frame(width: 74).accessibilityLabel("Width in pixels")
                Text("×")
                TextField("Height", text: Binding(get: { h }, set: { h = $0; if keep, let v = Double($0) { w = "\(max(1, Int((v * size.width / size.height).rounded())))" } })).frame(width: 74).accessibilityLabel("Height in pixels")
                Text("px").foregroundStyle(.secondary)
            }
            .textFieldStyle(.roundedBorder).onSubmit { result.map(done) }
            HStack {
                Toggle("Keep proportions", isOn: $keep)
                Spacer()
                Button("Resize") { result.map(done) }.keyboardShortcut(.defaultAction).disabled(result == nil)
            }
            if result == nil && !w.isEmpty { Text("Enter whole numbers from 1 to 20000.").font(.caption).foregroundStyle(.red) }
        }
        .padding(14).fixedSize()
        .onAppear { w = "\(Int(size.width))"; h = "\(Int(size.height))" }
    }
}

/// Drag this into another app to hand over the finished picture as a file.
struct DragMe: NSViewRepresentable {
    let model: EditorModel
    func makeNSView(context: Context) -> DragMeView { DragMeView { [weak model] in model.flatMap { m in m.encoded().flatMap { TempFiles.write($0, name: m.name) } } } }
    func updateNSView(_ v: DragMeView, context: Context) {}
}

final class DragMeView: NSView, NSDraggingSource {
    private let file: () -> URL?
    init(file: @escaping () -> URL?) {
        self.file = file
        super.init(frame: .zero)
        let label = NSHostingView(rootView: Label("Drag me", systemImage: "hand.draw").font(.system(size: 12, weight: .medium)).allowsHitTesting(false))
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([label.centerXAnchor.constraint(equalTo: centerXAnchor), label.centerYAnchor.constraint(equalTo: centerYAnchor)])
        toolTip = "Drag this into another app or a folder"
        setAccessibilityLabel("Drag me"); setAccessibilityElement(true); setAccessibilityRole(.image)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ p: NSPoint) -> NSView? { frame.contains(p) ? self : nil }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func mouseDown(with e: NSEvent) {}
    override func mouseDragged(with e: NSEvent) {
        guard let url = file() else { return Toast.shared.show("The file could not be prepared", isError: true) }
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let preview = NSImage(contentsOf: url) ?? NSWorkspace.shared.icon(forFile: url.path)
        let s = Geometry.fit(preview.size, into: CGSize(width: 160, height: 120))
        let size = NSSize(width: preview.size.width * s, height: preview.size.height * s), p = convert(e.locationInWindow, from: nil)
        item.setDraggingFrame(NSRect(x: p.x - size.width / 2, y: p.y - size.height / 2, width: size.width, height: size.height), contents: preview)
        beginDraggingSession(with: [item], event: e, source: self)
    }
    func draggingSession(_ s: NSDraggingSession, sourceOperationMaskFor c: NSDraggingContext) -> NSDragOperation { .copy }
}
