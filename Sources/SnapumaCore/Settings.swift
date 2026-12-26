import AppKit
import Carbon.HIToolbox

/// A keyboard shortcut. `modifiers` holds Carbon flags, which is what the system's hotkey call takes.
public struct HotKey: Codable, Equatable, Hashable, Sendable {
    public var keyCode: UInt32
    public var modifiers: UInt32
    public init(keyCode: Int, modifiers: Int) { self.keyCode = UInt32(keyCode); self.modifiers = UInt32(modifiers) }

    public init?(keyCode: UInt16, flags: NSEvent.ModifierFlags) {
        var m = 0
        if flags.contains(.command) { m |= cmdKey }
        if flags.contains(.option) { m |= optionKey }
        if flags.contains(.control) { m |= controlKey }
        if flags.contains(.shift) { m |= shiftKey }
        // Without ⌘ or ⌃ a global shortcut would swallow normal typing. Function keys are fine alone.
        let isFunctionKey = Self.functionKeys[Int(keyCode)] != nil
        guard m & (cmdKey | controlKey) != 0 || isFunctionKey else { return nil }
        self.init(keyCode: Int(keyCode), modifiers: m)
    }

    static let functionKeys: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8",
        kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15",
        kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19",
    ]
    static let namedKeys: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_LeftArrow: "←",
        kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
    ]
    static let ansiKeys: [Int: String] = [
        kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3", kVK_ANSI_4: "4", kVK_ANSI_5: "5", kVK_ANSI_6: "6",
        kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9", kVK_ANSI_Minus: "-", kVK_ANSI_Equal: "=",
        kVK_ANSI_LeftBracket: "[", kVK_ANSI_RightBracket: "]", kVK_ANSI_Semicolon: ";", kVK_ANSI_Quote: "'",
        kVK_ANSI_Comma: ",", kVK_ANSI_Period: ".", kVK_ANSI_Slash: "/", kVK_ANSI_Backslash: "\\", kVK_ANSI_Grave: "`",
    ]

    /// The key's label in the current keyboard layout.
    public var keyName: String {
        let code = Int(keyCode)
        if let n = Self.functionKeys[code] ?? Self.namedKeys[code] ?? Self.ansiKeys[code] { return n }
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "?" }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var dead: UInt32 = 0, length = 0, chars = [UniChar](repeating: 0, count: 4)
        data.withUnsafeBytes { bytes in
            _ = UCKeyTranslate(bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress!, UInt16(keyCode), UInt16(kUCKeyActionDisplay),
                               0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &length, &chars)
        }
        return String(utf16CodeUnits: chars, count: length).uppercased()
    }

    public var display: String {
        let m = Int(modifiers)
        return (m & controlKey != 0 ? "⌃" : "") + (m & optionKey != 0 ? "⌥" : "") + (m & shiftKey != 0 ? "⇧" : "") + (m & cmdKey != 0 ? "⌘" : "") + keyName
    }

    public var eventFlags: NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        let m = Int(modifiers)
        if m & cmdKey != 0 { f.insert(.command) }
        if m & optionKey != 0 { f.insert(.option) }
        if m & controlKey != 0 { f.insert(.control) }
        if m & shiftKey != 0 { f.insert(.shift) }
        return f
    }
}

public enum HotKeyAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case captureArea, captureFrozenArea, captureFullscreen, captureFullscreenDelayed, openLatest, recordVideo
    case capturePrevious, capturePreviousAdd, openClipboard
    case recordPause, recordStop, recordArrow, recordRect, recordFullscreen
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .captureArea: "Capture area"
        case .captureFrozenArea: "Capture frozen area"
        case .captureFullscreen: "Capture fullscreen"
        case .captureFullscreenDelayed: "Fullscreen after a delay"
        case .openLatest: "Open latest image"
        case .recordVideo: "Record video"
        case .capturePrevious: "Capture previous area"
        case .capturePreviousAdd: "Capture and add previous area"
        case .openClipboard: "Open from clipboard"
        case .recordPause: "Record / pause"
        case .recordStop: "Stop"
        case .recordArrow: "Draw arrow"
        case .recordRect: "Draw rectangle"
        case .recordFullscreen: "Fullscreen / windowed mode"
        }
    }
    public static let capture: [HotKeyAction] = [.captureArea, .captureFrozenArea, .captureFullscreen, .captureFullscreenDelayed,
                                                 .openLatest, .recordVideo, .capturePrevious, .capturePreviousAdd, .openClipboard]
    public static let recording: [HotKeyAction] = [.recordPause, .recordStop, .recordArrow, .recordRect, .recordFullscreen]
}

public enum AfterCapture: String, Codable, CaseIterable, Identifiable, Sendable {
    case editor, copy, save
    public var id: String { rawValue }
    public var title: String { ["editor": "Open the editor", "copy": "Copy image to clipboard", "save": "Save to folder"][rawValue]! }
}

public enum VideoFormat: String, Codable, CaseIterable, Identifiable, Sendable {
    case mp4, mov, gif
    public var id: String { rawValue }
    public var title: String { ["mp4": "MPEG-4", "mov": "QuickTime", "gif": "GIF"][rawValue]! }
}

public enum VideoQuality: String, Codable, CaseIterable, Identifiable, Sendable {
    case low, medium, high, photo
    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }
    /// Bits per pixel and frame for the encoder.
    public var bitsPerPixel: Double { ["low": 0.015, "medium": 0.035, "high": 0.07, "photo": 0.15][rawValue]! }
}

public struct Settings: Codable, Equatable {
    public var afterCapture = AfterCapture.editor
    public var copySnaps = true
    public var soundEffects = false
    public var externalEditor = "/System/Applications/Preview.app"

    public var imageFormat = ImageFormat.png
    public var jpegQuality = 0.9
    public var saveFolder = "~/Pictures/Snapuma"
    public var autosave = false
    public var shrinkRetina = false
    public var copyPath = false
    public var filenameTemplate = FilenameTemplate.standard
    public var applyTemplateToOpened = false

    public var videoFormat = VideoFormat.mp4
    public var gifFPS = 10.0
    public var gifQuality = 1.0
    public var autosaveVideo = false
    public var videoFolder = "~/Movies/Snapuma"
    public var recordSystemAudio = false
    public var microphoneID = ""
    public var cameraID = ""
    public var showClicks = true
    public var recordCursor = true
    public var videoQuality = VideoQuality.high
    public var videoFPS = 60

    public var showHints = true
    public var showMagnifier = true
    public var highlightWindow = true
    public var selectPages = true
    public var windowShadow = true
    public var delaySeconds = 10
    public var showNotifications = true
    public var showTooltips = true

    /// How solid the app's windows are: 0.2 is very see-through, 1 is opaque.
    public var windowOpacity = 0.6

    public var tool = ShapeKind.arrow
    public var color = RGBA.palette[0]
    public var size = 4.0
    public var decorated = true
    public var highlightCursor = false
    public var imageShadow = false
    public var fontName = ""

    public var hotKeys: [String: HotKey] = [
        HotKeyAction.captureArea.rawValue: HotKey(keyCode: kVK_ANSI_1, modifiers: cmdKey),
        HotKeyAction.captureFullscreen.rawValue: HotKey(keyCode: kVK_ANSI_2, modifiers: cmdKey),
        HotKeyAction.openLatest.rawValue: HotKey(keyCode: kVK_ANSI_0, modifiers: cmdKey | optionKey),
    ]

    public init() {}

    /// Snaps, and the edits made to them, go to the clipboard by themselves.
    public var copiesSnaps: Bool { copySnaps || afterCapture == .copy }

    /// Reads stored settings. A key that is missing or no longer valid falls back to its default,
    /// so an update never loses the user's other choices.
    public static func load(from data: Data) -> Settings {
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        guard let stored = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let base = try? encoder.encode(Settings()),
              var merged = try? JSONSerialization.jsonObject(with: base) as? [String: Any] else { return Settings() }
        for (key, value) in stored where merged[key] != nil {
            let before = merged[key]
            merged[key] = value
            let ok = (try? JSONSerialization.data(withJSONObject: merged)).flatMap { try? decoder.decode(Settings.self, from: $0) } != nil
            if !ok { merged[key] = before }
        }
        return (try? JSONSerialization.data(withJSONObject: merged)).flatMap { try? decoder.decode(Settings.self, from: $0) } ?? Settings()
    }

    public func hotKey(_ action: HotKeyAction) -> HotKey? { hotKeys[action.rawValue] }

    /// Sets a shortcut and takes it away from any other action that had it.
    public mutating func setHotKey(_ key: HotKey?, for action: HotKeyAction) {
        if let key { for (name, value) in hotKeys where value == key { hotKeys[name] = nil } }
        hotKeys[action.rawValue] = key
    }

    public static func folderURL(_ path: String) -> URL { URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true) }
}
