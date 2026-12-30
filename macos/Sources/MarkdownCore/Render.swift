import AppKit

public extension NSAttributedString.Key {
    /// Where a link leads, as it stands in the text.
    static let address = NSAttributedString.Key("novrin.address")
    /// The place of the box of a task in the text.
    static let task = NSAttributedString.Key("novrin.task")
    /// A picture that is shown only after a click: its address.
    static let show = NSAttributedString.Key("novrin.show")
    /// Level, slug and words of a heading.
    static let heading = NSAttributedString.Key("novrin.heading")
    /// Number of a note, at its text; and at its mention.
    static let note = NSAttributedString.Key("novrin.note")
    static let mention = NSAttributedString.Key("novrin.mention")
}

/// What is known about a picture.
public enum PictureState: Sendable {
    case loading, web
    /// Lies in a folder that was not opened.
    case outside
    case failed(String)
    case ready(Pictures.Loaded)
}

public final class HeadingMark: NSObject, Sendable {
    public let level: Int, slug, text: String
    init(_ l: Int, _ s: String, _ t: String) { level = l; slug = s; text = t }
}

/// Makes the page: the parsed document as text with looks, for a text view, for the PDF and for the clipboard.
public struct Render {
    public struct Options: Sendable {
        public var style: PageStyle = .clean
        public var isDark = false
        public var zoom = 1.0
        /// On paper nothing can be clicked, and the settings at the top are left out.
        public var isPaper = false
        /// For the clipboard: ordinary marks for tasks, no boxes that only we can draw.
        public var isPlain = false
        public init() {}
    }
    public static let mostCells = 5_000

    private let text: [UInt16]
    private let paper: Paper
    private let options: Options
    private let picture: (String) -> PictureState
    private let ink: PageStyle.Ink
    private let size: Double
    private let numbers: [String: Int]
    private var fonts: [Int: NSFont] = [:]
    private var out = NSMutableAttributedString()
    private var base = 0
    private var slugs: [Int: String] = [:]

    /// `offset` is where `text` begins in the whole document, when it is only a part of it.
    public init(_ text: [UInt16], _ paper: Paper, _ options: Options, picture: @escaping (String) -> PictureState = { _ in .web }) {
        self.text = text; self.paper = paper; self.options = options; self.picture = picture
        ink = options.style.ink(options.isDark); size = options.style.size * options.zoom
        numbers = Dictionary(uniqueKeysWithValues: paper.notes.enumerated().map { ($1, $0 + 1) })
        // Only the PDF jumps by names, and making them for every key would take long
        if options.isPaper { for h in paper.headings { slugs[h.place] = h.slug } }
    }

    /// One top block. Ends with a line end, or is empty.
    public mutating func top(_ n: Int, offset: Int = 0) -> NSAttributedString {
        out = NSMutableAttributedString()
        base = paper.starts[n]
        from = offset
        var frame = Frame()
        for b in paper.tops[n].blocks { block(b, &frame) }
        return out
    }
    private var from = 0

    /// The notes, for the end of the page. `read` gives the text of a block.
    public mutating func notes() -> NSAttributedString {
        out = NSMutableAttributedString()
        from = 0
        guard !numbers.isEmpty else { return out }
        var first: [String: (Block, Int)] = [:]
        for (n, t) in paper.tops.enumerated() where !t.notes.isEmpty {
            func look(_ b: Block) { if case .note(let l) = b.kind, first[l] == nil { first[l] = (b, paper.starts[n]) }; b.children.forEach(look) }
            t.blocks.forEach(look)
        }
        rule(Frame())
        for l in paper.notes {
            guard let (b, at) = first[l], let id = numbers[l] else { continue }
            base = at
            var f = Frame()
            f.scale = 0.88
            f.indent = 2.2 * size
            f.marker = "\(id)."
            f.note = id
            if b.children.isEmpty { paragraph(NSAttributedString(string: "", attributes: looks(Now(), f)), &f) }
            for c in b.children { block(c, &f) }
        }
        return out
    }
    /// The whole page.
    public mutating func all() -> NSMutableAttributedString {
        let s = NSMutableAttributedString()
        for n in paper.tops.indices { autoreleasepool { s.append(top(n)) } }
        s.append(notes())
        return s
    }

    // MARK: Blocks

    /// Where a block stands.
    private struct Frame {
        var indent = 0.0
        var boxes: [NSTextBlock] = []
        var lists: [NSTextList] = []
        /// Written before the next paragraph.
        var marker: String?
        var task: (Bool, Int)?
        var isTight = false
        var scale = 1.0
        var note: Int?
        var isQuote = false
        var align: NSTextAlignment?
        /// Inside boxes `indent` counts from their edge.
        var level = 0
    }

    private mutating func block(_ b: Block, _ f: inout Frame) {
        switch b.kind {
        case .paragraph: let s = inline(b, f); paragraph(s, &f)
        case .heading(let level): heading(b, level, &f)
        case .quote:
            let box = Box(.quote, line: NSColor(ink: ink.line), back: nil)
            box.setWidth(3 * options.zoom, type: .absoluteValueType, for: .border, edge: .minX)
            box.setWidth(size, type: .absoluteValueType, for: .padding, edge: .minX)
            box.setWidth(f.indent, type: .absoluteValueType, for: .margin, edge: .minX)
            box.setWidth(gap(f), type: .absoluteValueType, for: .margin, edge: .maxY)
            box.setBorderColor(NSColor(ink: ink.line))
            mark(&f)
            var g = f
            g.boxes.append(box); g.indent = 0; g.isQuote = true; g.isTight = false; g.lists = []
            let start = out.length
            for c in b.children { block(c, &g) }
            if out.length == start { paragraph(NSAttributedString(string: "", attributes: looks(Now(), g)), &g) }
            endBox(start)
        case .list(let start, let tight):
            var g = f
            let step = (start == nil ? 1.6 : 1.4 + 0.55 * Double(String((start ?? 1) + b.children.count).count)) * size * f.scale
            let list = NSTextList(markerFormat: start == nil ? (f.level % 2 == 0 ? .disc : .circle) : .decimal, options: 0)
            if let start { list.startingItemNumber = start }
            mark(&f)
            g.marker = nil; g.task = nil; g.note = nil
            g.indent += step; g.isTight = tight; g.level += 1; g.lists.append(list)
            for (n, c) in b.children.enumerated() {
                guard case .item(let task, let at) = c.kind else { continue }
                var i = g
                if let task { i.task = (task, at) } else { i.marker = start.map { "\($0 + n)." } ?? (f.level % 3 == 0 ? "•" : f.level % 3 == 1 ? "◦" : "▪") }
                if c.children.isEmpty { paragraph(NSAttributedString(string: "", attributes: looks(Now(), i)), &i) }
                for (k, x) in c.children.enumerated() {
                    // The last line of a point has the room that parts points
                    if tight, k < c.children.count - 1, x.kind != .paragraph { i.isTight = false }
                    block(x, &i)
                    i.isTight = tight
                }
            }
            if !f.isTight || f.level == 0 { space(gap(f)) }
        case .item: break
        case .code(let info, _): code(lines(b), info, &f, isPale: false)
        case .html: code(lines(b), "", &f, isPale: true)
        case .settings: if !options.isPaper, !options.isPlain { code(lines(b), "", &f, isPale: true) }
        case .rule: rule(f)
        case .table(let aligns): table(b, aligns, &f)
        case .note, .definitions, .row, .cell: break
        }
    }
    private func gap(_ f: Frame) -> Double { options.style.gap * size * f.scale }

    /// Gives the last paragraph more room behind it.
    private func space(_ room: Double) {
        guard out.length > 0, let p = out.attribute(.paragraphStyle, at: out.length - 1, effectiveRange: nil) as? NSParagraphStyle, p.paragraphSpacing < room else { return }
        let q = p.mutableCopy() as! NSMutableParagraphStyle
        q.paragraphSpacing = room
        let r = (out.string as NSString).paragraphRange(for: NSRange(location: out.length - 1, length: 1))
        out.addAttribute(.paragraphStyle, value: q, range: r)
    }
    /// The last line in a box needs no room of its own.
    private func endBox(_ start: Int) {
        guard out.length > start, let p = out.attribute(.paragraphStyle, at: out.length - 1, effectiveRange: nil) as? NSParagraphStyle, p.paragraphSpacing > 0 else { return }
        let q = p.mutableCopy() as! NSMutableParagraphStyle
        q.paragraphSpacing = 0
        out.addAttribute(.paragraphStyle, value: q, range: (out.string as NSString).paragraphRange(for: NSRange(location: out.length - 1, length: 1)))
    }
    /// Writes the sign of a point when something other than a paragraph follows it.
    private mutating func mark(_ f: inout Frame) {
        guard f.marker != nil || f.task != nil else { return }
        let was = f.isTight
        f.isTight = true
        paragraph(NSAttributedString(string: "", attributes: looks(Now(), f)), &f)
        f.isTight = was
    }

    private func shape(_ f: Frame) -> NSMutableParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = max(0, options.style.line - 1.2) * size * f.scale
        p.paragraphSpacing = f.isTight ? 0.25 * size : gap(f)
        p.headIndent = f.indent; p.firstLineHeadIndent = f.indent
        p.textBlocks = f.boxes
        p.textLists = options.isPlain ? f.lists : []
        if let a = f.align { p.alignment = a } else if options.style.isJustified, options.isPaper { p.alignment = .justified; p.hyphenationFactor = 1 }
        return p
    }
    private mutating func paragraph(_ s: NSAttributedString, _ f: inout Frame) {
        let p = shape(f), start = out.length
        if f.marker != nil || f.task != nil {
            var now = Now()
            now.colour = ink.soft
            var a = looks(now, f)
            // The sign stands to the left of the text, with its end at the same place in every point
            p.firstLineHeadIndent = max(0, f.indent - 3 * size)
            p.tabStops = [NSTextTab(textAlignment: .right, location: f.indent - 0.45 * size), NSTextTab(textAlignment: .left, location: f.indent)]
            p.defaultTabInterval = 0
            if let m = f.marker {
                if let n = f.note { a[.note] = n; a[.address] = "novrin-mention:\(n)"; a[.foregroundColor] = NSColor(ink: ink.accent) }
                out.append(NSAttributedString(string: "\t\(m)\t", attributes: a))
            } else if let (isDone, at) = f.task {
                out.append(NSAttributedString(string: "\t", attributes: a))
                if options.isPlain { out.append(NSAttributedString(string: isDone ? "☑" : "☐", attributes: a)) } else {
                    let x = NSMutableAttributedString(attachment: Self.tick(isDone, size: size * f.scale, NSColor(ink: isDone ? ink.accent : ink.soft)))
                    x.addAttributes(a, range: NSRange(location: 0, length: 1))
                    x.addAttribute(.task, value: base + at, range: NSRange(location: 0, length: 1))
                    x.addAttribute(.toolTip, value: isDone ? "Done" : "To do", range: NSRange(location: 0, length: 1))
                    out.append(x)
                }
                out.append(NSAttributedString(string: "\t", attributes: a))
            }
            f.marker = nil; f.task = nil; f.note = nil
        }
        out.append(s)
        out.append(NSAttributedString(string: "\n", attributes: looks(Now(), f)))
        out.addAttribute(.paragraphStyle, value: p, range: NSRange(location: start, length: out.length - start))
    }
    private mutating func heading(_ b: Block, _ level: Int, _ f: inout Frame) {
        mark(&f)
        var g = f
        g.scale = f.scale * options.style.scale[level - 1]
        var now = Now()
        now.isHead = true; now.bold = 1; now.colour = level == 6 ? ink.soft : ink.strong
        let s = inline(b, g, now), p = shape(g), start = out.length
        p.lineSpacing = 0.1 * size
        // Room before a heading, but not at the top of a page
        p.paragraphSpacingBefore = f.level > 0 || f.isQuote ? 0 : (level < 3 ? 1.1 : 0.7) * size
        p.paragraphSpacing = 0.5 * size * max(1, options.style.scale[level - 1] * 0.75)
        p.alignment = f.align ?? (options.style.isCentred && level == 1 && !f.isQuote && f.level == 0 ? .center : .natural)
        p.hyphenationFactor = 0
        if options.style.hasRules, level < 3, f.level == 0, !f.isQuote, !options.isPlain {
            let box = Box(.under, line: NSColor(ink: ink.line), back: nil)
            box.setWidth(5 * options.zoom, type: .absoluteValueType, for: .padding, edge: .maxY)
            box.setWidth(p.paragraphSpacingBefore, type: .absoluteValueType, for: .margin, edge: .minY)
            box.setWidth(p.paragraphSpacing + 0.2 * size, type: .absoluteValueType, for: .margin, edge: .maxY)
            p.paragraphSpacingBefore = 0; p.paragraphSpacing = 0
            p.textBlocks = f.boxes + [box]
        }
        out.append(s)
        out.append(NSAttributedString(string: "\n", attributes: looks(now, g)))
        let r = NSRange(location: start, length: out.length - start)
        out.addAttribute(.paragraphStyle, value: p, range: r)
        out.addAttribute(.heading, value: HeadingMark(level, slugs[base + b.range.lowerBound] ?? "", s.string), range: r)
    }
    private mutating func rule(_ f: Frame) {
        var f = f
        mark(&f)
        if options.isPlain { paragraph(NSAttributedString(string: "———", attributes: looks(Now(), f)), &f); return }
        let box = Box(.rule, line: NSColor(ink: ink.line), back: nil), p = shape(f)
        box.setWidth(f.indent, type: .absoluteValueType, for: .margin, edge: .minX)
        p.headIndent = 0; p.firstLineHeadIndent = 0; p.paragraphSpacing = gap(f); p.textBlocks = f.boxes + [box]
        out.append(NSAttributedString(string: "\u{200B}\n", attributes: [.font: font(Now(), 0.6), .paragraphStyle: p, .foregroundColor: NSColor.clear]))
    }
    private func lines(_ b: Block) -> String {
        var s = ""
        for p in b.pieces { s += String(repeating: " ", count: p.pad); s += String(decoding: text[p.start + base - from..<p.end + base - from], as: UTF16.self) + "\n" }
        return s
    }
    private mutating func code(_ s: String, _ info: String, _ f: inout Frame, isPale: Bool) {
        mark(&f)
        let language = info.split(whereSeparator: { $0 == " " || $0 == "\t" }).first.map(String.init) ?? "", p = shape(f)
        // Line ends of other kinds inside would part the box
        let s = (s.isEmpty ? "\n" : s).replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\u{2029}", with: " ").replacingOccurrences(of: "\u{C}", with: " ")
        p.lineSpacing = 0.18 * size; p.paragraphSpacing = 0; p.alignment = .left; p.hyphenationFactor = 0; p.baseWritingDirection = .leftToRight
        if !options.isPlain {
            let box = Box(.box, line: NSColor(ink: ink.line), back: NSColor(ink: ink.box))
            for e in [NSRectEdge.minX, .maxX] { box.setWidth(0.85 * size, type: .absoluteValueType, for: .padding, edge: e) }
            for e in [NSRectEdge.minY, .maxY] { box.setWidth(0.6 * size, type: .absoluteValueType, for: .padding, edge: e) }
            box.setWidth(f.indent, type: .absoluteValueType, for: .margin, edge: .minX)
            box.setWidth(gap(f), type: .absoluteValueType, for: .margin, edge: .maxY)
            p.headIndent = 0; p.firstLineHeadIndent = 0
            p.textBlocks = f.boxes + [box]
        }
        p.tabStops = []; p.defaultTabInterval = 4 * 0.6 * 0.88 * size
        let start = out.length
        out.append(NSAttributedString(string: s, attributes: [.font: mono(0.88 * f.scale), .foregroundColor: NSColor(ink: isPale ? ink.soft : ink.text), .paragraphStyle: p]))
        if !isPale, s.utf16.count <= 400_000 { for c in CodeColours.spots(s, language) { out.addAttribute(.foregroundColor, value: NSColor(ink: c.kind.ink(options.isDark)), range: NSRange(location: start + c.range.lowerBound, length: c.range.count)) } }
        if options.isPlain { space(gap(f)) }
    }
    private mutating func table(_ b: Block, _ aligns: [Align], _ f: inout Frame) {
        mark(&f)
        guard b.children.count * aligns.count <= Self.mostCells else {
            // macOS lays out very large tables too slowly
            var g = f
            g.isTight = true
            for r in b.children {
                let s = NSMutableAttributedString()
                for (k, c) in r.children.enumerated() { if k > 0 { s.append(NSAttributedString(string: "  |  ", attributes: looks(Now(), g))) }; s.append(inline(c, g)) }
                paragraph(s, &g)
            }
            space(gap(f))
            return
        }
        let t = NSTextTable()
        t.numberOfColumns = aligns.count
        t.layoutAlgorithm = .automaticLayoutAlgorithm
        t.collapsesBorders = true
        t.hidesEmptyCells = false
        t.setWidth(f.indent, type: .absoluteValueType, for: .margin, edge: .minX)
        for (n, r) in b.children.enumerated() {
            guard case .row(let isHead) = r.kind else { continue }
            for (k, a) in aligns.enumerated() {
                let cell = NSTextTableBlock(table: t, startingRow: n, rowSpan: 1, startingColumn: k, columnSpan: 1)
                cell.setBorderColor(NSColor(ink: ink.line))
                cell.setWidth(0.75, type: .absoluteValueType, for: .border)
                for e in [NSRectEdge.minX, .maxX] { cell.setWidth(0.6 * size, type: .absoluteValueType, for: .padding, edge: e) }
                for e in [NSRectEdge.minY, .maxY] { cell.setWidth(0.35 * size, type: .absoluteValueType, for: .padding, edge: e) }
                if isHead { cell.backgroundColor = NSColor(ink: ink.box) }
                var g = f, now = Now()
                g.boxes.append(cell); g.indent = 0; g.scale = f.scale * 0.94; g.isTight = true
                g.align = switch a { case .none, .left: .natural; case .centre: .center; case .right: .right }
                if isHead { now.bold = 1; now.colour = ink.strong }
                let s = k < r.children.count ? inline(r.children[k], g, now) : NSAttributedString()
                paragraph(s, &g)
                endBox(out.length - 1)
            }
        }
        // macOS leaves no room under a table, so an empty low line does
        let p = NSMutableParagraphStyle()
        p.maximumLineHeight = max(1, gap(f)); p.minimumLineHeight = p.maximumLineHeight; p.textBlocks = f.boxes
        out.append(NSAttributedString(string: "\n", attributes: [.font: font(Now(), 0.3), .paragraphStyle: p]))
    }

    // MARK: Inline

    private struct Now { var bold = 0, italic = 0, strike = 0; var isHead = false; var colour: UInt32?; var links: [Target] = [] }

    private mutating func font(_ n: Now, _ scale: Double) -> NSFont {
        let key = Int(scale * 1_000) * 8 + (n.bold > 0 ? 1 : 0) + (n.italic > 0 ? 2 : 0) + (n.isHead ? 4 : 0)
        if let f = fonts[key] { return f }
        let f = options.style.font(size * scale, isHead: n.isHead, bold: n.bold > 0, italic: n.italic > 0)
        fonts[key] = f
        return f
    }
    private mutating func mono(_ scale: Double, _ n: Now = Now()) -> NSFont {
        let key = -(Int(scale * 1_000) * 8 + (n.bold > 0 ? 1 : 0) + (n.italic > 0 ? 2 : 0)) - 1
        if let f = fonts[key] { return f }
        let f = PageStyle.code(size * scale, bold: n.bold > 0, italic: n.italic > 0)
        fonts[key] = f
        return f
    }
    private mutating func looks(_ n: Now, _ f: Frame) -> [NSAttributedString.Key: Any] {
        var a: [NSAttributedString.Key: Any] = [.font: font(n, f.scale), .foregroundColor: NSColor(ink: n.colour ?? (f.isQuote ? ink.soft : ink.text))]
        if n.strike > 0 { a[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if let t = n.links.last {
            a[.address] = t.address
            a[.foregroundColor] = NSColor(ink: ink.accent)
            a[.toolTip] = t.address.isEmpty ? "This link has no address" : String(t.address.prefix(1_000))
        }
        return a
    }
    private mutating func inline(_ b: Block, _ f: Frame, _ start: Now = Now()) -> NSAttributedString {
        let s = NSMutableAttributedString()
        // Places in the leaf are not needed here, only the text
        let tokens = text.withUnsafeBufferPointer { InlineParser.parse(Leaf($0, b.pieces, base - from, isCell: b.kind == .cell), paper.references) }
        var now = start, k = 0
        while k < tokens.count {
            let t = tokens[k]
            k += 1
            switch t.kind {
            // Signs that part paragraphs for macOS, but not in Markdown
            case .text(let x): s.append(NSAttributedString(string: Self.even(x), attributes: looks(now, f)))
            case .code(let x):
                var a = looks(now, f)
                a[.font] = mono(0.9 * f.scale, now)
                if !options.isPlain { a[.backgroundColor] = NSColor(ink: ink.box) }
                s.append(NSAttributedString(string: Self.even(x), attributes: a))
            case .html(let x):
                var a = looks(now, f)
                a[.font] = mono(0.9 * f.scale, now); a[.foregroundColor] = NSColor(ink: ink.soft)
                s.append(NSAttributedString(string: Self.even(x), attributes: a))
            case .softBreak: s.append(NSAttributedString(string: " ", attributes: looks(now, f)))
            case .hardBreak: s.append(NSAttributedString(string: "\u{2028}", attributes: looks(now, f)))
            case .note(let l):
                guard let n = numbers[l] else { break }
                var a = looks(now, f)
                a[.font] = font(Now(), 0.72 * f.scale); a[.baselineOffset] = 0.36 * size * f.scale; a[.foregroundColor] = NSColor(ink: ink.accent)
                a[.address] = "novrin-note:\(n)"; a[.mention] = n
                s.append(NSAttributedString(string: "\(n)", attributes: a))
            case .open(.emphasis): now.italic += 1
            case .close(.emphasis): now.italic -= 1
            case .open(.strong): now.bold += 1
            case .close(.strong): now.bold -= 1
            case .open(.strike): now.strike += 1
            case .close(.strike): now.strike -= 1
            case .open(.link(let x, _)): now.links.append(x)
            case .close(.link): _ = now.links.popLast()
            case .open(.image(let x)):
                var depth = 1, inner: [Token] = []
                while k < tokens.count {
                    if case .open(.image) = tokens[k].kind { depth += 1 } else if case .close(.image) = tokens[k].kind { depth -= 1 }
                    k += 1
                    if depth == 0 { break }
                    inner.append(tokens[k - 1])
                }
                s.append(image(x, inner.plain, now, f))
            case .close(.image): break
            }
        }
        return s
    }
    static func even(_ x: String) -> String {
        guard x.utf16.contains(where: { $0 == 0x2029 || $0 == 13 || $0 == 10 || $0 == 0x85 || $0 == 0xC || $0 == 0xFFFC || $0 == 0xB }) else { return x }
        return String(String.UnicodeScalarView(x.unicodeScalars.map { [0x2029, 13, 10, 0x85, 0xC, 0xB].contains($0.value) ? " " : $0.value == 0xFFFC ? "\u{FFFD}" : $0 }))
    }
    private mutating func image(_ t: Target, _ words: String, _ now: Now, _ f: Frame) -> NSAttributedString {
        let words = Self.even(words), state = picture(t.address)
        if case .ready(let p) = state {
            let a = Shown(p, zoom: options.zoom)
            let s = NSMutableAttributedString(attachment: a)
            var l = looks(now, f)
            l[.toolTip] = t.title ?? (words.isEmpty ? nil : words) ?? l[.toolTip]
            s.addAttributes(l, range: NSRange(location: 0, length: 1))
            return s
        }
        // A word in place of the picture
        let name = words.isEmpty ? String(t.address.prefix(200)) : words
        var note: String, a = looks(now, f)
        switch state {
        case .loading: note = ""
        case .web: note = options.isPaper || options.isPlain ? "" : "web picture, not loaded"
        case .outside: note = options.isPaper || options.isPlain ? "" : "from another folder, click to show"
        case .failed(let why): note = options.isPaper || options.isPlain ? "" : why
        case .ready: note = ""
        }
        a[.foregroundColor] = NSColor(ink: ink.soft)
        a[.toolTip] = String(t.address.prefix(1_000))
        if case .outside = state, !options.isPaper { a[.show] = t.address }
        if case .web = state, now.links.isEmpty { a[.address] = t.address }
        if !options.isPlain { a[.backgroundColor] = NSColor(ink: ink.box) }
        return NSAttributedString(string: "\u{2009}▨ \(name)\(note.isEmpty ? "" : " (\(note))")\u{2009}", attributes: a)
    }

    private static func tick(_ isDone: Bool, size: Double, _ colour: NSColor) -> NSTextAttachment {
        let a = NSTextAttachment(), s = size * 0.92
        a.image = NSImage(size: NSSize(width: s, height: s), flipped: false) { r in
            let p = NSBezierPath(roundedRect: r.insetBy(dx: s * 0.07, dy: s * 0.07), xRadius: s * 0.22, yRadius: s * 0.22)
            colour.set()
            p.lineWidth = max(1, s * 0.09)
            if isDone {
                p.fill()
                let c = NSBezierPath()
                c.move(to: NSPoint(x: s * 0.28, y: s * 0.5)); c.line(to: NSPoint(x: s * 0.44, y: s * 0.33)); c.line(to: NSPoint(x: s * 0.73, y: s * 0.68))
                c.lineWidth = s * 0.12; c.lineCapStyle = .round; c.lineJoinStyle = .round
                NSColor(ink: 0xFFFFFF).set()
                c.stroke()
            } else { p.stroke() }
            return true
        }
        a.bounds = CGRect(x: 0, y: -s * 0.14, width: s, height: s)
        return a
    }
}

/// A picture that is never wider than its line, nor higher than a page.
final class Shown: NSTextAttachment {
    private let real: CGSize
    static let highest = 620.0
    init(_ p: Pictures.Loaded, zoom: Double) {
        real = CGSize(width: p.size.width * zoom, height: p.size.height * zoom)
        super.init(data: nil, ofType: nil)
        image = NSImage(cgImage: p.image, size: real)
    }
    required init?(coder: NSCoder) { nil }
    private func fit(_ wide: Double) -> CGSize {
        let room = wide > 1 && wide < 100_000 ? wide : 600, f = min(1, room / max(real.width, 1), Self.highest / max(real.height, 1))
        return CGSize(width: max(1, real.width * f), height: max(1, real.height * f))
    }
    override func attachmentBounds(for textContainer: NSTextContainer?, proposedLineFragment lineFrag: CGRect, glyphPosition position: CGPoint, characterIndex charIndex: Int) -> CGRect {
        CGRect(origin: .zero, size: fit(lineFrag.width - 2 * (textContainer?.lineFragmentPadding ?? 0)))
    }
}

/// Boxes behind code, bars beside quotes and lines.
final class Box: NSTextBlock {
    enum Kind { case quote, box, rule, under }
    private let kind: Kind
    private let line: NSColor, back: NSColor?
    var isCode: Bool { kind == .box }
    init(_ kind: Kind, line: NSColor, back: NSColor?) { self.kind = kind; self.line = line; self.back = back; super.init(); setContentWidth(100, type: .percentageValueType) }
    required init?(coder: NSCoder) { nil }
    override func copy(with zone: NSZone? = nil) -> Any { self }

    override func drawBackground(withFrame r: NSRect, in view: NSView?, characterRange: NSRange, layoutManager: NSLayoutManager) { draw(r) }
    func draw(_ r: NSRect) {
        // The frame is the whole block with its margins
        let left = r.minX + width(for: .margin, edge: .minX), top = r.minY + width(for: .margin, edge: .minY), bottom = r.maxY - width(for: .margin, edge: .maxY), right = r.maxX - width(for: .margin, edge: .maxX)
        let inner = NSRect(x: left, y: top, width: max(0, right - left), height: max(0, bottom - top))
        switch kind {
        case .box: back?.set(); NSBezierPath(roundedRect: inner, xRadius: 7, yRadius: 7).fill()
        case .quote: line.set(); NSBezierPath(roundedRect: NSRect(x: inner.minX, y: inner.minY, width: width(for: .border, edge: .minX), height: inner.height), xRadius: 1.5, yRadius: 1.5).fill()
        case .rule: line.set(); NSRect(x: inner.minX, y: inner.midY.rounded(), width: inner.width, height: 1).fill()
        case .under: line.set(); NSRect(x: inner.minX, y: inner.maxY - 1, width: inner.width, height: 1).fill()
        }
    }
}

/// Draws the ground behind words of code low and round, not as high as the whole line.
public final class PageLayout: NSLayoutManager {
    override public func fillBackgroundRectArray(_ rects: UnsafePointer<NSRect>, count: Int, forCharacterRange r: NSRange, color: NSColor) {
        guard let s = textStorage, r.location < s.length, let own = s.attribute(.backgroundColor, at: r.location, effectiveRange: nil) as? NSColor, own == color else { super.fillBackgroundRectArray(rects, count: count, forCharacterRange: r, color: color); return }
        let room = (s.attribute(.paragraphStyle, at: r.location, effectiveRange: nil) as? NSParagraphStyle)?.lineSpacing ?? 0
        color.set()
        for n in 0..<count {
            var q = rects[n]
            q.size.height = max(4, q.height - room)
            NSBezierPath(roundedRect: q.insetBy(dx: -1.5, dy: 0), xRadius: 3.5, yRadius: 3.5).fill()
        }
    }
}
