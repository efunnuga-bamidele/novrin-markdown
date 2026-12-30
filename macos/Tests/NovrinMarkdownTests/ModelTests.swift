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
}
