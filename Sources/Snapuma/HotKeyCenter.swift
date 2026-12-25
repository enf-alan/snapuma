import Carbon.HIToolbox
import Combine
import SnapumaCore

/// Registers the global shortcuts and keeps them in step with the settings.
final class HotKeyCenter: ObservableObject {
    static let shared = HotKeyCenter()
    var handler: (HotKeyAction) -> Void = { _ in }
    /// Shortcuts that macOS refused, usually because another app holds them.
    @Published private(set) var failed: Set<HotKeyAction> = []

    private var refs: [EventHotKeyRef] = []
    private var actions: [UInt32: HotKeyAction] = [:]
    private var watcher: AnyCancellable?
    private var suspended = false

    func start() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            if let action = HotKeyCenter.shared.actions[id.id] { DispatchQueue.main.async { HotKeyCenter.shared.handler(action) } }
            return noErr
        }, 1, &spec, nil, nil)
        watcher = Store.shared.$settings.map(\.hotKeys).removeDuplicates().sink { [weak self] in self?.register($0) }
    }

    /// While the user types a new shortcut, the old ones must not fire.
    func suspend(_ on: Bool) {
        suspended = on
        register(Store.shared.settings.hotKeys)
    }

    private func register(_ keys: [String: HotKey]) {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []; actions = [:]
        var bad: Set<HotKeyAction> = []
        guard !suspended else { return }
        for (i, action) in HotKeyAction.allCases.enumerated() {
            guard let key = keys[action.rawValue] else { continue }
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: OSType(0x534E_5055), id: UInt32(i + 1)) // "SNPU"
            if RegisterEventHotKey(key.keyCode, key.modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr, let ref {
                refs.append(ref); actions[UInt32(i + 1)] = action
            } else { bad.insert(action) }
        }
        failed = bad
    }
}
