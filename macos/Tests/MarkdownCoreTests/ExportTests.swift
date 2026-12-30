import AppKit
import Testing
@testable import MarkdownCore

private func picture(_ w: Int, _ h: Int, _ kind: String = "public.png", turn: Int = 1) -> Data {
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
    let d = NSMutableData(), t = CGImageDestinationCreateWithData(d, kind as CFString, 1, nil)!
    CGImageDestinationAddImage(t, c.makeImage()!, [kCGImagePropertyOrientation: turn] as CFDictionary)
    CGImageDestinationFinalize(t)
    return d as Data
}
private func docx(_ s: String, _ p: (String) -> Pictures.File? = { _ in nil }) throws -> Data { let u = Array(s.utf16); return try WordWriter.write(u, Paper(u), .clean, title: "T <1>", picture: p) }

@Suite struct WordTests {
    /// All parts are whole XML, every relation that is used is there.
    private func check(_ d: Data, _ at: SourceLocation = #_sourceLocation) throws -> [String: String] {
        var z = try Zip(d), out: [String: String] = [:]
        for n in z.names {
            let p = try #require(try z.read(n))
            guard n.hasSuffix(".xml") || n.hasSuffix(".rels") else { continue }
            #expect(XMLParser(data: p).parse(), "\(n)", sourceLocation: at)
            out[n] = String(decoding: p, as: UTF8.self)
        }
        for part in ["document", "footnotes"] {
            guard let s = out["word/\(part).xml"], let r = out["word/_rels/\(part).xml.rels"] else { continue }
            for m in s.matches(of: /r:(?:id|embed)="([^"]+)"/) { #expect(r.contains("Id=\"\(m.1)\""), sourceLocation: at) }
        }
        return out
    }
    private func read(_ d: Data) throws -> NSAttributedString { try NSAttributedString(data: d, options: [.documentType: NSAttributedString.DocumentType.officeOpenXML], documentAttributes: nil) }

    @Test func everythingIsThere() throws {
        let s = "# Head *one*\n\nText **bold** `code` [web](https://a.org/?x=1&y=2) [in](#head-one) [bad](javascript:x) a[^n] b[^n]\n\n3. three\n4. four\n   - deep\n\n1. again\n\n- [x] done\n- [ ] open\n\n> quote\n> > in\n\n| a | b |\n|:-:|--:|\n| 1 | 2 |\n\n```swift\nlet x = 1\n\n// end\n```\n\n<b>raw</b>\n\n![p](p.png) ![w](https://a.org/i.png)\n\n---\n\n[^n]: note & more\n\n[^lost]: nobody\n"
        let file = Pictures.File(data: picture(40, 20), ending: "png", mime: "image/png", size: CGSize(width: 40, height: 20))
        let d = try docx(s) { $0 == "p.png" ? file : nil }, x = try check(d), body = try #require(x["word/document.xml"])
        #expect(body.contains("w:val=\"Heading1\"") && body.contains("<w:hyperlink w:anchor=\"h1\">") && body.contains("w:name=\"h1\""))
        #expect(body.components(separatedBy: "<w:footnoteReference ").count == 2)
        #expect(x["word/footnotes.xml"]?.contains("note &amp; more") == true && body.contains("nobody"))
        #expect(!body.contains("javascript") && x["word/_rels/document.xml.rels"]?.contains("javascript") == false)
        #expect(x["word/_rels/document.xml.rels"]?.contains("https://a.org/?x=1&amp;y=2") == true)
        #expect(x["word/numbering.xml"]?.contains("<w:startOverride w:val=\"3\"/>") == true)
        #expect(body.contains("<wp:extent") && body.contains("&lt;b&gt;"))
        let r = try read(d).string
        for w in ["Head one", "bold", "three", "deep", "done", "quote", "let x = 1", "// end", "raw", "nobody"] { #expect(r.contains(w), "\(w)") }
    }
    /// Whatever the text: whole XML, and macOS reads all words back.
    @Test func anyText() throws {
        var dice = Dice(6)
        let bits = ["# ", "- ", "1. ", "> ", "a", "bb ", "\n", "\n\n", "**", "*", "`", "[a](b)", "![x](y)", "[^1]", "\n[^1]: ", "|", "|-|-|\n", "```\n", "    ", "<b>", "&", "\u{1}", "\u{FFFE}", "\t", "😀", "~~", "\\", "[ ] ", "---\n"]
        for _ in 0..<1_500 { _ = try check(docx((0..<Int.random(in: 1...40, using: &dice)).map { _ in bits.randomElement(using: &dice)! }.joined())) }
        #expect(try !docx("").isEmpty)
    }
}

@Suite struct PageTests {
    /// One picture, mentioned very often, must not make a page of many gigabytes.
    @Test func picturesHaveALimit() {
        let u = Array(String(repeating: "![name](a.png) ", count: 50).utf16)
        var o = PageWriter.Options(); o.mostPictures = 15_000
        let p = PageWriter.write(u, Paper(u), .clean, title: "", o) { _ in Pictures.File(data: Data(count: 3_000), ending: "png", mime: "image/png", size: .zero) }
        #expect(p.components(separatedBy: "src=\"data:").count - 1 == 3 && p.components(separatedBy: "class=\"missing\"").count - 1 == 47)
    }
    private func page(_ s: String, _ o: PageWriter.Options = .init()) -> String { let u = Array(s.utf16), p = Paper(u); return PageWriter.write(u, p, .clean, title: PageWriter.title(u, p, else: "file"), o) { $0 == "p.png" ? Pictures.File(data: Data([1]), ending: "png", mime: "image/png", size: .zero) : nil } }
    @Test func nothingRunsOrLoads() {
        let s = "# T\n\n<script>alert(1)</script>\n\n<img src=x onerror=alert(1)>\n\na <b onclick=x>b</b> [j](javascript:alert(1)) [d](data:text/html,x) [v]( vbscript:x) [jj](java&#10;script:x) ![w](https://a.org/i.png \"\\\"><script>\") ![p](p.png) ![o](../o.png)\n\n```\"><script>\nx</code><script>\n```\n\n[^1]: <iframe>\n"
        let p = page(s)
        #expect(!p.contains("<script") && !p.contains("<img src=x") && !p.contains("<b on") && !p.contains("<iframe"))
        #expect(p.range(of: "href=\"\\s*(javascript|data|vbscript)", options: [.regularExpression, .caseInsensitive]) == nil)
        #expect(p.contains("default-src 'none'") && p.contains("src=\"data:image/png;base64,AQ==\"") && !p.contains("<img src=\"http"))
        #expect(p.contains("<title>T</title>"))
        var o = PageWriter.Options(); o.usesHTML = true; o.loadsWeb = true
        let q = page(s, o)
        #expect(q.contains("<script>alert") && q.contains("<img src=\"https://a.org/i.png\"") && !q.contains("Content-Security"))
        o.usesHTML = false
        #expect(page(s, o).contains("img-src data: https: http:"))
    }
    /// With HTML shown as text, the only tags are ours.
    @Test func anyText() throws {
        var dice = Dice(8)
        let bits = ["<", ">", "\"", "'", "script", "javascript:", "[", "](", ")", "![", "`", "\n", "&lt;", "&#60;", "a", " ", "<!--", "-->", "<a ", "href=", "onclick=", "http://x.y/", "\\", "|", "*", "[^1]", "```", "- "]
        for _ in 0..<5_000 {
            let p = page((0..<Int.random(in: 1...30, using: &dice)).map { _ in bits.randomElement(using: &dice)! }.joined())
            let body = p.components(separatedBy: "<main>")[1]
            for m in body.matches(of: /<\/?([a-z0-9]*)([^>]*)>/) {
                #expect(["main", "body", "html", "p", "a", "em", "strong", "del", "code", "pre", "ul", "ol", "li", "h1", "h2", "blockquote", "hr", "br", "table", "thead", "tbody", "tr", "th", "td", "span", "sup", "section", "input", "img"].contains(String(m.1)), "\(m.0)")
                #expect(!m.2.contains(" on") && !m.2.lowercased().contains("href=\"javascript"), "\(m.0)")
            }
        }
    }
    @Test func titles() {
        func title(_ s: String) -> String { let u = Array(s.utf16); return PageWriter.title(u, Paper(u), else: "f") }
        #expect(title("---\nTitle: \"A b\"\n---\n# C") == "A b")
        #expect(title("x\n\n## C *d*") == "C d")
        #expect(title("x") == "f")
        #expect(!page("---\ntitle: A\n---\n").contains("title: A\n---"))
    }
}

@Suite struct PictureTests {
    let place = Place()
    @Test func onlyFromTheFolder() throws {
        let inside = place.file("in"), f = inside.appendingPathComponent("t.md"), manager = FileManager.default
        try manager.createDirectory(at: inside.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try picture(30, 10).write(to: inside.appendingPathComponent("sub/a b.png"))
        try picture(30, 10).write(to: place.file("out.png"))
        try manager.createSymbolicLink(at: inside.appendingPathComponent("link.png"), withDestinationURL: place.file("out.png"))
        let r = Pictures.Rules(file: f, folder: nil)
        guard case .file(let u) = Pictures.place("sub/a%20b.png", r) else { Issue.record("not inside"); return }
        #expect(try Pictures.load(u).size == CGSize(width: 30, height: 10))
        for a in ["../out.png", "link.png", place.file("out.png").path, "sub/../../out.png", "file://" + place.file("out.png").path] { guard case .outside = Pictures.place(a, r) else { Issue.record("\(a) is shown"); continue } }
        for a in ["https://a.org/x.png", "//a.org/x.png", "HTTP://a.org"] { #expect(Pictures.place(a, r) == .web, "\(a)") }
        for a in ["/net/a/x.png", "data:image/png;base64,AA", "file://server/x.png", "ftp://a/x.png"] { #expect(Pictures.place(a, r) == .nowhere, "\(a)") }
        guard case .file = Pictures.place("../out.png", Pictures.Rules(file: f, folder: place.url)) else { Issue.record("open folder"); return }
        guard case .file = Pictures.place("../out.png", Pictures.Rules(file: f, folder: nil, allowed: [place.file("out.png").standardizedFileURL.path])) else { Issue.record("allowed"); return }
        #expect(Pictures.place("a.png", Pictures.Rules(file: nil, folder: nil)) == .nowhere)
    }
    /// A stranger's text in the home folder must not reach everything in it.
    @Test func homeFolderIsNotOpen() throws {
        let home = place.file("home"), manager = FileManager.default
        try manager.createDirectory(at: home.appendingPathComponent("Pictures"), withIntermediateDirectories: true)
        for n in ["Pictures/a.png", "beside.png"] { try picture(3, 3).write(to: home.appendingPathComponent(n)) }
        for (f, d) in [(home.appendingPathComponent("x.md"), nil), (place.file("x.md"), nil), (home.appendingPathComponent("Pictures/x.md"), home)] as [(URL, URL?)] {
            var r = Pictures.Rules(file: f, folder: d); r.home = home
            if case .outside = Pictures.place(home.appendingPathComponent("Pictures/a.png").path, r) { #expect(d == nil) } else { #expect(d != nil) }
        }
        var r = Pictures.Rules(file: home.appendingPathComponent("x.md"), folder: nil); r.home = home
        if case .file = Pictures.place("beside.png", r) {} else { Issue.record("beside") }
    }
    @Test func kinds() throws {
        try Data("<svg/>".utf8).write(to: place.file("a.png"))
        #expect(throws: Trouble.self) { try Pictures.load(place.file("a.png")) }
        #expect(throws: Trouble.self) { try Pictures.load(place.file("none.png")) }
        #expect(throws: Trouble.self) { try Pictures.load(place.url) }
        mkfifo(place.file("pipe.png").path, 0o600)
        #expect(throws: Trouble.self) { try Pictures.load(place.file("pipe.png")) }
        // Turned by its mark
        try picture(60, 20, "public.jpeg", turn: 6).write(to: place.file("t.jpg"))
        #expect(try Pictures.load(place.file("t.jpg")).size == CGSize(width: 20, height: 60))
        #expect(try Pictures.export(place.file("t.jpg")).size == CGSize(width: 20, height: 60))
        try picture(60, 20, "public.tiff").write(to: place.file("t.tiff"))
        #expect(try Pictures.export(place.file("t.tiff")).ending == "png")
        // Says it is huge
        var big = picture(8, 8)
        big.replaceSubrange(16..<24, with: [0, 1, 0, 0, 0, 1, 0, 0])
        try big.write(to: place.file("big.png"))
        #expect(throws: Trouble.self) { try Pictures.load(place.file("big.png")) }
    }
}

@Suite struct FolderTests {
    /// macOS stops a pattern that needs too much memory. Then what was found is not all, and that is said.
    @Test func patternThatNeedsTooMuch() throws {
        let t = "bbc " + String(repeating: "ab", count: 2_000_000) + " abc"
        let f = try Finder("(?:a|b)+c", isPattern: true).find(t, seconds: 20)
        #expect(f.places.count == 2 || f.isLate, "\(f)")
    }
    let place = Place()
    @Test func listsAndFinds() throws {
        let m = FileManager.default
        for d in ["b", "empty", ".hidden", "b/deep"] { try m.createDirectory(at: place.file(d), withIntermediateDirectories: true) }
        for (n, t) in [("a10.md", "one\r\ntwo Word\r\nthree"), ("a2.md", "word words\n\nWORD"), ("b/c.markdown", "x"), ("b/deep/d.txt", "say 😀 word"), (".hidden/h.md", "word"), ("p.png", "word"), (".x.md", "word"), ("old.md", "")] { try Data(t.utf8).write(to: place.file(n)) }
        try Data([0x67, 0xFC, 0x20, 0x77, 0x6F, 0x72, 0x64]).write(to: place.file("old.md"))
        try m.createSymbolicLink(at: place.file("loop"), withDestinationURL: place.url)
        let f = Folder.read(place.url)
        #expect(f.items.map { "\($0.level)\($0.name)" } == ["0b", "1deep", "2d.txt", "1c.markdown", "0a2.md", "0a10.md", "0old.md"])
        let files = f.items.filter { !$0.isFolder }.map(\.url), s = try Finder("word").search(files)
        #expect(s.hits.map { "\($0.url.lastPathComponent) \($0.number)" } == ["d.txt 1", "a2.md 1", "a2.md 1", "a2.md 3", "a10.md 2", "old.md 1"])
        for h in s.hits { #expect((h.line as NSString).substring(with: NSRange(location: h.mark.lowerBound, length: h.mark.count)).lowercased() == "word") }
        #expect(try Finder("word", isWhole: true).search(files).hits.count == 5)
        #expect(try Finder("Word", minds: true).search(files).hits.count == 1)
        #expect(try Finder("word").search(files, most: 2).isCut)
        #expect(try Finder("c.mark").search(files).names.count == 1)
    }
    @Test func patterns() throws {
        #expect(throws: Trouble.self) { try Finder("(", isPattern: true).find("a") }
        let t = "a1 b22\nc3", f = Finder("([a-z])(\\d+)", isPattern: true), g = try f.find(t)
        #expect(g.places == [0..<2, 3..<6, 7..<9])
        #expect(try f.replaceAll(g, with: "$2$1", in: t)?.applied(to: t) == "1a 22b\n3c")
        #expect(try Finder("^", isPattern: true).find("a\nb").places.isEmpty)
        #expect(try Finder("^b$", isPattern: true).find("a\nb\n").places == [2..<3])
        let plain = Finder("a.b"), p = try plain.find("a.b axb")
        #expect(try plain.replaceAll(p, with: "$1\\", in: "a.b axb")?.applied(to: "a.b axb") == "$1\\ axb")
        #expect(try Finder("x").find(String(repeating: "x", count: 30_000)).isCut)
        // Looks around still count when replacing
        let l = Finder("(?<=a)b(?=c)", isPattern: true)
        #expect(try l.replaceAll(l.find("abc b"), with: "<$0>", in: "abc b")?.applied(to: "abc b") == "a<b>c b")
    }
    /// A pattern that would never end is stopped.
    @Test func nastyPattern() throws {
        let start = ContinuousClock.now, f = try Finder("(a+)+$", isPattern: true).find(String(repeating: "a", count: 40) + "!", seconds: 0.5)
        #expect(ContinuousClock.now - start < .seconds(20))
        #expect(f.isLate || f.places.isEmpty)
    }
}

@Suite struct RepeatedPictureTests {
    /// In PDF and Word files a picture is in there once, however often it is shown.
    @Test func once() throws {
        var dice = Dice(3)
        let c = CGContext(data: nil, width: 300, height: 300, bitsPerComponent: 8, bytesPerRow: 1_200, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        for k in 0..<360_000 { c.data!.storeBytes(of: UInt8.random(in: 0...255, using: &dice), toByteOffset: k, as: UInt8.self) }
        let place = Place(), f = place.file("a.png"), png = NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
        try png.write(to: f)
        let file = try Pictures.export(f), state = PictureState.ready(try Pictures.load(f))
        func sizes(_ n: Int) throws -> (Int, Int) {
            let u = Array(String(repeating: "![](a.png)\n\n", count: n).utf16), p = Paper(u)
            return (try Pager.pdf(u, p, .init(), .init()) { _ in state }.count, try WordWriter.write(u, p, .clean, title: "") { _ in file }.count)
        }
        let one = try sizes(1), many = try sizes(20)
        #expect(many.0 < one.0 * 2 && many.1 < one.1 * 2, "\(one) \(many)")
    }
}
