#if DEBUG
import AppKit
import MarkdownCore
import NovrinKit

/// `NOVRIN_DEMO=1`: everything in a temporary folder of its own. Nothing real is shown or touched.
@MainActor enum Demo {
    private(set) static var root = ""
    /// What would have been opened in another app.
    static var opened: [URL] = []
    static func desk() -> Desk? {
        let e = ProcessInfo.processInfo.environment, test = SelfTest.folder?.path
        guard e["NOVRIN_DEMO"] != nil || e["NOVRIN_SNAPSHOT"] != nil || e["NOVRIN_DATA"] != nil || test != nil else { return nil }
        root = test ?? e["NOVRIN_DATA"] ?? FileManager.default.temporaryDirectory.path + "/novrin-markdown-demo-\(getpid())"
        try! FileManager.default.createDirectory(atPath: root + "/trash", withIntermediateDirectories: true)
        let bin = root + "/trash/", data = AppFolder(url: URL(fileURLWithPath: root + "/data"))
        var keeper = Keeper(earlier: data.file("Earlier versions"))
        keeper.trash = { try FileManager.default.moveItem(at: $0, to: URL(fileURLWithPath: bin + UUID().uuidString.prefix(4) + " " + $0.lastPathComponent)) }
        let d = Desk(folder: data, isReal: false, keeper: keeper)
        d.board = NSPasteboard(name: .init("org.novrin.markdown.demo.\(getpid())"))
        d.openOutside = { opened.append($0) }; d.showInFinder = { opened.append($0) }
        return d
    }
    /// Only ever the folder made above.
    static func cleanUp() { if SelfTest.folder == nil, root.contains("/novrin-markdown-demo-") { try? FileManager.default.removeItem(atPath: root) } }

    static let text = """
    # The garden year

    The society looks after **forty-two gardens** along the river. This year *three new ones* were added, and the old well was repaired. The rules are on [our page](https://example.org/rules), the plan is in [Plan](Plan.md).

    > It was a dry spring and a wet summer. The apples did well, the potatoes did not.

    ## What was done

    - [x] The paths were laid with new gravel
    - [x] The shed got a roof
    - [ ] Every garden gets a number

    1. Plant the hedge along the road
    2. Buy a second handcart
       - with two wheels
    3. Ask the town about the water[^1]

    ## What it cost

    | What               | Planned | Spent |
    | :----------------- | ------: | ----: |
    | Seeds and plants   |     340 |   312 |
    | Repair of the well |     900 |   955 |
    | Tools              |     150 |   148 |

    ![The hills behind the river](hills.png)

    ## For the ones who count

    ```swift
    // Rain of one week, in millimetres
    let rain = [4, 0, 12, 3, 0, 0, 7]
    print("Together: \\(rain.reduce(0, +))")
    ```

    Struck out is ~~what we no longer do~~, and `watering at noon` is one of these things.

    [^1]: The town answers on the first Monday of each month.

    """
    /// A folder with invented texts.
    static func files() -> URL {
        let f = URL(fileURLWithPath: root + "/Garden", isDirectory: true)
        try! FileManager.default.createDirectory(at: f.appendingPathComponent("Letters"), withIntermediateDirectories: true)
        for (n, t) in ["Garden year.md": text, "Plan.md": "# Plan\n\n## Spring\n\nSow, dig and paint the fence.\n\n## Autumn\n\nRake the leaves. Back to [the year](Garden%20year.md#what-was-done).\n", "Ideas.md": "# Ideas\n\n- A bench by the river\n- A box for old books\n", "Letters/To the town.md": "# To the town\n\nDear ladies and gentlemen,\n\nthe river takes a little of our garden every year.\n", "Letters/To the school.txt": "The children may pick the apples by the fence.\n"] { try! t.write(to: f.appendingPathComponent(n), atomically: true, encoding: .utf8) }
        try! picture().write(to: f.appendingPathComponent("hills.png"))
        return f
    }
    /// A drawn picture of hills and a sun.
    static func picture() -> Data {
        let c = CGContext(data: nil, width: 640, height: 260, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(srgbRed: 0.75, green: 0.88, blue: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 640, height: 260))
        c.setFillColor(CGColor(srgbRed: 1, green: 0.85, blue: 0.3, alpha: 1)); c.fillEllipse(in: CGRect(x: 470, y: 160, width: 70, height: 70))
        c.setFillColor(CGColor(srgbRed: 0.4, green: 0.65, blue: 0.4, alpha: 1)); c.fillEllipse(in: CGRect(x: -80, y: -240, width: 520, height: 360))
        c.setFillColor(CGColor(srgbRed: 0.3, green: 0.55, blue: 0.35, alpha: 1)); c.fillEllipse(in: CGRect(x: 260, y: -290, width: 520, height: 380))
        return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
    }
    static func long(_ bytes: Int) -> String {
        var s = "# A long text\n\n", n = 0
        while s.utf8.count < bytes {
            n += 1
            s += "## Part \(n)\n\nThe river comes down from the *hills* and turns twice before it reaches the **town**, and on both banks there are [gardens](Plan.md) that belong to nobody and are looked after by `everybody`.\n\n- one thing\n- another thing with a longer line that says a little more\n\n"
            if n % 5 == 0 { s += "| What | Number |\n| --- | ---: |\n| Trees | \(n) |\n\n```swift\nlet n = \(n)\n```\n\n" }
        }
        return s
    }
}

/// `NOVRIN_SNAPSHOT=out.png` draws the window with invented texts into a file and quits, without showing it.
/// `NOVRIN_SCENE`: `start`, `both`, `write`, `page`, `focus`, `find`, `outline`, `search`, `problem`, `web`, `export`, `looks`, `table`. `NOVRIN_SIZE`: `1240x800` or `smallest`. `NOVRIN_LOOK`: `light` or `dark`.
@MainActor enum Snapshot {
    static func runIfAsked(_ app: AppDelegate) -> Bool {
        let e = ProcessInfo.processInfo.environment
        guard let path = e["NOVRIN_SNAPSHOT"] else { return false }
        Task {
            let w = app.window!, m = app.model!, scene = e["NOVRIN_SCENE"] ?? "both"
            w.setFrameAutosaveName("")
            let size = e["NOVRIN_SIZE"] == "smallest" ? [w.contentMinSize.width, w.contentMinSize.height] : (e["NOVRIN_SIZE"] ?? "1240x800").split(separator: "x").compactMap { Double($0) }
            if size.count == 2 { w.setContentSize(NSSize(width: size[0], height: size[1])) }
            w.alphaValue = 0
            w.ignoresMouseEvents = true
            w.orderFrontRegardless()
            m.set { $0.look = e["NOVRIN_LOOK"] == "dark" ? .dark : .light; $0.mode = .both; if let s = e["NOVRIN_STYLE"] { $0.style = s } }
            let f = Demo.files()
            if scene == "start" { m.set { $0.recent = [f.path + "/Garden year.md", f.path + "/Plan.md"] } } else {
                m.openFolder(f)
                await m.open([f.appendingPathComponent("Plan.md"), f.appendingPathComponent("Garden year.md")])
            }
            try? await Task.sleep(for: .seconds(0.6))
            if let d = m.current {
                await d.page.caughtUp()
                switch scene {
                case "write": m.set { $0.mode = .write; $0.side = .outline }
                case "page": m.set { $0.mode = .page; $0.showsSide = false }
                case "focus": m.set { $0.mode = .write; $0.focus = .sentence; $0.isTypewriter = true; $0.showsSide = false; $0.letter = .serif; $0.size = 19 }; d.editor.setSelectedRange(NSRange(location: d.text.range(of: "added").location, length: 0))
                case "find": m.find.words = "the"; m.find.with = "a"; m.find.isOpen = true; await m.findAll()
                case "outline": m.set { $0.side = .outline }; if let h = d.headings.last { m.go(to: h, in: d) }
                case "search": m.set { $0.side = .search }; m.searchWords = "river"
                case "problem": d.say("“Garden year.md” was changed by another program", "You have changes, too. Which text do you want to go on with? The other one is kept in Earlier Versions.", kind: .warning, actions: [.init(title: "Read Again") {}, .init(title: "Save Mine Over It") {}, .init(title: "Save As…") {}])
                case "web": m.follow("https://example.org/rules", from: d)
                case "export": m.sheet = .export
                case "looks": m.sheet = .looks
                case "table": d.editor.showPlace({ let r = d.text.range(of: "Tools"); return r.location..<r.location }())
                default: break
                }
            }
            try? await Task.sleep(for: .seconds(1.2))
            write(w.attachedSheet ?? w, to: path)
            m.docs.forEach { $0.gone() }
            Demo.cleanUp()
            exit(0)
        }
        return true
    }
    static func write(_ window: NSWindow, to path: String) {
        guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
#endif
