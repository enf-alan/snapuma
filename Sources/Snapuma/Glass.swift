import AppKit
import Combine
import SwiftUI

/// Blurs what is behind a window without coloring it, the way terminal apps do. macOS has no public call for this:
/// its own blur views add a tint so strong that the opacity setting would hardly show.
private enum WindowBlur {
    private typealias Connection = @convention(c) () -> Int32
    private typealias SetRadius = @convention(c) (Int32, Int32, Int32) -> Int32
    private static let connection = symbol("CGSMainConnectionID", Connection.self)
    private static let setRadius = symbol("CGSSetWindowBackgroundBlurRadius", SetRadius.self)
    private static func symbol<T>(_ name: String, _ type: T.Type) -> T? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: type) }
    }
    /// False when this macOS does not offer it; the caller then uses the public blur view.
    static func set(_ radius: Int32, on window: NSWindow) -> Bool {
        guard let connection, let setRadius, window.windowNumber > 0 else { return false }
        return setRadius(connection(), Int32(window.windowNumber), radius) == 0
    }
}

/// A window's background: the desktop behind it, blurred, under a tint as solid as the opacity setting says.
final class GlassBackdrop: NSView {
    private let blur = NSVisualEffectView()
    private let tint = NSView()
    private var watcher: AnyCancellable?

    override init(frame: NSRect) {
        super.init(frame: frame)
        blur.material = .underWindowBackground
        blur.blendingMode = .behindWindow
        blur.state = .active
        tint.wantsLayer = true
        for v in [blur, tint] { v.frame = bounds; v.autoresizingMask = [.width, .height]; addSubview(v) }
        watcher = Store.shared.$settings.map(\.windowOpacity).removeDuplicates().sink { [weak self] _ in onMain { self?.refresh() } }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refresh), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }
    override func viewDidChangeEffectiveAppearance() { refresh() }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // The window server knows the window only once it is on screen.
        onMain { [weak self] in
            guard let self, let w = self.window else { return }
            self.blur.isHidden = WindowBlur.set(24, on: w)
            self.refresh()
        }
    }

    @objc private func refresh() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let color = NSColor(cgColor: NSColor.windowBackgroundColor.withAlphaComponent(Store.shared.opacity).cgColor)!
            // With the clear blur the window draws the tint itself, so its shadow follows the round corners.
            tint.isHidden = blur.isHidden
            tint.layer?.backgroundColor = color.cgColor
            window?.backgroundColor = blur.isHidden ? color : .clear
        }
    }
}

extension NSWindow {
    /// Makes the window see-through and puts the glass backdrop under `content`.
    func useGlass(content: NSView) {
        isOpaque = false
        titlebarAppearsTransparent = true
        let root = NSView()
        let back = GlassBackdrop()
        for v in [back, content] {
            v.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(v)
            NSLayoutConstraint.activate([
                v.leadingAnchor.constraint(equalTo: root.leadingAnchor), v.trailingAnchor.constraint(equalTo: root.trailingAnchor),
                v.topAnchor.constraint(equalTo: root.topAnchor), v.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            ])
        }
        contentView = root
    }
}

/// A small panel that never takes the keyboard away from the app in use.
final class FloatingPanel: NSPanel {
    var takesKeys = false
    init(content: NSView, level: NSWindow.Level = .statusBar, takesKeys: Bool = false) {
        super.init(contentRect: NSRect(origin: .zero, size: content.fittingSize), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        self.takesKeys = takesKeys
        self.level = level
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        isReleasedWhenClosed = false; hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        contentView = content
    }
    override var canBecomeKey: Bool { takesKeys }
}

/// Short messages under the menu bar icon.
final class Toast {
    static let shared = Toast()
    private var panel: FloatingPanel?
    private var hide: DispatchWorkItem?
    var anchor: () -> NSRect? = { nil }

    func show(_ text: String, symbol: String = "checkmark.circle.fill", isError: Bool = false, action: (() -> Void)? = nil) {
        guard isError || Store.shared.settings.showNotifications else { return }
        close()
        let view = NSHostingView(rootView: ToastView(text: text, symbol: symbol, isError: isError) { [weak self] in self?.close(); action?() })
        let p = FloatingPanel(content: view)
        let size = view.fittingSize
        let screen = NSScreen.underMouse.visibleFrame
        let a = anchor() ?? NSRect(x: screen.maxX - 40, y: screen.maxY, width: 0, height: 0)
        let home = NSScreen.screens.first { $0.frame.intersects(a) }?.visibleFrame ?? screen
        let x = min(max(a.midX - size.width / 2, home.minX + 8), home.maxX - size.width - 8)
        p.setFrame(NSRect(x: x, y: min(a.minY, home.maxY) - size.height - 4, width: size.width, height: size.height), display: true)
        p.orderFrontRegardless()
        panel = p
        let work = DispatchWorkItem { [weak self] in self?.close() }
        hide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (isError ? 6 : 2.5), execute: work)
    }

    func close() { hide?.cancel(); panel?.close(); panel = nil }
}

private struct ToastView: View {
    let text: String, symbol: String, isError: Bool
    let tap: () -> Void
    var body: some View {
        Button(action: tap) {
            Label { Text(text).lineLimit(3).fixedSize(horizontal: false, vertical: true) } icon: {
                Image(systemName: isError ? "exclamationmark.triangle.fill" : symbol).foregroundStyle(isError ? .orange : .green)
            }
            .font(.callout.weight(.medium))
            .padding(.horizontal, 14).padding(.vertical, 10)
            .frame(maxWidth: 340)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
        .padding(10)
        .fixedSize()
    }
}
