#if DEBUG
import AVFoundation
import AppKit
import SnapumaCore
import SwiftUI

/// Development only: opens a window behind all others without taking the keyboard, so it can be photographed quietly.
/// Usage: SNAPUMA_DEMO=editor|crop|settings:<tab>|permission|video|selftest|uitest|pages SNAPUMA_IMAGE=<png or folder>
enum Demo {
    static func run() -> Bool {
        let env = ProcessInfo.processInfo.environment
        if let b = env["SNAPUMA_BOARD"] { Clipboard.board = NSPasteboard(name: .init(b)) }
        guard let what = env["SNAPUMA_DEMO"] else { return false }
        if what == "selftest" { Task { @MainActor in await selfTest(URL(fileURLWithPath: env["SNAPUMA_IMAGE"]!)) }; return true }
        if what == "pages" { Task { @MainActor in await pageTest(URL(fileURLWithPath: env["SNAPUMA_IMAGE"]!)) }; return true }
        if what == "uitest" { Task { @MainActor in await uiTest(env["SNAPUMA_IMAGE"]!) }; return true }
        if what.hasPrefix("settings") { PreferencesWindow.show(activate: false, tab: what.components(separatedBy: ":").last!); return true }
        if what == "permission" { PermissionWindow.show(activate: false); return true }
        if what == "video", let p = env["SNAPUMA_IMAGE"] { VideoWindow.show(URL(fileURLWithPath: p), name: "Snapuma demo", activate: false); return true }
        guard let p = env["SNAPUMA_IMAGE"], let d = try? Data(contentsOf: URL(fileURLWithPath: p)), let r = ImageEncoder.decode(d) else { return true }
        var doc = Document(base: r.image, scale: 2)
        let w = doc.size.width, h = doc.size.height
        func add(_ k: ShapeKind, _ c: Int, _ a: (Double, Double), _ b: (Double, Double), _ change: (inout Annotation) -> Void = { _ in }) {
            var s = Annotation(kind: k, color: RGBA.palette[c], size: 5, start: CGPoint(x: a.0 * w, y: a.1 * h), end: CGPoint(x: b.0 * w, y: b.1 * h))
            s.decorated = true; change(&s); doc.annotations.append(s)
        }
        add(.blur, 0, (0.41, 0.42), (0.73, 0.52))
        add(.rect, 0, (0.15, 0.34), (0.52, 0.435))
        add(.bubble, 1, (0.72, 0.7), (0.56, 0.52)) { $0.text = "Blurred" }
        add(.arrow, 2, (0.3, 0.75), (0.24, 0.53))
        add(.ellipse, 6, (0.75, 0.12), (0.93, 0.28))
        add(.pen, 7, (0, 0), (0, 0)) { a in a.highlighter = true; a.points = (0...20).map { CGPoint(x: (0.16 + Double($0) * 0.012) * w, y: 0.47 * h) } }
        let m = EditorModel(doc: doc, name: "Snapuma demo")
        EditorWindow.show(m, activate: false)
        if env["SNAPUMA_FRONT"] != nil {
            // Our own colorful window behind the editor shows the glass without showing anyone's desktop.
            let f = EditorWindow.open[0].window!.frame.insetBy(dx: -30, dy: -30)
            let back = NSWindow(contentRect: f, styleMask: [.borderless], backing: .buffered, defer: false)
            back.isReleasedWhenClosed = false
            back.contentView = NSHostingView(rootView: ZStack {
                AngularGradient(colors: [.orange, .pink, .purple, .blue, .teal, .green, .yellow, .orange], center: .center)
                VStack(spacing: 14) { ForEach(0..<26, id: \.self) { _ in Text("Text behind the window 0123456789 Text behind the window 0123456789").font(.system(size: 20, weight: .bold)).lineLimit(1).fixedSize() } }
            })
            back.level = .floating; EditorWindow.open[0].window!.level = .floating
            back.orderFrontRegardless(); EditorWindow.open[0].window!.orderFrontRegardless()
            back.order(.below, relativeTo: EditorWindow.open[0].window!.windowNumber)
            print("frame \(Int(f.minX)),\(Int(NSScreen.main!.frame.height - f.maxY)),\(Int(f.width)),\(Int(f.height))"); fflush(stdout)
        }
        if what == "crop" { m.cropRect = CGRect(x: w * 0.15, y: h * 0.2, width: w * 0.6, height: h * 0.55) }
        else { m.selected = doc.annotations[1].id }
        return true
    }

    /// Takes real pictures and a short recording without showing anything, and prints what came out.
    @MainActor static func selfTest(_ dir: URL) async {
        func say(_ s: String) { print(s); fflush(stdout) }
        do {
            let screen = NSScreen.main!, id = screen.displayID
            let t = Date()
            let full = try await Capture.display(id)
            say("display \(full.image.width)x\(full.image.height) @\(full.scale) in \(Int(Date().timeIntervalSince(t) * 1000)) ms")
            let area = Area(displayID: id, rect: CGRect(x: 101, y: 57, width: 333, height: 201))
            let part = try await Capture.area(area)
            // The area must be exactly the matching part of the full picture.
            let cut = full.image.cropping(to: CGRect(x: 101 * full.scale, y: 57 * full.scale, width: 333 * full.scale, height: 201 * full.scale))!
            say("area \(part.image.width)x\(part.image.height), differs from the full picture by \(difference(part.image, cut))")
            say("cursor \(Capture.cursor(on: .underMouse).map { "\($0.frame) hot \($0.hotSpot)" } ?? "none")")
            if let w = Capture.windowsOnScreen().first(where: { $0.frame.width > 300 }) {
                for shadow in [true, false] { let s = try await Capture.window(w.id, shadow: shadow); say("window \(w.frame.size) shadow \(shadow): \(s.image.width)x\(s.image.height) @\(s.scale)") }
            }
            var s = Settings(); s.recordSystemAudio = true; s.videoFPS = 30
            let e = RecordEngine()
            try await e.start(area: Area(displayID: id, rect: CGRect(x: 100, y: 100, width: 401, height: 301)), keep: [], settings: s)
            try await Task.sleep(for: .seconds(2)); e.setPaused(true)
            try await Task.sleep(for: .seconds(1.5)); e.setPaused(false)
            try await Task.sleep(for: .seconds(1))
            let movie = try await e.stop()
            say("movie \(try await describe(movie)) (expected about 3 s)")
            for f in VideoFormat.allCases {
                let out = dir.appendingPathComponent("clip.\(f.rawValue)")
                try await VideoExport.export(movie, range: CMTimeRange(start: CMTime(seconds: 0.5, preferredTimescale: 600), duration: CMTime(seconds: 1.5, preferredTimescale: 600)), format: f, gifFPS: 10, gifScale: 1, pointScale: e.scale, to: out)
                if f == .gif, let src = CGImageSourceCreateWithURL(out as CFURL, nil) { let i = CGImageSourceCreateImageAtIndex(src, 0, nil)!; say("gif \(CGImageSourceGetCount(src)) frames \(i.width)x\(i.height)") }
                else { say("\(f) \(try await describe(out)) (expected 1.5 s)") }
            }
            // Closing an unsaved recording asks first and names it.
            VideoWindow.show(movie, name: "My recording", activate: false)
            try await Task.sleep(for: .milliseconds(700))
            if let w = NSApp.windows.first(where: { $0.windowController is VideoWindow }) {
                func texts(_ v: NSView) -> [String] { ((v as? NSTextField).map { [$0.stringValue] } ?? []) + v.subviews.flatMap(texts) }
                func press(_ title: String, _ v: NSView) { if let b = v as? NSButton, b.title == title { b.performClick(nil) } else { v.subviews.forEach { press(title, $0) } } }
                w.performClose(nil); try await Task.sleep(for: .milliseconds(500))
                say("close asks: \(w.attachedSheet.map { texts($0.contentView!).filter { !$0.isEmpty }.joined(separator: " | ") } ?? "FAILED, nothing")")
                if let s = w.attachedSheet { press("Cancel", s.contentView!) }; try await Task.sleep(for: .milliseconds(500))
                say("after Cancel still open: \(w.isVisible && w.attachedSheet == nil)")
                w.performClose(nil); try await Task.sleep(for: .milliseconds(500))
                if let s = w.attachedSheet { press("Delete", s.contentView!) }; try await Task.sleep(for: .milliseconds(500))
                say("after Delete closed: \(!w.isVisible)")
            } else { say("FAILED no video window") }
        } catch { say("FAILED \(error)") }
        NSApp.terminate(nil)
    }
    /// Takes the pages of browser windows that show "Snapuma test page", and of no others.
    @MainActor static func pageTest(_ dir: URL) async {
        let t = Date(), all = Capture.windowsOnScreen(), windows = all.filter { $0.title.contains("Snapuma test page") }
        guard BrowserPages.allowed else { print("no Accessibility permission"); return NSApp.terminate(nil) }
        let pages: [CGWindowID: [CGRect]] = await withCheckedContinuation { c in BrowserPages.find(in: all) { c.resume(returning: $0) } }
        print("\(windows.count) test windows, \(Int(Date().timeIntervalSince(t) * 1000)) ms")
        for w in windows {
            let c = CGPoint(x: w.frame.midX, y: w.frame.midY)
            print("in front: \(all.first { $0.frame.contains(c) }?.id == w.id), window \(w.id) \(w.frame) pages \(pages[w.id] ?? [])")
            for (n, p) in (pages[w.id] ?? []).enumerated() {
                guard let s = try? await Capture.part(p.intersection(w.frame).offsetBy(dx: -w.frame.minX, dy: -w.frame.minY), of: w.id), let e = ImageEncoder.encode(s.image, scale: s.scale, format: .png, quality: 1) else { print("FAILED"); continue }
                try? e.data.write(to: dir.appendingPathComponent("page-\(w.id)-\(n).png")); print("picture \(s.image.width)x\(s.image.height)")
            }
        }
        fflush(stdout); NSApp.terminate(nil)
    }
    /// Uses the editor with events sent inside the app, so the real mouse and keyboard stay free.
    @MainActor static func uiTest(_ image: String) async {
        var failures = 0
        func check(_ ok: Bool, _ what: String) { print(ok ? "ok   \(what)" : "FAIL \(what)"); fflush(stdout); if !ok { failures += 1 } }
        let saved = Store.shared.settings
        Store.shared.settings = Settings()
        let r = ImageEncoder.decode(try! Data(contentsOf: URL(fileURLWithPath: image)))!
        let m = EditorModel(doc: Document(base: r.image, scale: 2), name: "test")
        EditorWindow.show(m, activate: false)
        let c = EditorWindow.open[0], w = c.window!, canvas = c.canvas
        try? await Task.sleep(for: .milliseconds(600))
        func settle() async { try? await Task.sleep(for: .milliseconds(60)) }
        func mouse(_ t: NSEvent.EventType, _ p: CGPoint, _ f: NSEvent.ModifierFlags, clicks: Int = 1) {
            let v = canvas.convert(canvas.toView(p), to: nil)
            let e = NSEvent.mouseEvent(with: t, location: v, modifierFlags: f, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
            // A window in the background swallows the first click, so the canvas gets the event directly.
            switch t { case .leftMouseDown: canvas.mouseDown(with: e); case .leftMouseDragged: canvas.mouseDragged(with: e); default: canvas.mouseUp(with: e) }
        }
        func drag(_ a: CGPoint, _ b: CGPoint, _ f: NSEvent.ModifierFlags = []) async {
            mouse(.leftMouseDown, a, f)
            for i in 1...6 { mouse(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * Double(i) / 6, y: a.y + (b.y - a.y) * Double(i) / 6), f) }
            mouse(.leftMouseUp, b, f); await settle()
        }
        func key(_ code: UInt16, _ s: String, _ f: NSEvent.ModifierFlags = []) async {
            for t in [NSEvent.EventType.keyDown, .keyUp] { w.sendEvent(NSEvent.keyEvent(with: t, location: .zero, modifierFlags: f, timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code)!) }
            await settle()
        }
        let P = { (x: Double, y: Double) in CGPoint(x: x, y: y) }
        var last: Annotation? { m.doc.annotations.last }
        let near = { (a: CGPoint, b: CGPoint) in hypot(a.x - b.x, a.y - b.y) < 3 }

        for p in [P(10, 10), P(800, 500), P(1590, 990)] {
            let v = canvas.convert(canvas.toView(p), to: nil), hit = w.contentView!.superview!.hitTest(v)
            check(hit === canvas, "a click at \(p) reaches the canvas (\(hit.map { "\(type(of: $0))" } ?? "nothing"))")
        }
        await key(0, "a"); await drag(P(100, 100), P(300, 200))
        check(last?.kind == .arrow && near(last!.start, P(100, 100)) && near(last!.end, P(300, 200)), "A and drag draws an arrow")
        await drag(P(500, 100), P(700, 110), .shift); check(abs(last!.end.y - 100) < 1, "⇧ keeps the arrow level")
        await drag(P(500, 200), P(700, 260), .command); check(near(last!.end, P(500, 200)), "⌘ draws the arrow from its head")
        await key(15, "r"); await drag(P(800, 100), P(1000, 180)); check(last?.kind == .rect && !last!.filled, "R draws a rectangle")
        await drag(P(1100, 100), P(1200, 140), .shift); check(abs(last!.box.width - last!.box.height) < 1, "⇧ makes it square")
        await drag(P(1300, 100), P(1400, 200), .command); check(last!.filled, "⌘ fills it")
        await drag(P(800, 300), P(1000, 400), .option); check(last!.dimOutside, "⌥ darkens the outside")
        await key(31, "o"); await drag(P(100, 300), P(200, 400)); check(last?.kind == .ellipse, "O draws an ellipse")
        await key(37, "l"); await drag(P(100, 450), P(300, 450)); check(last?.kind == .line, "L draws a line")
        await key(35, "p"); await drag(P(100, 500), P(300, 520)); check(last?.kind == .pen && last!.points.count > 4, "P draws freely")
        await drag(P(100, 560), P(300, 560), .command); check(last!.highlighter, "⌘ makes it a highlighter")
        await key(11, "b"); await drag(P(400, 500), P(600, 600)); check(last?.kind == .blur, "B blurs")
        let count = m.doc.annotations.count
        check(count == 12, "twelve shapes are there (\(count))")
        await key(0, "a"); mouse(.leftMouseDown, P(1500, 900), []); mouse(.leftMouseUp, P(1500, 900), []); await settle()
        check(m.doc.annotations.count == count, "a click without a drag adds nothing")

        // Text.
        await key(17, "t"); mouse(.leftMouseDown, P(700, 700), []); mouse(.leftMouseUp, P(700, 700), []); await settle()
        let tv = w.firstResponder as? NSTextView
        check(tv != nil, "T and a click opens a text field")
        tv?.insertText("Hello b", replacementRange: NSRange(location: NSNotFound, length: 0)); await settle()
        check(last?.text == "Hello b", "typing goes into the text, not to the tools")
        mouse(.leftMouseDown, P(1500, 900), []); mouse(.leftMouseUp, P(1500, 900), []); await settle()
        check(m.editingText == nil && m.selection?.text == "Hello b" && m.doc.annotations.count == count + 1, "a click outside finishes the text")
        await key(53, "\u{1b}"); mouse(.leftMouseDown, P(720, 700), [], clicks: 2); mouse(.leftMouseUp, P(720, 700), [], clicks: 2); await settle()
        check(m.editingText != nil, "a double click edits it again"); canvas.commitText(); await settle()
        m.selected = nil; mouse(.leftMouseDown, P(1500, 950), []); mouse(.leftMouseUp, P(1500, 950), []); await settle(); canvas.commitText(); await settle()
        check(m.doc.annotations.count == count + 1, "an empty text disappears")
        await key(45, "n"); await drag(P(900, 800), P(1100, 700)); (w.firstResponder as? NSTextView)?.insertText("Here", replacementRange: NSRange(location: NSNotFound, length: 0)); await settle(); canvas.commitText(); await settle()
        check(last?.kind == .bubble && last?.text == "Here", "N draws a text with an arrow")

        // Selecting, moving, resizing, deleting, undo.
        await key(0, "a"); m.selected = nil; await drag(P(800, 140), P(850, 190))
        check(m.selection?.kind == .rect && near(m.selection!.box.origin, P(850, 150)), "dragging a border moves the rectangle")
        await drag(P(1050, 230), P(1100, 300)); check(abs(m.selection!.box.maxX - 1100) < 3 && abs(m.selection!.box.maxY - 300) < 3, "a corner resizes it")
        m.setColor(RGBA.palette[1]); check(m.selection?.color == RGBA.palette[1], "a new color applies to the selected shape")
        let n = m.doc.annotations.count
        await key(51, "\u{7f}"); check(m.doc.annotations.count == n - 1, "⌫ deletes the selected shape")
        c.undoEdit(nil); check(m.doc.annotations.count == n, "undo brings it back")
        c.undoEdit(nil); check(m.doc.annotations.first { $0.kind == .rect }?.color == RGBA.palette[0], "undo restores the color")
        if let r = m.doc.annotations.first(where: { $0.kind == .rect }) { m.selected = r.id; Store.shared.settings.color = RGBA.palette[4]; check(m.color == r.color, "the toolbar shows the selected shape's color") }
        c.undoEdit(nil); check(abs(m.doc.annotations.first { $0.kind == .rect }!.box.maxX - 1050) < 3, "undo restores the size")
        c.redoEdit(nil); check(abs(m.doc.annotations.first { $0.kind == .rect }!.box.maxX - 1100) < 3, "redo repeats it")

        // Whole picture.
        await key(8, "c"); check(m.cropRect != nil, "C starts cropping")
        await drag(P(200, 100), P(1000, 700)); await key(36, "\r")
        check(m.doc.size == CGSize(width: 800, height: 600), "drag and ↩ crop to \(m.doc.size)")
        c.rotateRight(nil); check(m.doc.size == CGSize(width: 600, height: 800), "rotate"); c.undoEdit(nil)
        m.resize(to: CGSize(width: 400, height: 300)); check(m.doc.size == CGSize(width: 400, height: 300), "resize"); c.undoEdit(nil); c.undoEdit(nil)
        check(m.doc.size == CGSize(width: 1600, height: 1000), "undo restores the whole picture")
        m.insert(r.image, scale: 1); check(m.selection?.kind == .image && m.selection!.box.width <= 1600, "a second picture can be inserted"); await key(51, "\u{7f}")

        // Copy, on a private clipboard.
        let board = NSPasteboard(name: .init("snapuma-test")); Clipboard.copy(Renderer.flatten(m.doc), scale: 2, to: board)
        let back = Clipboard.image(from: board); check(back?.0.width == 1600 && back?.1 == 2, "copy and paste keep size and Retina scale"); board.releaseGlobally()
        let e = m.encoded(format: .jpeg, quality: 0.5, shrink: true); check(e.flatMap { ImageEncoder.decode($0.data) }?.image.width == 800, "saving with shrink halves the size")
        c.zoomOriginal(nil); await settle(); check(abs(canvas.zoom - 0.5) < 0.001, "original size"); c.zoomIn(nil); await settle(); check(canvas.zoom > 0.6, "zoom in"); c.zoomFit(nil)
        w.performClose(nil); await settle(); check(EditorWindow.open.isEmpty && Latest.model === m, "closing keeps the picture for Open Latest")

        // Saving closes the editor, a failed save does not.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("snapuma-uitest-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        EditorWindow.show(m, activate: false)
        let c2 = EditorWindow.open[0]
        c2.write(to: folder.appendingPathComponent("missing/a.png"), SaveOptions(model: m)); try? await Task.sleep(for: .milliseconds(400))
        check(EditorWindow.open.count == 1 && c2.window!.isVisible && c2.window!.attachedSheet != nil, "a failed save says so and keeps the editor")
        if let s = c2.window!.attachedSheet { c2.window!.endSheet(s) }; try? await Task.sleep(for: .milliseconds(400))
        let file = folder.appendingPathComponent("saved.png")
        c2.write(to: file, SaveOptions(model: m)); await settle()
        check(EditorWindow.open.isEmpty && !c2.window!.isVisible && (try? Data(contentsOf: file)).flatMap(ImageEncoder.decode)?.image.width == 1600, "saving writes the file and closes the editor")
        check(Latest.model === m && m.name == "saved" && !m.isEdited, "Open Latest still has the saved picture")
        try? FileManager.default.removeItem(at: folder)

        // Every snap is copied, on a private clipboard.
        let own = NSPasteboard(name: .init("snapuma-snaps")); own.clearContents(); Clipboard.board = own
        let shot = Shot(image: r.image, scale: 2), half = Shot(image: r.image.cropping(to: CGRect(x: 0, y: 0, width: 300, height: 200))!, scale: 2)
        func wait() async { try? await Task.sleep(for: .milliseconds(900)) }
        func closeAll() { EditorWindow.open.forEach { $0.close() } }
        Store.shared.settings.copySnaps = true
        AppController.shared.deliver(shot); await wait(); check(EditorWindow.open.count == 1 && Clipboard.image()?.0.width == 1600, "a snap opens the editor and is on the clipboard")
        AppController.shared.deliver(shot); AppController.shared.deliver(half); await wait(); check(Clipboard.image()?.0.width == 300, "of two quick snaps the newer one stays")
        AppController.shared.deliver(shot); own.clearContents(); own.setString("mine", forType: .string); await wait(); check(own.string(forType: .string) == "mine", "a copy made meanwhile is not overwritten")
        Store.shared.settings.copySnaps = false
        AppController.shared.deliver(shot); await wait(); check(own.string(forType: .string) == "mine", "switched off, the clipboard is left alone")
        closeAll()

        // Edits are copied when the editor is left.
        Store.shared.settings.copySnaps = true
        func pixel(_ p: CGPoint) -> [UInt8] {
            guard let i = Clipboard.image()?.0 else { return [] }
            var d = [UInt8](repeating: 0, count: 4)
            CGContext(data: &d, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                .draw(i, in: CGRect(x: -p.x, y: p.y + 1 - Double(i.height), width: Double(i.width), height: Double(i.height)))
            return d
        }
        func box(_ x: Double, _ c: Int) -> Annotation { var a = Annotation(kind: .rect, color: RGBA.palette[c], size: 5, start: P(x, 100), end: P(x + 200, 300)); a.filled = true; return a }
        func leave(_ e: EditorWindow) { e.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification)) }
        AppController.shared.deliver(shot); await wait()
        var e1 = EditorWindow.open[0]; let plain = pixel(P(200, 200))
        e1.model.change { $0.annotations.append(box(100, 0)) }; e1.close()
        let red = pixel(P(200, 200)); check(!red.isEmpty && red != plain, "draw, close and paste at once gives the drawing")
        await wait(); check(pixel(P(200, 200)) == red, "and it is still there later")
        own.clearContents(); own.setString("mine", forType: .string)
        EditorWindow.show(e1.model, activate: false); EditorWindow.open[0].close(); await wait()
        check(own.string(forType: .string) == "mine", "closing without new edits leaves the clipboard alone")

        AppController.shared.deliver(shot); await wait(); e1 = EditorWindow.open[0]
        e1.model.change { $0.annotations.append(box(100, 0)) }; leave(e1)
        check(pixel(P(200, 200)) == red && EditorWindow.open.count == 1 && e1.model.isEdited, "leaving the window copies too and keeps it open")
        e1.undoEdit(nil); leave(e1); check(pixel(P(200, 200)) == plain, "an undo after that is copied as well")
        e1.model.change { $0.annotations.append(box(100, 0)) }
        AppController.shared.deliver(half); await wait()
        check(Clipboard.image()?.0.width == 300 && EditorWindow.open.contains { $0 === e1 }, "a new snap wins over waiting edits, and the edited window stays")
        leave(e1); await wait(); check(Clipboard.image()?.0.width == 300, "the older window does not take the clipboard back")
        closeAll()

        AppController.shared.deliver(shot); await wait(); e1 = EditorWindow.open[0]
        var t = Annotation(kind: .text, color: RGBA.palette[0], size: 20, start: P(100, 100), end: P(100, 100)); t.text = ""
        e1.model.begin(); e1.model.live { $0.annotations.append(t) }; e1.model.editingText = t.id; await settle()
        (e1.window!.firstResponder as? NSTextView)?.insertText("MMMM", replacementRange: NSRange(location: NSNotFound, length: 0)); await settle()
        let before = own.changeCount; e1.close()
        check(e1.model.doc.annotations.first?.text == "MMMM" && own.changeCount != before && Clipboard.image()?.0.width == 1600, "closing while typing keeps and copies the text")

        Store.shared.settings.copyPath = true
        AppController.shared.deliver(shot); await wait(); e1 = EditorWindow.open[0]
        e1.model.change { $0.annotations.append(box(100, 0)) }; e1.close()
        let link = own.string(forType: .fileURL).flatMap(URL.init(string:)); check(link.map { FileManager.default.fileExists(atPath: $0.path) } == true, "the file comes along when that is switched on")
        Store.shared.settings.copyPath = false

        Store.shared.settings.copySnaps = false; own.clearContents(); own.setString("mine", forType: .string)
        AppController.shared.deliver(shot); await wait(); e1 = EditorWindow.open[0]
        e1.model.change { $0.annotations.append(box(100, 0)) }; leave(e1); e1.close(); await wait()
        check(own.string(forType: .string) == "mine", "switched off, edits do not touch the clipboard")
        own.releaseGlobally(); Clipboard.board = .general
        Store.shared.settings = saved
        print(failures == 0 ? "ALL OK" : "\(failures) FAILED"); fflush(stdout); NSApp.terminate(nil)
    }
    static func describe(_ u: URL) async throws -> String {
        let a = AVURLAsset(url: u), v = try await a.loadTracks(withMediaType: .video), s = try await v[0].load(.naturalSize)
        return "\(Int(s.width))x\(Int(s.height)), \(String(format: "%.2f", try await a.load(.duration).seconds)) s, sound tracks \(try await a.loadTracks(withMediaType: .audio).count)"
    }
    /// Mean difference per channel, 0…255.
    static func difference(_ a: CGImage, _ b: CGImage) -> Int {
        func bytes(_ i: CGImage) -> [UInt8] {
            var d = [UInt8](repeating: 0, count: a.width * a.height * 4)
            CGContext(data: &d, width: a.width, height: a.height, bitsPerComponent: 8, bytesPerRow: a.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                .draw(i, in: CGRect(x: 0, y: 0, width: a.width, height: a.height))
            return d
        }
        return zip(bytes(a), bytes(b)).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) } / (a.width * a.height * 4)
    }
}
#endif
