import AppKit
import Testing
@testable import MarkdownCore

@Suite struct RenderTests {
    private func page(_ s: String, _ change: (inout Render.Options) -> Void = { _ in }) -> NSAttributedString {
        let u = Array(s.utf16)
        var o = Render.Options()
        change(&o)
        var r = Render(u, Paper(u), o)
        return r.all()
    }
    @Test func wordsAndPlaces() {
        let s = page("# A *b*\n\n[l](x.md) t[^1]\n\n- [x] done\n\n> 1. q\n\n![p](a.png)\n\n[^1]: n")
        #expect(s.string.contains("A b\n") && s.string.contains("q") && s.string.contains("▨ p"))
        var tasks: [Int] = [], links: [String] = []
        s.enumerateAttribute(.task, in: NSRange(location: 0, length: s.length)) { v, _, _ in if let v = v as? Int { tasks.append(v) } }
        s.enumerateAttribute(.address, in: NSRange(location: 0, length: s.length)) { v, _, _ in if let v = v as? String { links.append(v) } }
        // The box of the task in the text
        #expect(tasks == [("# A *b*\n\n[l](x.md) t[^1]\n\n- " as NSString).length])
        #expect(links == ["x.md", "novrin-note:1", "a.png", "novrin-mention:1"])
        #expect(!page("---\na: b\n---\nx") { $0.isPaper = true }.string.contains("a: b"))
    }
    /// Whatever the text: every top block ends with a line end or is empty, and a part of the text gives the same as the whole.
    @Test func anyText() {
        var dice = Dice(12)
        let bits = ["# ", "- ", "1. ", "> ", "a", "bb ", "\n", "\n\n", "**", "*", "`", "[a](b)", "![x](y)", "[^1]", "\n[^1]: ", "|", "|-|-|\n", "```\n", "    ", "<b>", "\r\n", "\u{2029}", "\u{FFFC}", "\t", "😀", "~~", "[ ] ", "---\n", "\u{2028}", "\u{C}"]
        for _ in 0..<3_000 {
            let u = Array((0..<Int.random(in: 1...30, using: &dice)).map { _ in bits.randomElement(using: &dice)! }.joined().utf16), p = Paper(u)
            var r = Render(u, p, Render.Options())
            for n in p.tops.indices {
                let t = r.top(n)
                #expect(t.length == 0 || t.string.hasSuffix("\n"))
                let k = p.range(n)
                var part = Render(Array(u[k]), p, Render.Options())
                #expect(part.top(n, offset: k.lowerBound).string == t.string)
            }
            _ = r.notes()
        }
    }
    @Test func large() throws {
        let one = "## Heading\n\nSome *words* with a [link](x.md) and `code`, and more words after it.\n\n- a point\n- another\n\n| a | b |\n|-|-|\n| c | d |\n\n", u = Array(String(repeating: one, count: 1_200).utf16), p = Paper(u)
        var r = Render(u, p, Render.Options())
        let t = ContinuousClock().measure { _ = r.all() }
        print("SPEED page of \(u.count) signs in \(t)")
        let q = try ContinuousClock().measure { _ = try Pager.pdf(u, p, Render.Options(), Pager.Options(), picture: { _ in .web }) }
        print("SPEED pdf of \(u.count) signs in \(q)")
        let big = Array(("|" + String(repeating: "a|", count: 10) + "\n|" + String(repeating: "-|", count: 10) + "\n" + String(repeating: "|1|2|3|4|5|6|7|8|9|0|\n", count: 3_000)).utf16)
        var b = Render(big, Paper(big), Render.Options())
        #expect(b.all().string.contains("  |  "))
    }
}

@Suite struct PainterTests {
    private func paint(_ s: String) -> [String] {
        let u = Array(s.utf16), p = Paper(u)
        return p.tops.indices.flatMap { n in Painter.spots(Array(u[p.range(n)]), offset: p.range(n).lowerBound, p, n, within: 0..<u.count) }.map { "\($0.kind.rawValue)\($0.colour.map { "\($0)" } ?? ""):" + String(decoding: u[$0.range], as: UTF16.self) }
    }
    @Test func places() {
        #expect(paint("a **b** `c`") == ["5:**", "4:b", "1:**", "32:`c`"] || paint("a **b** `c`").contains("4:b"))
        let h = paint("x\n\n# A *b*\n")
        #expect(h.contains("2:# A *b*") && h.contains("1:#") || h.contains { $0.hasPrefix("1:#") }, "\(h)")
        #expect(h.contains("10:b"))
        let c = paint("> ```swift\n> let x\n> ```")
        #expect(c.contains("1056word:let"), "\(c)")
        #expect(paint("[a](b)").contains("64:a"))
    }
    /// Tables stand in letters of equal width, so that their lines meet.
    @Test func tables() {
        let t = paint("a\n\n| a | b |\n| - | - |\n| c | d |\n\nb\n")
        #expect(t.contains("2049:| a | b |\n| - | - |\n| c | d |") && t.contains("2048:d"), "\(t)")
    }
    /// Spots never leave the block, whatever the text.
    @Test func anyText() {
        var dice = Dice(21)
        let bits = ["# ", "- ", "1. ", "> ", "a", "bb ", "\n", "\n\n", "**", "*", "`", "[a](b)", "![x](y)", "[^1]", "\n[^1]: ", "|", "|-|-|\n", "```swift\n", "let \"x\"", "    ", "<b>", "\r\n", "\t", "😀", "~~", "[x] ", "---\n", "[a]: b\n"]
        for _ in 0..<5_000 {
            let u = Array((0..<Int.random(in: 1...30, using: &dice)).map { _ in bits.randomElement(using: &dice)! }.joined().utf16), p = Paper(u)
            for n in p.tops.indices {
                let r = p.range(n)
                for s in Painter.spots(Array(u[r]), offset: r.lowerBound, p, n, within: 0..<u.count) { #expect(s.range.lowerBound >= r.lowerBound && s.range.upperBound <= r.upperBound && isWhole(Array(u[s.range])), "\(String(decoding: u, as: UTF16.self).debugDescription) \(s)") }
            }
        }
    }
}

/// The texts that are made to take long, through everything that comes after the parser.
@Suite struct NastyOutputTests {
    @Test(arguments: 0..<4) func nothingHangs(part: Int) throws {
        for (n, t) in NastyTests.texts.enumerated() where n % 4 == part {
            let u = Array(t.1(60_000).utf16), p = Paper(u), clock = ContinuousClock()
            func quick(_ what: String, _ f: () throws -> Void) rethrows {
                let time = try clock.measure { try autoreleasepool { try f() } }
                if time > .milliseconds(700) { print("SLOW \(what) \(t.0) \(time)") }
                #expect(time < .seconds(15), "\(what) \(t.0)")
            }
            quick("colours") { for n in p.tops.indices { let r = p.range(n); _ = Painter.spots(Array(u[r]), offset: r.lowerBound, p, n, within: 0..<u.count) } }
            quick("page") { var r = Render(u, p, .init()) { _ in .web }; _ = r.all() }
            try quick("word") { _ = try WordWriter.write(u, p, .clean, title: "t") { _ in nil } }
            let few = Array(t.1(20_000).utf16)
            try quick("pdf") { _ = try Pager.pdf(few, Paper(few), .init(), .init()) { _ in .web } }
        }
    }
}
