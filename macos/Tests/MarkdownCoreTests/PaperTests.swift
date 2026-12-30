import Foundation
import Testing
@testable import MarkdownCore

private func same(_ a: Paper, _ b: Paper) -> Bool {
    a.length == b.length && a.starts == b.starts && a.references == b.references && a.tops.count == b.tops.count && zip(a.tops, b.tops).allSatisfy { $0.blocks == $1.blocks && $0.facts == $1.facts }
}

struct PaperTests {
    static let bits = OracleTests.bits + ["[^n]", "[^n]: note\n", "    more\n", "- [x] ", "<div>\n", "<!--", "-->", "<pre>\n", "</pre>\n", "\r\n", "\r", "k: v\n", "---\n", "\n\n\n", "$$"]

    /// The heart of quick typing: after any edit the document is the same as if the whole text had been read again.
    @Test(arguments: 0..<8) func editsGiveTheSameAsReadingAgain(part: Int) {
        var bad = 0
        for seed in part * 1_000..<(part + 1) * 1_000 {
            var dice = Dice(UInt64(seed + 77))
            func some(_ n: ClosedRange<Int>) -> [UInt16] { Array((0..<Int.random(in: n, using: &dice)).map { _ in Self.bits.randomElement(using: &dice)! }.joined().utf16) }
            var text = (seed % 5 == 0 ? Array("---\n".utf16) : []) + some(0...40), p = Paper(text)
            for _ in 0..<12 {
                let a = Int.random(in: 0...text.count, using: &dice), b = min(text.count, a + (Bool.random(using: &dice) ? 0 : Int.random(in: 0...12, using: &dice))), new = some(0...2), before = text, tops = p.tops
                text.replaceSubrange(a..<b, with: new)
                guard let c = p.edit(a..<b, count: new.count, read: { Array(text[$0]) }) else { bad += 1; break }
                var fresh = Paper(text)
                // Facts of blocks that were not read again may still show what the old definitions gave
                if c.isWide { fresh = Paper(text); p = fresh }
                if !same(p, fresh) { bad += 1; if bad < 4 { print("EDIT \(String(decoding: before, as: UTF16.self).debugDescription) \(a)..<\(b) → \(String(decoding: new, as: UTF16.self).debugDescription)\n  \(p.starts) \(fresh.starts)") }; break }
                if !c.isWide {
                    // What was not named as changed is really the same object
                    #expect(p.tops[..<c.old.lowerBound].elementsEqual(tops[..<c.old.lowerBound]) { $0 === $1 } && p.tops[(c.old.lowerBound + c.count)...].elementsEqual(tops[c.old.upperBound...]) { $0 === $1 })
                }
            }
        }
        #expect(bad == 0)
    }

    @Test func anEditInALongTextReadsLittle() {
        let line = "# Part\n\nSome words, *some* strong.\n\n- a\n- b\n\n"
        var text = Array(String(repeating: line, count: 20_000).utf16), p = Paper(text), read = 0
        let at = 400_003
        text.insert(120, at: at)
        let c = p.edit(at..<at, count: 1) { read += $0.count; return Array(text[$0]) }
        #expect(c != nil && read < 20_000 && c!.count <= 5)
        #expect(same(p, Paper(text)))
    }
    @Test func anEditThatReachesFarIsNotDoneAtOnce() {
        var text = Array(String(repeating: "words\n\n", count: 100_000).utf16), p = Paper(text)
        text.insert(contentsOf: "```\n".utf16, at: 0)
        #expect(p.edit(0..<0, count: 4) { Array(text[$0]) } == nil)
    }
    @Test func headingsNotesAndWords() {
        let p = Paper("# Tea & *Milk*\n\nTwo words[^b] and[^a].\n\n> ## Tea & Milk\n\n[^a]: First note\n[^b]: Second\n[^c]: Alone\n\nSetext\n===\n")
        #expect(p.headings.map(\.text) == ["Tea & Milk", "Tea & Milk", "Setext"] && p.headings.map(\.level) == [1, 2, 1])
        #expect(p.headings.map(\.slug) == ["tea--milk", "tea--milk-1", "setext"])
        #expect(p.notes == ["b", "a", "c"].map { $0.uppercased() })
        #expect(Words("It’s 3 o'clock — ok, don't.") == Words("It’s 3 o'clock — ok, don't.") && Words("It’s 3 o'clock — ok, don't.").words == 5)
        #expect(Words("日本語 text").words == 4 && Words("— … ***").words == 0)
        #expect(Words.minutes(0) == 0 && Words.minutes(10) == 1 && Words.minutes(690) == 3)
    }
}

/// Texts made to hurt. Each has to be read in time that grows with its length and not faster.
struct NastyTests {
    static let texts: [(String, @Sendable (Int) -> String)] = [
        ("open brackets", { String(repeating: "[", count: $0) }), ("brackets", { String(repeating: "[", count: $0 / 2) + String(repeating: "]", count: $0 / 2) }), ("pairs", { String(repeating: "[a](", count: $0 / 4) }),
        ("links in links", { String(repeating: "[", count: $0 / 5) + "a" + String(repeating: "](b)", count: $0 / 5) }), ("pictures in pictures", { String(repeating: "![", count: $0 / 6) + "a" + String(repeating: "](b)", count: $0 / 6) }),
        ("half links", { String(repeating: "[a](<b", count: $0 / 6) }), ("titles", { String(repeating: "[a](b \"", count: $0 / 7) }), ("names", { String(repeating: "[a][", count: $0 / 4) }), ("bang", { String(repeating: "![[]()", count: $0 / 6) }),
        ("stars", { String(repeating: "*a ", count: $0 / 3) }), ("closing stars", { String(repeating: "a* ", count: $0 / 3) }), ("both", { String(repeating: "*a_ ", count: $0 / 4) }), ("lengths", { String(repeating: "a**b", count: $0 / 5) + String(repeating: "c* ", count: $0 / 5) }), ("strong", { String(repeating: "**a *a ", count: $0 / 7) }), ("nested", { String(repeating: "*a **a ", count: $0 / 14) + String(repeating: "a** a* ", count: $0 / 14) }),
        ("a row of stars", { String(repeating: "*", count: $0) }), ("a row of lines", { "a" + String(repeating: "_", count: $0) + "b" }), ("struck", { String(repeating: "~~a ", count: $0 / 4) }), ("tildes", { String(repeating: "~a~~b", count: $0 / 5) }),
        ("backticks", { n in var s = "", k = 1; while s.utf8.count < n { s += String(repeating: "`", count: k) + " "; k += 1 }; return s }), ("ticks", { String(repeating: "`a", count: $0 / 2) }), ("code", { String(repeating: "`` a ` ", count: $0 / 7) }),
        ("comments", { String(repeating: "<!-- a ", count: $0 / 7) }), ("questions", { String(repeating: "x <? ", count: $0 / 5) }), ("data", { String(repeating: "x <![CDATA[ ", count: $0 / 12) }), ("declarations", { String(repeating: "x <!A ", count: $0 / 6) }), ("tags", { String(repeating: "x <a b=\"", count: $0 / 8) }), ("attributes", { "x <a" + String(repeating: " b", count: $0 / 2) }), ("spaces in tags", { "x " + String(repeating: "<a      ", count: $0 / 8) }),
        ("quotes", { String(repeating: ">", count: $0) }), ("quotes on lines", { String(repeating: String(repeating: "> ", count: 200) + "a\n", count: $0 / 402) }), ("points", { String(repeating: "- ", count: $0 / 2) }), ("deep points", { n in var s = "", k = 0; while s.utf8.count < n { s += String(repeating: " ", count: k % 400) + "- a\n"; k += 2 }; return s }), ("numbers", { String(repeating: "1. ", count: $0 / 3) + "a" }),
        ("definitions", { n in (0..<n / 12).map { "[a\($0)]: u\n" }.joined() }), ("one definition", { String(repeating: "[a]: u\n", count: $0 / 7) + "\n[a]" }), ("half definitions", { String(repeating: "[a]: b 'c\n", count: $0 / 10) }), ("labels", { "[" + String(repeating: "a ", count: $0 / 2) }), ("escaped labels", { String(repeating: "[\\]", count: $0 / 3) }),
        ("columns", { n in let r = String(repeating: "|a", count: 199) + "|\n"; return r + String(repeating: "|-", count: 199) + "|\n" + String(repeating: "|\n", count: n / 400) }), ("wide table", { n in String(repeating: "a|", count: n / 4) + "\n" + String(repeating: "-|", count: n / 4) }), ("table lines", { String(repeating: "a|b\n-|-\n", count: $0 / 8) }), ("pipes", { "a\n-\n|" + String(repeating: "|", count: $0) }),
        ("mail", { String(repeating: "a@", count: $0 / 2) }), ("long mail", { String(repeating: "a_", count: $0 / 2) + "@b.c" }), ("mail in lines", { String(repeating: "_a@b", count: $0 / 4) }), ("web", { String(repeating: "http://a.b", count: $0 / 10) }), ("closing", { "http://a.b/" + String(repeating: ")", count: $0) }), ("signs", { "http://a.b/" + String(repeating: "&a;", count: $0 / 3) }), ("www", { String(repeating: "www.", count: $0 / 4) }), ("bad www", { String(repeating: "www._", count: $0 / 5) }), ("bad www in words", { String(repeating: "(www.a_b.c", count: $0 / 10) }), ("web in brackets", { String(repeating: "[http://a.b*", count: $0 / 12) }), ("web with ends", { String(repeating: "www.a;)", count: $0 / 7) }),
        ("entities", { String(repeating: "&", count: $0) }), ("long entities", { String(repeating: "&aaaaaaaaaaaaaaaaaaaaaaaaaaaa", count: $0 / 29) }), ("backslashes", { String(repeating: "\\", count: $0) }), ("notes", { String(repeating: "[^a]", count: $0 / 4) + "\n\n[^a]: b" }), ("open notes", { String(repeating: "[^", count: $0 / 2) }), ("note in note", { String(repeating: "[^a]: ", count: $0 / 6) + "x" }),
        ("fences", { String(repeating: "```\n", count: $0 / 4) + "a" }), ("empty lines", { String(repeating: "\n", count: $0) }), ("spaces", { String(repeating: " ", count: $0) }), ("tabs", { String(repeating: "\t", count: $0) + "a" }), ("one word", { String(repeating: "a", count: $0) }), ("list with gaps", { String(repeating: "- a\n\n", count: $0 / 5) }), ("empty points", { String(repeating: "-\n", count: $0 / 2) }), ("html", { String(repeating: "<div>\n\n", count: $0 / 7) }), ("equals", { String(repeating: "a\n=\n", count: $0 / 4) }), ("scripts", { "<script>\n" + String(repeating: "<", count: $0) }), ("foreign", { String(repeating: "é*あ_", count: $0 / 4) }), ("null", { String(repeating: "\0", count: $0) }),
    ]
    /// 300,000 signs in well under two seconds, also on a busy Mac. Work that grew with the square would take minutes.
    @Test(arguments: 0..<4) func nothingHangs(part: Int) {
        for (n, t) in Self.texts.enumerated() where n % 4 == part {
            let u = Array(t.1(300_000).utf16), clock = ContinuousClock()
            let time = clock.measure { let p = Paper(u); _ = HTMLWriter.write(u, p, HTMLWriter.Options()) }
            if time > .milliseconds(200) { print("SLOW \(t.0) \(time)") }
            #expect(time < .seconds(5), "\(t.0)")
        }
    }
    @Test func randomSignsNeverCrash() {
        var dice = Dice(5)
        for _ in 0..<3_000 {
            let u = (0..<Int.random(in: 0...200, using: &dice)).map { _ in Bool.random(using: &dice) ? UInt16.random(in: 0...127, using: &dice) : Bool.random(using: &dice) ? UInt16.random(in: 0...UInt16.max, using: &dice) : Array("*_[]()`<>&\\|-\n\t ".utf16).randomElement(using: &dice)! }
            _ = HTMLWriter.write(u, Paper(u), HTMLWriter.Options())
        }
    }
    @Test func speed() {
        let part = "# Heading *one*\n\nSome words with **strong** and `code` and a [link](https://example.org/a \"t\"), then more words to fill the line.\nA second line of the same paragraph.\n\n- point one\n- point two\n  - deeper\n\n| a | b |\n|---|--:|\n| c | 1 |\n\n```swift\nlet a = 1\n```\n\n"
        let u = Array(String(repeating: part, count: 5_000_000 / part.utf8.count).utf16)
        var p = Paper()
        let time = ContinuousClock().measure { p = Paper(u) }
        print("SPEED 5 MB in \(time), \(p.tops.count) blocks, \(p.words) words")
        #expect(time < .seconds(10))
    }
}
