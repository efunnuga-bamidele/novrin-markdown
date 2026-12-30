import Foundation

/// Writes HTML. The plain form is the one the description of CommonMark uses; exports add to it.
public struct HTMLWriter {
    public struct Options: Sendable {
        /// HTML in the text is used as it is. Otherwise it is shown.
        public var usesHTML = false
        /// Addresses that could run something lead nowhere.
        public var isSafe = true
        /// Names for headings, and colours in code.
        public var isRich = false
        /// Pictures from the web are loaded by the page. Otherwise a link stands there.
        public var loadsWeb = false
        public init() {}
        static let plain: Options = { var o = Options(); o.usesHTML = true; o.isSafe = false; o.loadsWeb = true; return o }()
    }

    private let u: Units
    private let paper: Paper
    private let options: Options
    /// Gives the picture as `data:` address, or nil when it cannot be had.
    private let picture: (String) -> String?
    private var out = ""
    private var base = 0
    private let numbers: [String: Int]
    private var used: [String: Int] = [:]
    private var slugs: [String: Int] = [:]
    private var noteBlocks: [String: (Block, Int)] = [:]

    public static func write(_ text: [UInt16], _ paper: Paper, _ options: Options, picture: (String) -> String? = { _ in nil }) -> String {
        withoutActuallyEscaping(picture) { picture in
            text.withUnsafeBufferPointer { u in
                var w = HTMLWriter(u: u, paper: paper, options: options, picture: picture)
                w.run()
                return w.out
            }
        }
    }
    private init(u: Units, paper: Paper, options: Options, picture: @escaping (String) -> String?) {
        self.u = u; self.paper = paper; self.options = options; self.picture = picture
        numbers = Dictionary(uniqueKeysWithValues: paper.notes.enumerated().map { ($1, $0 + 1) })
    }

    public static func escaped(_ s: String) -> String {
        guard s.utf8.contains(where: { $0 == 38 || $0 == 60 || $0 == 62 || $0 == 34 }) else { return s }
        var o = ""
        o.reserveCapacity(s.utf8.count + 16)
        for c in s.unicodeScalars { switch c { case "&": o += "&amp;"; case "<": o += "&lt;"; case ">": o += "&gt;"; case "\"": o += "&quot;"; default: o.unicodeScalars.append(c) } }
        return o
    }
    /// An address as it may stand in HTML: signs that addresses cannot have as `%20`.
    static func address(_ s: String) -> String {
        var o = ""
        let b = Array(s.utf8), fine = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~:/?#@!$&'()*+,;=".utf8)
        for (n, c) in b.enumerated() {
            if c == 38 { o += "&amp;" } else if fine.contains(c) || c == 37 && n + 2 < b.count && UInt16(b[n + 1]).isHex && UInt16(b[n + 2]).isHex { o.unicodeScalars.append(Unicode.Scalar(c)) } else { o += "%" + (c < 16 ? "0" : "") + String(c, radix: 16, uppercase: true) }
        }
        return o
    }

    private mutating func run() {
        for (n, t) in paper.tops.enumerated() {
            base = paper.starts[n]
            for b in t.blocks { block(b, isTight: false) }
        }
        guard !noteBlocks.isEmpty else { return }
        out += "<section class=\"footnotes\">\n<ol>\n"
        for l in paper.notes {
            guard let (b, at) = noteBlocks[l] else { continue }
            base = at
            let id = numbers[l] ?? 0
            out += "<li id=\"fn-\(id)\">\n"
            for (n, c) in b.children.enumerated() {
                block(c, isTight: false)
                if n == b.children.count - 1, c.kind == .paragraph, used[l] != nil, out.hasSuffix("</p>\n") { out.removeLast(5); out += " \(back(id))</p>\n" } else if n == b.children.count - 1, used[l] != nil { out += "<p>\(back(id))</p>\n" }
            }
            out += "</li>\n"
        }
        out += "</ol>\n</section>\n"
    }
    private func back(_ id: Int) -> String { "<a href=\"#fnref-\(id)\" class=\"back\">↩</a>" }

    private mutating func block(_ b: Block, isTight: Bool) {
        switch b.kind {
        case .paragraph:
            if isTight { inline(b); if !out.hasSuffix("\n") { out += "\n" } } else { out += "<p>"; inline(b); out += "</p>\n" }
        case .heading(let level):
            if options.isRich {
                let text = InlineParser.parse(Leaf(u, b.pieces, base), paper.references).plain.trimmingCharacters(in: .whitespacesAndNewlines)
                out += "<h\(level) id=\"\(Self.escaped(Paper.slug(text, &slugs)))\">"
            } else { out += "<h\(level)>" }
            inline(b)
            out += "</h\(level)>\n"
        case .quote:
            out += "<blockquote>\n"
            for c in b.children { block(c, isTight: false) }
            out += "</blockquote>\n"
        case .list(let start, let tight):
            let tag = start == nil ? "ul" : "ol"
            out += "<\(tag)" + (start.map { $0 == 1 ? "" : " start=\"\($0)\"" } ?? "")
            if options.isRich, b.children.contains(where: { if case .item(.some, _) = $0.kind { true } else { false } }) { out += " class=\"tasks\"" }
            out += ">\n"
            for c in b.children { item(c, isTight: tight) }
            out += "</\(tag)>\n"
        case .item: item(b, isTight: true)
        case .code(let info, _):
            let language = info.split(whereSeparator: { $0 == " " || $0 == "\t" }).first.map(String.init) ?? ""
            out += "<pre><code" + (language.isEmpty ? "" : " class=\"language-\(Self.escaped(language))\"") + ">"
            let text = code(b)
            out += options.isRich ? CodeColours.html(text, language) : Self.escaped(text)
            out += "</code></pre>\n"
        case .html:
            if options.usesHTML { out += code(b) } else { out += "<pre class=\"html\"><code>\(Self.escaped(code(b)))</code></pre>\n" }
        case .rule: out += "<hr />\n"
        case .table(let aligns): table(b, aligns)
        case .note(let label): if noteBlocks[label] == nil { noteBlocks[label] = (b, base) }
        case .row, .cell, .definitions, .settings: break
        }
    }
    private mutating func item(_ b: Block, isTight: Bool) {
        out += "<li>"
        if case .item(let task?, _) = b.kind { out += "<input type=\"checkbox\"\(task ? " checked=\"\"" : "") disabled=\"\" /> " }
        for (n, c) in b.children.enumerated() {
            // A paragraph of a tight point stands right behind its sign
            if isTight, c.kind == .paragraph { inline(c); if n < b.children.count - 1 { out += "\n" } } else {
                if n == 0 { out += "\n" }
                block(c, isTight: isTight)
            }
        }
        out += "</li>\n"
    }
    private mutating func table(_ b: Block, _ aligns: [Align]) {
        out += "<table>\n"
        for (n, r) in b.children.enumerated() {
            guard case .row(let isHead) = r.kind else { continue }
            if isHead { out += "<thead>\n" } else if n == 1 { out += "<tbody>\n" }
            out += "<tr>\n"
            let tag = isHead ? "th" : "td"
            for (k, a) in aligns.enumerated() {
                let s = switch a { case .none: ""; case .left: " align=\"left\""; case .centre: " align=\"center\""; case .right: " align=\"right\"" }
                out += "<\(tag)\(s)>"
                if k < r.children.count { inline(r.children[k]) }
                out += "</\(tag)>\n"
            }
            out += "</tr>\n"
            if isHead { out += "</thead>\n" }
        }
        if b.children.count > 1 { out += "</tbody>\n" }
        out += "</table>\n"
    }
    private func code(_ b: Block) -> String { Self.code(u, b, base) }
    static func code(_ u: Units, _ b: Block, _ base: Int) -> String {
        var s = ""
        for p in b.pieces { s += String(repeating: " ", count: p.pad) + u.string(p.start + base, p.end + base) + "\n" }
        return s
    }

    private mutating func inline(_ b: Block) {
        let tokens = InlineParser.parse(Leaf(u, b.pieces, base, isCell: b.kind == .cell), paper.references)
        var k = 0
        while k < tokens.count {
            let t = tokens[k]
            k += 1
            switch t.kind {
            case .text(let s): out += Self.escaped(s)
            case .code(let s): out += "<code>\(Self.escaped(s))</code>"
            case .html(let s): out += options.usesHTML ? s : Self.escaped(s)
            case .softBreak: out += "\n"
            case .hardBreak: out += "<br />\n"
            case .note(let l):
                guard let n = numbers[l] else { break }
                let times = used[l, default: 0]
                used[l] = times + 1
                out += "<sup class=\"footnote-ref\"><a href=\"#fn-\(n)\"\(times == 0 ? " id=\"fnref-\(n)\"" : "")>\(n)</a></sup>"
            case .open(.emphasis): out += "<em>"
            case .close(.emphasis): out += "</em>"
            case .open(.strong): out += "<strong>"
            case .close(.strong): out += "</strong>"
            case .open(.strike): out += "<del>"
            case .close(.strike): out += "</del>"
            case .open(.link(let target, _)):
                let a = options.isSafe && !Links.isHarmless(target.address) ? "" : target.address
                out += "<a href=\"\(Self.address(a))\"" + (target.title.map { " title=\"\(Self.escaped($0))\"" } ?? "") + ">"
            case .close(.link): out += "</a>"
            case .open(.image(let target)):
                // The words between are what is read when the picture is not seen
                var depth = 1, inner: [Token] = []
                while k < tokens.count {
                    if case .open(.image) = tokens[k].kind { depth += 1 } else if case .close(.image) = tokens[k].kind { depth -= 1 }
                    k += 1
                    if depth == 0 { break }
                    inner.append(tokens[k - 1])
                }
                image(target, inner.plain)
            case .close(.image): break
            }
        }
    }
    private mutating func image(_ t: Target, _ words: String) {
        let title = t.title.map { " title=\"\(Self.escaped($0))\"" } ?? ""
        func tag(_ a: String) -> String { "<img src=\"\(a)\" alt=\"\(Self.escaped(words))\"\(title) />" }
        guard options.isSafe else { out += tag(Self.address(t.address)); return }
        if Links.isWeb(t.address) {
            out += options.loadsWeb ? tag(Self.address(t.address)) : "<a href=\"\(Self.address(t.address))\"\(title)>\(Self.escaped(words.isEmpty ? t.address : words))</a>"
        } else if let data = picture(t.address) { out += tag(data) } else { out += "<span class=\"missing\">\(Self.escaped(words.isEmpty ? t.address : words))</span>" }
    }
}
