import Foundation
import Testing
@testable import MarkdownCore

/// macOS has a CommonMark parser built in. For random texts its result has to be the same as ours: the same words, with the same marks, in the same blocks.
struct OracleTests {
    /// One line for each run of text: its blocks from the outside in, its marks, its words.
    static func system(_ s: String) -> [String]? {
        var o = AttributedString.MarkdownParsingOptions()
        o.interpretedSyntax = .full
        o.allowsExtendedAttributes = false
        guard let a = try? AttributedString(markdown: s, options: o) else { return nil }
        var out: [String] = []
        for r in a.runs {
            var line = ""
            for c in (r.presentationIntent?.components ?? []).reversed() {
                switch c.kind {
                case .paragraph: line += "p"
                case .header(let n): line += "h\(n)"
                case .orderedList: line += "o"
                case .unorderedList: line += "u"
                case .listItem(let n): line += "i\(n)"
                case .codeBlock(let l): line += "c(\(l ?? ""))"
                case .blockQuote: line += "q"
                case .thematicBreak: line += "r"
                case .table: line += "t"
                case .tableHeaderRow: line += "H"
                case .tableRow(let n): line += "R\(n)"
                case .tableCell(let n): line += "C\(n)"
                @unknown default: line += "?"
                }
                line += " "
            }
            let i = r.inlinePresentationIntent ?? []
            var marks = ""
            if i.contains(.emphasized) { marks += "e" }
            if i.contains(.stronglyEmphasized) { marks += "s" }
            if i.contains(.code) { marks += "`" }
            if i.contains(.strikethrough) { marks += "~" }
            if r.link != nil || r.imageURL != nil { marks += "l" }
            var words = String(a[r.range].characters)
            if i.contains(.softBreak) { words = " " }
            if i.contains(.lineBreak) { words = "\n" }
            out.append(line + "|" + marks + "|" + words)
        }
        return Self.joined(out)
    }
    /// Runs with the same look become one.
    static func joined(_ all: [String]) -> [String] {
        var out: [String] = []
        for l in all {
            let k = l.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
            if k[2].isEmpty { continue }
            if let last = out.last, last.hasPrefix("\(k[0])|\(k[1])|") { out[out.count - 1] = last + k[2] } else { out.append(l) }
        }
        return out
    }
    static func ours(_ s: String) -> [String] {
        let u = Array(s.utf16), p = Paper(u)
        var out: [String] = []
        u.withUnsafeBufferPointer { b in
            func look(_ x: Block, _ path: String, _ base: Int) {
                switch x.kind {
                case .paragraph, .heading, .cell:
                    var line = path
                    if x.kind == .paragraph { line += "p " } else if case .heading(let n) = x.kind { line += "h\(n) " }
                    var e = 0, s = 0, d = 0, l = 0
                    for t in InlineParser.parse(Leaf(b, x.pieces, base, isCell: x.kind == .cell), p.references) {
                        var text = "", isCode = false
                        switch t.kind {
                        case .text(let x): text = x
                        case .html(let x): text = x
                        case .code(let x): text = x; isCode = true
                        case .softBreak: text = " "
                        case .hardBreak: text = "\n"
                        case .open(.emphasis): e += 1
                        case .close(.emphasis): e -= 1
                        case .open(.strong): s += 1
                        case .close(.strong): s -= 1
                        case .open(.strike): d += 1
                        case .close(.strike): d -= 1
                        case .open(.link), .open(.image): l += 1
                        case .close(.link), .close(.image): l -= 1
                        case .note: break
                        }
                        out.append(line + "|" + (e > 0 ? "e" : "") + (s > 0 ? "s" : "") + (isCode ? "`" : "") + (d > 0 ? "~" : "") + (l > 0 ? "l" : "") + "|" + text)
                    }
                case .quote: x.children.forEach { look($0, path + "q ", base) }
                case .list(let start, _): for (n, i) in x.children.enumerated() { for c in i.children { look(c, path + (start == nil ? "u " : "o ") + "i\((start ?? 1) + n) ", base) } }
                case .code(let info, let isFenced): out.append(path + "c(\(isFenced ? info : "")) ||" + HTMLWriter.code(b, x, base))
                case .html: out.append(path + "||" + HTMLWriter.code(b, x, base))
                case .rule: out.append(path + "r ||⸻")
                case .table: for (n, r) in x.children.enumerated() { for (k, c) in r.children.enumerated() { look(c, path + "t " + (n == 0 ? "H " : "R\(n) ") + "C\(k) ", base) } }
                default: break
                }
            }
            for (n, t) in p.tops.enumerated() { t.blocks.forEach { look($0, "", p.starts[n]) } }
        }
        return joined(out)
    }

    static let bits = ["a", "b", "c d", " ", " ", "  ", "\n", "\n", "\n\n", "*", "**", "_", "__", "`", "``", "```\n", "~~~\n", "- ", "+ ", "1. ", "2) ", "> ", ">", "# ", "## ", "===\n", "---\n", "***\n", "    ", "\t", "[", "]", "(", ")", "[a](b)", "![", "[r]", "[r]: /u\n", "\\", "|", "| a | b |\n|---|---|\n| c | d |\n", "~~", "&amp;", "&", "x\ny", "é", "“", "."]

    /// Shows the first differences with the shortest text that has them.
    static func differences(_ seeds: Range<Int>, _ bits: [String]) -> [(String, [String], [String])] {
        var out: [(String, [String], [String])] = []
        for seed in seeds {
            var dice = Dice(UInt64(seed + 1))
            var parts = (0..<Int.random(in: 2...14, using: &dice)).map { _ in bits.randomElement(using: &dice)! }
            // Whether spaces at the start of a line are left out in code and after `\\` is seen differently; so is a block of code with nothing in it
            func plain(_ l: [String]) -> [String] { l.map { $0.contains("c(") ? $0 : $0.replacingOccurrences(of: "[ \t\n]+", with: " ", options: .regularExpression).replacingOccurrences(of: "| ", with: "|") }.filter { !$0.hasSuffix("||") || !$0.contains("c(") } }
            func differs(_ p: [String]) -> Bool { let s = p.joined(); return system(s).map { plain($0) != plain(ours(s)) } ?? false }
            guard differs(parts) else { continue }
            var k = 0
            while k < parts.count { var less = parts; less.remove(at: k); if differs(less) { parts = less; k = 0 } else { k += 1 } }
            let s = parts.joined()
            out.append((s, system(s)!, ours(s)))
        }
        return out
    }

    /// Left out is where macOS itself does not follow the description: struck text next to other signs, a second table in one paragraph,
    /// a line of signs right after a definition, links without an address and pictures without words, which it does not report, and settings at the top.
    @Test func sameAsMacOS() {
        let bits = Self.bits.filter { !["~~", "~~~\n", "[r]: /u\n"].contains($0) && !$0.hasPrefix("| a |") } + ["\n\n| a | b |\n|:--|--:|\n| *c* | `d` |\n", "\n\n[r]: /u 't'\n\n", "<!-- x -->", "<div>\n", "http:", "&#65;"]
        let all = Self.differences(0..<12_000, bits).filter { !$0.0.contains("()") && !$0.0.contains("( )") && !$0.0.contains("![]") && !$0.0.hasPrefix("---\n") }
        for (s, a, b) in all.prefix(8) { print("TEXT \(s.debugDescription)\n  macOS \(a)\n  ours  \(b)") }
        #expect(all.isEmpty, "\(all.count) differ")
    }
}
