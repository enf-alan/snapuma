import AppKit
import Combine
import SnapumaCore
import SwiftUI

/// `@State` became a macro that needs full Xcode. The property wrapper behind it still works everywhere.
typealias LocalState = SwiftUI.State
/// SwiftUI has a `Settings` of its own.
typealias Settings = SnapumaCore.Settings

final class Store: ObservableObject {
    static let shared = Store()
    private static let key = "settings"

    @Published var settings: Settings {
        didSet {
            guard settings != oldValue, let data = try? JSONEncoder().encode(settings) else { return }
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    private init() {
        settings = UserDefaults.standard.data(forKey: Self.key).map(Settings.load) ?? Settings()
    }

    /// 1 when the user asked macOS for less transparency.
    var opacity: Double {
        NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? 1 : settings.windowOpacity
    }
}

func onMain(after seconds: Double = 0, _ work: @escaping () -> Void) {
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
}

extension NSScreen {
    var displayID: CGDirectDisplayID { deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? CGMainDisplayID() }
    static var underMouse: NSScreen {
        screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? main ?? screens[0]
    }
    static func with(id: CGDirectDisplayID) -> NSScreen? { screens.first { $0.displayID == id } }
    /// AppKit's global coordinates count from the bottom of the first screen, CoreGraphics' from its top.
    static func flip(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: (screens.first?.frame.maxY ?? 0) - r.maxY, width: r.width, height: r.height)
    }
    /// A global AppKit rect in this screen's own top-left coordinates.
    func local(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX - frame.minX, y: frame.maxY - r.maxY, width: r.width, height: r.height)
    }
    func global(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX + frame.minX, y: frame.maxY - r.maxY, width: r.width, height: r.height)
    }
}

/// Remembers which app the user was in, so that it gets the keyboard back when Snapuma's last window closes.
/// macOS does not do that for an app without a Dock icon: typing would go nowhere until the next click.
enum FocusReturn {
    private static var previous: NSRunningApplication?

    static func remember() {
        guard let front = NSWorkspace.shared.frontmostApplication, front != .current else { return }
        previous = front
    }
    /// Call while a window closes. Does nothing if another window is still open or the user has already moved on.
    static func windowClosed() {
        onMain {
            guard NSApp.isActive, !NSApp.windows.contains(where: { $0.isVisible && $0.styleMask.contains(.titled) }),
                  let app = previous, !app.isTerminated else { return }
            previous = nil
            NSApp.yieldActivation(to: app)
            app.activate(from: .current)
        }
    }
}

extension NSApplication {
    /// Plain `activate()` only asks the app in front to step back, and it may refuse. The user has just pressed our shortcut, so insist.
    func comeForward() { FocusReturn.remember(); activate(ignoringOtherApps: true) }
}
