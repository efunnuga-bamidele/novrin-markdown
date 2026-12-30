import AppKit

/// Puts the rendered page on sheets of paper, with breaks at good places, and writes a PDF.
public struct Pager {
    public enum Sheet: String, CaseIterable, Sendable {
        case a4, letter
        public var size: CGSize { self == .a4 ? CGSize(width: 595.28, height: 841.89) : CGSize(width: 612, height: 792) }
        public var name: String { self == .a4 ? "A4" : "US Letter" }
        public static var usual: Sheet { ["US", "CA", "MX", "PH", "CL", "CO", "VE"].contains(Locale.current.region?.identifier ?? "") ? .letter : .a4 }
    }
    public struct Options: Sendable {
        public var sheet = Sheet.usual
        public var hasNumbers = true
        public var title = ""
        public init() {}
    }

    /// A strip across the page that is not cut.
    struct Band {
        var top, bottom: Double
        /// Must not be the last on a page: headings, the head of a table, the first line of a paragraph.
        var staysWithNext = false
        /// Must not be the first on a page: the last line of a paragraph.
        var staysWithLast = false
        /// Room in front that is dropped at the top of a page.
        var chunk = 0
    }
    private final class Chunk {
        let storage: NSTextStorage, manager = PageLayout(), container: NSTextContainer
        /// Where it begins on the endless page.
        var top = 0.0, height = 0.0
        init(_ s: NSAttributedString, width: Double) {
            storage = NSTextStorage(attributedString: s)
            container = NSTextContainer(size: CGSize(width: width, height: 9_000_000))
            container.lineFragmentPadding = 0
            manager.usesFontLeading = true
            manager.addTextContainer(container)
            storage.addLayoutManager(manager)
            manager.ensureLayout(for: container)
        }
    }

    /// Writes the PDF. Works on the thread it is called on; use one of its own. `isStopped` ends it early.
    public static func pdf(_ text: [UInt16], _ paper: Paper, _ render: Render.Options, _ options: Options, picture: @escaping (String) -> PictureState, isStopped: () -> Bool = { false }) throws(Trouble) -> Data {
        var o = render
        o.isPaper = true; o.isDark = false
        // Sizes on paper are smaller than on the screen
        o.zoom = 0.74
        var r = Render(text, paper, o, picture: picture)
        let page = options.sheet.size, side = page.width * 0.125, up = 62.0, down = 64.0, width = page.width - 2 * side, room = page.height - up - down

        // The text in parts, so that a long one does not have to be laid out at once
        var chunks: [Chunk] = [], bands: [Band] = [], y = 0.0, now = NSMutableAttributedString()
        func close() {
            guard now.length > 0 else { return }
            autoreleasepool {
                let c = Chunk(now, width: width)
                c.top = y
                let b = Self.bands(c.storage, c.manager, c.container, room: room, chunk: chunks.count)
                for x in b { bands.append(Band(top: x.top + y, bottom: x.bottom + y, staysWithNext: x.staysWithNext, staysWithLast: x.staysWithLast, chunk: x.chunk)) }
                c.height = max(b.last?.bottom ?? 0, c.manager.usedRect(for: c.container).maxY)
                y += c.height
                chunks.append(c)
            }
            now = NSMutableAttributedString()
        }
        for n in paper.tops.indices {
            autoreleasepool { now.append(r.top(n)) }
            if now.length > 60_000 { close() }
            if n % 200 == 0, isStopped() { throw .refused("Stopped.") }
        }
        now.append(r.notes())
        close()
        let pages = Self.breaks(bands, room: room)

        let out = NSMutableData()
        var box = CGRect(origin: .zero, size: page)
        guard let consumer = CGDataConsumer(data: out as CFMutableData), let c = CGContext(consumer: consumer, mediaBox: &box, [kCGPDFContextTitle: options.title, kCGPDFContextCreator: "Novrin Markdown"] as CFDictionary) else { throw .refused("The PDF cannot be written.") }
        var outline: [(level: Int, text: String, name: String, page: Int)] = []
        for (n, p) in pages.enumerated() {
            if isStopped() { throw .refused("Stopped.") }
            autoreleasepool {
                c.beginPDFPage(nil)
                NSGraphicsContext.saveGraphicsState()
                c.saveGState()
                let flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: side, ty: page.height - up)
                c.concatenate(flip)
                // Room at the edges for boxes, but none above and below
                c.clip(to: CGRect(x: -side, y: 0, width: page.width, height: p.bottom - p.top + 0.5))
                NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
                for ch in chunks where ch.top < p.bottom && ch.top + ch.height > p.top {
                    let a = max(p.top - ch.top, 0), b = p.bottom - ch.top, origin = CGPoint(x: 0, y: ch.top - p.top)
                    let g = ch.manager.glyphRange(forBoundingRect: CGRect(x: 0, y: a, width: width, height: b - a), in: ch.container)
                    ch.manager.drawBackground(forGlyphRange: g, at: origin)
                    // Only whole lines of this page
                    var first = g.location, last = NSMaxRange(g)
                    while first < last { var r = NSRange(); let f = ch.manager.lineFragmentRect(forGlyphAt: first, effectiveRange: &r); if f.midY < a { first = NSMaxRange(r) } else { break } }
                    while last > first { var r = NSRange(); let f = ch.manager.lineFragmentRect(forGlyphAt: last - 1, effectiveRange: &r); if f.midY > b { last = r.location } else { break } }
                    let drawn = NSRange(location: first, length: last - first)
                    ch.manager.drawGlyphs(forGlyphRange: drawn, at: origin)
                    let chars = ch.manager.characterRange(forGlyphRange: drawn, actualGlyphRange: nil)
                    ch.storage.enumerateAttribute(.address, in: chars) { v, r, _ in
                        guard let a = v as? String else { return }
                        ch.manager.enumerateEnclosingRects(forGlyphRange: ch.manager.glyphRange(forCharacterRange: r, actualCharacterRange: nil), withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: ch.container) { rect, _ in
                            let m = rect.midY + ch.top
                            guard m >= p.top, m <= p.bottom else { return }
                            // In the measure of the sheet
                            let place = rect.offsetBy(dx: 0, dy: origin.y).applying(flip)
                            if a.hasPrefix("#") || a.hasPrefix("novrin-") {
                                let name = a.hasPrefix("#") ? "h-" + (String(a.dropFirst()).removingPercentEncoding ?? String(a.dropFirst())) : a.hasPrefix("novrin-note:") ? "n-" + a.dropFirst(12) : "m-" + a.dropFirst(15)
                                c.setDestination(name as CFString, for: place)
                            } else if Links.isHarmless(a), Links.scheme(a) != nil, let u = URL(string: a) ?? URL(string: HTMLWriter.address(a).replacingOccurrences(of: "&amp;", with: "&")) { c.setURL(u as CFURL, for: place) }
                        }
                    }
                    var seen = Set<Int>()
                    func mark(_ key: NSAttributedString.Key, _ f: @escaping (Any, CGPoint) -> Void) {
                        ch.storage.enumerateAttribute(key, in: chars) { v, r, _ in
                            guard let v else { return }
                            let q = ch.manager.lineFragmentRect(forGlyphAt: ch.manager.glyphIndexForCharacter(at: r.location), effectiveRange: nil)
                            f(v, CGPoint(x: q.minX, y: q.minY + origin.y).applying(flip))
                        }
                    }
                    mark(.heading) { v, q in
                        guard let h = v as? HeadingMark else { return }
                        c.addDestination("h-\(h.slug)" as CFString, at: q)
                        // One that goes over two pages is named once
                        if outline.last?.name != "h-\(h.slug)", outline.count < 20_000 { outline.append((h.level, h.text, "h-\(h.slug)", n + 1)) }
                    }
                    mark(.note) { v, q in if let k = v as? Int, seen.insert(k).inserted { c.addDestination("n-\(k)" as CFString, at: q) } }
                    mark(.mention) { v, q in if let k = v as? Int { c.addDestination("m-\(k)" as CFString, at: q) } }
                }
                c.restoreGState()
                if options.hasNumbers, pages.count > 1 {
                    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
                    let s = NSAttributedString(string: "\(n + 1)", attributes: [.font: o.style.font(8.5), .foregroundColor: NSColor(ink: o.style.light.soft)])
                    s.draw(at: CGPoint(x: (page.width - s.size().width) / 2, y: 32))
                }
                NSGraphicsContext.restoreGraphicsState()
                c.endPDFPage()
            }
        }
        if pages.isEmpty { c.beginPDFPage(nil); c.endPDFPage() }
        if !outline.isEmpty {
            // Deeper headings under the ones before them, for the side bar of the reader
            func below(_ k: inout Int, _ level: Int) -> [[CFString: Any]] {
                var out: [[CFString: Any]] = []
                while k < outline.count, outline[k].level > level {
                    let h = outline[k]
                    k += 1
                    var e: [CFString: Any] = [kCGPDFOutlineTitle: h.text.isEmpty ? "–" : h.text, kCGPDFOutlineDestination: h.page]
                    let c = below(&k, h.level)
                    if !c.isEmpty { e[kCGPDFOutlineChildren] = c }
                    out.append(e)
                }
                return out
            }
            var k = 0
            CGPDFContextSetOutline(c, [kCGPDFOutlineChildren: below(&k, 0)] as CFDictionary)
        }
        c.closePDF()
        return out as Data
    }

    /// The strips that lie under each other and are not cut.
    private static func bands(_ s: NSTextStorage, _ m: NSLayoutManager, _ c: NSTextContainer, room: Double, chunk: Int) -> [Band] {
        struct Line { var top, bottom: Double; var next = false, last = false; var table: ObjectIdentifier?; var row = 0; var isHead = false; var box: ObjectIdentifier? }
        var lines: [Line] = []
        let string = s.string as NSString, all = m.glyphRange(for: c)
        m.enumerateLineFragments(forGlyphRange: all) { rect, _, _, glyphs, _ in
            let k = m.characterIndexForGlyph(at: glyphs.location), p = string.paragraphRange(for: NSRange(location: k, length: 0)), style = s.attribute(.paragraphStyle, at: k, effectiveRange: nil) as? NSParagraphStyle
            var l = Line(top: rect.minY, bottom: rect.maxY)
            // The room below belongs to no strip, so that it may hang over the edge
            if let cell = style?.textBlocks.first(where: { $0 is NSTextTableBlock }) as? NSTextTableBlock {
                let b = m.boundsRect(for: cell, glyphRange: m.glyphRange(forCharacterRange: s.range(of: cell, at: k), actualCharacterRange: nil))
                l.table = ObjectIdentifier(cell.table); l.row = cell.startingRow; l.isHead = cell.startingRow == 0
                if b.height > 0 { l.top = min(l.top, b.minY); l.bottom = max(l.bottom, b.maxY) }
            } else {
                let end = NSMaxRange(m.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)), isFirst = k <= p.location, isLast = end >= NSMaxRange(p)
                if s.attribute(.heading, at: k, effectiveRange: nil) != nil { l.next = true } else {
                    l.next = isFirst && !isLast; l.last = isLast && !isFirst
                }
                // Short code stays whole; of long code two lines at least stay together
                if let box = style?.textBlocks.last as? Box, box.isCode {
                    let r = s.range(of: box, at: k), before = lines.reversed().prefix(12).prefix { $0.box == ObjectIdentifier(box) }.count
                    let isShort = r.length < 1_500 && string.substring(with: r).utf16.reduce(0) { $0 + ($1 == 10 ? 1 : 0) } <= 12
                    l.box = ObjectIdentifier(box)
                    let rest = NSMaxRange(r) - end
                    l.next = rest > 0 && (isShort || before < 1)
                    l.last = before > 0 && (isShort || rest <= 0)
                }
                if isLast, let style { l.bottom -= min(style.paragraphSpacing, l.bottom - l.top - 1) }
            }
            lines.append(l)
        }
        var out: [Band] = [], k = 0
        while k < lines.count {
            var b = Band(top: lines[k].top, bottom: lines[k].bottom, staysWithNext: lines[k].next, staysWithLast: lines[k].last, chunk: chunk), j = k + 1
            if let t = lines[k].table {
                // All cells of a row
                while j < lines.count, lines[j].table == t, lines[j].row == lines[k].row { b.top = min(b.top, lines[j].top); b.bottom = max(b.bottom, lines[j].bottom); j += 1 }
                b.staysWithNext = lines[k].isHead
                if b.bottom - b.top > room {
                    // Higher than a page: its lines, where none crosses the other
                    var parts: [(Double, Double)] = []
                    m.enumerateLineFragments(forGlyphRange: all) { r, _, _, _, _ in if r.minY >= b.top - 1, r.maxY <= b.bottom + 1 { parts.append((r.minY, r.maxY)) } }
                    parts.sort { $0.0 < $1.0 }
                    var merged: [(Double, Double)] = []
                    for p in parts { if let l = merged.last, p.0 < l.1 - 0.5 { merged[merged.count - 1].1 = max(l.1, p.1) } else { merged.append(p) } }
                    out += merged.map { Band(top: $0.0, bottom: $0.1, chunk: chunk) }
                    k = j
                    continue
                }
            }
            out.append(b)
            k = j
        }
        return out
    }

    /// Where each page begins and ends on the endless page.
    static func breaks(_ b: [Band], room: Double) -> [(top: Double, bottom: Double)] {
        var out: [(top: Double, bottom: Double)] = [], k = 0
        while k < b.count {
            let top = b[k].top
            var j = k + 1
            while j < b.count, b[j].bottom - top <= room { j += 1 }
            if j < b.count {
                // Back to a better place, but never more than a third of the page is left empty
                var i = j
                while i > k + 1, b[i - 1].staysWithNext || b[i].staysWithLast { i -= 1 }
                if i > k + 1 || !(b[i - 1].staysWithNext || b[i].staysWithLast), b[i - 1].bottom - top > room / 3 || b[i - 1].bottom - top > 0 && b[j - 1].bottom - b[i - 1].bottom < room / 2 { j = i }
            }
            out.append((top, min(b[j - 1].bottom + 2, top + max(room, b[j - 1].bottom - top), j < b.count ? max(b[j].top, b[j - 1].bottom) : .infinity)))
            k = j
        }
        return out
    }
}
