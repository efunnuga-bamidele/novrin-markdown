#if DEBUG
import AppKit
import MarkdownCore
import PDFKit

/// `NOVRIN_SELFTEST=<empty folder>` drives the app through its own keys, menu, page and files, with invented texts in that folder.
/// Nothing is shown, and the real files, Trash and clipboard are not touched. Exit code 0 when everything was right.
/// `NOVRIN_PARTS=writing,tables` runs only these parts. `NOVRIN_CRASH=1` works on something and is killed.
@MainActor enum SelfTest {
    static let folder = ProcessInfo.processInfo.environment["NOVRIN_SELFTEST"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    private static var bad = 0, checks = 0

    static func runIfAsked(_ app: AppDelegate) -> Bool {
        guard let folder else { return false }
        if ProcessInfo.processInfo.environment["NOVRIN_CRASH"] != nil { Task { await crash(app) }; return true }
        Task { try? await Task.sleep(for: .seconds(100)); say("done in time", false); exit(1) }
        Task {
            await run(app, folder)
            print(bad == 0 ? "ok   all \(checks) checks" : "BAD  \(bad) of \(checks) wrong")
            exit(bad == 0 ? 0 : 1)
        }
        return true
    }
    private static func say(_ what: String, _ ok: Bool, _ more: @autoclosure () -> String = "") { checks += 1; if !ok { bad += 1 }; print(ok ? "ok  " : "BAD ", what, ok ? "" : more()); fflush(stdout); if bad == 10 { print("BAD  stopped after ten"); exit(1) } }
    private static func expect(_ what: String, within seconds: Double = 8, _ check: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while !check(), Date() < end { try? await Task.sleep(for: .milliseconds(20)) }
        say(what, check())
    }
    private static func rest(_ s: Double = 0.02) async { try? await Task.sleep(for: .seconds(s)) }

    /// As the keyboard: the menu first with ⌘, then the window.
    private static func press(_ code: UInt16, _ text: String, _ flags: NSEvent.ModifierFlags = [], in w: NSWindow) async {
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
                                 characters: text, charactersIgnoringModifiers: flags.contains(.shift) ? text.uppercased() : text, isARepeat: false, keyCode: code)!
        if flags.contains(.command) { if !w.performKeyEquivalent(with: e), NSApp.mainMenu?.performKeyEquivalent(with: e) != true { w.sendEvent(e) } } else { w.sendEvent(e) }
        await rest(0.005)
    }

    private static func crash(_ app: AppDelegate) async {
        app.model.desk.saveDelay = 0.2
        let f = folder!.appendingPathComponent("crash.md")
        try! "Before\n".write(to: f, atomically: true, encoding: .utf8)
        await app.model.open([f])
        let d = app.model.current!
        d.editor.insertText("Written before the crash. ", replacementRange: NSRange(location: 0, length: 0))
        let n = app.model.newTab()
        n.editor.insertText("Never saved anywhere", replacementRange: NSRange(location: 0, length: 0))
        while !d.isSafe || !n.isSafe { await rest() }
        kill(getpid(), SIGKILL)
    }

    @MainActor private final class Weak { weak var doc: Doc?; weak var view: Editor? }
    /// Apart, so that nothing in the test itself holds on to it.
    private static func openAndClose(_ m: MarkdownModel, _ w: Weak) async {
        let d = m.newTab()
        await rest(0.3)
        d.editor.insertText("to be closed", replacementRange: NSRange(location: 0, length: 0))
        w.doc = d; w.view = d.editor
        await m.close(d)
    }

    /// `NOVRIN_PARTS=speed`: how long keys take in long texts and with a large folder. Only numbers, no verdict: a busy Mac is slower.
    private static func speed(_ app: AppDelegate, _ files: URL) async {
        let m = app.model!, w = app.window!
        func measure(_ name: String, _ d: Doc, _ places: [Int]) async {
            var all: [Double] = [], longest = 0.0
            // How long the main thread does not answer, whatever holds it up
            let watch = Task { var last = Date(); while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(1)); let n = Date(); longest = max(longest, n.timeIntervalSince(last)); last = n } }
            for p in places {
                let at = d.text.paragraphRange(for: NSRange(location: p, length: 0)).location
                d.editor.showPlace(at..<at)
                await rest(0.4)
                longest = 0
                for c in "Words written here. " { let t = Date(); await pressNow(String(c), w); w.displayIfNeeded(); CATransaction.flush(); all.append(Date().timeIntervalSince(t) * 1_000); await rest(0.01) }
                await press(36, "\r", in: w)
            }
            await rest(0.6)
            watch.cancel()
            all.sort()
            print(String(format: "%@: middle %.1f ms, one in twenty over %.1f ms, longest %.1f ms; the window stood still for at most %.0f ms", name, all[all.count / 2], all[all.count * 95 / 100], all.last!, longest * 1_000)); fflush(stdout)
        }
        func open(_ n: String, _ s: String) async -> Doc? {
            let u = files.appendingPathComponent(n)
            try! s.write(to: u, atomically: true, encoding: .utf8)
            let t = Date()
            await m.open([u])
            let shown = Date().timeIntervalSince(t)
            guard let d = m.current else { return nil }
            await d.caughtUp()
            let read = Date().timeIntervalSince(t)
            await d.page.caughtUp()
            await rest(0.5)
            w.makeFirstResponder(d.editor)
            print(String(format: "%@ opened in %.2f s, coloured after %.2f s, preview after %.2f s", n, shown, read, Date().timeIntervalSince(t) - 0.5)); fflush(stdout)
            return d
        }
        let only = ProcessInfo.processInfo.environment["NOVRIN_SPEED"] ?? ""
        if only.isEmpty, let d = await open("small.md", Demo.text) { await measure("small", d, [40, 700]) }
        for (n, s) in [("5 MB.md", Demo.long(5_000_000)), ("line 100 KB.md", String(repeating: "word and more ", count: 7_000)), ("one block 2 MB.md", String(repeating: "- a point in one long list with **some** words\n", count: 42_000)), ("20,000 notes.md", (0..<20_000).map { "Text \($0)[^n\($0)].\n\n[^n\($0)]: Note \($0)\n\n" }.joined()), ("code 1 MB.md", "```swift\n" + String(repeating: "let number = 12 // a remark\n", count: 37_000) + "```\n")] where only.isEmpty || only.split(separator: "|").contains(where: { n.hasPrefix($0) }) {
            guard let d = await open(n, s) else { continue }
            let k = d.storage.length
            await measure(n, d, [100, k / 2, k - 50])
            m.set { $0.mode = .write }
            await measure(n + ", only the text", d, [k / 2])
            m.set { $0.mode = .both }
        }
        // 10,000 files
        guard only.isEmpty || only == "files" else { return }
        let big = files.appendingPathComponent("big")
        for a in 0..<100 { let f = big.appendingPathComponent("part \(a)"); try! FileManager.default.createDirectory(at: f, withIntermediateDirectories: true); for b in 0..<100 { FileManager.default.createFile(atPath: f.path + "/text \(b).md", contents: Data("# Text \(a) \(b)\n\nThe river and the garden.\n".utf8)) } }
        var t = Date()
        m.openFolder(big)
        while m.folder == nil { await rest(0.005) }
        print(String(format: "10,000 files listed in %.2f s", Date().timeIntervalSince(t)))
        await rest(0.5)
        if m.docs.isEmpty { m.newTab().editor.insertText(Demo.text, replacementRange: NSRange(location: 0, length: 0)) }
        if let d = m.docs.first { m.currentID = d.id; await rest(0.3); w.makeFirstResponder(d.editor); await measure("small, with 10,000 files beside it", d, [40]) }
        t = Date(); m.set { $0.side = .search }; m.searchWords = "99 99"
        while m.found == nil || m.isSearching { await rest(0.005) }
        print(String(format: "all searched in %.2f s, %d places", Date().timeIntervalSince(t), m.found!.hits.count)); fflush(stdout)
    }
    private static func pressNow(_ s: String, _ w: NSWindow) async {
        w.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: 0)!)
    }

    private static func run(_ app: AppDelegate, _ root: URL) async {
        let w = app.window!, m = app.model!, files = root.appendingPathComponent("files", isDirectory: true)
        try! FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        let parts = ProcessInfo.processInfo.environment["NOVRIN_PARTS"]?.split(separator: ",").map(String.init)
        w.setFrameAutosaveName("")
        w.setContentSize(NSSize(width: 1200, height: 760))
        w.alphaValue = 0
        w.ignoresMouseEvents = true
        w.orderFrontRegardless()
        m.desk.saveDelay = 0.3
        // Unsaved work is not asked about, but noted
        var asked = 0, answer = MarkdownModel.Answer.drop
        m.ask = { _ in asked += 1; return answer }

        func command(_ x: Command) { app.command(x.item()) }
        func type(_ s: String) async { for c in s { await press(0, String(c), in: w) } }
        func tab(_ back: Bool = false) async { await press(48, back ? "\u{19}" : "\t", back ? .shift : [], in: w) }
        func enter() async { await press(36, "\r", in: w) }
        /// A new tab with a text in it.
        func start(_ s: String = "", at place: Int? = nil) async -> Doc {
            let d = m.newTab()
            await expectQuiet { d.editor.window === w }
            w.makeFirstResponder(d.editor)
            if !s.isEmpty { d.editor.insertText(s, replacementRange: NSRange(location: 0, length: 0)) }
            if let place { d.editor.setSelectedRange(NSRange(location: place, length: 0)) }
            return d
        }
        func expectQuiet(_ c: () -> Bool) async { let end = Date().addingTimeInterval(8); while !c(), Date() < end { await rest() } }
        func pick(_ d: Doc, _ s: String) { d.editor.setSelectedRange(d.text.range(of: s)) }
        func file(_ n: String, _ s: Data) -> URL { let u = files.appendingPathComponent(n); try! s.write(to: u); return u }
        func bytes(_ u: URL) -> Data { (try? Data(contentsOf: u)) ?? Data() }
        func part(_ n: String, _ f: @MainActor () async -> Void) async {
            guard parts?.contains(n) ?? true else { return }
            let t = Date()
            await f()
            print("--  \(n), \(Int(Date().timeIntervalSince(t))) s")
            answer = .drop
            for d in m.docs { await m.close(d) }
            m.sheet = nil; m.closeFind(); m.notices = []
            m.set { $0 = Kept() }
            if !m.docs.isEmpty { say("everything is closed again", false) }
        }

        say("nothing real is touched", m.desk.folder.file("x").path.hasPrefix(root.path) && m.desk.board != .general && !m.desk.isReal)
        say("the window cannot get too small", w.contentMinSize.width >= 900 && w.contentMinSize.height >= 560)
        say("nothing is open at first", m.docs.isEmpty && !Command.save.isPossible(m) && !Command.bold.isPossible(m))

        if parts == ["speed"] { await speed(app, files); return }

        await part("writing") {
            command(.newTab)
            await expect("a new text opens") { m.current?.editor.window === w }
            guard let d = m.current else { return }
            w.makeFirstResponder(d.editor)
            await type("Hello wold")
            for _ in 0..<3 { await press(51, "\u{7f}", in: w) }
            await type("orld")
            say("keys write, and ⌫ takes away", d.text == "Hello world", d.text as String)
            await press(6, "z", .command, in: w)
            say("⌘Z takes typing back", d.text != "Hello world")
            await press(6, "z", [.command, .shift], in: w)
            say("⇧⌘Z does it again", d.text == "Hello world")
            pick(d, "world")
            await press(11, "b", .command, in: w)
            say("⌘B makes it bold", d.text == "Hello **world**", d.text as String)
            await press(11, "b", .command, in: w)
            say("and takes it off again", d.text == "Hello world", d.text as String)
            await press(34, "i", .command, in: w)
            say("⌘I makes it slanted", d.text == "Hello *world*", d.text as String)
            command(.italic)
            await press(40, "k", .command, in: w)
            say("⌘K makes a link", d.text == "Hello [world]()", d.text as String)
            app.undoText(nil)
            say("and undo takes back only that", d.text == "Hello world", d.text as String)
            command(.heading2)
            say("a heading by the menu", d.text == "## Hello world")
            command(.bigger)
            say("one step up", d.text == "# Hello world")
            await expect("the outline shows it") { d.headings.map(\.text) == ["Hello world"] && d.words == 2 }
            d.editor.setSelectedRange(NSRange(location: d.text.length, length: 0))
            await enter(); await enter()
            await type("- one"); await enter(); await type("two"); await tab(); await enter(); await type("three")
            say("lists go on and get deeper", d.text == "# Hello world\n\n- one\n  - two\n  - three", (d.text as String).debugDescription)
            await enter(); await enter(); await enter()
            say("↩ in an empty point ends the list", d.text.hasSuffix("three\n") || d.text.hasSuffix("three\n\n"), (d.text as String).debugDescription)
            d.editor.selectAll(nil); d.editor.insertText("", replacementRange: d.editor.selectedRange())
            d.editor.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
            say("half a letter is marked", d.editor.hasMarkedText())
            d.editor.insertText("é", replacementRange: NSRange(location: NSNotFound, length: 0))
            say("and becomes a whole one", !d.editor.hasMarkedText() && d.text == "é")
            m.desk.board.clearContents(); m.desk.board.setString("a\r\nb\rc", forType: .string)
            d.editor.paste(nil)
            say("pasted lines end as in this file", d.text == "éa\nb\nc", (d.text as String).debugDescription)
            await type("\"x\" -- ...")
            say("nothing is made “nicer” behind the user’s back", d.text.hasSuffix("\"x\" -- ..."), d.text as String)
            for f in [Kept.Focus.sentence, .paragraph, .off] { m.set { $0.focus = f }; await type("a") }
            m.set { $0.isTypewriter = true }; await type("b"); m.set { $0.isTypewriter = false }
            m.set { $0.letter = .serif; $0.look = .dark; $0.size = 20 }
            say("focus, typewriter and looks change no letter", d.text.hasSuffix("...aaab") && m.isDark, d.text as String)
        }

        await part("tables") {
            let d = await start()
            command(.table)
            await type("What"); await tab(); await type("Number"); await tab(); await tab()
            await type("Trees"); await tab(); await type("12"); await tab()
            say("Tab goes from cell to cell and lines up", d.text.contains("| What  | Number |") && d.text.contains("| Trees | 12     |"), d.text as String)
            await tab(true); await tab(true)
            say("⇧Tab goes back", d.text.substring(with: d.editor.selectedRange()) == "Trees", d.text.substring(with: d.editor.selectedRange()))
            let rows = d.text.components(separatedBy: "\n").count
            command(.rowBelow)
            say("a row more", d.text.components(separatedBy: "\n").count == rows + 1, d.text as String)
            command(.deleteRow)
            command(.columnRight)
            say("a column to the right", d.text.contains("| ----: |") || d.text.contains("---:"), d.text as String)
            await expect("the page shows a table") { d.page.string_.contains("Trees") && d.page.string_.contains("Number") }
            let u = await start("| a | b |\n| - | - |\n| 1 | 2 |", at: 24)
            for _ in 0..<4 { await tab() }
            say("Tab in the last cell makes a new row", u.text.components(separatedBy: "\n").count >= 4, u.text as String)
        }

        await part("files") {
            // Sign for sign the same
            let odd = Data("\u{FEFF}# Tïtle  \r\n\r\nline with spaces   \r\nmixed\n\tend".utf8), f = file("odd.md", odd)
            await m.open([f])
            guard let d = m.current else { say("it opens", false); return }
            say("the line ends and the mark are seen", d.lineEnd == .crlf && d.isMixed && d.letters.hasMark)
            await m.save(d)
            say("saved untouched, every byte is the same", bytes(f) == odd)
            await expectQuiet { d.editor.window === w }
            w.makeFirstResponder(d.editor)
            d.editor.setSelectedRange(NSRange(location: d.text.range(of: "line").location, length: 0))
            await type("A ")
            await press(1, "s", .command, in: w)
            await expect("⌘S saves") { !d.isChanged }
            say("only the change is new", bytes(f) == Data("\u{FEFF}# Tïtle  \r\n\r\nA line with spaces   \r\nmixed\n\tend".utf8), String(decoding: bytes(f), as: UTF8.self).debugDescription)
            say("the old file is in Earlier Versions", ((try? FileManager.default.contentsOfDirectory(atPath: m.desk.folder.file("Earlier versions").path)) ?? []).contains { $0.contains("odd") })
            d.editor.setSelectedRange(NSRange(location: 9, length: 0))
            await enter()
            say("↩ writes the file’s own line end", d.text.contains("\r\n\r\n") && !d.text.contains("\r\r"))
            d.editor.deleteBackward(nil)
            say("⌫ takes the whole line end away", !(d.text as String).unicodeScalars.contains { $0 == "\r" } || (d.text as String).replacingOccurrences(of: "\r\n", with: "").contains("\r") == false, (d.text as String).debugDescription)

            // Latin letters
            let latin = file("latin.txt", Data([0x4B, 0xFC, 0x63, 0x68, 0x65, 0x0A]))
            await m.open([latin])
            guard let l = m.current else { return }
            say("an old character set is read", l.text == "Küche\n", l.text as String)
            l.editor.insertText("ß", replacementRange: NSRange(location: 0, length: 0))
            await m.save(l)
            say("and written again", bytes(latin) == Data([0xDF, 0x4B, 0xFC, 0x63, 0x68, 0x65, 0x0A]))
            l.editor.insertText("猫", replacementRange: NSRange(location: 0, length: 0))
            say("a letter it does not have is not lost without a word", await m.save(l) == false && l.notices.contains { $0.key == "save" } && bytes(latin).count == 7)
            l.notices.first { $0.key == "save" }?.actions.first?.run()
            await expect("it becomes UTF-8 when the user says so") { !l.isChanged && bytes(latin) == Data("猫ßKüche\n".utf8) }

            // Damaged
            let broken = file("broken.md", Data([0x61, 0x00, 0xFF, 0xFE, 0x00, 0x00, 0x62]))
            let had = bytes(broken)
            await m.open([broken])
            if let b = m.current, b.file == broken {
                say("a file that is no clean text can only be read", b.why != nil && !b.editor.isEditable && !Command.bold.isPossible(m))
                await type("x")
                say("and stays as it is", b.text.length > 0 && !b.isChanged && bytes(broken) == had)
            } else { say("a file that is no text is refused with a reason", (m.current?.notices.isEmpty == false || !m.notices.isEmpty) && bytes(broken) == had) }

            // Save as
            let n = await start("New"), to = files.appendingPathComponent("new.md")
            say("a new text gets a file", await m.save(n, to: to) && bytes(to) == Data("New".utf8) && n.title == "new.md")
            let o = await start("Other")
            say("a file open in another tab is not written over", await m.save(o, to: to) == false && bytes(to) == Data("New".utf8))
            await m.open([to])
            say("a file is opened only once", m.docs.filter { $0.file == to }.count == 1 && m.current === n)
        }

        await part("others") {
            let f = file("shared.md", Data("first\n".utf8))
            await m.open([f])
            guard let d = m.current else { return }
            d.editor.insertText("mine ", replacementRange: NSRange(location: 0, length: 0))
            try! Data("theirs\n".utf8).write(to: f)
            say("a file changed by another program is not written over", await m.save(d) == false && bytes(f) == Data("theirs\n".utf8) && d.notices.contains { $0.key == "changed" })
            d.notices.first { $0.key == "changed" }?.actions.first { $0.title == "Read Again" }?.run()
            await expect("read again") { d.text == "theirs\n" && !d.isChanged }
            let kept = m.desk.folder.file("Earlier versions")
            say("my text is in Earlier Versions", ((try? FileManager.default.subpathsOfDirectory(atPath: kept.path)) ?? []).contains { (try? String(contentsOf: kept.appendingPathComponent($0), encoding: .utf8)) == "mine first\n" })
            say("undo does not bring the old document into the new one", !d.undo.canUndo)
            d.editor.insertText("again ", replacementRange: NSRange(location: 0, length: 0))
            try! Data("theirs 2\n".utf8).write(to: f)
            m.look()
            await expect("a change is noticed without saving") { d.notices.contains { $0.key == "changed" } }
            d.notices.first { $0.key == "changed" }?.actions.first { $0.title == "Save Mine Over It" }?.run()
            await expect("mine is saved when I say so") { bytes(f) == Data("again theirs\n".utf8) && !d.isChanged }
            say("and theirs is kept", ((try? FileManager.default.subpathsOfDirectory(atPath: kept.path)) ?? []).contains { (try? String(contentsOf: kept.appendingPathComponent($0), encoding: .utf8)) == "theirs 2\n" })
            try! FileManager.default.removeItem(at: f)
            m.look()
            await expect("a file that went away is noticed") { d.notices.contains { $0.title.contains("not there") } }
            d.editor.insertText("still ", replacementRange: NSRange(location: 0, length: 0))
            _ = await m.save(d)
            d.notices.first { $0.key == "save" }?.actions.first?.run()
            await expect("and can be made again") { bytes(f) == Data("still again theirs\n".utf8) }
            answer = .cancel; asked = 0
            d.editor.insertText("x", replacementRange: NSRange(location: 0, length: 0))
            say("closing asks, and Cancel keeps the tab", await m.close(d) == false && asked == 1 && m.docs.contains { $0 === d })
            say("so does quitting", await m.readyToQuit() == false && !d.isGone)
        }

        await part("crash") {
            let p = Process()
            p.executableURL = Bundle.main.executableURL
            p.environment = ProcessInfo.processInfo.environment.merging(["NOVRIN_CRASH": "1"]) { $1 }
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            try! p.run()
            await expect("a second app works and is killed", within: 30) { !p.isRunning }
            if p.isRunning { p.terminate() }
            await m.bringBack()
            let t = m.docs.map { $0.text as String }
            say("both texts come back", t.contains("Written before the crash. Before\n") && t.contains("Never saved anywhere"), "\(t)")
            guard let d = m.docs.first(where: { $0.file != nil }) else { say("with its file", false); return }
            say("as not saved, and the file is untouched", d.isChanged && bytes(root.appendingPathComponent("crash.md")) == Data("Before\n".utf8))
            say("it can be saved now", await m.save(d) && bytes(root.appendingPathComponent("crash.md")) == Data("Written before the crash. Before\n".utf8))
        }

        await part("page") {
            let g = Demo.files()
            m.openFolder(g)
            await m.open([g.appendingPathComponent("Garden year.md")])
            guard let d = m.current else { return }
            await d.page.caughtUp()
            say("both sides begin at the very top", d.editor.scroll.contentView.bounds.minY == 0 && d.page.scroll.contentView.bounds.minY == 0, "\(d.editor.scroll.contentView.bounds.minY) \(d.page.scroll.contentView.bounds.minY)")
            let s = d.page.string_ as String
            say("the page shows the text without its signs", s.contains("forty-two gardens") && !s.contains("**") && !s.contains("| ---"))
            say("a picture beside the text is shown", s.contains("\u{FFFC}"))
            @MainActor func link(_ a: String, _ o: Doc? = nil) -> (NSRange, [NSAttributedString.Key: Any])? { (o ?? d).page.things().first { ($0.1[.address] as? String)?.contains(a) == true } }
            @MainActor func act(_ t: (NSRange, [NSAttributedString.Key: Any]), _ o: Doc? = nil) -> Bool { (o ?? d).page.act(t.1, at: t.0.location) }
            if let a = link("example.org") { _ = act(a) }
            if case .web(_, let shown)? = m.sheet { say("a web link asks first and shows where it goes", shown.contains("https://example.org/rules") && Demo.opened.isEmpty) } else { say("a web link asks first", false) }
            m.sheet = nil
            if let t = d.page.things().last(where: { $0.1[.task] != nil }) { _ = act(t) }
            say("a click ticks a task in the text", d.text.contains("- [x] Every garden gets a number"))
            app.undoText(nil)
            say("and can be taken back", d.text.contains("- [ ] Every garden gets a number"))
            d.editor.insertText("Something new above.\n\n", replacementRange: NSRange(location: 0, length: 0))
            if let t = d.page.things().last(where: { $0.1[.task] != nil }) { _ = act(t) }
            say("also when text was written above it", d.text.contains("- [x] Every garden gets a number"))
            app.undoText(nil); app.undoText(nil)
            say("the page follows undo, too", d.text as String == Demo.text && !d.page.string_.contains("Something new"))
            if let a = link("novrin-note:1") ?? link("novrin-note") { say("a note is jumped to", act(a)) } else { say("a note is jumped to", false) }
            if let a = link("Plan.md") { _ = act(a) }
            await expect("a link to another text opens it here") { m.current?.title == "Plan.md" }
            await m.current?.page.caughtUp()
            if m.current != nil, let a = link("what-was-done", m.current!) { _ = act(a, m.current!) }
            await expect("and back to a heading") { m.current === d && d.editor.selectedRange().location == d.text.range(of: "## What was done").location }
            // Dangerous things
            let e = await start("<script>alert(1)</script>\n\n<b onclick=\"x()\">y</b> ![p](https://example.org/p.png) ![q](/etc/hosts) [j](javascript:alert) [f](file:///System/Applications/Calculator.app) [c](../../../../../../usr/bin/true)")
            await e.page.caughtUp()
            let t = e.page.string_ as String
            say("HTML is shown, not run", t.contains("<script>alert(1)</script>"), t)
            Demo.opened = []
            for (_, a) in e.page.things() where a[.address] != nil { e.page.act(a, at: 0); await rest(0.05) }
            await rest(0.3)
            say("bad links start nothing", Demo.opened.isEmpty)
            m.sheet = nil
            // Scrolling along
            let l = file("long.md", Data(Demo.long(80_000).utf8))
            await m.open([l])
            guard let q = m.current else { return }
            await q.page.caughtUp(); await rest(0.3)
            let h = q.paper.headings[60]
            m.go(to: h, in: q)
            await rest(0.2)
            m.go(to: h, in: q)
            let n = q.paper.index(at: h.place)!, y = (q.page.span(n)?.top ?? 0) - q.page.visibleRect.minY
            say("the page scrolls along with the text", abs(y) < 200, "\(y)")
            q.editor.insertText("Quickly new ", replacementRange: NSRange(location: h.place + h.level + 1, length: 0))
            await expect("and follows what is written") { q.page.string_.range(of: "Quickly new Part").location != NSNotFound }
            m.set { $0.mode = .write }; m.set { $0.mode = .page }
            await expect("only the page") { q.page.window === w && q.editor.window == nil }
        }

        await part("find") {
            let d = await start("one two One\ntwo 2024-05-01 one\n")
            d.editor.setSelectedRange(NSRange(location: 0, length: 0))
            await press(3, "f", .command, in: w)
            await expectQuiet { m.find.isOpen }
            m.find.words = "one"
            await expect("all places are found") { m.find.places.count == 3 }
            m.find.minds = true
            await expect("capitals can count") { m.find.places.count == 2 }
            await m.findStep(1)
            say("next goes on from the caret", d.editor.selectedRange() == NSRange(location: 0, length: 3) || d.editor.selectedRange().location == 27, "\(d.editor.selectedRange())")
            m.find = .init(isOpen: true, words: "(\\d+)-(\\d+)-(\\d+)", with: "$3.$2.$1", isPattern: true)
            await m.replaceAll()
            say("patterns replace", d.text == "one two One\ntwo 01.05.2024 one\n", d.text as String)
            app.undoText(nil)
            say("in one step of undo", d.text.contains("2024-05-01"))
            m.find = .init(isOpen: true, words: "two", with: "2")
            d.editor.setSelectedRange(NSRange(location: 0, length: 0))
            await expectQuiet { m.find.places.count == 2 }
            await m.replaceOne(); await m.replaceOne()
            say("one after the other", d.text.hasPrefix("one 2 One\ntwo"), d.text as String)
            m.find = .init(isOpen: true, words: "(", isPattern: true)
            await expect("a wrong pattern says so") { !m.find.note.isEmpty && m.find.places.isEmpty }
        }

        await part("folder") {
            let g = Demo.files()
            command(.newTab)
            m.openFolder(g)
            await expect("the folder shows its texts") { m.rows.contains { $0.name == "Plan.md" } && m.rows.contains { $0.name == "To the school.txt" } && !m.rows.contains { $0.name == "hills.png" } }
            m.closed = Set(m.rows.filter(\.isFolder).map(\.id))
            say("a part of it can be closed", !m.rows.contains { $0.name == "To the school.txt" })
            m.searchWords = "river"
            await expect("all of them are searched") { (m.found?.hits.count ?? 0) >= 3 && !m.isSearching }
            if let h = m.found?.hits.first(where: { $0.url.lastPathComponent == "Ideas.md" }) { await m.show(h) }
            say("a hit opens the text at its place", m.current?.title == "Ideas.md" && m.current.map { $0.text.substring(with: $0.editor.selectedRange()) } == "river")
            // Pictures
            guard let d = m.current else { return }
            let away = root.appendingPathComponent("away"), p = away.appendingPathComponent("A sun.png")
            try? FileManager.default.createDirectory(at: away, withIntermediateDirectories: true)
            try! Demo.picture().write(to: p)
            await m.insert([p], at: 0..<0, in: d)
            say("a picture is copied beside the text", d.text.hasPrefix("![A sun](") && FileManager.default.fileExists(atPath: g.appendingPathComponent("A sun.png").path), String((d.text as String).prefix(60)))
            m.set { $0.copiesPictures = false }
            await m.insert([p], at: 0..<0, in: d)
            say("or linked where it is", !FileManager.default.fileExists(atPath: g.appendingPathComponent("A sun 2.png").path) && d.text.components(separatedBy: "![A sun](").count == 3, String((d.text as String).prefix(160)))
            await d.page.caughtUp()
            let show = d.page.things().first { $0.1[.show] != nil }
            say("a picture outside the folder waits for a click", show != nil)
            if let show { d.page.act(show.1, at: show.0.location) }
            await expect("and then is shown") { !d.page.things().contains { $0.1[.show] != nil } && d.page.string_.contains("\u{FFFC}") }
            m.closeFolder()
        }

        await part("export") {
            let g = Demo.files()
            await m.open([g.appendingPathComponent("Garden year.md")])
            guard let d = m.current else { return }
            for (k, n) in [(MarkdownModel.Kind.pdf, "o.pdf"), (.html, "o.html"), (.word, "o.docx")] { let u = files.appendingPathComponent(n); say("\(k.title) is written", await m.export(k, d, to: u) && bytes(u).count > 1_000) }
            let pdf = PDFDocument(url: files.appendingPathComponent("o.pdf"))
            say("the PDF has the text and pages", pdf?.string?.contains("forty-two gardens") == true && (pdf?.pageCount ?? 0) >= 2)
            let html = String(decoding: bytes(files.appendingPathComponent("o.html")), as: UTF8.self)
            say("the web page is one file and loads nothing", html.contains("data:image/") && !html.contains("<script") && html.contains("Content-Security-Policy"))
            let word = try? NSAttributedString(data: bytes(files.appendingPathComponent("o.docx")), options: [.documentType: NSAttributedString.DocumentType.officeOpenXML], documentAttributes: nil)
            say("Word files can be read", word?.string.contains("The garden year") == true)
            say("an open text is not written over by an export", await m.export(.html, d, to: d.file!) == false && bytes(d.file!) == Data(Demo.text.utf8))
            await m.copyFormatted(d)
            let b = m.desk.board
            say("formatted text is on the clipboard", b.data(forType: .rtf) != nil && b.string(forType: .html)?.contains("<strong>forty-two gardens</strong>") == true && b.string(forType: .string)?.contains("**") == false)
        }

        await part("looks") {
            let closed = Weak()
            await openAndClose(m, closed)
            await expect("a closed text leaves the memory") { closed.view == nil && (closed.doc?.storage.length ?? 0) == 0 }
            let d = await start("# T\n\ntext\n")
            for s in [MarkdownModel.Sheet.export, .looks, .web(URL(string: "https://example.org")!, "https://example.org"), .outside(files)] { m.sheet = s; await expectQuiet { w.attachedSheet != nil }; say("the sheet \(s.id) opens", w.attachedSheet != nil && !Command.bold.isPossible(m)); m.sheet = nil; await expectQuiet { w.attachedSheet == nil } }
            for s in PageStyle.all { m.set { $0.style = s.id; $0.look = .dark }; m.set { $0.look = .light } }
            for size in [(980.0, 600.0), (1900, 1100), (980, 600), (1200, 760)] { w.setContentSize(NSSize(width: size.0, height: size.1)); await rest(0.05) }
            for c in [Command.side, .side, .outline, .files, .write, .page, .both, .zoomIn, .zoomOut, .actualSize] { command(c); await rest(0.03) }
            say("no look changes the text", d.text == "# T\n\ntext\n")
            say("the settings are kept", (try? Data(contentsOf: m.desk.folder.file("settings.json")))?.isEmpty == false)
        }
    }
}
#endif
