import AppKit
import ApplicationServices

/// Finds the web pages inside browser windows, without tabs, address bar and bookmarks.
/// Asks macOS's Accessibility only for the type and position of elements, and never looks inside a page.
enum BrowserPages {
    static var allowed: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.environment["SNAPUMA_NO_ACCESS"] != nil { return false }
        #endif
        return AXIsProcessTrusted()
    }
    /// Shows the system's request, which also puts Snapuma on the list in System Settings.
    static func request() { _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) }

    private static let queue = DispatchQueue(label: "pages", qos: .userInteractive)

    /// Calls `found` on the main thread with the page areas of each browser window, in CoreGraphics' global coordinates.
    static func find(in windows: [Capture.WindowInfo], found: @escaping ([CGWindowID: [CGRect]]) -> Void) {
        guard allowed else { return }
        queue.async {
            // A browser that hangs must not keep us waiting.
            AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.3)
            let end = Date().addingTimeInterval(1.5), browsers = browserIDs()
            var pages: [CGWindowID: [CGRect]] = [:]
            for pid in Set(windows.map(\.pid)) {
                guard let id = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier,
                      browsers.contains(where: { id == $0 || id.hasPrefix($0 + ".app.") }) else { continue }
                // Both lists run from front to back, so windows of the same size are matched in order.
                var left = windows.filter { $0.pid == pid }
                for w in value(AXUIElementCreateApplication(pid), kAXWindowsAttribute) as? [AXUIElement] ?? [] {
                    guard Date() < end, let f = frame(w), let i = left.firstIndex(where: { near($0.frame, f) }) else { continue }
                    let areas = webAreas(w, until: end)
                    if !areas.isEmpty { pages[left[i].id] = areas }
                    left.remove(at: i)
                }
            }
            onMain { found(pages) }
        }
    }

    /// Apps that open web links. Web apps installed from Chrome are called "com.google.Chrome.app.…".
    private static func browserIDs() -> Set<String> {
        Set(NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://example.com")!).compactMap { Bundle(url: $0)?.bundleIdentifier })
    }
    private static func webAreas(_ window: AXUIElement, until end: Date) -> [CGRect] {
        var out: [CGRect] = [], level = [window], seen = 0
        for _ in 0..<24 where !level.isEmpty {
            var next: [AXUIElement] = []
            for e in level {
                seen += 1
                guard seen < 1500, Date() < end else { return out }
                if value(e, kAXRoleAttribute) as? String == "AXWebArea" { if let f = frame(e), f.width > 30, f.height > 30 { out.append(f) } }
                else { next += value(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
            }
            level = next
        }
        return out
    }
    private static func value(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }
    private static func frame(_ e: AXUIElement) -> CGRect? {
        guard let p = value(e, kAXPositionAttribute), let s = value(e, kAXSizeAttribute), CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var r = CGRect.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &r.origin), AXValueGetValue(s as! AXValue, .cgSize, &r.size) else { return nil }
        return r
    }
    private static func near(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 2 && abs(a.minY - b.minY) < 2 && abs(a.width - b.width) < 2 && abs(a.height - b.height) < 2
    }
}
