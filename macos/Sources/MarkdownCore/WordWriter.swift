import Foundation

/// Writes a Word file: real headings, lists, tables, links, pictures and footnotes, with styles that can be changed in Word.
public final class WordWriter {
    private let u: [UInt16], paper: Paper, style: PageStyle, title: String
    private let picture: (String) -> Pictures.File?
    private var body = ""
    private var base = 0
    private var isInNote = false
    /// Relations of the document and of the notes: each part has its own.
    private var links: [[(address: String, id: String)]] = [[], []]
    private var known: [[String: String]] = [[:], [:]]
    private var media: [(name: String, data: Data)] = [], pictures: [String: (name: String, size: CGSize)?] = [:]
    private var drawings = 0
    /// Every numbered list counts for itself.
    private var numbers: [(start: Int, level: Int)] = []
    private let noteNumbers: [String: Int]
    private var noteBlocks: [String: (Block, Int)] = [:]
    private var written: [Int: String] = [:]
    private var anchors: [String: String] = [:], names: [Int: String] = [:]

    public static func write(_ text: [UInt16], _ paper: Paper, _ style: PageStyle, title: String, picture: (String) -> Pictures.File?) throws(Trouble) -> Data {
        do { return try withoutActuallyEscaping(picture) { try WordWriter(text, paper, style, title, $0).run() } } catch { throw error as? Trouble ?? .refused(error.localizedDescription) }
    }
    private init(_ u: [UInt16], _ paper: Paper, _ style: PageStyle, _ title: String, _ picture: @escaping (String) -> Pictures.File?) {
        self.u = u; self.paper = paper; self.style = style; self.title = title; self.picture = picture
        noteNumbers = Dictionary(uniqueKeysWithValues: paper.notes.enumerated().map { ($1, $0 + 1) })
        for (n, h) in paper.headings.enumerated() { anchors[h.slug] = "h\(n + 1)"; names[h.place] = "h\(n + 1)" }
        for (n, t) in paper.tops.enumerated() where !t.notes.isEmpty {
            func look(_ b: Block) { if case .note(let l) = b.kind, noteBlocks[l] == nil { noteBlocks[l] = (b, paper.starts[n]) }; b.children.forEach(look) }
            t.blocks.forEach(look)
        }
    }

    static func escaped(_ s: String) -> String {
        var o = ""
        for c in s.unicodeScalars {
            switch c.value {
            case 38: o += "&amp;"
            case 60: o += "&lt;"
            case 62: o += "&gt;"
            case 34: o += "&quot;"
            // XML has no place for these
            case 0..<9, 11, 12, 14..<32, 0xFFFE, 0xFFFF: o += "\u{FFFD}"
            default: o.unicodeScalars.append(c)
            }
        }
        return o
    }

    /// Where a block stands: how far in, in twentieths of a point.
    private struct Frame {
        var indent = 0, level = 0
        var isQuote = false, isTight = false, isCell = false
        var number: Int?
        /// The sign of a task, or of a note.
        var sign: String?
        var hang = 0
        var align: String?
    }
    private struct Now { var bold = 0, italic = 0, strike = 0, links = 0 }

    private func run() throws(Trouble) -> Data {
        for (n, t) in paper.tops.enumerated() {
            base = paper.starts[n]
            var f = Frame()
            for b in t.blocks { block(b, &f) }
        }
        // Notes that nothing refers to, or only other notes, so that no text is lost
        var isFirst = true
        for l in paper.notes {
            guard let id = noteNumbers[l], written[id] == nil, let (b, at) = noteBlocks[l] else { continue }
            if isFirst { body += rule(Frame()); isFirst = false }
            base = at
            var f = Frame(indent: 400, sign: "\(id).", hang: 400)
            if b.children.isEmpty { body += paragraph("", &f) }
            for c in b.children { block(c, &f) }
        }
        var parts: [(name: String, data: Data)] = []
        func add(_ name: String, _ s: String) { parts.append((name, Data(("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n" + s).utf8))) }
        let main = "http://schemas.openxmlformats.org/wordprocessingml/2006/main", office = "http://schemas.openxmlformats.org/officeDocument/2006/relationships", package = "http://schemas.openxmlformats.org/package/2006"
        let spaces = "xmlns:w=\"\(main)\" xmlns:r=\"\(office)\" xmlns:wp=\"http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:pic=\"http://schemas.openxmlformats.org/drawingml/2006/picture\""
        let hasNotes = !written.isEmpty
        func type(_ part: String, _ kind: String) -> String { "<Override PartName=\"/\(part)\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.\(kind)+xml\"/>" }
        add("[Content_Types].xml", "<Types xmlns=\"\(package)/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Default Extension=\"png\" ContentType=\"image/png\"/><Default Extension=\"jpeg\" ContentType=\"image/jpeg\"/><Default Extension=\"gif\" ContentType=\"image/gif\"/>" + type("word/document.xml", "document.main") + type("word/styles.xml", "styles") + type("word/numbering.xml", "numbering") + type("word/settings.xml", "settings") + (hasNotes ? type("word/footnotes.xml", "footnotes") : "") + "<Override PartName=\"/docProps/core.xml\" ContentType=\"application/vnd.openxmlformats-package.core-properties+xml\"/></Types>")
        add("_rels/.rels", "<Relationships xmlns=\"\(package)/relationships\"><Relationship Id=\"rId1\" Type=\"\(office)/officeDocument\" Target=\"word/document.xml\"/><Relationship Id=\"rId2\" Type=\"\(package)/relationships/metadata/core-properties\" Target=\"docProps/core.xml\"/></Relationships>")
        add("docProps/core.xml", "<cp:coreProperties xmlns:cp=\"\(package)/metadata/core-properties\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\"><dc:title>\(Self.escaped(title))</dc:title></cp:coreProperties>")
        // Between the text and the settings of the page there must be a paragraph when a table is last
        let page = Pager.Sheet.usual == .a4 ? (11_906, 16_838) : (12_240, 15_840)
        add("word/document.xml", "<w:document \(spaces)><w:body>\(body.isEmpty || body.hasSuffix("</w:tbl>") ? body + "<w:p/>" : body)<w:sectPr><w:pgSz w:w=\"\(page.0)\" w:h=\"\(page.1)\"/><w:pgMar w:top=\"1304\" w:right=\"1417\" w:bottom=\"1304\" w:left=\"1417\" w:header=\"709\" w:footer=\"709\" w:gutter=\"0\"/></w:sectPr></w:body></w:document>")
        if hasNotes {
            let line = "<w:footnote w:type=\"separator\" w:id=\"-1\"><w:p><w:r><w:separator/></w:r></w:p></w:footnote><w:footnote w:type=\"continuationSeparator\" w:id=\"0\"><w:p><w:r><w:continuationSeparator/></w:r></w:p></w:footnote>"
            add("word/footnotes.xml", "<w:footnotes \(spaces)>\(line)" + written.sorted { $0.key < $1.key }.map { "<w:footnote w:id=\"\($0.key)\">\($0.value)</w:footnote>" }.joined() + "</w:footnotes>")
        }
        for (n, part) in ["document", "footnotes"].enumerated() where n == 0 || hasNotes {
            var s = "<Relationships xmlns=\"\(package)/relationships\">"
            if n == 0 {
                s += "<Relationship Id=\"rS\" Type=\"\(office)/styles\" Target=\"styles.xml\"/><Relationship Id=\"rN\" Type=\"\(office)/numbering\" Target=\"numbering.xml\"/><Relationship Id=\"rT\" Type=\"\(office)/settings\" Target=\"settings.xml\"/>"
                if hasNotes { s += "<Relationship Id=\"rF\" Type=\"\(office)/footnotes\" Target=\"footnotes.xml\"/>" }
            }
            for l in links[n] { s += "<Relationship Id=\"\(l.id)\" Type=\"\(office)/hyperlink\" Target=\"\(HTMLWriter.address(l.address))\" TargetMode=\"External\"/>" }
            for (k, m) in media.enumerated() { s += "<Relationship Id=\"rP\(k + 1)\" Type=\"\(office)/image\" Target=\"media/\(m.name)\"/>" }
            add("word/_rels/\(part).xml.rels", s + "</Relationships>")
        }
        add("word/styles.xml", styles(main))
        add("word/numbering.xml", numbering(main))
        add("word/settings.xml", "<w:settings xmlns:w=\"\(main)\">" + (hasNotes ? "<w:footnotePr><w:footnote w:id=\"-1\"/><w:footnote w:id=\"0\"/></w:footnotePr>" : "") + "<w:compat><w:compatSetting w:name=\"compatibilityMode\" w:uri=\"http://schemas.microsoft.com/office/word\" w:val=\"15\"/></w:compat></w:settings>")
        for m in media { parts.append(("word/media/\(m.name)", m.data)) }
        return try Zip.write(parts, packs: { !$0.hasSuffix("png") && !$0.hasSuffix("jpeg") && !$0.hasSuffix("gif") })
    }

    // MARK: Styles

    private func hex(_ v: UInt32) -> String { let s = String(v, radix: 16, uppercase: true); return String(repeating: "0", count: 6 - s.count) + s }
    /// Half points. On paper everything is three quarters of the screen.
    private func half(_ part: Double) -> Int { max(2, Int((style.size * 0.75 * part * 2).rounded())) }
    private func twips(_ sizes: Double) -> Int { Int((style.size * 0.75 * sizes * 20).rounded()) }

    private func styles(_ main: String) -> String {
        let i = style.light
        func fonts(_ f: String) -> String { "<w:rFonts w:ascii=\"\(f)\" w:hAnsi=\"\(f)\" w:cs=\"\(f)\"/>" }
        var s = "<w:styles xmlns:w=\"\(main)\"><w:docDefaults><w:rPrDefault><w:rPr>\(fonts(style.wordBody))<w:color w:val=\"\(hex(i.text))\"/><w:sz w:val=\"\(half(1))\"/><w:szCs w:val=\"\(half(1))\"/></w:rPr></w:rPrDefault><w:pPrDefault><w:pPr><w:spacing w:after=\"\(twips(style.gap))\" w:line=\"\(Int(240 * style.line / 1.2))\" w:lineRule=\"auto\"/></w:pPr></w:pPrDefault></w:docDefaults>"
        s += "<w:style w:type=\"paragraph\" w:default=\"1\" w:styleId=\"Normal\"><w:name w:val=\"Normal\"/><w:qFormat/>\(style.isJustified ? "<w:pPr><w:jc w:val=\"both\"/></w:pPr>" : "")</w:style><w:style w:type=\"character\" w:default=\"1\" w:styleId=\"DefaultParagraphFont\"><w:name w:val=\"Default Paragraph Font\"/></w:style><w:style w:type=\"table\" w:default=\"1\" w:styleId=\"TableNormal\"><w:name w:val=\"Normal Table\"/><w:tblPr><w:tblInd w:w=\"0\" w:type=\"dxa\"/><w:tblCellMar><w:top w:w=\"0\" w:type=\"dxa\"/><w:left w:w=\"108\" w:type=\"dxa\"/><w:bottom w:w=\"0\" w:type=\"dxa\"/><w:right w:w=\"108\" w:type=\"dxa\"/></w:tblCellMar></w:tblPr></w:style>"
        for n in 1...6 {
            let line = style.hasRules && n < 3 ? "<w:pBdr><w:bottom w:val=\"single\" w:sz=\"6\" w:space=\"4\" w:color=\"\(hex(i.line))\"/></w:pBdr>" : ""
            s += "<w:style w:type=\"paragraph\" w:styleId=\"Heading\(n)\"><w:name w:val=\"heading \(n)\"/><w:basedOn w:val=\"Normal\"/><w:next w:val=\"Normal\"/><w:qFormat/><w:pPr><w:keepNext/><w:keepLines/>\(line)<w:spacing w:before=\"\(twips(n < 3 ? 1.4 : 1))\" w:after=\"\(twips(0.5))\" w:line=\"252\" w:lineRule=\"auto\"/><w:jc w:val=\"\(style.isCentred && n == 1 ? "center" : "left")\"/><w:outlineLvl w:val=\"\(n - 1)\"/></w:pPr><w:rPr>\(fonts(style.wordHeads))<w:b/><w:bCs/><w:color w:val=\"\(hex(n == 6 ? i.soft : i.strong))\"/><w:sz w:val=\"\(half(style.scale[n - 1]))\"/><w:szCs w:val=\"\(half(style.scale[n - 1]))\"/></w:rPr></w:style>"
        }
        s += "<w:style w:type=\"paragraph\" w:styleId=\"Quote\"><w:name w:val=\"Quote\"/><w:basedOn w:val=\"Normal\"/><w:qFormat/><w:pPr><w:pBdr><w:left w:val=\"single\" w:sz=\"18\" w:space=\"10\" w:color=\"\(hex(i.line))\"/></w:pBdr></w:pPr><w:rPr><w:color w:val=\"\(hex(i.soft))\"/></w:rPr></w:style>"
        s += "<w:style w:type=\"paragraph\" w:styleId=\"Code\"><w:name w:val=\"Code\"/><w:basedOn w:val=\"Normal\"/><w:qFormat/><w:pPr><w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"\(hex(i.box))\"/><w:spacing w:line=\"250\" w:lineRule=\"auto\"/><w:contextualSpacing/><w:jc w:val=\"left\"/></w:pPr><w:rPr>\(fonts("Menlo"))<w:noProof/><w:sz w:val=\"\(half(0.86))\"/><w:szCs w:val=\"\(half(0.86))\"/></w:rPr></w:style>"
        s += "<w:style w:type=\"paragraph\" w:styleId=\"ListParagraph\"><w:name w:val=\"List Paragraph\"/><w:basedOn w:val=\"Normal\"/><w:qFormat/></w:style>"
        s += "<w:style w:type=\"paragraph\" w:styleId=\"FootnoteText\"><w:name w:val=\"footnote text\"/><w:basedOn w:val=\"Normal\"/><w:pPr><w:spacing w:after=\"60\" w:line=\"250\" w:lineRule=\"auto\"/></w:pPr><w:rPr><w:sz w:val=\"\(half(0.85))\"/><w:szCs w:val=\"\(half(0.85))\"/></w:rPr></w:style>"
        s += "<w:style w:type=\"character\" w:styleId=\"FootnoteReference\"><w:name w:val=\"footnote reference\"/><w:rPr><w:vertAlign w:val=\"superscript\"/></w:rPr></w:style>"
        s += "<w:style w:type=\"character\" w:styleId=\"Hyperlink\"><w:name w:val=\"Hyperlink\"/><w:rPr><w:color w:val=\"\(hex(i.accent))\"/><w:u w:val=\"single\"/></w:rPr></w:style>"
        s += "<w:style w:type=\"character\" w:styleId=\"CodeWords\"><w:name w:val=\"Code Words\"/><w:qFormat/><w:rPr>\(fonts("Menlo"))<w:noProof/><w:sz w:val=\"\(half(0.88))\"/><w:szCs w:val=\"\(half(0.88))\"/><w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"\(hex(i.box))\"/></w:rPr></w:style>"
        let edges = ["top", "left", "bottom", "right", "insideH", "insideV"].map { "<w:\($0) w:val=\"single\" w:sz=\"4\" w:space=\"0\" w:color=\"\(hex(i.line))\"/>" }.joined()
        s += "<w:style w:type=\"table\" w:styleId=\"TableGrid\"><w:name w:val=\"Table Grid\"/><w:basedOn w:val=\"TableNormal\"/><w:pPr><w:spacing w:before=\"50\" w:after=\"50\"/></w:pPr><w:tblPr><w:tblBorders>\(edges)</w:tblBorders></w:tblPr><w:tblStylePr w:type=\"firstRow\"><w:rPr><w:b/><w:bCs/></w:rPr><w:tcPr><w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"\(hex(i.box))\"/></w:tcPr></w:tblStylePr></w:style>"
        return s + "</w:styles>"
    }
    private func numbering(_ main: String) -> String {
        var s = "<w:numbering xmlns:w=\"\(main)\">"
        for (id, isBullet) in [(0, true), (1, false)] {
            s += "<w:abstractNum w:abstractNumId=\"\(id)\"><w:multiLevelType w:val=\"hybridMultilevel\"/>"
            for l in 0..<9 { s += "<w:lvl w:ilvl=\"\(l)\"><w:start w:val=\"1\"/><w:numFmt w:val=\"\(isBullet ? "bullet" : "decimal")\"/><w:lvlText w:val=\"\(isBullet ? ["•", "◦", "▪"][l % 3] : "%\(l + 1).")\"/><w:lvlJc w:val=\"left\"/><w:pPr><w:ind w:left=\"\(400 * (l + 1))\" w:hanging=\"360\"/></w:pPr></w:lvl>" }
            s += "</w:abstractNum>"
        }
        s += "<w:num w:numId=\"1\"><w:abstractNumId w:val=\"0\"/></w:num>"
        for (n, x) in numbers.enumerated() { s += "<w:num w:numId=\"\(n + 2)\"><w:abstractNumId w:val=\"1\"/><w:lvlOverride w:ilvl=\"\(x.level)\"><w:startOverride w:val=\"\(min(x.start, 32_767))\"/></w:lvlOverride></w:num>" }
        return s + "</w:numbering>"
    }

    // MARK: Blocks

    private func block(_ b: Block, _ f: inout Frame) {
        switch b.kind {
        case .paragraph: body += paragraph(inline(b), &f)
        case .heading(let level):
            let words = inline(b), name = names[base + b.range.lowerBound]
            let mark = name.map { "<w:bookmarkStart w:id=\"\($0.dropFirst())\" w:name=\"\($0)\"/>\(words)<w:bookmarkEnd w:id=\"\($0.dropFirst())\"/>" } ?? words
            body += paragraph(mark, &f, "Heading\(level)")
        case .quote:
            sign(&f)
            var g = f
            g.isQuote = true; g.indent += 280; g.isTight = false
            for c in b.children { block(c, &g) }
        case .list(let start, let tight):
            sign(&f)
            var g = f
            g.level = min(f.level + 1, 9); g.indent += 400; g.isTight = tight
            var id = 1
            if let start, numbers.count < 30_000 { numbers.append((start, min(f.level, 8))); id = numbers.count + 1 }
            for c in b.children {
                guard case .item(let task, _) = c.kind else { continue }
                var i = g
                i.hang = 360
                if let task { i.sign = task ? "☑" : "☐" } else { i.number = id }
                if c.children.isEmpty { body += paragraph("", &i) }
                for x in c.children { block(x, &i) }
            }
        case .code(let info, _): code(b, info.split(whereSeparator: { $0 == " " || $0 == "\t" }).first.map(String.init) ?? "", &f)
        case .html: code(b, "", &f)
        case .rule: sign(&f); body += rule(f)
        case .table(let aligns): table(b, aligns, &f)
        case .item, .settings, .note, .definitions, .row, .cell: break
        }
    }
    private func rule(_ f: Frame) -> String { "<w:p><w:pPr><w:pBdr><w:bottom w:val=\"single\" w:sz=\"6\" w:space=\"1\" w:color=\"\(hex(style.light.line))\"/></w:pBdr><w:ind w:left=\"\(f.indent)\"/></w:pPr></w:p>" }
    private func sign(_ f: inout Frame) { if f.number != nil || f.sign != nil { body += paragraph("", &f) } }

    private func paragraph(_ words: String, _ f: inout Frame, _ name: String? = nil) -> String {
        var p = "", start = ""
        let isPoint = f.number != nil || f.sign != nil
        if let n = name ?? (isInNote ? "FootnoteText" : f.isQuote ? "Quote" : f.level > 0 ? "ListParagraph" : nil) { p += "<w:pStyle w:val=\"\(n)\"/>" }
        if let n = f.number { p += "<w:numPr><w:ilvl w:val=\"\(min(max(f.level - 1, 0), 8))\"/><w:numId w:val=\"\(n)\"/></w:numPr>" } else if let s = f.sign {
            p += "<w:tabs><w:tab w:val=\"left\" w:pos=\"\(f.indent)\"/></w:tabs>"
            start = "<w:r><w:t>\(Self.escaped(s))</w:t></w:r><w:r><w:tab/></w:r>"
        }
        if f.isTight, name == nil { p += "<w:spacing w:after=\"40\"/>" }
        if f.indent > 0 { p += "<w:ind w:left=\"\(f.indent)\"\(isPoint && f.hang > 0 ? " w:hanging=\"\(min(f.hang, f.indent))\"" : "")/>" }
        if let a = f.align { p += "<w:jc w:val=\"\(a)\"/>" }
        f.number = nil; f.sign = nil
        return "<w:p>" + (p.isEmpty ? "" : "<w:pPr>\(p)</w:pPr>") + start + words + "</w:p>"
    }
    private func code(_ b: Block, _ language: String, _ f: inout Frame) {
        sign(&f)
        let text = u.withUnsafeBufferPointer { HTMLWriter.code($0, b, base) }, t = Array(text.utf16)
        let spots = t.count <= 400_000 ? CodeColours.spots(text, language) : []
        let head = "<w:p><w:pPr><w:pStyle w:val=\"Code\"/>\(f.indent > 0 ? "<w:ind w:left=\"\(f.indent)\"/>" : "")</w:pPr>"
        func words(_ r: Range<Int>, _ colour: UInt32?) -> String {
            guard !r.isEmpty else { return "" }
            return run(String(decoding: t[r], as: UTF16.self), colour.map { "<w:color w:val=\"\(hex($0))\"/>" } ?? "")
        }
        var k = 0, s = 0
        while k < t.count || k == 0 {
            var e = k
            while e < t.count, t[e] != 10 { e += 1 }
            body += head
            var at = k
            while s < spots.count, spots[s].range.lowerBound < e {
                let r = max(spots[s].range.lowerBound, at)..<max(min(spots[s].range.upperBound, e), at)
                body += words(at..<max(at, r.lowerBound), nil) + words(r, spots[s].kind.ink(false))
                at = max(at, r.upperBound)
                if spots[s].range.upperBound > e { break }
                s += 1
            }
            body += words(at..<max(at, e), nil) + "</w:p>"
            k = e + 1
        }
    }
    private func table(_ b: Block, _ aligns: [Align], _ f: inout Frame) {
        sign(&f)
        // Word itself has at most 63 columns
        guard aligns.count <= 63 else {
            for r in b.children { var g = f; g.isTight = true; body += paragraph(r.children.map { inline($0) }.joined(separator: run("  |  ", "")), &g) }
            return
        }
        let wide = max(400, (9_000 - f.indent) / aligns.count)
        body += "<w:tbl><w:tblPr><w:tblStyle w:val=\"TableGrid\"/><w:tblW w:w=\"0\" w:type=\"auto\"/>\(f.indent > 0 ? "<w:tblInd w:w=\"\(f.indent)\" w:type=\"dxa\"/>" : "")<w:tblLook w:val=\"0020\" w:firstRow=\"1\"/></w:tblPr><w:tblGrid>\(String(repeating: "<w:gridCol w:w=\"\(wide)\"/>", count: aligns.count))</w:tblGrid>"
        for r in b.children {
            guard case .row(let isHead) = r.kind else { continue }
            body += "<w:tr><w:trPr><w:cantSplit/>\(isHead ? "<w:tblHeader/>" : "")</w:trPr>"
            for (k, a) in aligns.enumerated() {
                var g = Frame(isCell: true)
                g.align = switch a { case .none: "left"; case .left: "left"; case .centre: "center"; case .right: "right" }
                g.isTight = true
                body += "<w:tc><w:tcPr><w:tcW w:w=\"\(wide)\" w:type=\"dxa\"/></w:tcPr>" + paragraph(k < r.children.count ? inline(r.children[k]) : "", &g) + "</w:tc>"
            }
            body += "</w:tr>"
        }
        // Two tables without anything between would become one
        body += "</w:tbl><w:p><w:pPr><w:spacing w:after=\"0\" w:line=\"160\" w:lineRule=\"exact\"/></w:pPr></w:p>"
    }

    // MARK: Inline

    private func run(_ s: String, _ looks: String) -> String {
        guard !s.isEmpty else { return "" }
        let p = looks.isEmpty ? "" : "<w:rPr>\(looks)</w:rPr>"
        // Tabs and line ends are signs of their own
        return s.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\t").map { "<w:r>\(p)<w:t xml:space=\"preserve\">\(Self.escaped($0))</w:t></w:r>" }.joined(separator: "<w:r><w:tab/></w:r>")
    }
    private func looks(_ n: Now, _ name: String? = nil) -> String {
        (n.links > 0 && name == nil ? "<w:rStyle w:val=\"Hyperlink\"/>" : name.map { "<w:rStyle w:val=\"\($0)\"/>" } ?? "") + (n.bold > 0 ? "<w:b/><w:bCs/>" : "") + (n.italic > 0 ? "<w:i/><w:iCs/>" : "") + (n.strike > 0 ? "<w:strike/>" : "")
    }
    private func inline(_ b: Block) -> String {
        let tokens = u.withUnsafeBufferPointer { InlineParser.parse(Leaf($0, b.pieces, base, isCell: b.kind == .cell), paper.references) }
        var s = "", now = Now(), k = 0
        var isOpen: [Bool] = []
        while k < tokens.count {
            let t = tokens[k]
            k += 1
            switch t.kind {
            case .text(let x): s += run(x, looks(now))
            case .code(let x): s += run(x, looks(now, "CodeWords"))
            case .html(let x): s += run(x, looks(now, "CodeWords"))
            case .softBreak: s += run(" ", looks(now))
            case .hardBreak: s += "<w:r><w:br/></w:r>"
            case .note(let l): s += note(l)
            case .open(.emphasis): now.italic += 1
            case .close(.emphasis): now.italic -= 1
            case .open(.strong): now.bold += 1
            case .close(.strong): now.bold -= 1
            case .open(.strike): now.strike += 1
            case .close(.strike): now.strike -= 1
            case .open(.link(let x, _)):
                if let h = opening(x) { s += h; isOpen.append(true); now.links += 1 } else { isOpen.append(false) }
            case .close(.link): if isOpen.popLast() == true { s += "</w:hyperlink>"; now.links -= 1 }
            case .open(.image(let x)):
                var depth = 1, inner: [Token] = []
                while k < tokens.count {
                    if case .open(.image) = tokens[k].kind { depth += 1 } else if case .close(.image) = tokens[k].kind { depth -= 1 }
                    k += 1
                    if depth == 0 { break }
                    inner.append(tokens[k - 1])
                }
                s += image(x, inner.plain, now)
            case .close(.image): break
            }
        }
        return s
    }
    private func opening(_ t: Target) -> String? {
        if t.address.hasPrefix("#") {
            let a = String(t.address.dropFirst())
            return anchors[a.removingPercentEncoding ?? a].map { "<w:hyperlink w:anchor=\"\($0)\">" }
        }
        guard !t.address.isEmpty, t.address.utf8.count < 2_000, Links.isHarmless(t.address) else { return nil }
        let part = isInNote ? 1 : 0
        let id = known[part][t.address] ?? "rL\(links[part].count + 1)"
        if known[part][t.address] == nil { known[part][t.address] = id; links[part].append((t.address, id)) }
        return "<w:hyperlink r:id=\"\(id)\">"
    }
    /// The first mention is a real footnote, others are its number.
    private func note(_ l: String) -> String {
        guard let id = noteNumbers[l], let (b, at) = noteBlocks[l] else { return "" }
        let plain = "<w:r><w:rPr><w:vertAlign w:val=\"superscript\"/></w:rPr><w:t>\(id)</w:t></w:r>"
        guard !isInNote, written[id] == nil else { return plain }
        let outer = (body, base)
        body = ""; base = at; isInNote = true
        written[id] = ""
        var f = Frame()
        let mark = "<w:r><w:rPr><w:rStyle w:val=\"FootnoteReference\"/></w:rPr><w:footnoteRef/></w:r><w:r><w:t xml:space=\"preserve\"> </w:t></w:r>"
        if let first = b.children.first, first.kind == .paragraph { body += paragraph(mark + inline(first), &f) } else { body += paragraph(mark, &f) }
        for (n, c) in b.children.enumerated() where n > 0 || c.kind != .paragraph { block(c, &f) }
        written[id] = body
        (body, base) = outer
        isInNote = false
        return "<w:r><w:rPr><w:rStyle w:val=\"FootnoteReference\"/></w:rPr><w:footnoteReference w:id=\"\(id)\"/></w:r>"
    }
    private func image(_ t: Target, _ words: String, _ now: Now) -> String {
        if pictures[t.address] == nil {
            if let f = picture(t.address) {
                let name = "image\(media.count + 1).\(f.ending)"
                media.append((name, f.data))
                pictures[t.address] = .some((name, f.size))
            } else { pictures[t.address] = .some(nil) }
        }
        guard case .some(.some(let p)) = pictures[t.address], let k = media.firstIndex(where: { $0.name == p.name }) else {
            let name = words.isEmpty ? t.address : words
            guard now.links == 0, Links.isWeb(t.address), let h = opening(t) else { return run(name, looks(now)) }
            var n = now
            n.links += 1
            return h + run(name, looks(n)) + "</w:hyperlink>"
        }
        drawings += 1
        let wide = p.size.width * 0.75, high = p.size.height * 0.75, fit = min(1, 450 / wide, 620 / high), x = max(1, Int(wide * fit * 12_700)), y = max(1, Int(high * fit * 12_700))
        let alt = Self.escaped(words)
        return "<w:r><w:drawing><wp:inline distT=\"0\" distB=\"0\" distL=\"0\" distR=\"0\"><wp:extent cx=\"\(x)\" cy=\"\(y)\"/><wp:docPr id=\"\(drawings)\" name=\"Picture \(drawings)\" descr=\"\(alt)\"/><a:graphic><a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/picture\"><pic:pic><pic:nvPicPr><pic:cNvPr id=\"\(drawings)\" name=\"\(p.name)\"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed=\"rP\(k + 1)\"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill><pic:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"\(x)\" cy=\"\(y)\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r>"
    }
}
