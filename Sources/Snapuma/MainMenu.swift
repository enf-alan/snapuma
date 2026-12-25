import AppKit

enum MainMenu {
    static func make() -> NSMenu {
        let bar = NSMenu()
        func menu(_ title: String, _ items: [NSMenuItem]) { let i = NSMenuItem(), m = NSMenu(title: title); m.items = items; i.submenu = m; bar.addItem(i) }
        func item(_ t: String, _ a: Selector, _ key: String = "", _ flags: NSEvent.ModifierFlags = .command, target: AnyObject? = nil, tag: Int = 0) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: key); i.keyEquivalentModifierMask = flags; i.target = target; i.tag = tag
            return i
        }
        // ⌃S saves too, for hands used to other systems.
        let controlS = item("Save…", #selector(EditorWindow.saveImage(_:)), "s", .control)
        controlS.isHidden = true; controlS.allowsKeyEquivalentWhenHidden = true
        let line = { NSMenuItem.separator() }, app = AppController.shared
        typealias E = EditorWindow
        menu("Snapuma", [
            item("About Snapuma", #selector(NSApplication.orderFrontStandardAboutPanel(_:))), item("Check for Updates…", #selector(AppController.checkUpdates), target: app), line(),
            item("Settings…", #selector(AppController.preferences), ",", target: app), line(),
            item("Hide Snapuma", #selector(NSApplication.hide(_:)), "h"), item("Quit Snapuma", #selector(NSApplication.terminate(_:)), "q"),
        ])
        menu("File", [
            item("Open…", #selector(AppController.openPanel), "o", target: app), item("Close", #selector(NSWindow.performClose(_:)), "w"), line(),
            item("Save…", #selector(E.saveImage(_:)), "s"), controlS, item("Open in External Editor", #selector(E.openExternal(_:)), "e"), line(),
            item("Print…", #selector(E.printImage(_:)), "p"),
        ])
        menu("Edit", [
            item("Undo", #selector(E.undoEdit(_:)), "z"), item("Redo", #selector(E.redoEdit(_:)), "z", [.command, .shift]), line(),
            // Text fields answer to these first; otherwise the ones below act on the picture.
            item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"), item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSText.selectAll(_:)), "a"), line(),
            item("Copy and Close Editor", #selector(E.copyAndClose(_:)), "c", [.command, .option]), item("Remove All Drawings", #selector(E.wipe(_:))),
        ])
        menu("View", [
            item("Zoom In", #selector(E.zoomIn(_:)), "="), item("Zoom Out", #selector(E.zoomOut(_:)), "-"),
            item("Original Size", #selector(E.zoomOriginal(_:)), "0"), item("Fit", #selector(E.zoomFit(_:)), "0", [.command, .shift]), line(),
            item("Show or Hide Tools", #selector(E.toggleTools(_:)), "h", .control),
        ])
        menu("Tools", EditorTool.allCases.enumerated().map { item($1.title, #selector(E.pickTool(_:)), "\($0 + 1)", tag: $0) } + [
            item("Crop", #selector(E.startCrop(_:))), line(),
            item("Add Screenshot", #selector(E.addScreenshot(_:)), "+", [.command, .shift]), item("Insert Image…", #selector(E.insertImage(_:)), "=", [.command, .option]),
            item("Add Previous Area", #selector(E.addPrevious(_:)), "r", [.command, .option]), line(),
            item("Rotate Clockwise", #selector(E.rotateRight(_:)), "\u{F703}", [.command, .option]), item("Rotate Counterclockwise", #selector(E.rotateLeft(_:)), "\u{F702}", [.command, .option]), line(),
            item("Thinner and Smaller", #selector(E.thinner(_:)), "["), item("Thicker and Larger", #selector(E.thicker(_:)), "]"),
        ])
        menu("Window", [item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"), item("Zoom", #selector(NSWindow.performZoom(_:)))])
        return bar
    }
}

// ⌘C and ⌘V on the picture itself; a text field in front handles them before they get here.
extension CanvasView {
    @objc func copy(_ s: Any?) { NSApp.sendAction(#selector(EditorWindow.copyImage(_:)), to: nil, from: s) }
    @objc func paste(_ s: Any?) { NSApp.sendAction(#selector(EditorWindow.pasteImage(_:)), to: nil, from: s) }
}
