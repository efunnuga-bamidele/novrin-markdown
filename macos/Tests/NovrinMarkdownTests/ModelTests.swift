import AppKit
import Foundation
import MarkdownCore
import NovrinKit
import Testing
@testable import NovrinMarkdown

/// The model without a window, in a folder of its own.
@MainActor final class Bench {
    let root: URL, model: MarkdownModel
    init() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("novrin-md-m-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: root.appendingPathComponent("trash"), withIntermediateDirectories: true)
        let data = AppFolder(url: root.appendingPathComponent("data")), bin = root.appendingPathComponent("trash")
        var keeper = Keeper(earlier: data.file("Earlier versions"))
        keeper.trash = { try FileManager.default.moveItem(at: $0, to: bin.appendingPathComponent(UUID().uuidString)) }
        let desk = Desk(folder: data, isReal: false, keeper: keeper)
        desk.board = NSPasteboard(name: .init(UUID().uuidString)); desk.openOutside = { _ in }; desk.showInFinder = { _ in }
        desk.saveDelay = 0.05
        model = MarkdownModel(desk)
    }
    isolated deinit { model.docs.forEach { $0.gone() }; try? FileManager.default.removeItem(at: root) }
    func file(_ n: String, _ s: String) -> URL { let u = root.appendingPathComponent(n); try! Data(s.utf8).write(to: u); return u }
    func read(_ u: URL) -> String { String(decoding: (try? Data(contentsOf: u)) ?? Data(), as: UTF8.self) }
    func open(_ u: URL) async throws -> Doc { await model.open([u]); return try #require(model.docs.first { $0.file == u }) }
    func write(_ d: Doc, _ s: String, at n: Int = 0) { d.editor.insertText(s, replacementRange: NSRange(location: n, length: 0)) }
    /// Waits for something that happens on another thread, however busy the Mac is.
    func until(_ f: () -> Bool) async { for _ in 0..<3_000 where !f() { try? await Task.sleep(for: .milliseconds(10)) }; #expect(f()) }
}

@MainActor @Suite(.serialized) struct ModelTests {
    /// Written while a long text is still being read: the document has to fit the text in the end.
    @Test func writingWhileItIsRead() async throws {
        let b = Bench(), long = Demo.long(700_000), d = try await b.open(b.file("long.md", long))
        #expect(d.isBehind)
        var dice = SystemRandomNumberGenerator()
        for n in 0..<60 {
            let len = d.storage.length, at = Int.random(in: 0...len, using: &dice)
            if n % 3 == 0, at + 5 < len { d.editor.insertText("", replacementRange: d.text.rangeOfComposedCharacterSequences(for: NSRange(location: at, length: 5))) } else { b.write(d, ["# x\n", "`", "\n\n", "- [ ] a", "[a]: b\n", "é"][n % 6], at: at) }
            if n % 10 == 0 { try await Task.sleep(for: .milliseconds(30)) }
        }
        await d.caughtUp()
        let whole = Paper(d.all)
        #expect(d.paper.starts == whole.starts && d.paper.tops.count == whole.tops.count)
        #expect(d.paper.headings == whole.headings)
        #expect(HTMLWriter.write(d.all, d.paper, .init()) == HTMLWriter.write(d.all, whole, .init()))
    }
    /// The page made piece by piece is the page made at once.
    @Test func pageFollows() async throws {
        let b = Bench(), d = b.model.newTab()
        d.page.isHiddenNow = false
        let bits = ["# H\n\n", "text **b** ", "\n\n", "- a\n", "1. b\n", "| a | b |\n| - | - |\n| 1 | 2 |\n\n", "```swift\nlet x\n```\n", "[^1] ", "\n\n[^1]: note\n\n", "[r] ", "\n\n[r]: http://e.org\n\n", "> q\n", "<b>", "- [ ] t\n", "\n---\n"]
        var dice = SystemRandomNumberGenerator()
        for n in 0..<250 {
            let len = d.storage.length, at = Int.random(in: 0...len, using: &dice)
            if n % 4 == 3, len > 10 { d.editor.insertText("", replacementRange: NSRange(location: min(at, len - 8), length: 8)) } else if n % 17 == 16 { d.undo.undo() } else { b.write(d, bits.randomElement()!, at: at) }
            if n % 25 == 24 {
                await d.page.caughtUp()
                var o = Render.Options(); o.style = b.model.desk.style; o.isDark = b.model.isDark
                var r = Render(d.all, Paper(d.all), o) { _ in .loading }
                let whole = r.all().string, shown = d.page.string_ as String
                #expect(shown == whole, "\((d.text as String).debugDescription)")
                if shown != whole { return }
            }
        }
    }
    /// Written while it is being saved: the file has the old text, the window knows that the new one is not in it.
    @Test func writingWhileSaving() async throws {
        let b = Bench(), u = b.file("a.md", "one\n"), d = try await b.open(u)
        b.write(d, "two ")
        async let done = b.model.save(d)
        await Task.yield()
        b.write(d, "three ")
        #expect(await done)
        let there = b.read(u)
        #expect(d.isChanged == (there != d.text as String), "\(there)")
        #expect(await b.model.save(d))
        #expect(b.read(u) == "three two one\n" && !d.isChanged)
    }
    /// “Read Again” while something is written: what was written must not go away without a word.
    @Test func writingWhileReadingAgain() async throws {
        let b = Bench(), u = b.file("a.md", "one\n"), d = try await b.open(u)
        b.write(d, "mine ")
        try Data("theirs\n".utf8).write(to: u)
        async let done = b.model.readAgain(d)
        await Task.yield()
        b.write(d, "more ")
        if await done { #expect((d.text as String) == "theirs\n" || (d.text as String).contains("more")) } else { #expect(d.text as String == "more mine one\n") }
        #expect(b.read(u) == "theirs\n")
    }
    @Test func sameFileByAnotherName() async throws {
        let b = Bench(), u = b.file("a.md", "one\n"), link = b.root.appendingPathComponent("link.md"), twin = b.root.appendingPathComponent("twin.md")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: u)
        try FileManager.default.linkItem(at: u, to: twin)
        let d = try await b.open(u)
        await b.model.open([link, twin])
        #expect(b.model.docs.count == 1)
        let n = b.model.newTab()
        b.write(n, "other")
        #expect(await b.model.save(n, to: link) == false)
        #expect(b.read(u) == "one\n" && !d.isChanged)
    }
    /// Every change is in a safety copy soon, and the copy goes when it is saved.
    @Test func safety() async throws {
        let b = Bench(), u = b.file("a.md", "one\n"), d = try await b.open(u)
        func copies() -> Int { ((try? FileManager.default.subpathsOfDirectory(atPath: b.root.appendingPathComponent("data/Safety copies").path)) ?? []).count { $0.hasSuffix("novrinsafety") } }
        b.write(d, "two ")
        #expect(!d.isSafe)
        await b.until { d.isSafe }
        #expect(copies() == 1)
        #expect(await b.model.save(d))
        await d.copiesDone()
        #expect(copies() == 0)
        b.write(d, "three ")
        await b.until { d.isSafe }
        b.model.ask = { _ in .cancel }
        #expect(await b.model.readyToQuit() == false)
        #expect(copies() == 1)
        b.model.ask = { _ in .drop }
        #expect(await b.model.readyToQuit())
        #expect(copies() == 0 && b.read(u) == "two one\n")
    }
    /// A quit that is stopped at the second text gives up nothing of the first.
    @Test func quitStopsHalfway() async throws {
        let b = Bench(), x = b.model.newTab(), y = b.model.newTab()
        b.write(x, "x"); b.write(y, "y")
        var n = 0
        b.model.ask = { _ in n += 1; return n == 1 ? .drop : .cancel }
        #expect(await b.model.readyToQuit() == false)
        #expect(!x.isGone && !y.isGone && x.isChanged && x.text == "x")
        await b.until { x.isSafe && y.isSafe }
    }
    @Test func pathsBetweenFiles() {
        func p(_ a: String, _ b: String) -> String? { MarkdownModel.path(URL(fileURLWithPath: a), from: URL(fileURLWithPath: b)) }
        #expect(p("/a/b/c.png", "/a/b") == "c.png")
        #expect(p("/a/b/d/c.png", "/a/b") == "d/c.png")
        #expect(p("/a/x/c.png", "/a/b") == "../x/c.png")
        #expect(p("/z/c.png", "/a/b") == nil)
    }
    @Test func settingsWithHoles() throws {
        let k = try JSONDecoder().decode(Kept.self, from: Data(#"{"size": 900, "mode": "strange", "spells": false, "new": 1}"#.utf8))
        #expect(k.size == 40 && k.mode == .both && !k.spells)
    }
    /// Every key only once, or one of the two would never be heard.
    @Test func keysAreNotGivenTwice() {
        var seen: [String: Command] = [:]
        for c in Command.allCases where !c.keys.isEmpty { #expect(seen[c.keys] == nil, "\(c.keys): \(c) and \(seen[c.keys]!)"); seen[c.keys] = c }
    }

    // MARK: Found by the review

    func press(_ title: String, _ d: Doc) throws { try #require(d.notices.flatMap(\.actions).first { $0.title == title }, "\(title)").run() }
    func kept(_ b: Bench) -> [String] { ((try? FileManager.default.contentsOfDirectory(at: b.root.appendingPathComponent("data/Earlier versions"), includingPropertiesForKeys: nil)) ?? []).map(b.read) }

    /// The window has the only copy of what was saved last, when another program puts something else into the file.
    @Test func readAgainKeepsWhatWasSaved() async throws {
        let b = Bench(), u = b.file("a.md", "one\n"), d = try await b.open(u)
        b.write(d, "two "); #expect(await b.model.save(d))
        b.write(d, "three "); #expect(await b.model.save(d))
        try Data("theirs\n".utf8).write(to: u)
        #expect(await b.model.readAgain(d))
        #expect(d.text as String == "theirs\n")
        #expect(kept(b).contains("three two one\n"), "\(kept(b))")
    }
    /// A file that may only be read is never written, by no way.
    @Test func onlyReadIsNeverWritten() async throws {
        let b = Bench(), u = b.root.appendingPathComponent("a.md"), bytes = Data("gut ä ö ü ".utf8) + Data([0xFF]) + Data(" weiter".utf8)
        try bytes.write(to: u)
        let d = try await b.open(u)
        #expect(d.why != nil)
        let other = bytes + Data(" more".utf8)
        try other.write(to: u)
        b.model.look()
        await b.until { !d.isLooking }
        if let a = d.notices.flatMap(\.actions).first(where: { $0.title == "Save Mine Over It" }) { a.run(); try await Task.sleep(for: .milliseconds(300)) }
        #expect(try Data(contentsOf: u) == other)
        #expect(await b.model.save(d, to: u) == false)
        #expect(try Data(contentsOf: u) == other)
    }
    /// The file was gone, and then another one was there before the user pressed the button.
    @Test func saveThereAgainAsks() async throws {
        let b = Bench(), u = b.file("a.md", "one\n"), d = try await b.open(u)
        b.write(d, "two ")
        try FileManager.default.removeItem(at: u)
        #expect(await b.model.save(d) == false)
        try Data("new and unknown\n".utf8).write(to: u)
        try press("Save It There Again", d)
        await b.until { d.notices.contains { $0.key == "changed" } || !d.isChanged }
        #expect(b.read(u) == "new and unknown\n" && d.isChanged)
        try FileManager.default.removeItem(at: u)
        #expect(await b.model.save(d) == false)
        try press("Save It There Again", d)
        await b.until { !d.isChanged }
        #expect(b.read(u) == "two one\n")
    }
    /// Definitions change what is far away from them.
    @Test func definitionsReachEverywhere() async throws {
        for long in [false, true] {
            let b = Bench(), d = b.model.newTab()
            b.write(d, "# See [r]\n\nx[^b] y[^a]\n\nend\n" + (long ? "\n" + Demo.long(80_000) : ""))
            func fits(_ what: String) async {
                await d.caughtUp()
                let whole = Paper(d.all)
                #expect(d.paper.notes == whole.notes && d.paper.headings == whole.headings, "\(what)")
                #expect(HTMLWriter.write(d.all, d.paper, .init()) == HTMLWriter.write(d.all, whole, .init()), "\(what)")
            }
            b.write(d, "\n[^a]: one\n", at: d.storage.length); await fits("a")
            b.write(d, "\n[^b]: two\n", at: d.storage.length); await fits("b")
            b.write(d, "\n[r]: http://e.org\n", at: d.storage.length); await fits("r")
            d.undo.undo(); await fits("undone")
        }
    }
    /// What was found in one text is not looked for in another.
    @Test func foundPlacesStayInTheirText() async throws {
        let b = Bench(), x = b.model.newTab()
        b.write(x, String(repeating: "word ", count: 2_000))
        let y = b.model.newTab()
        b.write(y, "short")
        b.model.currentID = x.id
        b.model.find.words = "word"; b.model.find.with = "no"; b.model.find.isOpen = true
        await b.model.findAll()
        #expect(b.model.find.places.count == 2_000)
        b.model.currentID = y.id
        #expect(b.model.find.places.isEmpty && b.model.find.now == nil)
        b.model.currentID = x.id
        await b.until { b.model.find.places.count == 2_000 }
    }
    @Test func foundPlacesGoWithReadAgain() async throws {
        let b = Bench(), u = b.file("a.md", "aa word word\n"), d = try await b.open(u)
        b.model.find.words = "word"; b.model.find.isOpen = true
        await b.model.findAll()
        try Data("no such thing here\n".utf8).write(to: u)
        #expect(await b.model.readAgain(d))
        #expect(b.model.find.places.isEmpty)
    }
    /// The text view must not change a sign, however strange it is.
    @Test func strangeSignsStay() async throws {
        let b = Bench(), s = "a\u{FFFC}b\u{FEFF}c\u{2028}d\u{2029}e\rf\r\ng\n\rh\u{85}i\u{C}j\u{200E}k\u{1F468}\u{200D}\u{1F469}l e\u{301} \u{FFFD}\u{7F}\u{1B}\t\n"
        let u = b.file("a.md", s), d = try await b.open(u)
        #expect(d.all == Array(s.utf16) && d.why == nil)
        b.write(d, "x"); #expect(await b.model.save(d))
        #expect(try Data(contentsOf: u) == Data(("x" + s).utf8))
        let zero = b.root.appendingPathComponent("z.md"), l = Letters(.utf16Little, hasMark: true), t = Array("a\0b\r\n".utf16)
        try l.write(t).write(to: zero)
        let z = try await b.open(zero)
        #expect(z.all == t)
    }
    /// Quitting waits for this count, so that a text given up does not come back at the next start.
    @Test func closedTabsAreCounted() async throws {
        let b = Bench(), d = b.model.newTab()
        b.write(d, "gone")
        await b.until { d.isSafe }
        b.model.ask = { _ in .drop }
        #expect(await b.model.close(d) && b.model.desk.copying > 0)
        await b.until { b.model.desk.copying == 0 }
        #expect(((try? FileManager.default.subpathsOfDirectory(atPath: b.root.appendingPathComponent("data/Safety copies").path)) ?? []).allSatisfy { !$0.hasSuffix("novrinsafety") })
    }
    /// A tab closed while its long text is still read gives no export, and nothing falls over.
    @Test func closedDuringExport() async throws {
        let b = Bench(), d = try await b.open(b.file("long.md", Demo.long(700_000)))
        #expect(d.isBehind)
        let made = Task { try await b.model.made(.html, d) }
        await Task.yield()
        #expect(await b.model.close(d))
        await #expect(throws: Trouble.self) { _ = try await made.value }
    }
}
