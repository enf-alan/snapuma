import AppKit
import Sparkle

/// Looks for a new release once a day, downloads it and installs it while nobody is using Snapuma.
final class Updater: NSObject, SPUUpdaterDelegate, ObservableObject {
    static let shared = Updater()
    private lazy var controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
    private var install: (() -> Void)?
    private var timer: Timer?
    private var quietChecks = 0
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
        quietChecks = 0
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.installIfUnused() }
        return true
    }
    /// Waits until Snapuma has had no window, selection or recording open for three checks in a row.
    /// The rest of the Mac may be busy: the restart takes a second and opens nothing.
    private func installIfUnused() {
        quietChecks = AppController.shared.isBusy ? 0 : quietChecks + 1
        guard let install, quietChecks >= 3 else { return }
        timer?.invalidate(); timer = nil; self.install = nil
        install()
    }
}
