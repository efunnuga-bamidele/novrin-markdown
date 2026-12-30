import Foundation

public struct Heading: Sendable, Equatable {
    public var level: Int
    public var text: String
    /// Counts from the start of its top block.
    public var place: Int
}

/// What is counted and listed for one top block. Worked out once.
public struct Facts: Sendable, Equatable {
    public var words = 0, signs = 0
    public var headings: [Heading] = []
    /// Notes that are referred to, in the order of the text.
    public var notes: [String] = []
}

/// One block that stands on the page itself, with everything in it. Never changed, so that what did not change is known by looking at the reference alone.
public final class Top: Sendable {
    public let blocks: [Block]
    public let facts: Facts
    /// A table may begin with a line that would be something else without the paragraph before it. So reading never begins or stops there.
    var isTable: Bool { if case .table = blocks.first?.kind { true } else { false } }
    let links: [(String, Target)]
    let notes: [String]
    /// Notes stand in it, or it refers to some.
    public var hasNotes: Bool { !notes.isEmpty || !facts.notes.isEmpty }
    init(blocks: [Block], links: [(String, Target)], notes: [String], facts: Facts) { self.blocks = blocks; self.links = links; self.notes = notes; self.facts = facts }
}

/// The parsed document: a row of top blocks that covers the whole text and follows its edits.
public struct Paper: Sendable {
    public private(set) var tops: [Top] = []
    /// Where each top block begins. The first may have empty lines before it.
    public private(set) var starts: [Int] = []
    public private(set) var length = 0
    public private(set) var references = References()

    public init() {}

    /// Reads a whole text. Takes a while for a long one: not for the main thread.
    /// `knowing`: what a larger text around it defines.
    public init(_ text: [UInt16], knowing known: References = References()) {
        self = text.withUnsafeBufferPointer { u in
            var parser = BlockParser(u, isDocumentStart: true)
            parser.run()
            var p = Paper()
            p.length = u.count
            p.references = Self.references(parser.found.map { ($0.links, $0.notes) })
            p.references.links.merge(known.links) { own, _ in own }
            p.starts = parser.found.map(\.start)
            p.tops = parser.found.map { Self.top($0, u, p.references) }
            return p
        }
    }
    public init(_ text: String) { self.init(Array(text.utf16)) }

    private static func references(_ all: [([(String, Target)], [String])]) -> References {
        var r = References()
        for (links, notes) in all {
            for (l, t) in links where r.links[l] == nil { r.links[l] = t }
            for n in notes { r.notes.insert(n) }
        }
        return r
    }
    private static func top(_ f: BlockParser.Found, _ u: Units, _ r: References) -> Top {
        Top(blocks: f.blocks, links: f.links, notes: f.notes, facts: Facts(f.blocks, u, f.start, r))
    }

    public struct Change: Sendable, Equatable {
        /// Which top blocks went, and how many came in their place.
        public var old: Range<Int>
        public var count: Int
        /// Definitions changed: what other blocks show may be different too, and the whole text has to be read again.
        public var isWide: Bool
    }

    /// The text changed: `old` was replaced by `count` units. `read` gives parts of the new text.
    /// nil when that reaches too far to be done at once. The paper is as it was then and does not fit any more.
    public mutating func edit(_ old: Range<Int>, count: Int, limit: Int = 200_000, read: (Range<Int>) -> [UInt16]) -> Change? {
        let shift = count - old.count, newLength = length + shift, editEnd = old.lowerBound + count
        // The block before the one that was touched may take in what follows it
        var first = max((index(at: old.lowerBound) ?? 0) - 1, 0)
        while first > 0, tops[first].isTable { first -= 1 }
        if old.lowerBound < Limit.settingsUnits, first > 0 {
            let head = read(0..<min(4, newLength))
            if head.starts(with: "---".utf16) { first = 0 }
        }
        let from = first == 0 ? 0 : starts[first]
        // Beginnings that are known already, behind the edit
        let known = starts, all = tops
        var size = max(editEnd - from + 4_000, 8_000)
        while true {
            let to = min(from + size, newLength)
            if to - from > limit, size > 8_000 { return nil }
            let text = read(from..<to)
            let result: (found: [BlockParser.Found], stop: Int?) = text.withUnsafeBufferPointer { u in
                var parser = BlockParser(u, isDocumentStart: from == 0) { at in
                    let place = from + at
                    return place >= editEnd && place - shift >= old.upperBound && known.firstIndexSorted(place - shift).map { !all[$0].isTable } == true
                }
                parser.run()
                return (parser.found, parser.stoppedAt)
            }
            if result.stop == nil, to < newLength { size *= 4; continue }
            let last = result.stop.flatMap { s in starts.firstIndexSorted(from + s - shift) } ?? tops.count
            let gone = first..<max(first, last)
            // Definitions
            let hadAny = tops[gone].contains { !$0.links.isEmpty || !$0.notes.isEmpty }, hasAny = result.found.contains { !$0.links.isEmpty || !$0.notes.isEmpty }
            var isWide = false
            if hadAny || hasAny {
                let every = tops[..<gone.lowerBound].map { ($0.links, $0.notes) } + result.found.map { ($0.links, $0.notes) } + tops[gone.upperBound...].map { ($0.links, $0.notes) }
                let r = Self.references(every)
                if r != references { references = r; isWide = true }
            }
            let r = references
            let new = text.withUnsafeBufferPointer { u in result.found.map { Self.top($0, u, r) } }
            tops.replaceSubrange(gone, with: new)
            starts.replaceSubrange(gone, with: result.found.map { $0.start + from })
            if shift != 0 { for n in first + new.count..<starts.count { starts[n] += shift } }
            length = newLength
            return Change(old: gone, count: new.count, isWide: isWide)
        }
    }

    /// The top block in which a place lies.
    public func index(at place: Int) -> Int? {
        guard !starts.isEmpty else { return nil }
        var a = 0, b = starts.count - 1
        while a < b { let m = (a + b + 1) / 2; if starts[m] <= place { a = m } else { b = m - 1 } }
        return a
    }
    /// From its first line to the next block.
    public func range(_ n: Int) -> Range<Int> { starts[n]..<(n + 1 < starts.count ? starts[n + 1] : length) }

    // MARK: Lists of the whole document

    public struct Mention: Sendable, Equatable { public var level: Int; public var text: String; public var place: Int; public var slug: String }
    /// All headings with their places in the text and the names links use for them, as GitHub makes them.
    public var headings: [Mention] {
        var out: [Mention] = [], seen: [String: Int] = [:]
        for (n, t) in tops.enumerated() where !t.facts.headings.isEmpty {
            for h in t.facts.headings { out.append(Mention(level: h.level, text: h.text, place: starts[n] + h.place, slug: Self.slug(h.text, &seen))) }
        }
        return out
    }
    static func slug(_ text: String, _ seen: inout [String: Int]) -> String {
        var s = ""
        for c in text.lowercased().unicodeScalars {
            if c == " " { s += "-" } else if c == "-" || c == "_" || c.properties.isAlphabetic || c.properties.numericType != nil || c.properties.generalCategory == .nonspacingMark { s.unicodeScalars.append(c) }
        }
        let n = seen[s]
        seen[s] = (n ?? -1) + 1
        return n == nil ? s : "\(s)-\(n! + 1)"
    }
    /// The notes in the order in which they get their numbers. Those that nothing refers to come last, so that no text is lost without a word.
    public var notes: [String] {
        var out: [String] = [], seen = Set<String>()
        func add(_ l: String) { if references.notes.contains(l), seen.insert(l).inserted { out.append(l) } }
        guard !references.notes.isEmpty else { return [] }
        for t in tops where t.notes.isEmpty { t.facts.notes.forEach(add) }
        for t in tops where !t.notes.isEmpty { t.facts.notes.forEach(add) }
        for t in tops { t.notes.forEach(add) }
        return out
    }
    public var words: Int { tops.reduce(0) { $0 + $1.facts.words } }
    public var signs: Int { tops.reduce(0) { $0 + $1.facts.signs } }
}

private extension [Int] {
    /// Where a number stands in a row that goes up.
    func firstIndexSorted(_ x: Int) -> Int? {
        var a = 0, b = count
        while a < b { let m = (a + b) / 2; if self[m] < x { a = m + 1 } else { b = m } }
        return a < count && self[a] == x ? a : nil
    }
}

extension Facts {
    init(_ blocks: [Block], _ u: Units, _ base: Int, _ r: References) {
        func look(_ b: Block) {
            switch b.kind {
            case .definitions, .settings, .rule: return
            case .code, .html:
                for p in b.pieces { count(u.string(p.start + base, p.end + base)) }
                return
            case .paragraph, .heading, .cell:
                let isCell = b.kind == .cell
                let tokens = InlineParser.parse(Leaf(u, b.pieces, 0 + base, isCell: isCell), r)
                let text = tokens.plain
                count(text)
                if case .heading(let level) = b.kind { headings.append(Heading(level: level, text: text.trimmingCharacters(in: .whitespacesAndNewlines), place: b.range.lowerBound)) }
                for t in tokens { if case .note(let l) = t.kind { notes.append(l) } }
            default: b.children.forEach(look)
            }
        }
        blocks.forEach(look)
    }
    /// A word is a row of signs between spaces that has a letter or digit. Chinese and Japanese signs count one by one.
    private mutating func count(_ s: String) {
        let c = Words(s)
        words += c.words; signs += c.signs
    }
}

/// Counts words and signs.
public struct Words: Sendable, Equatable {
    public var words = 0, signs = 0
    public init(_ s: String) {
        var isIn = false
        for c in s.unicodeScalars {
            let v = c.value
            if v < 128 {
                if v <= 32 { isIn = false; if v == 32 { signs += 1 }; continue }
                signs += 1
                if !isIn, UInt16(v).isLetter || UInt16(v).isDigit { isIn = true; words += 1 }
                continue
            }
            if (0x4E00...0x9FFF).contains(v) || (0x3040...0x30FF).contains(v) || (0x3400...0x4DBF).contains(v) || (0x20000...0x3134F).contains(v) { signs += 1; words += 1; isIn = false; continue }
            let p = c.properties
            if p.isWhitespace { signs += 1; isIn = false; continue }
            // Marks on a letter are part of it
            if p.generalCategory == .nonspacingMark || p.generalCategory == .format { continue }
            signs += 1
            if !isIn, p.isAlphabetic || p.numericType != nil { isIn = true; words += 1 }
        }
    }
    /// 230 words a minute; at least one.
    public static func minutes(_ words: Int) -> Int { words == 0 ? 0 : max(1, Int((Double(words) / 230).rounded())) }
}

public extension Paper {
    /// The blocks in which a place lies, from the outside in, and where their places count from.
    func blocks(at place: Int) -> (blocks: [Block], base: Int)? {
        guard let n = index(at: place) else { return nil }
        let base = starts[n], at = place - base
        var out: [Block] = []
        // Right behind its last sign one is still in a block, when none begins there
        func look(_ all: [Block]) { if let b = all.last(where: { $0.range.lowerBound <= at }), at <= b.range.upperBound { out.append(b); look(b.children) } }
        look(tops[n].blocks)
        return (out, base)
    }
}
