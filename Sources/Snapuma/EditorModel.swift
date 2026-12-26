import AppKit
import Combine
import SnapumaCore

enum EditorTool: String, CaseIterable, Identifiable {
    case arrow, rect, line, ellipse, pen, text, bubble, blur
    var id: String { rawValue }
    var kind: ShapeKind { ShapeKind(rawValue: rawValue)! }
    var title: String {
        switch self {
        case .arrow: "Arrow"
        case .rect: "Rectangle"
        case .line: "Line"
        case .ellipse: "Ellipse"
        case .pen: "Pen"
        case .text: "Text"
        case .bubble: "Text with arrow"
        case .blur: "Blur"
        }
    }
    var symbol: String {
        switch self {
        case .arrow: "arrow.up.right"
        case .rect: "rectangle"
        case .line: "line.diagonal"
        case .ellipse: "oval"
        case .pen: "pencil"
        case .text: "character"
        case .bubble: "character.bubble"
        case .blur: "drop.halffull"
        }
    }
    /// Pressed alone, while no text is being typed.
    var letter: String { ["arrow": "a", "rect": "r", "line": "l", "ellipse": "o", "pen": "p", "text": "t", "bubble": "n", "blur": "b"][rawValue]! }
    var hint: String {
        switch self {
        case .arrow, .bubble: "Hold ⇧ to draw at 45°\nHold ⌘ to draw from head to tail"
        case .line: "Hold ⇧ to draw at 45°"
        case .rect: "Hold ⇧ to draw a square\nHold ⌥ to darken everything outside\nHold ⌘ to draw a filled rectangle"
        case .ellipse: "Hold ⇧ to draw a circle\nHold ⌘ to draw a filled ellipse"
        case .pen: "Hold ⌘ for a highlighter"
        case .text: "Click where the text should start"
        case .blur: "Hold ⇧ to blur a square area"
        }
    }
}

/// One open picture: its document, undo history and what is selected.
final class EditorModel: ObservableObject {
    @Published private(set) var doc: Document
    @Published var selected: UUID?
    @Published var editingText: UUID?
    @Published var cropRect: CGRect?
    @Published var cropSquare = false
    @Published var name: String
    @Published var format: ImageFormat
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published var toolsHidden = false
    /// Asks the canvas to zoom. Nil fits the picture into the window.
    let zoomRequest = PassthroughSubject<ZoomRequest, Never>()
    enum ZoomRequest { case fit, original, step(Double) }

    /// Changes whenever the picture (not the drawings on top) must be drawn again.
    private(set) var lowerVersion = 0
    private var undoStack: [Document] = [], redoStack: [Document] = []
    private var gestureStart: Document?
    private var clean: Document
    /// The picture as it was last copied. Copying by itself does not count as finishing the picture, so this is apart from `clean`.
    private var copied: Document

    init(doc: Document, name: String) {
        self.doc = doc; self.name = name; clean = doc; copied = doc
        format = Store.shared.settings.imageFormat
    }

    var tool: EditorTool {
        get { EditorTool(rawValue: Store.shared.settings.tool.rawValue) ?? .arrow }
        set { cropRect = nil; selected = nil; Store.shared.settings.tool = newValue.kind; objectWillChange.send() }
    }
    var isEdited: Bool { doc != clean }
    func markClean() { clean = doc }
    var needsCopy: Bool { doc != copied }
    func markCopied() { copied = doc }
    var selection: Annotation? { doc.annotations.first { $0.id == selected } }

    // MARK: Changes

    /// Groups many small steps, such as a drag, into one undo step.
    func begin() { if gestureStart == nil { gestureStart = doc } }
    func end() {
        guard let before = gestureStart else { return }
        gestureStart = nil
        guard before != doc else { return }
        undoStack.append(before); redoStack = []
        if undoStack.count > 100 { undoStack.removeFirst() }
        refreshFlags()
    }
    func live(_ change: (inout Document) -> Void) {
        var next = doc
        change(&next)
        let lower = { (d: Document) in d.annotations.filter(\.isLower) }
        if next.base !== doc.base || next.highlightCursor != doc.highlightCursor || lower(next) != lower(doc) { lowerVersion += 1 }
        doc = next
    }
    func change(_ f: (inout Document) -> Void) { end(); begin(); live(f); end() }

    func undo() {
        end()
        guard let next = undoStack.popLast() else { return }
        redoStack.append(doc)
        restore(next)
    }
    func redo() {
        end()
        guard let next = redoStack.popLast() else { return }
        undoStack.append(doc)
        restore(next)
    }
    private func restore(_ next: Document) {
        lowerVersion += 1
        doc = next
        cropRect = nil
        if selection == nil { selected = nil }
        refreshFlags()
    }
    private func refreshFlags() { canUndo = !undoStack.isEmpty; canRedo = !redoStack.isEmpty }

    func updateSelected(_ f: (inout Annotation) -> Void) {
        guard let i = doc.annotations.firstIndex(where: { $0.id == selected }) else { return }
        live { f(&$0.annotations[i]) }
    }
    func deleteSelected() {
        guard let id = selected else { return }
        selected = nil
        change { $0.annotations.removeAll { $0.id == id } }
    }
    func wipe() {
        selected = nil
        change { $0.annotations = [] }
    }

    // MARK: Style, shared by new shapes and the selected one

    /// What the toolbar shows: the selected shape's own style, else the style the next shape gets.
    var color: RGBA { selection?.color ?? Store.shared.settings.color }
    var size: Double { selection?.size ?? Store.shared.settings.size }
    var decorated: Bool { selection?.decorated ?? Store.shared.settings.decorated }

    func setColor(_ c: RGBA) {
        Store.shared.settings.color = c
        begin(); updateSelected { $0.color = c }; end()
    }
    func setSize(_ s: Double) {
        let s = min(20, max(1, s))
        Store.shared.settings.size = s
        updateSelected { $0.size = s }
    }
    func setDecorated(_ on: Bool) {
        Store.shared.settings.decorated = on
        begin(); updateSelected { $0.decorated = on }; end()
    }
    func setImageShadow(_ on: Bool) { Store.shared.settings.imageShadow = on; change { $0.imageShadow = on } }
    func setHighlightCursor(_ on: Bool) { Store.shared.settings.highlightCursor = on; change { $0.highlightCursor = on } }

    // MARK: Whole picture

    func startCrop() { selected = nil; cropRect = doc.bounds }
    func applyCrop() {
        guard let r = cropRect else { return }
        cropRect = nil
        if r.integral != doc.bounds { change { $0 = $0.cropped(to: r) }; zoomRequest.send(.fit) }
    }
    func rotate(clockwise: Bool) { selected = nil; cropRect = nil; change { $0 = $0.rotated(clockwise: clockwise) }; zoomRequest.send(.fit) }
    func resize(to s: CGSize) { selected = nil; change { $0 = $0.resized(to: s) }; zoomRequest.send(.fit) }

    /// Puts another picture on top, in the middle, no larger than this one.
    func insert(_ image: CGImage, scale: Double) {
        var w = Double(image.width) / scale * doc.scale, h = Double(image.height) / scale * doc.scale
        let f = min(1, doc.size.width / w, doc.size.height / h)
        w *= f; h *= f
        let o = CGPoint(x: ((doc.size.width - w) / 2).rounded(), y: ((doc.size.height - h) / 2).rounded())
        var a = Annotation(kind: .image, color: RGBA(0, 0, 0), size: 1, start: o, end: CGPoint(x: o.x + w, y: o.y + h))
        a.image = image
        change { $0.annotations.append(a) }
        selected = a.id
    }

    func encoded(format f: ImageFormat? = nil, quality: Double? = nil, shrink: Bool? = nil) -> EncodedImage? {
        let s = Store.shared.settings
        return ImageEncoder.encode(Renderer.flatten(doc), scale: doc.scale, format: f ?? format, quality: quality ?? s.jpegQuality, shrinkTo1x: shrink ?? s.shrinkRetina)
    }
}
