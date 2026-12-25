import AppKit
import SnapumaCore

enum Clipboard {
    static func copy(_ image: CGImage, scale: Double, fileURL: URL? = nil, to board: NSPasteboard = .general) {
        let item = NSPasteboardItem()
        if let png = ImageEncoder.encode(image, scale: scale, format: .png, quality: 1) { item.setData(png.data, forType: .png) }
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = NSSize(width: Double(image.width) / scale, height: Double(image.height) / scale)
        if let tiff = rep.tiffRepresentation(using: .lzw, factor: 0) { item.setData(tiff, forType: .tiff) }
        if let fileURL { item.setString(fileURL.absoluteString, forType: .fileURL) }
        board.clearContents()
        board.writeObjects([item])
    }

    static func image(from board: NSPasteboard = .general) -> (CGImage, Double)? {
        if let url = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.first,
           let data = try? Data(contentsOf: url), let r = ImageEncoder.decode(data) { return (r.image, r.scale) }
        for t in [NSPasteboard.PasteboardType.png, .tiff] {
            if let d = board.data(forType: t), let r = ImageEncoder.decode(d) { return (r.image, r.scale) }
        }
        if let i = NSImage(pasteboard: board), let c = i.cgImage(forProposedRect: nil, context: nil, hints: nil) { return (c, 1) }
        return nil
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
