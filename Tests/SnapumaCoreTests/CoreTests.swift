import AppKit
import Testing
@testable import SnapumaCore

func solid(_ w: Int, _ h: Int, _ c: RGBA = RGBA(1, 1, 1), draw: ((CGContext) -> Void)? = nil) -> CGImage {
    Renderer.makeImage(size: CGSize(width: w, height: h)) { ctx in
        ctx.setFillColor(c.cgColor); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h)); draw?(ctx)
    }!
}
/// Colour of one pixel, counted from the top left.
func pixel(_ i: CGImage, _ x: Int, _ y: Int) -> [Int] {
    var d = [UInt8](repeating: 0, count: 4)
    let c = CGContext(data: &d, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.draw(i, in: CGRect(x: -x, y: y - i.height + 1, width: i.width, height: i.height))
    return d.map(Int.init)
}
func shape(_ k: ShapeKind, _ a: CGPoint, _ b: CGPoint, _ c: RGBA = RGBA(1, 0, 0)) -> Annotation { Annotation(kind: k, color: c, size: 4, start: a, end: b) }

@Suite struct Drawing {
    @Test func rectangleOnlyDrawsItsBorder() {
        var d = Document(base: solid(100, 100), scale: 1)
        d.annotations = [shape(.rect, CGPoint(x: 20, y: 20), CGPoint(x: 80, y: 60))]
        let i = Renderer.flatten(d)
        #expect(pixel(i, 50, 20) == [255, 0, 0, 255])
        #expect(pixel(i, 50, 40) == [255, 255, 255, 255])
        #expect(pixel(i, 50, 80) == [255, 255, 255, 255])
    }
    @Test func filledShapesAndDimming() {
        var d = Document(base: solid(100, 100), scale: 1)
        var r = shape(.rect, CGPoint(x: 20, y: 20), CGPoint(x: 80, y: 60)); r.dimOutside = true
        var e = shape(.ellipse, CGPoint(x: 40, y: 30), CGPoint(x: 60, y: 50), RGBA(0, 0, 1)); e.filled = true
        d.annotations = [r, e]
        let i = Renderer.flatten(d)
        #expect(pixel(i, 50, 40) == [0, 0, 255, 255])
        #expect(pixel(i, 30, 40) == [255, 255, 255, 255])
        #expect(pixel(i, 5, 95)[0] < 130)
    }
    @Test func blurHidesDetailInsideOnly() {
        // 2 px stripes: after blurring no pixel may keep its black or white.
        let stripes = solid(200, 100) { c in
            c.setFillColor(CGColor(gray: 0, alpha: 1))
            for x in stride(from: 0, to: 200, by: 4) { c.fill(CGRect(x: x, y: 0, width: 2, height: 100)) }
        }
        var d = Document(base: stripes, scale: 1)
        d.annotations = [shape(.blur, CGPoint(x: 40, y: 20), CGPoint(x: 160, y: 80))]
        let i = Renderer.flatten(d)
        for x in 60..<64 { let v = pixel(i, x, 50)[0]; #expect(v > 60 && v < 220) }
        #expect(pixel(i, 1, 50)[0] == 0); #expect(pixel(i, 3, 50)[0] == 255)
        #expect(pixel(i, 101, 5)[0] == 0 || pixel(i, 101, 5)[0] == 255)
    }
    @Test func blurAlsoCoversInsertedPictures() {
        var d = Document(base: solid(100, 100), scale: 1)
        var p = shape(.image, .zero, CGPoint(x: 100, y: 100))
        p.image = solid(100, 100) { c in c.setFillColor(CGColor(gray: 0, alpha: 1)); for x in stride(from: 0, to: 100, by: 4) { c.fill(CGRect(x: x, y: 0, width: 2, height: 100)) } }
        d.annotations = [p, shape(.blur, .zero, CGPoint(x: 100, y: 100))]
        let v = pixel(Renderer.flatten(d), 50, 50)[0]
        #expect(v > 60 && v < 220)
    }
    @Test func everyShapeDrawsSomething() {
        for k in [ShapeKind.arrow, .line, .ellipse, .rect, .pen, .text, .bubble] {
            for decorated in [false, true] {
                var d = Document(base: solid(300, 200), scale: 2)
                var a = shape(k, CGPoint(x: 150, y: 60), CGPoint(x: 250, y: 120)); a.text = "Hi"; a.decorated = decorated
                a.points = [a.start, CGPoint(x: 200, y: 100), a.end]
                d.annotations = [a]
                let i = Renderer.flatten(d)
                var red = 0
                for x in stride(from: 0, to: 300, by: 2) { for y in stride(from: 0, to: 200, by: 2) { let p = pixel(i, x, y); if p[0] > 200 && p[1] < 90 { red += 1 } } }
                #expect(red > 20, "\(k) decorated \(decorated)")
            }
        }
    }
    @Test func imageShadowAddsAMargin() {
        var d = Document(base: solid(50, 40), scale: 2); d.imageShadow = true
        let i = Renderer.flatten(d)
        #expect(i.width == 50 + 112 && i.height == 40 + 112)
        #expect(pixel(i, 0, 0)[3] < 20); #expect(pixel(i, 80, 76) == [255, 255, 255, 255])
    }
    @Test func cursorShowsOnlyWhenHighlighted() {
        let c = CapturedCursor(image: solid(10, 10, RGBA(0, 0, 0)), frame: CGRect(x: 40, y: 40, width: 10, height: 10), hotSpot: .zero)
        var d = Document(base: solid(100, 100), scale: 1, cursor: c)
        #expect(pixel(Renderer.flatten(d), 45, 45)[0] == 255)
        d.highlightCursor = true
        #expect(pixel(Renderer.flatten(d), 45, 45)[0] == 0)
    }
}

@Suite struct Editing {
    /// Red only in the top left quarter, so every turn can be told apart.
    var corner: CGImage { solid(100, 60) { $0.setFillColor(RGBA(1, 0, 0).cgColor); $0.fill(CGRect(x: 0, y: 0, width: 20, height: 20)) } }

    @Test func cropMovesDrawingsAndDropsHiddenOnes() {
        var d = Document(base: corner, scale: 1)
        d.annotations = [shape(.line, CGPoint(x: 30, y: 30), CGPoint(x: 50, y: 30)), shape(.line, CGPoint(x: 90, y: 55), CGPoint(x: 98, y: 55))]
        let c = d.cropped(to: CGRect(x: 10, y: 10, width: 50, height: 40))
        #expect(c.size == CGSize(width: 50, height: 40))
        #expect(c.annotations.count == 1 && c.annotations[0].start == CGPoint(x: 20, y: 20))
        #expect(pixel(c.base, 5, 5) == [255, 0, 0, 255]); #expect(pixel(c.base, 12, 5) == [255, 255, 255, 255])
    }
    @Test func cropOutsideAddsTransparentSpace() {
        let c = Document(base: corner, scale: 1).cropped(to: CGRect(x: -10, y: -10, width: 120, height: 80))
        #expect(pixel(c.base, 2, 2)[3] == 0); #expect(pixel(c.base, 12, 12) == [255, 0, 0, 255])
    }
    @Test func rotate() {
        let d = Document(base: corner, scale: 2)
        let r = d.rotated(clockwise: true), l = d.rotated(clockwise: false)
        #expect(r.size == CGSize(width: 60, height: 100) && l.size == r.size && r.scale == 2)
        #expect(pixel(r.base, 55, 5) == [255, 0, 0, 255]); #expect(pixel(l.base, 5, 95) == [255, 0, 0, 255])
        #expect(pixel(r.rotated(clockwise: false).base, 5, 5) == [255, 0, 0, 255])
    }
    @Test func resizeScalesDrawings() {
        var d = Document(base: corner, scale: 1); d.annotations = [shape(.line, CGPoint(x: 10, y: 10), CGPoint(x: 50, y: 30))]
        let r = d.resized(to: CGSize(width: 200, height: 120))
        #expect(r.size == CGSize(width: 200, height: 120) && r.annotations[0].end == CGPoint(x: 100, y: 60) && r.annotations[0].size == 8)
    }
    @Test func pickingAndHandles() {
        let r = shape(.rect, CGPoint(x: 10, y: 10), CGPoint(x: 90, y: 90))
        #expect(Renderer.hit(r, at: CGPoint(x: 10, y: 50), scale: 1, tolerance: 4))
        #expect(!Renderer.hit(r, at: CGPoint(x: 50, y: 50), scale: 1, tolerance: 4))
        #expect(Handle.all(for: r).count == 8 && Handle.all(for: shape(.arrow, .zero, .zero)).count == 2)
        var m = r; Handle.box(1, 1).apply(to: &m, point: CGPoint(x: 50, y: 30), constrain: false)
        #expect(m.box == CGRect(x: 10, y: 10, width: 40, height: 20))
        Handle.box(-1, 0).apply(to: &m, point: CGPoint(x: 70, y: 0), constrain: false)
        #expect(m.box == CGRect(x: 50, y: 10, width: 20, height: 20))
    }
    @Test func constraints() {
        #expect(Geometry.square(from: .zero, to: CGPoint(x: -10, y: 4)) == CGPoint(x: -10, y: 10))
        let p = Geometry.snap45(from: .zero, to: CGPoint(x: 10, y: 1))
        #expect(abs(p.y) < 0.001 && p.x > 10)
        #expect(Geometry.fit(CGSize(width: 200, height: 100), into: CGSize(width: 100, height: 100)) == 0.5)
    }
}

@Suite struct Files {
    @Test func template() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let d = Date(timeIntervalSince1970: 1_769_850_307)
        #expect(FilenameTemplate.expand("Snapuma %W %Y-%m-%d %H-%M-%S", date: d, window: "a/b: c", calendar: cal) == "Snapuma a-b- c 2026-01-31 09-05-07")
        #expect(FilenameTemplate.expand("%y %R %T 100%% %q", date: d, calendar: cal, random: { "abcde" }) == "26 abcde png 100% %q")
        #expect(FilenameTemplate.expand("Snapuma %W %Y", date: d, calendar: cal) == "Snapuma 2026")
        #expect(FilenameTemplate.sanitize("..") == "Snapuma")
        #expect(FilenameTemplate.sanitize(String(repeating: "é", count: 300)).utf8.count <= 200)
    }
    @Test func freeName() {
        let taken: Set = ["a.png", "a 2.png"]
        #expect(FilenameTemplate.freeURL(folder: URL(fileURLWithPath: "/x"), name: "a", ext: "png") { taken.contains($0.lastPathComponent) }.lastPathComponent == "a 3.png")
    }
    @Test func encodeKeepsRetinaAndShrinks() throws {
        let i = solid(200, 100)
        let p = try #require(ImageEncoder.encode(i, scale: 2, format: .png, quality: 1))
        let back = try #require(ImageEncoder.decode(p.data))
        #expect(back.scale == 2 && back.image.width == 200)
        let s = try #require(ImageEncoder.encode(i, scale: 2, format: .jpeg, quality: 0.8, shrinkTo1x: true))
        let small = try #require(ImageEncoder.decode(s.data))
        #expect(small.image.width == 100 && small.scale == 1 && s.fileExtension == "jpg")
    }
    @Test func jpegPutsTransparencyOnWhite() throws {
        let clear = Renderer.makeImage(size: CGSize(width: 20, height: 20)) { _ in }!
        let j = try #require(ImageEncoder.encode(clear, scale: 1, format: .jpeg, quality: 1))
        #expect(pixel(try #require(ImageEncoder.decode(j.data)).image, 5, 5)[0] > 250)
    }
}

@Suite struct ClickTargetTests {
    let bar = CGRect(x: 0, y: 0, width: 1920, height: 30)
    let browser = CGRect(x: 100, y: 100, width: 1000, height: 800), page = CGRect(x: 100, y: 220, width: 1000, height: 680)
    func at(_ x: Double, _ y: Double, _ windows: [CGRect], _ pages: [[CGRect]]) -> ClickTarget {
        Geometry.target(at: CGPoint(x: x, y: y), windows: windows, pages: pages, menuBar: bar)
    }
    @Test func browserWindow() {
        #expect(at(500, 500, [browser], [[page]]) == .page(0, page))
        #expect(at(500, 150, [browser], [[page]]) == .window(0))
        #expect(at(500, 500, [browser], [[]]) == .window(0))
        #expect(at(500, 500, [browser], []) == .window(0))
        // Beside the developer tools, each part counts for itself, and nothing reaches over the window's edge.
        let left = CGRect(x: 100, y: 220, width: 600, height: 900), tools = CGRect(x: 700, y: 220, width: 400, height: 680)
        #expect(at(800, 500, [browser], [[left, tools]]) == .page(0, tools))
        #expect(at(200, 500, [browser], [[left, tools]]) == .page(0, CGRect(x: 100, y: 220, width: 600, height: 680)))
        // A page that fills its window is the window.
        #expect(at(500, 500, [browser], [[browser]]) == .window(0))
    }
    @Test func frontWindowWins() {
        let front = CGRect(x: 400, y: 400, width: 300, height: 300)
        #expect(at(500, 500, [front, browser], [[], [page]]) == .window(0))
        #expect(at(200, 500, [front, browser], [[], [page]]) == .page(1, page))
    }
    @Test func screen() {
        #expect(at(50, 1000, [browser], [[page]]) == .screen)
        #expect(at(500, 10, [browser], [[page]]) == .screen)
        #expect(at(500, 10, [CGRect(x: 400, y: 0, width: 200, height: 30)], [[]]) == .screen)
        // A full screen window covers the place of the menu bar.
        #expect(at(500, 0, [CGRect(x: 0, y: 0, width: 1920, height: 1080)], [[]]) == .window(0))
    }
}

@Suite struct SettingsTests {
    @Test func defaults() {
        let s = Settings()
        #expect(s.hotKey(.captureArea)?.display == "⌘1" && s.hotKey(.captureFullscreen)?.display == "⌘2" && s.hotKey(.openLatest)?.display == "⌥⌘0")
        #expect(s.windowOpacity == 0.6 && s.copySnaps && s.selectPages)
    }
    @Test func roundTripAndRepair() throws {
        var s = Settings(); s.jpegQuality = 0.4; s.setHotKey(nil, for: .openLatest)
        #expect(Settings.load(from: try JSONEncoder().encode(s)) == s)
        let broken = Data(#"{"jpegQuality":0.3,"imageFormat":"bogus","unknown":1}"#.utf8)
        let r = Settings.load(from: broken)
        #expect(r.jpegQuality == 0.3 && r.imageFormat == .png && r.copySnaps)
        #expect(Settings.load(from: Data("nonsense".utf8)) == Settings())
    }
    @Test func shortcutBelongsToOneAction() {
        var s = Settings(); s.setHotKey(s.hotKey(.captureArea), for: .recordVideo)
        #expect(s.hotKey(.captureArea) == nil && s.hotKey(.recordVideo)?.display == "⌘1")
        #expect(HotKey(keyCode: 18, flags: [.shift]) == nil && HotKey(keyCode: 122, flags: []) != nil)
    }
}
