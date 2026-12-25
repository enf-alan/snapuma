import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.delegate = AppController.shared
app.run()
