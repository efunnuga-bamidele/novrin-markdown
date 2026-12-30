import AppKit
import PDFKit
import Testing
@testable import MarkdownCore

func pdf(_ s: String, _ change: (inout Pager.Options) -> Void = { _ in }) throws -> PDFDocument {
    let u = Array(s.utf16)
    var o = Pager.Options()
    o.sheet = .a4
    change(&o)
    return try #require(PDFDocument(data: try Pager.pdf(u, Paper(u), Render.Options(), o, picture: { _ in .web })))
}

@Suite struct PagerTests {
    @Test func linksAndOutline() throws {
        let long = (0..<120).map { "Paragraph \($0) with some words in it.\n\n" }.joined()
        let d = try pdf("# Top\n\n[web](https://example.org/a) [down](#far-away) [bad](javascript:x) note[^1]\n\n\(long)\n\n## Far away\n\nend\n\n[^1]: The note") { $0.title = "Title" }
        #expect(d.pageCount > 3)
        #expect(d.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String == "Title")
        let first = try #require(d.page(at: 0)), a = first.annotations
        #expect(a.count == 3)
        #expect(a.contains { ($0.action as? PDFActionURL)?.url?.absoluteString == "https://example.org/a" })
        let inner = a.compactMap { ($0.action as? PDFActionGoTo)?.destination ?? $0.destination }
        #expect(inner.count == 2 && inner.allSatisfy { d.index(for: $0.page!) == d.pageCount - 1 })
        // The link lies where its words are
        let web = try #require(a.first { $0.action is PDFActionURL })
        #expect(first.selection(for: web.bounds)?.string?.contains("web") == true, "\(web.bounds)")
        // Nothing twice, nothing missing
        let all = d.string ?? ""
        for n in 0..<120 { #expect(all.components(separatedBy: "Paragraph \(n) with").count == 2, "\(n)") }
    }
    /// Every line is on one page, whole; headings are not left behind.
    @Test func goodBreaks() throws {
        for extra in 0..<12 {
            let s = String(repeating: "x\n\n", count: extra) + (0..<9).map { "## Heading \($0)\n\nFirst \($0) " + String(repeating: "word ", count: 90) + "last\($0)\n\n| Head\($0) | b |\n|-|-|\n| c | d |\n\n" }.joined()
            let d = try pdf(s)
            for n in 0..<d.pageCount {
                let lines = (d.page(at: n)?.string ?? "").split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && Int($0) == nil }
                #expect(lines.last?.hasPrefix("Heading") != true, "\(extra) \(n)")
                #expect(lines.last?.hasPrefix("Head") != true || lines.last?.hasPrefix("Heading") == true, "\(extra) \(n)")
            }
            for n in 0..<9 { #expect(d.string?.components(separatedBy: "First \(n) ").count == 2) }
        }
    }
    @Test func breaksCover() {
        var dice = Dice(4)
        for _ in 0..<3_000 {
            var y = 0.0
            let b = (0..<Int.random(in: 1...40, using: &dice)).map { _ -> Pager.Band in
                let h = Double.random(in: 1...(Int.random(in: 0...9, using: &dice) == 0 ? 300 : 40), using: &dice)
                defer { y += h + Double.random(in: 0...10, using: &dice) }
                return Pager.Band(top: y, bottom: y + h, staysWithNext: Bool.random(using: &dice), staysWithLast: Bool.random(using: &dice))
            }
            let p = Pager.breaks(b, room: 100)
            // Every strip lies in exactly one page, in order
            for x in b { #expect(p.filter { $0.top <= x.top && x.bottom <= $0.bottom }.count == 1) }
            for q in p { #expect(q.bottom - q.top <= 102 || b.contains { $0.bottom - $0.top > 100 && $0.top == q.top }) }
        }
    }
    @Test func nothingAndHugeCells() throws {
        #expect(try pdf("").pageCount == 1)
        let d = try pdf("| a |\n|-|\n| " + String(repeating: "word ", count: 3_000) + "end |\n\nafter")
        #expect(d.pageCount > 2)
        #expect(d.string?.contains("end") == true && d.string?.contains("after") == true)
        // A long line of code is broken
        let c = try pdf("```\n" + String(repeating: "abc", count: 3_000) + "Z\n```")
        #expect(c.string?.contains("Z") == true)
    }
    /// Pictures for the eye: `LOOK=1`.
    @MainActor @Test func pictures() throws {
        guard ProcessInfo.processInfo.environment["LOOK"] != nil else { return }
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../scratch/look").standardizedFileURL
        let u = try Letters.read(Data(contentsOf: dir.appendingPathComponent("sample.md"))).text, p = Paper(u)
        for style in PageStyle.all {
            for dark in [false, true] {
                var o = Render.Options(); o.style = style; o.isDark = dark
                var r = Render(u, p, o)
                let v = NSTextView(frame: NSRect(x: 0, y: 0, width: 640, height: 100)), s = NSTextStorage(attributedString: r.all()), m = PageLayout(), c = NSTextContainer(size: NSSize(width: 580, height: 1e7))
                s.addLayoutManager(m); m.addTextContainer(c); c.textView = v
                v.textContainerInset = NSSize(width: 30, height: 30); v.backgroundColor = NSColor(ink: style.ink(dark).paper)
                m.ensureLayout(for: c)
                v.frame.size.height = m.usedRect(for: c).height + 60
                let b = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
                v.cacheDisplay(in: v.bounds, to: b)
                try b.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent("\(style.id)-\(dark ? "dark" : "light").png"))
            }
            var o = Render.Options(); o.style = style
            let long = Array((0..<3).flatMap { _ in u })
            try Pager.pdf(long, Paper(long), o, Pager.Options(), picture: { _ in .web }).write(to: dir.appendingPathComponent("\(style.id).pdf"))
        }
    }
    @Test func outline() throws {
        let u = Array("# One\n\na\n\n## Two\n\nb\n\n### Three\n\n# Four\n".utf16), p = Paper(u)
        let pdf = try #require(PDFDocument(data: try Pager.pdf(u, p, .init(), .init()) { _ in .web }))
        let o = try #require(pdf.outlineRoot)
        #expect((0..<o.numberOfChildren).map { o.child(at: $0)?.label } == ["One", "Four"])
        #expect(o.child(at: 0)?.child(at: 0)?.label == "Two" && o.child(at: 0)?.child(at: 0)?.child(at: 0)?.label == "Three")
        #expect(o.child(at: 1)?.destination?.page === pdf.page(at: 0))
    }
}
