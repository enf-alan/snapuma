import AppKit
import ScreenCaptureKit
import SnapumaCore

struct Shot {
    var image: CGImage
    var scale: Double
    var windowTitle = ""
    var cursor: CapturedCursor?
}

enum CaptureError: LocalizedError {
    case noDisplay, noWindow, empty
    var errorDescription: String? {
        switch self {
        case .noDisplay: "This display cannot be captured."
        case .noWindow: "That window is no longer there."
        case .empty: "macOS returned no picture."
        }
    }
}

/// A place on one display, in points from its top-left corner.
struct Area: Equatable {
    var displayID: CGDirectDisplayID
    var rect: CGRect
}

enum Capture {
    static var allowed: Bool { CGPreflightScreenCaptureAccess() }

    /// Snapuma's helper windows that must never show up in a picture. Editor windows may.
    static var hiddenWindows: Set<CGWindowID> {
        Set(NSApp.windows.filter { $0 is FloatingPanel || $0 is OverlayPanel }.map { CGWindowID(max(0, $0.windowNumber)) })
    }

    static func filter(displayID: CGDirectDisplayID, keep: Set<CGWindowID> = []) async throws -> SCContentFilter {
        let hidden = await MainActor.run { hiddenWindows }.subtracting(keep)
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else { throw CaptureError.noDisplay }
        return SCContentFilter(display: display, excludingWindows: content.windows.filter { hidden.contains($0.windowID) })
    }

    static func area(_ area: Area) async throws -> Shot { try await display(area.displayID, rect: area.rect) }

    static func display(_ id: CGDirectDisplayID, rect: CGRect? = nil) async throws -> Shot {
        let filter = try await filter(displayID: id)
        let scale = Double(filter.pointPixelScale)
        let full = CGRect(origin: .zero, size: filter.contentRect.size)
        let r = (rect ?? full).intersection(full)
        guard r.width >= 1, r.height >= 1 else { throw CaptureError.empty }
        let config = SCStreamConfiguration()
        config.sourceRect = r
        config.width = Int((r.width * scale).rounded())
        config.height = Int((r.height * scale).rounded())
        config.showsCursor = false
        config.captureResolution = .best
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        return Shot(image: image, scale: scale)
    }

    static func window(_ id: CGWindowID, shadow: Bool) async throws -> Shot {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let window = content.windows.first(where: { $0.windowID == id }) else { throw CaptureError.noWindow }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCScreenshotConfiguration()
        config.showsCursor = false
        config.ignoreShadows = !shadow
        config.dynamicRange = .sdr
        let out = try await SCScreenshotManager.captureScreenshot(contentFilter: filter, configuration: config)
        guard let image = out.sdrImage else { throw CaptureError.empty }
        return Shot(image: image, scale: Double(filter.pointPixelScale), windowTitle: window.title ?? window.owningApplication?.applicationName ?? "")
    }

    /// A part of a window, given in points from the window's top-left corner. Whatever lies over the window is not in the picture.
    static func part(_ rect: CGRect, of id: CGWindowID) async throws -> Shot {
        var s = try await window(id, shadow: false)
        let r = CGRect(x: rect.minX * s.scale, y: rect.minY * s.scale, width: rect.width * s.scale, height: rect.height * s.scale).integral
        guard let cut = s.image.cropping(to: r) else { throw CaptureError.empty }
        s.image = cut
        return s
    }

    /// The pointer now, placed on a picture of `screen`.
    static func cursor(on screen: NSScreen) -> CapturedCursor? {
        guard let c = NSCursor.currentSystem else { return nil }
        let scale = screen.backingScaleFactor
        let m = NSEvent.mouseLocation, size = c.image.size
        guard NSMouseInRect(m, screen.frame, false) else { return nil }
        var proposed = NSRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
        guard let image = c.image.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else { return nil }
        let tip = CGPoint(x: (m.x - screen.frame.minX) * scale, y: (screen.frame.maxY - m.y) * scale)
        let hot = CGPoint(x: c.hotSpot.x * scale, y: c.hotSpot.y * scale)
        return CapturedCursor(image: image, frame: CGRect(x: tip.x - hot.x, y: tip.y - hot.y, width: size.width * scale, height: size.height * scale), hotSpot: hot)
    }

    struct WindowInfo { var id: CGWindowID; var pid: pid_t; var frame: CGRect; var title: String }

    /// Windows from front to back, in CoreGraphics' global coordinates.
    static func windowsOnScreen() -> [WindowInfo] {
        let hidden = hiddenWindows
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { w in
            guard let id = w[kCGWindowNumber as String] as? CGWindowID, !hidden.contains(id),
                  let layer = w[kCGWindowLayer as String] as? Int, (0...101).contains(layer), layer != 24, layer != 25,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.05,
                  let dict = w[kCGWindowBounds as String], let frame = CGRect(dictionaryRepresentation: dict as! CFDictionary),
                  frame.width > 30, frame.height > 30 else { return nil }
            let owner = w[kCGWindowOwnerName as String] as? String ?? ""
            if owner == "Dock" || owner == "Window Server" { return nil }
            let title = w[kCGWindowName as String] as? String ?? ""
            return WindowInfo(id: id, pid: w[kCGWindowOwnerPID as String] as? pid_t ?? 0, frame: frame, title: title.isEmpty ? owner : title)
        }
    }

    /// The title of the window that fills most of an area, for the file name.
    static func title(under area: Area) -> String {
        guard let screen = NSScreen.with(id: area.displayID) else { return "" }
        let r = NSScreen.flip(screen.global(area.rect))
        return windowsOnScreen().first { $0.frame.contains(CGPoint(x: r.midX, y: r.midY)) }?.title ?? ""
    }
}
