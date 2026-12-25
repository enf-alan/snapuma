import AppKit
import Sparkle

/// Looks for a new release once a day, downloads it and installs it while Snapuma is idle.
final class Updater: NSObject, SPUUpdaterDelegate, ObservableObject {
    static let shared = Updater()
    private lazy var controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
    private var install: (() -> Void)?
    private var timer: Timer?
    private var available: Bool { Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil }

    func start() { if available { controller.startUpdater() } }
    func check() {
        guard available else { return Toast.shared.show("Updates work only in the installed app", isError: true) }
        NSApp.comeForward(); controller.checkForUpdates(nil)
    }

    var automatic: Bool {
        get { available && controller.updater.automaticallyChecksForUpdates && controller.updater.automaticallyDownloadsUpdates }
        set {
            objectWillChange.send()
            controller.updater.automaticallyChecksForUpdates = newValue
            controller.updater.automaticallyDownloadsUpdates = newValue
        }
    }
    var lastCheck: Date? { available ? controller.updater.lastUpdateCheckDate : nil }

    func updater(_ u: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock block: @escaping () -> Void) -> Bool {
        // A menu bar app is hardly ever quit, so waiting for that would mean never updating.
        install = block
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.installIfIdle() }
        return true
    }
    private func installIfIdle() {
        let quiet = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        guard let install, !AppController.shared.isBusy, quiet > 20 else { return }
        timer?.invalidate(); timer = nil; self.install = nil
        install()
    }
}
