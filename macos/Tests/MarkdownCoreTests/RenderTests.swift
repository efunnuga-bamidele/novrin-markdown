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
