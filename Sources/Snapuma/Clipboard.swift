import AppKit
import SnapumaCore

enum Clipboard {
    /// Tests use a clipboard of their own.
    static var board = NSPasteboard.general
    private static let queue = DispatchQueue(label: "clipboard", qos: .userInitiated)
    private static var lastSnap = -1

    static func copy(_ image: CGImage, scale: Double, fileURL: URL? = nil, to board: NSPasteboard = board) {
        write(item(image, scale: scale, fileURL: fileURL), to: board)
    }
    /// Copies a new snap without holding up the editor. Anything copied while the picture is being prepared wins, except an older snap.
    static func copySnap(_ image: CGImage, scale: Double) {
        let before = board.changeCount
        queue.async {
            let i = item(image, scale: scale)
            onMain {
                guard board.changeCount == before || board.changeCount == lastSnap else { return }
                write(i, to: board); lastSnap = board.changeCount
            }
        }
    }
    /// Puts a picture on the clipboard at once and prepares it in the background. Pasting before it is ready waits for it, so nobody gets the older picture.
    static func copyLater(_ doc: Document, name: String, format: ImageFormat) {
        let s = Store.shared.settings
        let promise = PicturePromise(types: s.copyPath ? [.png, .tiff, .fileURL] : [.png, .tiff], on: queue) {
            let flat = Renderer.flatten(doc)
            let file = s.copyPath ? ImageEncoder.encode(flat, scale: doc.scale, format: format, quality: s.jpegQuality, shrinkTo1x: s.shrinkRetina).flatMap { TempFiles.write($0, name: name) } : nil
            return contents(flat, scale: doc.scale, fileURL: file)
        }
        let i = NSPasteboardItem(), board = board
        i.setDataProvider(promise, forTypes: promise.types)
        write(i, to: board)
        pending = (promise, board, board.changeCount)
        promise.whenReady { if pending?.promise === promise { finish() } }
    }
    private static var pending: (promise: PicturePromise, board: NSPasteboard, count: Int)?
    /// Hands over a picture that is still being prepared, so that it stays on the clipboard after the app has quit.
    static func finish() {
        guard let p = pending else { return }
        pending = nil
        // Asking for the data makes the system keep it.
        if p.board.changeCount == p.count { for t in p.promise.types { _ = p.board.data(forType: t) } }
    }
    private static func write(_ item: NSPasteboardItem, to board: NSPasteboard) { board.clearContents(); board.writeObjects([item]) }

    private static func item(_ image: CGImage, scale: Double, fileURL: URL? = nil) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        for (type, data) in contents(image, scale: scale, fileURL: fileURL) { item.setData(data, forType: type) }
        return item
    }
    private static func contents(_ image: CGImage, scale: Double, fileURL: URL?) -> [(NSPasteboard.PasteboardType, Data)] {
        var out: [(NSPasteboard.PasteboardType, Data)] = []
        if let png = ImageEncoder.encode(image, scale: scale, format: .png, quality: 1) { out.append((.png, png.data)) }
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = NSSize(width: Double(image.width) / scale, height: Double(image.height) / scale)
        if let tiff = rep.tiffRepresentation(using: .lzw, factor: 0) { out.append((.tiff, tiff)) }
        if let fileURL { out.append((.fileURL, Data(fileURL.absoluteString.utf8))) }
        return out
    }

    static func image(from board: NSPasteboard = board) -> (CGImage, Double)? {
        if let url = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.first,
           let data = try? Data(contentsOf: url), let r = ImageEncoder.decode(data) { return (r.image, r.scale) }
        for t in [NSPasteboard.PasteboardType.png, .tiff] {
            if let d = board.data(forType: t), let r = ImageEncoder.decode(d) { return (r.image, r.scale) }
        }
        if let i = NSImage(pasteboard: board), let c = i.cgImage(forProposedRect: nil, context: nil, hints: nil) { return (c, 1) }
        return nil
    }
}

/// The contents of a clipboard item that is still being prepared on another queue.
private final class PicturePromise: NSObject, NSPasteboardItemDataProvider {
    let types: [NSPasteboard.PasteboardType]
    private let group = DispatchGroup()
    private var data: [(NSPasteboard.PasteboardType, Data)] = []

    init(types: [NSPasteboard.PasteboardType], on queue: DispatchQueue, _ work: @escaping () -> [(NSPasteboard.PasteboardType, Data)]) {
        self.types = types
        super.init()
        queue.async(group: group) { self.data = work() }
    }
    func whenReady(_ f: @escaping () -> Void) { group.notify(queue: .main, execute: f) }
    func pasteboard(_ board: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        group.wait()
        if let d = data.first(where: { $0.0 == type })?.1 { item.setData(d, forType: type) }
    }
}

/// Files handed to other apps by dragging, copying a path or the external editor. Cleared at every start.
enum TempFiles {
    static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Snapuma", isDirectory: true)
    static func clear() { try? FileManager.default.removeItem(at: folder) }
    static func write(_ e: EncodedImage, name: String) -> URL? {
        // A folder of its own for each file, so that the name stays exactly as chosen.
        let dir = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let url = dir.appendingPathComponent("\(FilenameTemplate.sanitize(name)).\(e.fileExtension)")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try e.data.write(to: url)
            return url
        } catch { return nil }
    }
}
