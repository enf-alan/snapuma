import AppKit
import ServiceManagement
import SnapumaCore
import SwiftUI

final class PreferencesWindow: NSWindowController, NSWindowDelegate {
    private static var current: PreferencesWindow?
    static func show(activate: Bool = true, tab: String = "general") {
        if current == nil { current = PreferencesWindow(tab) }
        guard let w = current?.window else { return }
        if activate { NSApp.comeForward(); w.makeKeyAndOrderFront(nil) } else { w.orderBack(nil) }
    }
    static var window: NSWindow? { current?.window }
    private init(_ tab: String) {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 600), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init(window: w)
        w.title = "Snapuma Settings"; w.isReleasedWhenClosed = false; w.delegate = self
        w.collectionBehavior = [.moveToActiveSpace]
        w.useGlass(content: NSHostingView(rootView: PreferencesView(tab: tab)))
        w.setContentSize(NSSize(width: 620, height: 600))
        w.center()
    }
    required init?(coder: NSCoder) { fatalError() }
    func windowWillClose(_ n: Notification) { HotKeyCenter.shared.suspend(false); Self.current = nil }
}

private struct PreferencesView: View {
    @LocalState var tab: String
    private let tabs = [("general", "General"), ("files", "Files"), ("capture", "Interface"), ("keys", "Hotkeys"), ("video", "Video")]
    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) { ForEach(tabs, id: \.0) { Text($0.1).tag($0.0) } }.pickerStyle(.segmented).labelsHidden().padding(.horizontal, 20).padding(.top, 8)
            Group {
                switch tab {
                case "files": FilesTab()
                case "capture": InterfaceTab()
                case "keys": HotKeysTab()
                case "video": VideoTab()
                default: GeneralTab()
                }
            }
            .formStyle(.grouped).scrollContentBackground(.hidden)
        }
        .frame(width: 620, height: 560)
    }
}

private struct GeneralTab: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var updater = Updater.shared
    @LocalState private var login = SMAppService.mainApp.status == .enabled
    @LocalState private var loginError = ""
    @LocalState private var confirm = false
    private var editorName: String { FileManager.default.displayName(atPath: store.settings.externalEditor).replacingOccurrences(of: ".app", with: "") }

    var body: some View {
        Form {
            Section {
                Picker("After a snap", selection: $store.settings.afterCapture) { ForEach(AfterCapture.allCases) { Text($0.title).tag($0) } }
                Toggle("Copy every snap to the clipboard", isOn: Binding(get: { store.settings.copySnaps || store.settings.afterCapture == .copy }, set: { store.settings.copySnaps = $0 }))
                    .disabled(store.settings.afterCapture == .copy)
                Toggle("Sound effects", isOn: $store.settings.soundEffects)
                LabeledContent("External editor") { Text(editorName); Button("Choose…", action: chooseEditor) }
            }
            Section {
                Toggle("Launch at login", isOn: Binding(get: { login }, set: setLogin))
                if !loginError.isEmpty { Text(loginError).font(.caption).foregroundStyle(.red) }
            }
            Section("Updates") {
                Toggle("Install updates automatically", isOn: Binding(get: { updater.automatic }, set: { updater.automatic = $0 }))
                LabeledContent("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development")") { Button("Check Now") { updater.check() } }
                if let d = updater.lastCheck { Text("Last check \(d.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.secondary).help(d.formatted()) }
            }
            Section {
                LabeledContent("Reset") { Button("Reset All Settings…") { confirm = true } }
            }
        }
        .confirmationDialog("Reset all settings?", isPresented: $confirm) {
            Button("Reset", role: .destructive) { store.settings = Settings() }
        } message: { Text("All shortcuts, the save folder, the file name template, colors and the window opacity go back to their defaults. Your pictures stay.") }
    }
    private func setLogin(_ on: Bool) {
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; loginError = "" } catch { loginError = error.localizedDescription }
        login = SMAppService.mainApp.status == .enabled
    }
    private func chooseEditor() {
        let p = NSOpenPanel(); p.allowedContentTypes = [.application]; p.directoryURL = URL(fileURLWithPath: "/Applications")
        if p.runModal() == .OK, let u = p.url { store.settings.externalEditor = u.path }
    }
}

private struct FolderRow: View {
    let title: String
    @Binding var path: String
    var body: some View {
        LabeledContent(title) {
            Text(path).lineLimit(1).truncationMode(.middle).help(path)
            Button("Choose…") {
                let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
                if p.runModal() == .OK, let u = p.url { path = (u.path as NSString).abbreviatingWithTildeInPath }
            }
        }
    }
}

private struct FilesTab: View {
    @ObservedObject var store = Store.shared
    var body: some View {
        Form {
            Section("Images") {
                Picker("File format", selection: $store.settings.imageFormat) { ForEach(ImageFormat.allCases) { Text($0.title).tag($0) } }
                LabeledContent("JPEG quality") { Slider(value: $store.settings.jpegQuality, in: 0.1...1).frame(width: 200); Text("\(Int(store.settings.jpegQuality * 100))%").monospacedDigit().frame(width: 42, alignment: .trailing) }
                FolderRow(title: "Save folder", path: $store.settings.saveFolder)
                Toggle("Autosave every snap", isOn: $store.settings.autosave)
                Toggle("Shrink Retina snaps to normal size", isOn: $store.settings.shrinkRetina)
                Toggle("Also copy a file with the image", isOn: $store.settings.copyPath)
            }
            Section("File name") {
                TextField("Template", text: $store.settings.filenameTemplate)
                LabeledContent("Example") { Text(FilenameTemplate.expand(store.settings.filenameTemplate, window: "Safari", type: store.settings.imageFormat.rawValue)).textSelection(.enabled) }
                Text("%Y year, %y short year, %m month, %d day, %H hour, %M minutes, %S seconds, %W window title, %R 5 random characters, %T file type").font(.caption).foregroundStyle(.secondary)
                Toggle("Apply to opened files", isOn: $store.settings.applyTemplateToOpened)
            }
        }
    }
}

private struct InterfaceTab: View {
    @ObservedObject var store = Store.shared
    @LocalState private var pagesAllowed = BrowserPages.allowed
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    private let fonts = NSFontManager.shared.availableFontFamilies
    var body: some View {
        Form {
            Section("Windows") { OpacitySlider() }
            Section("Area selection") {
                Toggle("Show hints", isOn: $store.settings.showHints)
                Toggle("Show magnifier", isOn: $store.settings.showMagnifier)
                Toggle("Highlight window under the pointer", isOn: $store.settings.highlightWindow)
                Toggle(isOn: $store.settings.selectPages) {
                    Text("Select only the page in browsers")
                    if !pagesAllowed { Text("Needs the Accessibility permission. Snapuma reads only where the page is, not what is on it.") }
                }
                if store.settings.selectPages && !pagesAllowed {
                    LabeledContent("Accessibility permission") { Button("Allow…") { BrowserPages.request() } }
                }
                Toggle("Add shadow to window snaps", isOn: $store.settings.windowShadow)
                Stepper("Delayed snaps wait \(store.settings.delaySeconds) s", value: $store.settings.delaySeconds, in: 1...60)
            }
            Section("Editor") {
                Toggle("Show tooltips", isOn: $store.settings.showTooltips)
                Toggle("Show messages under the menu bar", isOn: $store.settings.showNotifications)
                Picker("Text font", selection: $store.settings.fontName) {
                    Text("System").tag("")
                    ForEach(fonts, id: \.self) { f in Text(f).tag(NSFontManager.shared.font(withFamily: f, traits: [], weight: 9, size: 12)?.fontName ?? f) }
                }
            }
        }
        // The switch in System Settings may be turned at any time.
        .onReceive(tick) { _ in if pagesAllowed != BrowserPages.allowed { pagesAllowed.toggle() } }
    }
}

private struct VideoTab: View {
    @ObservedObject var store = Store.shared
    var body: some View {
        Form {
            Section("Files") {
                Picker("File format", selection: $store.settings.videoFormat) { ForEach(VideoFormat.allCases) { Text($0.title).tag($0) } }
                LabeledContent("GIF frames per second") { Slider(value: $store.settings.gifFPS, in: 5...30, step: 1).frame(width: 200); Text("\(Int(store.settings.gifFPS))").monospacedDigit().frame(width: 42, alignment: .trailing) }
                LabeledContent("GIF size") { Slider(value: $store.settings.gifQuality, in: 0.25...1).frame(width: 200); Text("\(Int(store.settings.gifQuality * 100))%").monospacedDigit().frame(width: 42, alignment: .trailing) }
                Toggle("Autosave every recording", isOn: $store.settings.autosaveVideo)
                FolderRow(title: "Save folder", path: $store.settings.videoFolder)
            }
            Section("Recording") { RecordSettings() }
        }
    }
}

private struct HotKeysTab: View {
    @ObservedObject var center = HotKeyCenter.shared
    var body: some View {
        Form {
            Section { ForEach(HotKeyAction.capture) { row($0) } } footer: { Text("Click a shortcut, then press the new keys together with ⌘ or ⌃.").font(.caption).foregroundStyle(.secondary) }
            Section("While recording") { ForEach(HotKeyAction.recording) { row($0) } }
        }
    }
    private func row(_ a: HotKeyAction) -> some View {
        LabeledContent {
            HotKeyField(action: a)
        } label: {
            Text(a.title)
            if center.failed.contains(a) { Text("Another app uses this shortcut").foregroundStyle(.red) }
        }
    }
}

private struct HotKeyField: View {
    let action: HotKeyAction
    @ObservedObject var store = Store.shared
    @LocalState private var recording = false
    @LocalState private var monitor: Any?
    var body: some View {
        HStack(spacing: 6) {
            Button { recording ? stop() : start() } label: { Text(recording ? "Press keys…" : store.settings.hotKey(action)?.display ?? "Not set").frame(width: 110) }
                .foregroundStyle(store.settings.hotKey(action) == nil && !recording ? .secondary : .primary)
            Button { store.settings.setHotKey(nil, for: action) } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.plain).foregroundStyle(.secondary).tip("Remove shortcut").opacity(store.settings.hotKey(action) == nil ? 0 : 1)
        }
        .onDisappear(perform: stop)
    }
    private func start() {
        recording = true
        HotKeyCenter.shared.suspend(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { e in
            if e.type == .leftMouseDown { stop(); return e }
            if e.keyCode == 53 { stop(); return nil }
            guard let k = HotKey(keyCode: e.keyCode, flags: e.modifierFlags) else { NSSound.beep(); return nil }
            store.settings.setHotKey(k, for: action)
            stop()
            return nil
        }
    }
    private func stop() {
        guard recording else { return }
        recording = false
        monitor.map(NSEvent.removeMonitor); monitor = nil
        HotKeyCenter.shared.suspend(false)
    }
}

/// Explains the one permission Snapuma needs and closes once it is there.
final class PermissionWindow: NSWindowController {
    private static var current: PermissionWindow?
    private var timer: Timer?
    static func show(activate: Bool = true) {
        if current == nil { current = PermissionWindow() }
        if activate { NSApp.comeForward(); current?.window?.makeKeyAndOrderFront(nil) } else { current?.window?.orderBack(nil) }
    }
    static var window: NSWindow? { current?.window }
    private init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 340), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init(window: w)
        w.title = "Welcome to Snapuma"; w.titleVisibility = .hidden; w.isReleasedWhenClosed = false
        w.useGlass(content: NSHostingView(rootView: PermissionView()))
        w.setContentSize(NSSize(width: 440, height: 340)); w.center()
    }
    required init?(coder: NSCoder) { fatalError() }
}

private struct PermissionView: View {
    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 84, height: 84)
            Text("Allow Screen Recording").font(.title2.weight(.semibold))
            Text("macOS needs your OK before Snapuma can take pictures of the screen. Turn Snapuma on in System Settings, then reopen it.").multilineTextAlignment(.center).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Open System Settings") {
                    // Asking once makes Snapuma appear in the list.
                    CGRequestScreenCaptureAccess()
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                }.buttonStyle(.glassProminent)
                Button("Reopen Snapuma") {
                    let c = NSWorkspace.OpenConfiguration(); c.createsNewApplicationInstance = true
                    NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: c) { _, _ in onMain { NSApp.terminate(nil) } }
                }.buttonStyle(.glass)
            }
            .controlSize(.large)
        }
        .padding(28).frame(width: 440, height: 340)
    }
}
