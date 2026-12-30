import Foundation
import Testing
@testable import MarkdownCore

/// `‸` is the caret; two of them are a selection.
private func read(_ s: String) -> (NSString, Range<Int>) {
    let parts = s.components(separatedBy: "‸"), a = parts[0].utf16.count
    return (parts.joined() as NSString, a..<a + (parts.count > 2 ? parts[1].utf16.count : 0))
}
private func show(_ s: NSString, _ e: Edit?) -> String {
    guard let e else { return "nil" }
    #expect(e.trimmed(s).applied(to: s as String) == e.applied(to: s as String))
    let out = e.applied(to: s as String) as NSString, a = e.select
    guard a.upperBound <= out.length else { return "outside" }
    let x = out.replacingCharacters(in: NSRange(location: a.upperBound, length: 0), with: "‸") as NSString
    return a.isEmpty ? x as String : x.replacingCharacters(in: NSRange(location: a.lowerBound, length: 0), with: "‸")
}
private func check(_ from: String, _ to: String, _ f: (NSString, Range<Int>) -> Edit?, _ at: SourceLocation = #_sourceLocation) {
    let (s, r) = read(from), got = show(s, f(s, r))
    #expect(got == to, "\(from.debugDescription) → \(got.debugDescription)", sourceLocation: at)
}

@Suite struct WritingTests {
    @Test func listsGoOn() {
        func ret(_ a: String, _ b: String, _ at: SourceLocation = #_sourceLocation) { check(a, b, { Writing.newLine($0, $1, end: .lf) }, at) }
        ret("- a‸", "- a\n- ‸")
        ret("- a‸b", "- a\n- ‸b")
        ret("* a‸\nx", "* a\n* ‸\nx")
        ret("9. a‸", "9. a\n10. ‸")
        ret("3)  a‸", "3)  a\n4)  ‸")
        ret("- [x] a‸", "- [x] a\n- [ ] ‸")
        ret("  - a‸", "  - a\n  - ‸")
        ret("> a‸", "> a\n> ‸")
        ret("> - a‸", "> - a\n> - ‸")
        // An empty point ends the list, or goes one level up
        ret("- a\n- ‸", "- a\n‸")
        ret("- a\n  - b\n  - ‸", "- a\n  - b\n- ‸")
        ret("1. a\n   - ‸", "1. a\n2. ‸")
        ret("- [ ] ‸", "‸")
        ret("> ‸", "‸")
        ret("> > ‸", "> ‸")
        ret("> - ‸", "> ‸")
        // No list
        ret("a‸b", "a\n‸b")
        ret("‸- a", "\n‸- a")
        ret("-‸ a", "-\n‸ a")
        ret("* * *‸", "* * *\n‸")
        ret("---‸", "---\n‸")
        ret("- a\n  b‸", "- a\n  b\n  ‸")
        ret("-a‸", "-a\n‸")
        ret("1234567890. a‸", "1234567890. a\n‸")
        ret("a ‸b‸ c", "a \n‸ c")
        ret("   ‸", "   \n‸")
        check("- a‸", "- a\r\n- ‸") { Writing.newLine($0, $1, end: .crlf) }
        check("    - a‸", "    - a\n    ‸") { Writing.newLine($0, $1, end: .lf, isCode: true) }
    }
    @Test func deeperAndBack() {
        func tab(_ a: String, _ b: String, back: Bool = false, _ at: SourceLocation = #_sourceLocation) { check(a, b, { Writing.indent($0, $1, back: back) }, at) }
        tab("- a\n- b‸", "- a\n  - b‸")
        tab("1. a\n2. b‸", "1. a\n   2. b‸")
        tab("- a\n- b‸\n  c\n\n  d\n- e", "- a\n  - b‸\n    c\n\n    d\n- e")
        tab("- a\n  - b‸", "nil")
        tab("- a‸", "nil")
        tab("- a\n  - b‸", "- a\n- b‸", back: true)
        tab("- a‸", "nil", back: true)
        tab("  - a‸", "- a‸", back: true)
        tab("> - a\n> - b‸", "> - a\n>   - b‸")
        tab("- a\n- b‸\n  > c\n  >\n  > d\n- e", "- a\n  - b‸\n    > c\n    >\n    > d\n- e")
        tab("> - a\n> - b‸\n>   > c\n> - d", "> - a\n>   - b‸\n>     > c\n> - d")
        tab("- a\n  - b‸\n    > c", "- a\n- b‸\n  > c", back: true)
        tab("- a\n- b‸\n> c", "- a\n  - b‸\n> c")
        tab("a‸b", "a\t‸b")
        tab("‸a\nb‸", "\t‸a\n\tb‸")
        tab("\t‸a\n    b‸", "‸a\nb‸", back: true)
        tab("- a\n‸- b\n- c‸\n- d", "- a\n  ‸- b\n  - c‸\n- d")
    }
    @Test func signsAround() {
        func bold(_ a: String, _ b: String, _ at: SourceLocation = #_sourceLocation) { check(a, b, { Writing.wrap($0, $1, "**") }, at) }
        func italic(_ a: String, _ b: String, _ at: SourceLocation = #_sourceLocation) { check(a, b, { Writing.wrap($0, $1, "*") }, at) }
        bold("‸a b‸", "**‸a b‸**")
        bold("**‸a b‸**", "‸a b‸")
        bold("‸**a b**‸", "‸a b‸")
        bold("one tw‸o x", "one **‸two‸** x")
        bold("a ‸ b", "a **‸** b")
        bold("a **‸** b", "a ‸ b")
        bold("‸ a ‸b", " **‸a‸** b")
        bold("*‸a‸*", "***‸a‸***")
        bold("***‸a‸***", "*‸a‸*")
        italic("**‸a‸**", "***‸a‸***")
        italic("***‸a‸***", "**‸a‸**")
        italic("*‸a‸*", "‸a‸")
        bold("‸- a\n\n- b‸", "- ‸**a**\n\n- **b**‸")
        bold("- ‸**a**\n\n- **b**‸", "- ‸a\n\n- b‸")
        check("‸a‸", "`‸a‸`") { Writing.wrap($0, $1, "`") }
        check("~~‸a‸~~", "‸a‸") { Writing.wrap($0, $1, "~~") }
        check("‸Grüße‸😀", "**‸Grüße‸**😀") { Writing.wrap($0, $1, "**") }
    }
    @Test func linksAndPictures() {
        check("a ‸b c‸ d", "a [b c](‸) d") { Writing.link($0, $1) }
        check("‸https://a.org/x‸", "[‸](https://a.org/x)") { Writing.link($0, $1) }
        check("a ‸ b", "a [‸]() b") { Writing.link($0, $1) }
        for name in ["a b.png", "(x).png", "a_b*c.png", "50%.png", "ü#1?.png", "a\\b.png", "a:b.png", "[x]<y>.png", "&amp;.png"] {
            let s = Writing.picture(name, words: name), p = Paper(s)
            let t = Array(s.utf16).withUnsafeBufferPointer { InlineParser.parse(Leaf($0, p.tops[0].blocks[0].pieces, 0), p.references) }
            guard case .open(.image(let target)) = t.first?.kind else { Issue.record("\(s) is no picture"); continue }
            #expect(Links.place(target.address, from: URL(fileURLWithPath: "/x/t.md"))?.path == "/x/" + name, "\(s)")
            #expect(t.plain == name)
        }
    }
    @Test func wholeLines() {
        func up(_ a: String, _ b: String, _ by: Int, _ at: SourceLocation = #_sourceLocation) { check(a, b, { Writing.heading($0, $1, by: by) }, at) }
        up("## a‸", "# a‸", -1)
        up("# a‸", "# a‸".replacingOccurrences(of: "# a‸", with: "nil"), -1)
        up("a‸", "# a‸", 1)
        up("a‸", "###### a‸", -1)
        up("###### a‸", "a‸", 1)
        check("a‸b", "## a‸b") { Writing.heading($0, $1, level: 2) }
        check("### a‸b", "a‸b") { Writing.heading($0, $1, level: 0) }
        check("#a‸", "# #a‸") { Writing.heading($0, $1, level: 1) }
        check("‸a\n\nb‸", "- ‸a\n\n- b‸") { Writing.lines($0, $1, as: .bullets) }
        check("- ‸a\n- b‸", "‸a\nb‸") { Writing.lines($0, $1, as: .bullets) }
        check("- ‸a\n- b‸", "1. ‸a\n2. b‸") { Writing.lines($0, $1, as: .numbers) }
        check("1. a‸", "- [ ] a‸") { Writing.lines($0, $1, as: .tasks) }
        check("‸a\n\nb‸", "> ‸a\n> \n> b‸") { Writing.lines($0, $1, as: .quote) }
        check("> ‸a\n> \n> b‸", "‸a\n\nb‸") { Writing.lines($0, $1, as: .quote) }
        check("- [ ] a‸", "- [x] a‸") { Writing.tick($0, at: 2, select: $1) }
    }
    /// `>` with a mark on it is one sign for the eye, but still a quote.
    @Test func strangeQuotes() {
        #expect(Writing.lines(">\u{301}one two > three", 0..<0, as: .quote)?.applied(to: ">\u{301}one two > three") == "\u{301}one two > three")
        #expect(Writing.lines("> \u{200D}a > b", 0..<0, as: .quote).map { Array($0.applied(to: "> \u{200D}a > b").utf16) } == Array("\u{200D}a > b".utf16))
    }
    /// A word that is too long is cut between signs, never in one.
    @Test func longWords() {
        for (long, name) in [(String(repeating: "😀", count: 700), "pairs"), ("b" + String(repeating: "😀", count: 700), "odd"), (String(repeating: "👨‍👩‍👧", count: 3), "joined")] {
            let t = long + "a" + long, s = t as NSString, at = long.utf16.count + 1
            for e in [Writing.wrap(s, at..<at, "**"), Writing.wrap(s, at..<at, "`"), Writing.link(s, at..<at)] {
                let out = e!.applied(to: t)
                #expect(isWhole(Array(out.utf16)) && out.filter { !"*`[]()".contains($0) } == t, "\(name)")
            }
        }
    }
    /// A selection that begins between the two halves of a line end stays out of other signs.
    @Test func betweenLineEnds() {
        let t = "😀\r\nb", e = Writing.heading(t as NSString, 3..<3, level: 1)!
        #expect(e.applied(to: t) == "# 😀\r\nb" && e.select == 4..<4, "\(e)")
    }
    /// Lines end where the parser ends them, and nowhere else.
    @Test func linesAreTheParsersLines() {
        for sign in ["\u{2028}", "\u{2029}", "\u{85}", "\u{B}", "\u{C}"] {
            let t = "- a\(sign)b\n- c"
            #expect(Writing.lines(t as NSString, 0..<t.utf16.count, as: .numbers)?.applied(to: t) == "1. a\(sign)b\n2. c")
        }
    }
    /// Nothing falls over, whatever the text, and only signs at the start of lines and around words change.
    @Test func anyText() {
        var dice = Dice(9)
        let bits = ["- ", "1. ", "> ", "  ", "\t", "a", "b c", "\n", "\r\n", "\r", "**", "*", "`", "[ ] ", "|", "😀", "# ", "\n\n", "---", "ü", "\u{2028}", "\u{85}", "\u{301}"]
        for _ in 0..<20_000 {
            let t = (0..<Int.random(in: 0...14, using: &dice)).map { _ in bits.randomElement(using: &dice)! }.joined(), s = t as NSString
            var a = Int.random(in: 0...s.length, using: &dice), b = Int.random(in: 0...s.length, using: &dice)
            if a > b { swap(&a, &b) }
            func whole(_ k: Int) -> Int { k > 0 && k < s.length && (s.character(at: k) & 0xFC00 == 0xDC00 || s.character(at: k) == 10 && s.character(at: k - 1) == 13) ? k - 1 : k }
            let r = whole(a)..<max(whole(a), whole(b))
            let words = { (x: String) in x.unicodeScalars.filter { "abcü😀".unicodeScalars.contains($0) }.map(String.init).joined() }
            for (n, e) in [Writing.newLine(s, r, end: .lf), Writing.indent(s, r, back: false), Writing.indent(s, r, back: true), Writing.wrap(s, r, "**"), Writing.wrap(s, r, "*"), Writing.wrap(s, r, "`"), Writing.heading(s, r, by: 1), Writing.lines(s, r, as: .bullets), Writing.lines(s, r, as: .tasks), Writing.lines(s, r, as: .quote), Writing.link(s, r)].enumerated() {
                guard let e else { continue }
                let out = e.applied(to: t)
                #expect(e.select.upperBound <= out.utf16.count && e.trimmed(s).applied(to: t) == out && isWhole(Array(out.utf16)), "\(n) \(t.debugDescription) \(r)")
                // A selection is replaced by ↩ and by a tab, and only then does a word go
                if n > 1 || r.isEmpty { #expect(words(out) == words(t), "\(n) \(t.debugDescription) \(r) → \(out.debugDescription)") }
            }
        }
    }
}

@Suite struct TableTests {
    private func table(_ s: NSString, _ place: Int) -> TableWork? {
        let p = Paper(s as String)
        guard let (all, base) = p.blocks(at: place), let b = all.first(where: { if case .table = $0.kind { true } else { false } }) else { return nil }
        let l = TableWork.lines(s, b, base)
        var t = TableWork(s, l, at: place)
        t?.measure(l)
        return t
    }
    private func run(_ from: String, _ to: String, _ f: (inout TableWork) -> Edit?, _ at: SourceLocation = #_sourceLocation) {
        check(from, to, { s, r in guard var t = table(s, r.lowerBound) else { return nil }; return f(&t) }, at)
    }
    @Test func cellsAndRows() {
        run("a‸|b\n-|:-:\nlong word|c", "| a         |  ‸b‸  |\n| --------- | :-: |\n| long word |  c  |", { $0.move(back: false) })
        run("|a|b‸|\n|-|-|", "| a   | b   |\n| --- | --- |\n| ‸    |     |", { $0.move(back: false) })
        run("|a|b|\n|-|-|\n|c‸|d|", "| a   | ‸b‸   |\n| --- | --- |\n| c   | d   |", { $0.move(back: true) })
        run("> |a|b|\n> |-|-|\n> |c|d‸|", "> | a   | b   |\n> | --- | --- |\n> | c   | d   |\n> |     | ‸    |", { $0.down() })
        run("|a|\n|-|\n|1\\|2‸|x|\n", "| a    |\n| ---- |\n| ‸1\\|2‸ | x   |\n", { $0.aligned() })
        run("|a‸|b|\n|-|-|", "| ‸a‸   |     | b   |\n| --- | --- | --- |".replacingOccurrences(of: "‸a‸   |     |", with: "a   | ‸    |"), { $0.apply(.columnAfter) })
        run("|a|b‸|\n|-|-|\n|c|d|", "| ‸a‸   |\n| --- |\n| c   |", { $0.apply(.deleteColumn) })
        run("|a|b|\n|-|-|\n|c|d‸|", "| a   | ‸b‸   |\n| --- | --- |", { $0.apply(.deleteRow) })
        run("|a|b‸|\n|-|-|", "| a   |   ‸b‸ |\n| --- | --: |", { $0.apply(.right) })
        run("|a|\n|-|\n|日本‸|", "| a    |\n| ---- |\n| ‸日本‸ |", { $0.aligned() })
        run("|a|\n|-|\n|b|\n|‸|\n\nx", "|a|\n|-|\n|b|\n‸\n\nx", { $0.isOnEmptyLast ? $0.left(.lf) : nil })
        run("a | b\n--- | ---\nc\u{2028}d | e\nf | g‸\n", "| a   | b   |\n| --- | --- |\n| c\u{2028}d | e   |\n| f   | g   |\n| ‸    |     |\n", { $0.move(back: false) })
        run("|a‸|\n|-|", "nil", { $0.apply(.deleteRow) })
        #expect(html(TableWork.new(end: .lf)).contains("<table>"))
    }
    /// Lining up changes nothing but spaces, dashes and outer bars: the page looks the same, and doing it twice changes nothing more.
    @Test func sameTable() {
        var dice = Dice(3), seen = 0
        let bits = ["a", "bb", " ", "|", "\\|", "`x|y`", "`", "**b**", "日", "😀", "\\", "ccc ddd", "", "e\u{301}", "<b>", "--", ":", "\u{2028}", "\u{2029}x", "\u{85}"]
        for _ in 0..<6_000 {
            let n = Int.random(in: 1...4, using: &dice), quote = ["", "", "> ", "- ", "  "].randomElement(using: &dice)!, more = quote == "- " ? "  " : quote
            func line() -> String { (0..<n).map { _ in (0..<Int.random(in: 0...3, using: &dice)).map { _ in bits.randomElement(using: &dice)! }.joined() }.joined(separator: "|") }
            let edge = Bool.random(using: &dice) ? "|" : "", end = ["\n", "\r\n"].randomElement(using: &dice)!
            let t = quote + edge + line() + edge + end + more + "|" + (0..<n).map { _ in [" - ", ":-", "-:", ":-:", "---"].randomElement(using: &dice)! }.joined(separator: "|") + "|" + (0..<Int.random(in: 0...3, using: &dice)).map { _ in end + more + edge + line() + edge }.joined() + (Bool.random(using: &dice) ? end : "")
            let s = t as NSString, p = Paper(t)
            guard let b = first(p.tops.first?.blocks ?? []) else { continue }
            seen += 1
            let l = TableWork.lines(s, b, p.starts[0])
            guard let w = TableWork(s, l, at: 0) else { Issue.record("not read: \(t.debugDescription)"); continue }
            let once = w.aligned().applied(to: t)
            let solid = { (x: String) in x.filter { !" |-:\n\r\r\n".contains($0) } }
            #expect(html(once) == html(t) && solid(once) == solid(t), "\(t.debugDescription) → \(once.debugDescription)")
            let q = Paper(once)
            if let c = first(q.tops.first?.blocks ?? []), let v = TableWork(once as NSString, TableWork.lines(once as NSString, c, q.starts[0]), at: 0) { #expect(v.aligned().applied(to: once) == once, "\(once.debugDescription)") } else { Issue.record("no table any more: \(once.debugDescription)") }
        }
        #expect(seen > 2_000)
    }
    private func first(_ b: [Block]) -> Block? {
        for x in b { if case .table = x.kind { return x }; if let y = first(x.children) { return y } }
        return nil
    }
}
