import Foundation

public enum Mark: Sendable, Equatable {
    case emphasis, strong, strike
    case link(Target, isAuto: Bool)
    case image(Target)
}

/// A part of the text of a paragraph. Marks open and close like brackets and always nest rightly.
public struct Token: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case text(String), code(String), html(String)
        case softBreak, hardBreak
        case open(Mark), close(Mark)
        /// A reference to a note.
        case note(String)
    }
    public var kind: Kind
    /// Where it stands in the source, counted as its block is.
    public var range: Range<Int>
}

/// What the whole document defines.
public struct References: Sendable, Equatable {
    public var links: [String: Target] = [:]
    public var notes: Set<String> = []
    public init() {}
}

/// Reads emphasis, links, code and the like, in one go and with the stack of brackets and signs that CommonMark describes.
struct InlineParser {
    private struct Part {
        enum Kind { case text, literal(String), code(Range<Int>), html, soft, hard, run, open, auto(Target), note(String), gone }
        var kind: Kind
        var start, end: Int
        // Of a run of `*`, `_` or `~`: what was used from the left for closing and from the right for opening
        var closed = 0, opened = 0
        var closes: [(Mark, Int)] = [], opens: [(Mark, Int)] = []
        /// Of a bracket that became a link.
        var link: Mark?
        /// Of the end of a link: the one it closes.
        var closing: Mark?
    }
    private struct Run {
        var part: Int
        let sign: UInt16
        let length: Int
        var left: Int
        let canOpen, canClose: Bool
        var before, after: Int
        var isGone = false
    }
    private struct Bracket { let part: Int; let isImage: Bool; let at: Int; let runs: Int; var hasInner = false }

    private let u: Units
    private let references: References
    private var parts: [Part] = []
    private var runs: [Run] = []
    /// The last run that still counts.
    private var last = -1
    private var brackets: [Bracket] = []
    /// `[` below this place in the stack cannot become links: there is a link in them.
    private var dead = 0
    private var k = 0, textStart = 0
    // So that nothing is searched for twice in vain
    private var ticks: [Int: [Int]]?, tickAt: [Int: Int] = [:]
    /// The last `_` that made a host wrong.
    private var badLine = -1
    private var noComment = false, noQuestion = false, noData = false, noDeclaration = false

    private static let special: [Bool] = {
        var t = [Bool](repeating: false, count: 128)
        for c in "\n\\`*_~[]!<&@hHwW".utf16 { t[Int(c)] = true }
        return t
    }()

    static func parse(_ leaf: Leaf, _ references: References) -> [Token] {
        leaf.units.withUnsafeBufferPointer { u in
            var p = InlineParser(u, references)
            p.run()
            return p.tokens(leaf)
        }
    }
    private init(_ u: Units, _ references: References) { self.u = u; self.references = references }

    private mutating func run() {
        var end = u.count
        while end > 0, u[end - 1].isBlank { end -= 1 }
        // Spaces at the end say nothing, but `\` and code before them must see the true end
        while k < end, u[k].isBlank { k += 1 }
        textStart = k
        while k < end {
            let c = u[k]
            guard c < 128, Self.special[Int(c)] else { k += 1; continue }
            switch c {
            case 10: lineEnd()
            case Sign.backslash: escape(end)
            case Sign.backtick: code()
            case Sign.star, Sign.underscore, Sign.tilde: signs(c)
            case Sign.left: flush(); push(.open, 1); brackets.append(Bracket(part: parts.count - 1, isImage: false, at: k - 1, runs: last)); textStart = k
            case Sign.bang:
                if k + 1 < end, u[k + 1] == Sign.left { flush(); push(.open, 2); brackets.append(Bracket(part: parts.count - 1, isImage: true, at: k - 2, runs: last)); textStart = k } else { k += 1 }
            case Sign.right: closeBracket()
            case Sign.less: angle()
            case Sign.amp:
                if let e = Scan.entity(u, k) { flush(); push(.literal(e.text), e.end - k) } else { k += 1 }
            case Sign.at: if !mail() { k += 1 }
            default: if !web() { k += 1 }
            }
        }
        k = end
        flush()
        emphasis(above: -1)
    }

    private mutating func flush() {
        if textStart < k { parts.append(Part(kind: .text, start: textStart, end: k)) }
        textStart = k
    }
    private mutating func push(_ kind: Part.Kind, _ length: Int) {
        parts.append(Part(kind: kind, start: k, end: k + length))
        k += length
        textStart = k
    }

    private mutating func lineEnd() {
        var e = k
        while e > textStart, u[e - 1].isBlank { e -= 1 }
        let isHard = k - e >= 2 && u[k - 1] == 32 && u[k - 2] == 32
        if textStart < e { parts.append(Part(kind: .text, start: textStart, end: e)) }
        parts.append(Part(kind: isHard ? .hard : .soft, start: e, end: k + 1))
        k += 1
        while k < u.count, u[k].isBlank { k += 1 }
        textStart = k
    }
    private mutating func escape(_ end: Int) {
        guard k + 1 < end else { k += 1; return }
        if u[k + 1] == 10 {
            flush(); push(.hard, 2)
            while k < u.count, u[k].isBlank { k += 1 }
            textStart = k
        } else if u[k + 1].isPunctuation { flush(); push(.literal(u.string(k + 1, k + 2)), 2) } else { k += 1 }
    }

    // MARK: Code

    private mutating func code() {
        var e = k
        while e < u.count, u[e] == Sign.backtick { e += 1 }
        let n = e - k
        if ticks == nil {
            var all: [Int: [Int]] = [:], i = k
            while i < u.count {
                guard u[i] == Sign.backtick else { i += 1; continue }
                let s = i
                while i < u.count, u[i] == Sign.backtick { i += 1 }
                all[i - s, default: []].append(s)
            }
            ticks = all
        }
        let places = ticks![n] ?? []
        var at = tickAt[n] ?? 0
        while at < places.count, places[at] < e { at += 1 }
        tickAt[n] = at
        guard at < places.count else { k = e; return }
        flush()
        let close = places[at]
        push(.code(e..<close), close + n - k)
    }

    // MARK: Emphasis

    private mutating func signs(_ c: UInt16) {
        var e = k
        while e < u.count, u[e] == c { e += 1 }
        let n = e - k, before = u.scalar(before: k), after = u.scalar(at: e)
        if c == Sign.tilde, n > 2 { k = e; return }
        let spaceBefore = before.map(Scan.isUnicodeSpace) ?? true, spaceAfter = after.map(Scan.isUnicodeSpace) ?? true
        let signBefore = before.map(Scan.isUnicodePunctuation) ?? false, signAfter = after.map(Scan.isUnicodePunctuation) ?? false
        let isLeft = !spaceAfter && (!signAfter || spaceBefore || signBefore), isRight = !spaceBefore && (!signBefore || spaceAfter || signAfter)
        flush()
        push(.run, n)
        let canOpen = c == Sign.underscore ? isLeft && (!isRight || signBefore) : isLeft
        let canClose = c == Sign.underscore ? isRight && (!isLeft || signAfter) : isRight
        guard canOpen || canClose else { return }
        runs.append(Run(part: parts.count - 1, sign: c, length: n, left: n, canOpen: canOpen, canClose: canClose, before: last, after: -1))
        if last >= 0 { runs[last].after = runs.count - 1 }
        last = runs.count - 1
    }
    private mutating func remove(_ r: Int) {
        guard !runs[r].isGone else { return }
        runs[r].isGone = true
        let b = runs[r].before, a = runs[r].after
        if b >= 0 { runs[b].after = a }
        if a >= 0 { runs[a].before = b } else { last = b }
    }
    private mutating func emphasis(above bottom: Int) {
        // The lowest place where an opening one may still be, for each kind of closing one
        var floor = [Int](repeating: bottom, count: 14)
        func kind(_ r: Run) -> Int {
            switch r.sign { case Sign.tilde: 11 + r.length; case Sign.star: (r.canOpen ? 3 : 0) + r.length % 3; default: 6 + (r.canOpen ? 3 : 0) + r.length % 3 }
        }
        var closer = bottom >= 0 ? runs[bottom].after : first()
        while closer >= 0 {
            let c = runs[closer]
            guard c.canClose else { closer = c.after; continue }
            let f = kind(c)
            var o = c.before, found = -1
            while o > floor[f] {
                let r = runs[o]
                if r.sign == c.sign, r.canOpen {
                    if c.sign == Sign.tilde { if r.length == c.length { found = o; break } } else {
                        let isOdd = (c.canOpen || r.canClose) && c.length % 3 != 0 && (r.length + c.length) % 3 == 0
                        if !isOdd { found = o; break }
                    }
                }
                o = r.before
            }
            if found >= 0 {
                let n = c.sign == Sign.tilde ? c.length : runs[found].left >= 2 && c.left >= 2 ? 2 : 1
                let mark: Mark = c.sign == Sign.tilde ? .strike : n == 2 ? .strong : .emphasis
                parts[runs[found].part].opens.append((mark, n)); parts[runs[found].part].opened += n
                parts[c.part].closes.append((mark, n)); parts[c.part].closed += n
                runs[found].left -= n
                runs[closer].left -= n
                // What lies between them can no longer meet anything
                var b = runs[closer].before
                while b != found { let x = runs[b].before; remove(b); b = x }
                if runs[found].left == 0 { remove(found) }
                if runs[closer].left == 0 { let next = runs[closer].after; remove(closer); closer = next }
            } else {
                floor[f] = c.before
                let next = c.after
                if !c.canOpen { remove(closer) }
                closer = next
            }
        }
        var r = last
        while r >= 0, r != bottom { let b = runs[r].before; remove(r); r = b }
    }
    private func first() -> Int {
        var r = last
        while r >= 0, runs[r].before >= 0 { r = runs[r].before }
        return r
    }

    // MARK: Links

    private mutating func closeBracket() {
        flush()
        let at = k
        guard let b = brackets.last else { k += 1; return }
        brackets.removeLast()
        defer { dead = min(dead, brackets.count) }
        if !b.isImage, brackets.count < dead { k += 1; return }
        let inner = b.at + (b.isImage ? 2 : 1)..<at
        var target: Target?, end = at + 1
        if end < u.count, u[end] == Sign.open, let (e, t) = inlineTarget(end + 1) { target = t; end = e }
        if target == nil {
            // `[text][label]`, `[label][]` or `[label]`
            if let l = Scan.label(u, end) {
                target = references.links[Scan.normal(u.string(l.inner.lowerBound, l.inner.upperBound))]
                if target != nil { end = l.end }
            } else if !b.hasInner, inner.count <= 999, !inner.isEmpty {
                target = references.links[Scan.normal(u.string(inner.lowerBound, inner.upperBound))]
                if target != nil, end + 1 < u.count, u[end] == Sign.left, u[end + 1] == Sign.right { end += 2 }
            }
        }
        if target == nil, !b.isImage, inner.count > 1, inner.count < 1_000, u[inner.lowerBound] == Sign.caret, !u[inner].contains(where: \.isSpace) {
            let label = Scan.normal(u.string(inner.lowerBound + 1, inner.upperBound))
            if references.notes.contains(label) {
                parts.removeSubrange(b.part...)
                while last > b.runs { remove(last) }
                parts.append(Part(kind: .note(label), start: b.at, end: end))
                k = end; textStart = end
                return
            }
        }
        guard let target else {
            if let n = brackets.indices.last { brackets[n].hasInner = true }
            k += 1
            return
        }
        let mark: Mark = b.isImage ? .image(target) : .link(target, isAuto: false)
        parts[b.part].link = mark
        var close = Part(kind: .open, start: at, end: end)
        close.closing = mark
        parts.append(close)
        k = end; textStart = end
        emphasis(above: b.runs)
        if !b.isImage { dead = brackets.count }
        if let n = brackets.indices.last { brackets[n].hasInner = true }
    }
    /// `address "title")` after the bracket.
    private func inlineTarget(_ start: Int) -> (Int, Target)? {
        var k = Scan.spaces(u, start)
        guard k < u.count else { return nil }
        if u[k] == Sign.close { return (k + 1, Target(address: "")) }
        guard let d = Scan.destination(u, k) else { return nil }
        k = Scan.spaces(u, d.end)
        var title: String?
        if k > d.end, let t = Scan.title(u, k) { title = Scan.plain(u, t.inner); k = Scan.spaces(u, t.end) }
        guard k < u.count, u[k] == Sign.close else { return nil }
        return (k + 1, Target(address: Scan.plain(u, d.inner), title: title))
    }

    // MARK: < >

    private mutating func angle() {
        if let (e, t) = autolink() { flush(); push(.auto(t), e - k); return }
        if let e = html() { flush(); push(.html, e - k); return }
        k += 1
    }
    private func autolink() -> (Int, Target)? {
        let s = k + 1
        var e = s
        while e < u.count, u[e].isLetter || u[e].isDigit || u[e] == Sign.plus || u[e] == Sign.dot || u[e] == Sign.minus, e - s < 33 { e += 1 }
        if e < u.count, u[e] == Sign.colon, u[s].isLetter, (2...32).contains(e - s) {
            var x = e + 1
            while x < u.count, u[x] > 32, u[x] != 127, u[x] != Sign.less, u[x] != Sign.greater { x += 1 }
            if x < u.count, u[x] == Sign.greater { return (x + 1, Target(address: u.string(s, x))) }
        }
        // A mail address
        e = s
        while e < u.count, u[e].isLetter || u[e].isDigit || u[e].isPunctuation && !"\"(),:;<>@[\\]".utf16.contains(u[e]) { e += 1 }
        guard e > s, e < u.count, u[e] == Sign.at else { return nil }
        var x = e + 1
        while true {
            let a = x
            while x < u.count, u[x].isLetter || u[x].isDigit || u[x] == Sign.minus, x - a < 64 { x += 1 }
            guard x > a, x - a <= 63, x < u.count, u[a] != Sign.minus, u[x - 1] != Sign.minus else { return nil }
            if u[x] == Sign.greater { return (x + 1, Target(address: "mailto:" + u.string(s, x))) }
            guard u[x] == Sign.dot else { return nil }
            x += 1
        }
    }
    private mutating func html() -> Int? {
        func find(_ word: StaticString, _ from: Int) -> Int? {
            var i = from
            while i < u.count { if u.has(word, at: i) { return i + word.utf8CodeUnitCount }; i += 1 }
            return nil
        }
        if u.has("<!--", at: k) {
            if u.has(">", at: k + 4) { return k + 5 }
            if u.has("->", at: k + 4) { return k + 6 }
            if noComment { return nil }
            let e = find("-->", k + 4)
            noComment = e == nil
            return e
        }
        if u.has("<?", at: k) {
            if noQuestion { return nil }
            let e = find("?>", k + 2)
            noQuestion = e == nil
            return e
        }
        if u.has("<![CDATA[", at: k) {
            if noData { return nil }
            let e = find("]]>", k + 9)
            noData = e == nil
            return e
        }
        if u.has("<!", at: k), k + 2 < u.count, u[k + 2].isLetter {
            if noDeclaration { return nil }
            let e = find(">", k + 3)
            noDeclaration = e == nil
            return e
        }
        return Scan.tag(u, k)
    }

    // MARK: Addresses without signs

    private var isInBracket: Bool { !brackets.isEmpty }
    private static func isHost(_ s: Unicode.Scalar) -> Bool { s.value < 128 ? UInt16(s.value).isLetter || UInt16(s.value).isDigit || s == "-" || s == "_" : !Scan.isUnicodeSpace(s) && !Scan.isUnicodePunctuation(s) }

    /// The end of a host with at least one dot, and none of `_` in its last two parts.
    private mutating func host(_ start: Int, short: Bool) -> Int? {
        // Up to a `_` that was wrong before, every start is wrong: looking again would take for ever
        guard start > badLine else { return nil }
        var e = start, dots = 0, lines = (0, 0), line = -1
        while let s = u.scalar(at: e) {
            if s == "." { dots += 1; lines = (lines.1, 0) } else if Self.isHost(s) { if s == "_" { lines.1 += 1; line = e } } else { break }
            e += s.value > 0xFFFF ? 2 : 1
        }
        if lines.0 + lines.1 > 0 { badLine = line; return nil }
        guard e > start, short || dots > 0 else { return nil }
        return e
    }
    private mutating func web() -> Bool {
        let isShort = u.has("www.", at: k, anyCase: true)
        let head = isShort ? 0 : u.has("http://", at: k, anyCase: true) ? 7 : u.has("https://", at: k, anyCase: true) ? 8 : -1
        guard head >= 0 else { return false }
        if k > 0 {
            let p = u[k - 1]
            if isShort { guard p.isSpace || p == Sign.star || p == Sign.underscore || p == Sign.tilde || p == Sign.open else { return false } } else if p.isLetter || p.isDigit { return false }
        }
        guard k + head < u.count, u[k + head] != Sign.dot, !isShort || host(k + 4, short: true) != nil, var e = host(k + head, short: !isShort) else { return false }
        while e < u.count, !u[e].isSpace, u[e] != Sign.less, !(isInBracket && u[e] == Sign.right) { e += 1 }
        // Signs at the end belong to the sentence
        var opens = 0, closes = 0
        for i in k..<e { if u[i] == Sign.open { opens += 1 } else if u[i] == Sign.close { closes += 1 } }
        trim: while e > k + head {
            switch u[e - 1] {
            case Sign.question, Sign.bang, Sign.dot, 44, Sign.colon, Sign.star, Sign.underscore, Sign.tilde, Sign.apostrophe, Sign.quote: e -= 1
            case Sign.close: if closes > opens { closes -= 1; e -= 1 } else { break trim }
            case Sign.semicolon:
                var a = e - 1
                while a > k, u[a - 1].isLetter || u[a - 1].isDigit { a -= 1 }
                if a > k, a < e - 1, u[a - 1] == Sign.amp { e = a - 1 } else { break trim }
            default: break trim
            }
        }
        guard e > k + head else { return false }
        flush()
        push(.auto(Target(address: (isShort ? "http://" : "") + u.string(k, e))), e - k)
        return true
    }
    private mutating func mail() -> Bool {
        // `_` in a name was read as a sign of its own; it is taken back
        var s = k, low = textStart, keep = parts.count
        while true {
            while s > low, u[s - 1].isLetter || u[s - 1].isDigit || u[s - 1] == Sign.dot || u[s - 1] == Sign.minus || u[s - 1] == Sign.plus || u[s - 1] == Sign.underscore { s -= 1 }
            guard s == low, keep > 0, parts[keep - 1].end == low, parts[keep - 1].closed == 0, parts[keep - 1].opened == 0 else { break }
            switch parts[keep - 1].kind { case .text: break; case .run where u[parts[keep - 1].start] == Sign.underscore: break; default: keep = -1 }
            if keep < 0 { break }
            keep -= 1
            low = parts[keep].start
        }
        guard s < k else { return false }
        var e = k + 1, dots = 0
        while e < u.count, u[e].isLetter || u[e].isDigit || u[e] == Sign.minus || u[e] == Sign.underscore || u[e] == Sign.dot && e + 1 < u.count && (u[e + 1].isLetter || u[e + 1].isDigit) { if u[e] == Sign.dot { dots += 1 }; e += 1 }
        guard dots > 0, u[e - 1] != Sign.minus, u[e - 1] != Sign.underscore else { return false }
        let end = e
        while let p = parts.last, p.end > s {
            if last >= 0, runs[last].part == parts.count - 1 { remove(last) }
            parts.removeLast()
            textStart = p.start
        }
        k = s
        flush()
        push(.auto(Target(address: "mailto:" + u.string(s, end))), end - s)
        return true
    }

    // MARK: Result

    private func tokens(_ leaf: Leaf) -> [Token] {
        var out: [Token] = [], text = "", from = 0, to = 0, links = 0
        out.reserveCapacity(parts.count)
        func source(_ a: Int, _ b: Int) -> Range<Int> { leaf.source(a..<b) }
        func put(_ s: String, _ a: Int, _ b: Int) {
            if text.isEmpty { from = a }
            text += s
            to = b
        }
        func end() { if !text.isEmpty { out.append(Token(kind: .text(text), range: source(from, to))); text = "" } }
        func add(_ kind: Token.Kind, _ a: Int, _ b: Int) { end(); out.append(Token(kind: kind, range: source(a, b))) }
        for p in parts {
            switch p.kind {
            case .gone: break
            case .text: put(u.string(p.start, p.end), p.start, p.end)
            case .literal(let s): put(s, p.start, p.end)
            case .code(let r):
                var a = r.lowerBound, b = r.upperBound
                func isSpace(_ x: UInt16) -> Bool { x == 32 || x == 10 }
                if b - a >= 2, isSpace(u[a]), isSpace(u[b - 1]), u[r].contains(where: { !isSpace($0) }) { a += 1; b -= 1 }
                add(.code(u.string(a, b).replacingOccurrences(of: "\n", with: " ")), p.start, p.end)
            case .html: add(.html(u.string(p.start, p.end)), p.start, p.end)
            case .soft: add(.softBreak, p.start, p.end)
            case .hard: add(.hardBreak, p.start, p.end)
            case .note(let l): add(.note(l), p.start, p.end)
            case .auto(let t):
                // No link inside a link
                if links > 0 { put(u.string(p.start, p.end), p.start, p.end); break }
                let isAngle = u[p.start] == Sign.less, a = p.start + (isAngle ? 1 : 0), b = p.end - (isAngle ? 1 : 0)
                add(.open(.link(t, isAuto: true)), p.start, a)
                put(u.string(a, b), a, b)
                add(.close(.link(t, isAuto: true)), b, p.end)
            case .open:
                if let m = p.link { add(.open(m), p.start, p.end); if case .link = m { links += 1 } } else if let m = p.closing { add(.close(m), p.start, p.end); if case .link = m { links -= 1 } } else { put(u.string(p.start, p.end), p.start, p.end) }
            case .run:
                var a = p.start
                for (m, n) in p.closes { add(.close(m), a, a + n); a += n }
                var b = p.end - p.opened
                if a < b { put(u.string(a, b), a, b) }
                for (m, n) in p.opens.reversed() { add(.open(m), b, b + n); b += n }
            }
        }
        end()
        return out
    }
}

public extension [Token] {
    /// The words without any signs.
    var plain: String {
        var s = ""
        for t in self {
            switch t.kind {
            case .text(let x), .code(let x), .html(let x): s += x
            case .softBreak, .hardBreak: s += " "
            default: break
            }
        }
        return s
    }
}
