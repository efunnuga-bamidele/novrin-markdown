import Foundation

public enum Align: Sendable, Equatable { case none, left, centre, right }

/// A part of a line that belongs to a block, without its line end. `pad` spaces stand before it: what is left of a tab that was cut.
public struct Piece: Sendable, Equatable {
    public var start, end: Int
    public var pad = 0
}

/// One block of the document. All places count from the start of its top block.
public struct Block: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case paragraph
        case heading(level: Int)
        case quote
        case list(start: Int?, isTight: Bool)
        /// `task` is nil for an ordinary point. `mark` is where the text of the box begins.
        case item(task: Bool?, mark: Int)
        case code(info: String, isFenced: Bool)
        case html
        case rule
        case table([Align])
        case row(isHead: Bool)
        case cell
        /// Definitions of links. They show nothing themselves.
        case definitions
        case note(String)
        /// Settings between two `---` at the very top.
        case settings
    }
    public var kind: Kind
    public var range: Range<Int>
    public var children: [Block] = []
    public var pieces: [Piece] = []
    /// Where its signs are: `#`, `>`, `-`, fences.
    public var signs: [Range<Int>] = []
}

public struct Target: Sendable, Equatable {
    public var address: String
    public var title: String?
}

enum Limit {
    static let levels = 100, columns = 200
    static let settingsLines = 1_000, settingsUnits = 100_000
}

/// Reads blocks line by line, as the description of CommonMark proposes: open blocks are matched first, then new ones begin, and what is left is text.
struct BlockParser {
    final class Node {
        var kind: Block.Kind
        let start: Int
        var end: Int
        let firstLine: Int
        var lastLine: Int
        weak var parent: Node?
        var children: [Node] = []
        var pieces: [Piece] = []
        var signs: [Range<Int>] = []
        /// How many quotes, points and notes it lies in.
        let depth: Int
        var isOpen = true
        // Points
        var marker: UInt16 = 0, offset = 0, padding = 0
        // Fences
        var fence: UInt16 = 0, fenceLength = 0, fenceOffset = 0
        var htmlType = 0
        /// Definitions that stood before this paragraph or heading.
        var before: Node?

        init(_ kind: Block.Kind, _ start: Int, line: Int, parent: Node?, depth: Int) { self.kind = kind; self.start = start; end = start; firstLine = line; lastLine = line; self.parent = parent; self.depth = depth }

        var isParagraph: Bool { kind == .paragraph }
        var isList: Bool { if case .list = kind { true } else { false } }
        var isItem: Bool { if case .item = kind { true } else { false } }
        var isCode: Bool { if case .code = kind { true } else { false } }
        var isTable: Bool { if case .table = kind { true } else { false } }
        var isFenced: Bool { fence != 0 }
        var isContainer: Bool { switch kind { case .quote, .item, .note: true; default: false } }
        var takesLines: Bool { isCode || kind == .html }
    }

    /// What one block of the document turned into.
    struct Found {
        var start: Int
        var blocks: [Block]
        var links: [(String, Target)] = []
        var notes: [String] = []
    }

    private let u: Units
    private let isDocumentStart: Bool
    private let root = Node(.quote, 0, line: 0, parent: nil, depth: 0)
    private var tip: Node
    private var matched: Node
    private var allClosed = true
    // The line
    private var lineStart = 0, lineEnd = 0, line = 0
    private var offset = 0, column = 0, isPartTab = false
    private var next = 0, nextColumn = 0, indent = 0, isBlank = false
    private var isIndented: Bool { indent >= 4 }
    private(set) var found: [Found] = []
    private var links: [(String, Target)] = [], notes: [String] = []
    /// Asked when a top block begins. True ends the reading there.
    private let stops: (Int) -> Bool
    private(set) var stoppedAt: Int?

    init(_ u: Units, isDocumentStart: Bool, stops: @escaping (Int) -> Bool = { _ in false }) {
        self.u = u
        self.isDocumentStart = isDocumentStart
        self.stops = stops
        tip = root
        matched = root
    }

    mutating func run() {
        var at = isDocumentStart ? settings() : 0
        while at < u.count, stoppedAt == nil {
            var e = at
            while e < u.count, !u[e].isLineEnd { e += 1 }
            lineStart = at; lineEnd = e
            line += 1
            read()
            at = e < u.count && u[e] == 13 && e + 1 < u.count && u[e + 1] == 10 ? e + 2 : e + 1
        }
        guard stoppedAt == nil else { return }
        while tip !== root { finish(tip) }
        flush()
    }

    // MARK: Settings at the top

    private mutating func settings() -> Int {
        guard u.has("---", at: 0) else { return 0 }
        func end(_ k: Int) -> Int { var k = k; while k < u.count, !u[k].isLineEnd { k += 1 }; return k }
        func after(_ e: Int) -> Int { e < u.count && u[e] == 13 && e + 1 < u.count && u[e + 1] == 10 ? e + 2 : min(e + 1, u.count) }
        func isOnly(_ a: Int, _ b: Int) -> Bool { (a..<b).allSatisfy { u[$0].isBlank } }
        let first = end(0)
        guard isOnly(3, first) else { return 0 }
        var at = after(first), pieces: [Piece] = [], hasKey = false, lines = 1
        while at < u.count, at < Limit.settingsUnits, lines < Limit.settingsLines {
            let e = end(at)
            lines += 1
            if u.has("---", at: at) || u.has("...", at: at), isOnly(at + 3, e) {
                guard hasKey else { return 0 }
                found.append(Found(start: 0, blocks: [Block(kind: .settings, range: 0..<e, pieces: pieces, signs: [0..<3, at..<at + 3])]))
                line = lines
                return after(e)
            }
            if !hasKey, !isOnly(at, e), u[at] != Sign.hash {
                // The first line that says something has to be `name: value`
                var k = at
                while k < e, u[k].isLetter || u[k].isDigit || u[k] == Sign.minus || u[k] == Sign.underscore || u[k] == Sign.space { k += 1 }
                guard k > at, k < e, u[k] == Sign.colon else { return 0 }
                hasKey = true
            }
            pieces.append(Piece(start: at, end: e))
            at = after(e)
        }
        return 0
    }

    // MARK: Moving in the line

    private mutating func findNext() {
        var k = offset, c = column
        while k < lineEnd {
            if u[k] == 32 { k += 1; c += 1 } else if u[k] == 9 { k += 1; c += 4 - c % 4 } else { break }
        }
        isBlank = k >= lineEnd
        next = k
        nextColumn = c
        indent = c - column
    }
    private mutating func toNext() { offset = next; column = nextColumn; isPartTab = false; indent = 0 }
    private mutating func advance(_ count: Int, columns: Bool = false) {
        var n = count
        while n > 0, offset < lineEnd {
            if u[offset] == 9 {
                let width = 4 - column % 4
                if columns {
                    isPartTab = width > n
                    let step = min(n, width)
                    column += step
                    if !isPartTab { offset += 1 }
                    n -= step
                } else { isPartTab = false; column += width; offset += 1; n -= 1 }
            } else { isPartTab = false; offset += 1; column += 1; n -= 1 }
        }
    }
    private func isBlankSign(_ k: Int) -> Bool { k < lineEnd && u[k].isBlank }

    // MARK: Blocks

    private mutating func addLine() {
        var p = Piece(start: offset, end: lineEnd)
        if isPartTab { p.start += 1; p.pad = 4 - column % 4 }
        tip.pieces.append(p)
        tip.end = lineEnd
    }
    private static func holds(_ parent: Node, _ kind: Block.Kind) -> Bool {
        if case .item = kind { return parent.isList }
        return parent.isContainer
    }
    private mutating func add(_ kind: Block.Kind, _ start: Int, depth: Int? = nil) -> Node {
        while tip !== root, !Self.holds(tip, kind) { finish(tip) }
        if tip === root {
            // The first of a file may have empty lines before it
            if stops(lineStart), !root.children.isEmpty || !found.isEmpty { stoppedAt = lineStart }
            flush()
        }
        let isDeeper: Bool = switch kind { case .quote, .item, .note: true; default: false }
        let n = Node(kind, start, line: line, parent: tip, depth: tip.depth + (isDeeper ? 1 : 0))
        n.end = lineEnd
        tip.children.append(n)
        tip = n
        return n
    }
    private mutating func closeUnmatched() {
        guard !allClosed else { return }
        while tip !== matched { finish(tip) }
        allClosed = true
    }
    private mutating func finish(_ n: Node) {
        n.isOpen = false
        tip = n.parent ?? root
        switch n.kind {
        case .paragraph: takeDefinitions(n)
        case .code(let info, false):
            while let p = n.pieces.last, (p.start..<p.end).allSatisfy({ u[$0].isBlank }) { n.pieces.removeLast() }
            n.kind = .code(info: info, isFenced: false)
            if let p = n.pieces.last { n.end = p.end }
        default: break
        }
    }
    /// Hands over the top block that is complete.
    private mutating func flush() {
        guard let n = root.children.last else { return }
        root.children.removeAll()
        // A top block begins with its line, not after the spaces before its first sign
        var start = n.before?.start ?? n.start
        while start > 0, !u[start - 1].isLineEnd { start -= 1 }
        found.append(Found(start: start, blocks: convert(n, start), links: links, notes: notes))
        links = []; notes = []
    }

    // MARK: A line

    private mutating func read() {
        offset = lineStart; column = 0; isPartTab = false
        var container = root
        // Which open blocks go on?
        while let n = container.children.last, n.isOpen {
            findNext()
            guard goesOn(n) else { break }
            if n.isFenced, !n.isOpen { touch(n); return }
            container = n
        }
        findNext()
        allClosed = container === tip
        matched = container
        var isLeaf = container.takesLines
        while !isLeaf {
            findNext()
            guard let started = begin(container) else { toNext(); break }
            if stoppedAt != nil { return }
            container = started
            if !container.isContainer { isLeaf = true }
        }
        if stoppedAt != nil { return }
        if !allClosed, !isBlank, tip.isParagraph {
            // A paragraph goes on without its signs
            addLine()
        } else {
            closeUnmatched()
            if container.takesLines {
                if container.isOpen, !(container.isFenced && container.firstLine == line) { addLine() }
                if container.kind == .html, (1...5).contains(container.htmlType), endsHTML(container.htmlType) { let t = tip; finish(t) }
            } else if container.isTable {
                if container.lastLine < line, !isBlank { addRow(container, isHead: false, next, lineEnd) }
            } else if container.isParagraph {
                addLine()
            } else if container.isContainer || container === root || container.isList, !isBlank {
                _ = add(.paragraph, next)
                if stoppedAt != nil { return }
                toNext()
                addLine()
            }
        }
        if !isBlank || lineEnd > lineStart && !isWholeLineBlank() || tip.isFenced && tip.isOpen { touch(tip) }
    }
    private func isWholeLineBlank() -> Bool { (lineStart..<lineEnd).allSatisfy { u[$0].isBlank } }
    /// This line belongs to the block and to all around it.
    private func touch(_ n: Node) {
        var n: Node? = n
        while let m = n, m !== root { m.lastLine = line; m.end = max(m.end, lineEnd); n = m.parent }
    }

    private mutating func goesOn(_ n: Node) -> Bool {
        switch n.kind {
        case .quote:
            guard !isIndented, !isBlank, u[next] == Sign.greater else { return false }
            toNext()
            n.signs.append(offset..<offset + 1)
            advance(1)
            if isBlankSign(offset) { advance(1, columns: true) }
            return true
        case .list: return true
        case .item:
            if isBlank { guard !n.children.isEmpty else { return false }; toNext(); return true }
            guard indent >= n.offset + n.padding else { return false }
            advance(n.offset + n.padding, columns: true)
            return true
        case .note:
            if isBlank { guard !n.children.isEmpty else { return false }; toNext(); return true }
            guard isIndented else { return false }
            advance(4, columns: true)
            return true
        case .code:
            if n.isFenced {
                if !isIndented, !isBlank, u[next] == n.fence {
                    var k = next
                    while k < lineEnd, u[k] == n.fence { k += 1 }
                    let length = k - next
                    while k < lineEnd, u[k].isBlank { k += 1 }
                    if length >= n.fenceLength, k == lineEnd {
                        n.signs.append(next..<next + length)
                        n.end = lineEnd
                        while tip !== n { finish(tip) }
                        finish(n)
                        return true
                    }
                }
                var k = n.fenceOffset
                while k > 0, isBlankSign(offset) { advance(1, columns: true); k -= 1 }
                return true
            }
            if isIndented { advance(4, columns: true); return true }
            if isBlank { toNext(); return true }
            return false
        case .html: return !(isBlank && n.htmlType >= 6)
        case .paragraph: return !isBlank
        case .table:
            // A line with nothing but `|` has no cells
            return !isBlank && !(u[next] == Sign.pipe && (next + 1..<lineEnd).allSatisfy { u[$0].isBlank })
        default: return false
        }
    }

    // MARK: Beginnings

    /// Tries each kind of block. nil when none begins here.
    private mutating func begin(_ container: Node) -> Node? {
        guard !isBlank else { return nil }
        let c = u[next]
        if isIndented {
            guard !tip.isParagraph else { return nil }
            advance(4, columns: true)
            closeUnmatched()
            return add(.code(info: "", isFenced: false), offset)
        }
        let isDeep = container.depth >= Limit.levels
        if c == Sign.greater, !isDeep {
            closeUnmatched()
            toNext()
            let n = add(.quote, offset)
            n.signs.append(offset..<offset + 1)
            advance(1)
            if isBlankSign(offset) { advance(1, columns: true) }
            return n
        }
        if c == Sign.hash, let n = atx() { return n }
        if c == Sign.backtick || c == Sign.tilde, let n = fence(c) { return n }
        if c == Sign.less, let t = htmlStart(), t < 7 || !container.isParagraph && !(!allClosed && tip.isParagraph) {
            closeUnmatched()
            // The spaces before it belong to it
            let n = add(.html, offset)
            n.htmlType = t
            return n
        }
        if container.isParagraph, c == Sign.equals || c == Sign.minus, let n = setext(container, c) { return n }
        if isRule(c) {
            closeUnmatched()
            toNext()
            let n = add(.rule, offset)
            n.signs.append(offset..<lineEnd)
            offset = lineEnd
            return n
        }
        if !isDeep, let n = point(container, c) { return n }
        if c == Sign.left, !isDeep, let n = note() { return n }
        if container.isParagraph, allClosed, c == Sign.pipe || c == Sign.colon || c == Sign.minus, let n = table(container) { return n }
        return nil
    }

    private mutating func atx() -> Node? {
        var k = next
        while k < lineEnd, u[k] == Sign.hash { k += 1 }
        let level = k - next
        guard level <= 6, k == lineEnd || u[k].isBlank else { return nil }
        closeUnmatched()
        toNext()
        let n = add(.heading(level: level), offset)
        n.signs.append(offset..<k)
        while k < lineEnd, u[k].isBlank { k += 1 }
        var e = lineEnd
        while e > k, u[e - 1].isBlank { e -= 1 }
        // Signs at the end count only after a space
        var h = e
        while h > k, u[h - 1] == Sign.hash { h -= 1 }
        if h < e, h == k || u[h - 1].isBlank {
            n.signs.append(h..<e)
            e = h
            while e > k, u[e - 1].isBlank { e -= 1 }
        }
        n.pieces = [Piece(start: k, end: e)]
        offset = lineEnd
        return n
    }

    private mutating func fence(_ c: UInt16) -> Node? {
        var k = next
        while k < lineEnd, u[k] == c { k += 1 }
        let length = k - next
        guard length >= 3 else { return nil }
        var a = k, b = lineEnd
        while a < b, u[a].isBlank { a += 1 }
        while b > a, u[b - 1].isBlank { b -= 1 }
        if c == Sign.backtick, (a..<b).contains(where: { u[$0] == c }) { return nil }
        closeUnmatched()
        let inside = indent
        toNext()
        let n = add(.code(info: Scan.plain(u, a..<b), isFenced: true), offset)
        n.fence = c; n.fenceLength = length; n.fenceOffset = inside
        n.signs.append(offset..<lineEnd)
        offset = lineEnd
        return n
    }

    private mutating func setext(_ p: Node, _ c: UInt16) -> Node? {
        var k = next
        while k < lineEnd, u[k] == c { k += 1 }
        while k < lineEnd, u[k].isBlank { k += 1 }
        guard k == lineEnd else { return nil }
        // What is only definitions has no text for a heading
        takeDefinitions(p)
        guard !p.pieces.isEmpty else { return nil }
        closeUnmatched()
        p.kind = .heading(level: c == Sign.equals ? 1 : 2)
        p.signs.append(next..<lineEnd)
        p.end = lineEnd
        offset = lineEnd
        return p
    }

    private func isRule(_ c: UInt16) -> Bool {
        guard c == Sign.star || c == Sign.minus || c == Sign.underscore else { return false }
        var n = 0
        for k in next..<lineEnd { if u[k] == c { n += 1 } else if !u[k].isBlank { return false } }
        return n >= 3
    }

    private mutating func point(_ container: Node, _ c: UInt16) -> Node? {
        var number: Int?, marker = c, k = next
        if c == Sign.star || c == Sign.plus || c == Sign.minus { k += 1 } else {
            var n = 0
            while k < lineEnd, u[k].isDigit, k - next < 9 { n = n * 10 + Int(u[k] - 48); k += 1 }
            guard k > next, k < lineEnd, u[k] == Sign.dot || u[k] == Sign.close else { return nil }
            marker = u[k]
            k += 1
            number = n
            if container.isParagraph, n != 1 { return nil }
        }
        guard k == lineEnd || u[k].isBlank else { return nil }
        // An empty point does not end a paragraph
        if container.isParagraph, (k..<lineEnd).allSatisfy({ u[$0].isBlank }) { return nil }
        let length = k - next, inside = indent
        toNext()
        let start = offset
        advance(length, columns: true)
        let c0 = column, o0 = offset, t0 = isPartTab
        repeat { advance(1, columns: true) } while column - c0 < 5 && isBlankSign(offset)
        let isEmpty = offset >= lineEnd, after = column - c0
        var padding = length + after
        if after >= 5 || after < 1 || isEmpty {
            padding = length + 1
            column = c0; offset = o0; isPartTab = t0
            if isBlankSign(offset) { advance(1, columns: true) }
        }
        closeUnmatched()
        let old = tip.isList ? tip : nil
        if old == nil || old!.marker != marker {
            // Only another kind of sign begins a new list
            let l = add(.list(start: number, isTight: true), start)
            if stoppedAt != nil { return l }
            l.marker = marker
        }
        let n = add(.item(task: nil, mark: 0), start)
        n.offset = inside; n.padding = padding
        n.signs.append(start..<start + length)
        return n
    }

    private mutating func note() -> Node? {
        guard next + 3 < lineEnd, u[next + 1] == Sign.caret else { return nil }
        var k = next + 2
        while k < lineEnd, u[k] != Sign.right, u[k] != Sign.left, !u[k].isSpace { k += 1 }
        guard k > next + 2, k - next < 1_000, k + 1 < lineEnd, u[k] == Sign.right, u[k + 1] == Sign.colon else { return nil }
        let label = Scan.normal(u.string(next + 2, k))
        closeUnmatched()
        toNext()
        let n = add(.note(label), offset)
        n.signs.append(offset..<k + 2)
        notes.append(label)
        advance(k + 2 - offset)
        return n
    }

    // MARK: Tables

    private mutating func table(_ p: Node) -> Node? {
        guard let aligns = delimiters(), let head = p.pieces.last, head.pad == 0 else { return nil }
        guard cells(head.start, head.end).count == aligns.count, aligns.count <= Limit.columns else { return nil }
        p.pieces.removeLast()
        let first = line - 1
        if p.pieces.isEmpty, p.before == nil {
            tip = p.parent ?? root
            tip.children.removeLast()
        } else { p.end = p.pieces.last?.end ?? p.end; p.lastLine = first - 1; finish(p) }
        // Never a place to stop: read by itself, the head could have been something else
        if tip === root { flush() }
        let n = Node(.table(aligns), head.start, line: first, parent: tip, depth: tip.depth)
        tip.children.append(n)
        tip = n
        addRow(n, isHead: true, head.start, head.end)
        n.signs.append(next..<lineEnd)
        n.lastLine = line
        n.end = lineEnd
        return n
    }
    private func delimiters() -> [Align]? {
        var k = next, out: [Align] = []
        func blank() { while k < lineEnd, u[k].isBlank { k += 1 } }
        if u[k] == Sign.pipe { k += 1 }
        while true {
            blank()
            if k == lineEnd { break }
            let isLeft = u[k] == Sign.colon
            if isLeft { k += 1 }
            let a = k
            while k < lineEnd, u[k] == Sign.minus { k += 1 }
            guard k > a else { return nil }
            let isRight = k < lineEnd && u[k] == Sign.colon
            if isRight { k += 1 }
            out.append(isLeft ? isRight ? .centre : .left : isRight ? .right : .none)
            blank()
            if k == lineEnd { break }
            guard u[k] == Sign.pipe else { return nil }
            k += 1
        }
        return out.isEmpty ? nil : out
    }
    /// The cells of a line, each without the spaces around it.
    private func cells(_ start: Int, _ end: Int) -> [Range<Int>] {
        var out: [Range<Int>] = [], a = start, e = end
        while a < e, u[a].isBlank { a += 1 }
        while e > a, u[e - 1].isBlank { e -= 1 }
        if a < e, u[a] == Sign.pipe { a += 1 }
        var k = a
        func put(_ x: Int, _ y: Int) {
            var x = x, y = y
            while x < y, u[x].isBlank { x += 1 }
            while y > x, u[y - 1].isBlank { y -= 1 }
            out.append(x..<y)
        }
        while k < e {
            if u[k] == Sign.backslash, k + 1 < e, u[k + 1].isPunctuation { k += 2; continue }
            if u[k] == Sign.pipe { put(a, k); a = k + 1 }
            k += 1
        }
        if a < e { put(a, e) }
        return out
    }
    private mutating func addRow(_ t: Node, isHead: Bool, _ start: Int, _ end: Int) {
        guard case .table(let aligns) = t.kind else { return }
        let r = Node(.row(isHead: isHead), start, line: line, parent: t, depth: t.depth)
        r.end = end
        for c in cells(start, end).prefix(aligns.count) {
            let n = Node(.cell, c.lowerBound, line: line, parent: r, depth: t.depth)
            n.end = c.upperBound
            // `\|` is a line that does not part cells
            var from = c.lowerBound, k = from
            while k < c.upperBound {
                if u[k] == Sign.backslash, k + 1 < c.upperBound {
                    if u[k + 1] == Sign.pipe { if k > from { n.pieces.append(Piece(start: from, end: k)) }; from = k + 1 }
                    k += 2
                } else { k += 1 }
            }
            if from < c.upperBound { n.pieces.append(Piece(start: from, end: c.upperBound)) }
            r.children.append(n)
        }
        t.children.append(r)
        t.end = end
        offset = lineEnd
    }

    // MARK: HTML

    private static let blockTags: Set<String> = ["address", "article", "aside", "base", "basefont", "blockquote", "body", "caption", "center", "col", "colgroup", "dd", "details", "dialog", "dir", "div", "dl", "dt", "fieldset", "figcaption", "figure", "footer", "form", "frame", "frameset", "h1", "h2", "h3", "h4", "h5", "h6", "head", "header", "hr", "html", "iframe", "legend", "li", "link", "main", "menu", "menuitem", "nav", "noframes", "ol", "optgroup", "option", "p", "param", "search", "section", "summary", "table", "tbody", "td", "tfoot", "th", "thead", "title", "tr", "track", "ul"]
    private static let rawTags: Set<String> = ["pre", "script", "style", "textarea"]

    private func htmlStart() -> Int? {
        let line = Units(rebasing: u[0..<lineEnd]), k = next + 1
        guard k < lineEnd else { return nil }
        if line.has("!--", at: k) { return 2 }
        if u[k] == Sign.question { return 3 }
        if line.has("![CDATA[", at: k) { return 5 }
        if u[k] == Sign.bang { return k + 1 < lineEnd && u[k + 1].isLetter ? 4 : nil }
        let isClosing = u[k] == Sign.slash
        if let e = Scan.tagName(line, isClosing ? k + 1 : k), e - k < 20 {
            let name = u.string(isClosing ? k + 1 : k, e).lowercased(), isEnd = e == lineEnd || u[e].isSpace || u[e] == Sign.greater
            if !isClosing, isEnd, Self.rawTags.contains(name) { return 1 }
            if isEnd || line.has("/>", at: e), Self.blockTags.contains(name) { return 6 }
        }
        guard let e = Scan.tag(line, next), (e..<lineEnd).allSatisfy({ u[$0].isBlank }) else { return nil }
        return 7
    }
    private func endsHTML(_ type: Int) -> Bool {
        let line = Units(rebasing: u[0..<lineEnd])
        switch type {
        case 1:
            for k in lineStart..<lineEnd where u[k] == Sign.less && k + 1 < lineEnd && u[k + 1] == Sign.slash {
                if line.has("</script>", at: k, anyCase: true) || line.has("</pre>", at: k, anyCase: true) || line.has("</style>", at: k, anyCase: true) || line.has("</textarea>", at: k, anyCase: true) { return true }
            }
            return false
        case 2: return (lineStart..<lineEnd).contains { line.has("-->", at: $0) }
        case 3: return (lineStart..<lineEnd).contains { line.has("?>", at: $0) }
        case 4: return (lineStart..<lineEnd).contains { u[$0] == Sign.greater }
        default: return (lineStart..<lineEnd).contains { line.has("]]>", at: $0) }
        }
    }

    // MARK: Definitions

    /// Takes `[label]: address "title"` from the start of a paragraph.
    private mutating func takeDefinitions(_ n: Node) {
        guard let first = n.pieces.first, first.start < first.end, u[first.start] == Sign.left else { return }
        let leaf = Leaf(u, n.pieces, 0)
        var at = 0, taken = 0
        leaf.units.withUnsafeBufferPointer { b in
            while at < b.count, let d = Self.definition(b, at) {
                links.append((d.label, d.target))
                for k in at..<d.end where b[k] == 10 { taken += 1 }
                at = d.end
            }
            if at >= b.count, at > 0 { taken = n.pieces.count }
        }
        guard taken > 0 else { return }
        let d = n.before ?? Node(.definitions, n.start, line: n.firstLine, parent: n.parent, depth: n.depth)
        d.pieces += n.pieces.prefix(taken)
        d.end = d.pieces.last!.end
        d.lastLine = d.firstLine + d.pieces.count - 1
        n.before = d
        n.pieces.removeFirst(taken)
    }
    private static func definition(_ b: Units, _ start: Int) -> (end: Int, label: String, target: Target)? {
        guard let l = Scan.label(b, start), l.end < b.count, b[l.end] == Sign.colon else { return nil }
        var k = Scan.spaces(b, l.end + 1)
        guard let d = Scan.destination(b, k) else { return nil }
        k = d.end
        /// Where the line ends, when nothing else is in it.
        func lineEnd(_ k: Int) -> Int? {
            var k = k
            while k < b.count, b[k].isBlank { k += 1 }
            return k == b.count ? k : b[k] == 10 ? k + 1 : nil
        }
        let label = Scan.normal(b.string(l.inner.lowerBound, l.inner.upperBound)), address = Scan.plain(b, d.inner)
        let s = Scan.spaces(b, k)
        if s > k, let t = Scan.title(b, s), let e = lineEnd(t.end) { return (e, label, Target(address: address, title: Scan.plain(b, t.inner))) }
        // Without the title, when it is not one
        guard let e = lineEnd(k) else { return nil }
        return (e, label, Target(address: address))
    }

    // MARK: Results

    /// Loose when an empty line lies between two points, or between two blocks in a point.
    private static func isTight(_ list: Node) -> Bool {
        func hasGap(_ all: [Node]) -> Bool { zip(all, all.dropFirst()).contains { ($1.before?.firstLine ?? $1.firstLine) - $0.lastLine > 1 } }
        return !hasGap(list.children) && !list.children.contains { hasGap($0.children) }
    }

    private func convert(_ n: Node, _ base: Int) -> [Block] {
        func shift(_ r: Range<Int>) -> Range<Int> { r.lowerBound - base..<r.upperBound - base }
        func pieces(_ all: [Piece]) -> [Piece] { all.map { Piece(start: $0.start - base, end: $0.end - base, pad: $0.pad) } }
        var out: [Block] = []
        if let d = n.before { out.append(Block(kind: .definitions, range: d.start - base..<d.end - base, pieces: pieces(d.pieces))) }
        if n.pieces.isEmpty, n.isParagraph { return out }
        var start = n.start
        if n.before != nil, let p = n.pieces.first { start = p.start }
        var b = Block(kind: n.kind, range: start - base..<max(n.end, start) - base, pieces: pieces(n.pieces), signs: n.signs.map(shift))
        for c in n.children { b.children += convert(c, base) }
        if case .list(let s, _) = n.kind { b.kind = .list(start: s, isTight: Self.isTight(n)) }
        if n.isItem, let p = b.children.first, p.kind == .paragraph, let l = p.pieces.first, l.pad == 0, l.end - l.start >= 4 {
            let s = l.start + base
            if u[s] == Sign.left, u[s + 2] == Sign.right, u[s + 3].isBlank, u[s + 1] == Sign.space || u[s + 1] | 32 == 120 {
                var k = s + 3
                while k < l.end + base, u[k].isBlank { k += 1 }
                if k < l.end + base {
                    b.kind = .item(task: u[s + 1] != Sign.space, mark: l.start)
                    b.children[0].pieces[0].start = k - base
                    b.children[0].range = k - base..<p.range.upperBound
                }
            }
        }
        out.append(b)
        return out
    }
}

/// The text of a paragraph, heading, cell or code block in one row, and where each sign of it comes from.
struct Leaf {
    private(set) var units: [UInt16] = []
    /// From this place on in `units`, the text comes from there in the source.
    private var parts: [(at: Int, source: Int)] = []

    init(_ u: Units, _ pieces: [Piece], _ base: Int, isCell: Bool = false) {
        units.reserveCapacity(pieces.reduce(0) { $0 + $1.end - $1.start + $1.pad + 1 })
        for (n, p) in pieces.enumerated() {
            parts.append((units.count, p.start + base))
            if p.pad > 0 { units += repeatElement(32, count: p.pad); parts.append((units.count, p.start + base)) }
            if p.end > p.start { units += u[p.start + base..<p.end + base] }
            if !isCell, n < pieces.count - 1 { parts.append((units.count, p.end + base)); units.append(10) }
        }
    }
    /// The place in the source. For a range use the place of its last sign plus one.
    func source(_ k: Int) -> Int {
        var a = 0, b = parts.count - 1
        guard b >= 0 else { return 0 }
        while a < b { let m = (a + b + 1) / 2; if parts[m].at <= k { a = m } else { b = m - 1 } }
        return parts[a].source + k - parts[a].at
    }
    func source(_ r: Range<Int>) -> Range<Int> {
        let a = source(r.lowerBound)
        return a..<(r.isEmpty ? a : max(a, source(r.upperBound - 1) + 1))
    }
}
