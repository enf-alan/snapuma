import AppKit
import ImageIO
import UniformTypeIdentifiers

public enum ImageFormat: String, Codable, CaseIterable, Identifiable, Sendable {
    case png, jpeg, auto
    public var id: String { rawValue }
    public var title: String { ["png": "PNG", "jpeg": "JPEG", "auto": "Auto (smaller size)"][rawValue]! }
}

public struct EncodedImage {
    public var data: Data
    public var fileExtension: String
    public var type: UTType
}

public enum ImageEncoder {
    /// Encodes for saving. `shrinkTo1x` turns a Retina picture into its normal-size version.
    public static func encode(_ image: CGImage, scale: Double, format: ImageFormat, quality: Double, shrinkTo1x: Bool = false) -> EncodedImage? {
        var image = image, scale = scale
        if shrinkTo1x && scale > 1 {
            let size = CGSize(width: Double(image.width) / scale, height: Double(image.height) / scale)
            let big = image
            image = Renderer.makeImage(size: size, like: big) { Renderer.draw(image: big, in: CGRect(origin: .zero, size: CGSize(width: size.width.rounded(), height: size.height.rounded())), ctx: $0) } ?? image
            scale = 1
        }
        switch format {
        case .png: return write(image, .png, scale, quality)
        case .jpeg: return write(opaque(image), .jpeg, scale, quality)
        case .auto:
            guard let png = write(image, .png, scale, quality) else { return nil }
            guard let jpg = write(opaque(image), .jpeg, scale, quality) else { return png }
            return jpg.data.count < png.data.count ? jpg : png
        }
    }

    /// JPEG has no transparency: put the picture on white instead of black.
    static func opaque(_ image: CGImage) -> CGImage {
        let r = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        return Renderer.makeImage(size: r.size, like: image) { ctx in
            ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(r)
            Renderer.draw(image: image, in: r, ctx: ctx)
        } ?? image
    }

    static func write(_ image: CGImage, _ type: UTType, _ scale: Double, _ quality: Double) -> EncodedImage? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [
            kCGImageDestinationLossyCompressionQuality: quality,
            kCGImagePropertyDPIWidth: 72 * scale, kCGImagePropertyDPIHeight: 72 * scale,
        ] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return EncodedImage(data: data as Data, fileExtension: type == .png ? "png" : "jpg", type: type)
    }

    /// Reads a picture file and how many pixels it has per point.
    public static func decode(_ data: Data) -> (image: CGImage, scale: Double)? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(src) > 0 else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        // Going through a thumbnail of full size applies the camera's rotation.
        let w = props?[kCGImagePropertyPixelWidth] as? Int ?? 0, h = props?[kCGImagePropertyPixelHeight] as? Int ?? 0
        let turned = (props?[kCGImagePropertyOrientation] as? Int ?? 1) != 1
        let image = turned ? CGImageSourceCreateThumbnailAtIndex(src, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(w, h),
        ] as CFDictionary) : CGImageSourceCreateImageAtIndex(src, 0, nil)
        guard let image else { return nil }
        let dpi = props?[kCGImagePropertyDPIWidth] as? Double ?? 72
        return (image, dpi >= 143 && dpi <= 145 ? 2 : 1)
    }
}

/// Builds file names such as "Snapuma Safari 2026-01-31 09-05-07".
public enum FilenameTemplate {
    public static let standard = "Snapuma %W %Y-%m-%d %H-%M-%S"

    public static func expand(_ template: String, date: Date = Date(), window: String = "", type: String = "png",
                              calendar: Calendar = .current,
                              random: () -> String = { String((0..<5).map { _ in "abcdefghijkmnpqrstuvwxyz23456789".randomElement()! }) }) -> String {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func two(_ n: Int?) -> String { String(format: "%02d", n ?? 0) }
        var out = "", it = template.makeIterator()
        while let ch = it.next() {
            guard ch == "%" else { out.append(ch); continue }
            guard let code = it.next() else { out.append("%"); break }
            switch code {
            case "Y": out += String(c.year ?? 0)
            case "y": out += two((c.year ?? 0) % 100)
            case "m": out += two(c.month)
            case "d": out += two(c.day)
            case "H": out += two(c.hour)
            case "M": out += two(c.minute)
            case "S": out += two(c.second)
            case "W": out += window
            case "R": out += random()
            case "T": out += type
            case "%": out.append("%")
            default: out.append("%"); out.append(code)
            }
        }
        return sanitize(out)
    }

    /// Makes a text safe as a file name.
    public static func sanitize(_ name: String) -> String {
        var s = String(name.map { "/:\\\n\r\t\0".contains($0) ? "-" : $0 })
        while s.contains("  ") { s = s.replacingOccurrences(of: "  ", with: " ") }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        while s.utf8.count > 200 { s.removeLast() }
        return s.isEmpty ? "Snapuma" : s
    }

    /// Adds " 2", " 3", … until no such file exists.
    public static func freeURL(folder: URL, name: String, ext: String, exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL {
        var url = folder.appendingPathComponent("\(name).\(ext)"), n = 2
        while exists(url) { url = folder.appendingPathComponent("\(name) \(n).\(ext)"); n += 1 }
        return url
    }
}
