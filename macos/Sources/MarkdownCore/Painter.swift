import Foundation

/// What a part of the text is, for quiet colours in the editor.
public struct Spot: Sendable, Equatable {
    public struct Kind: OptionSet, Sendable, Hashable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        /// Signs of Markdown: pale.
        public static let sign = Kind(rawValue: 1), heading = Kind(rawValue: 2), strong = Kind(rawValue: 4), emphasis = Kind(rawValue: 8), strike = Kind(rawValue: 16), code = Kind(rawValue: 32), link = Kind(rawValue: 64), html = Kind(rawValue: 128), quote = Kind(rawValue: 256), done = Kind(rawValue: 512), block = Kind(rawValue: 1024)
        /// Letters of equal width, so that the columns stand in line.
        public static let table = Kind(rawValue: 2048)
    }
    /// Counted in the whole text.
    public var range: Range<Int>
    public var kind: Kind
    public var colour: CodeColours.Kind?
}

public enum Painter {
    /// A paragraph longer than this is left without colours: reading it at every key would be felt.
    public static let longest = 60_000

    /// The parts of a top block that touch `within`. `text` begins at `offset` and holds at least the whole block. Later spots add to earlier ones.
    public static func spots(_ text: [UInt16], offset: Int, _ paper: Paper, _ n: Int, within: Range<Int>) -> [Spot] {
        let base = paper.starts[n]
        var out: [Spot] = []
        text.withUnsafeBufferPointer { u in
            func add(_ r: Range<Int>, _ k: Spot.Kind, _ c: CodeColours.Kind? = nil) { if !r.isEmpty { out.append(Spot(range: r, kind: k, colour: c)) } }
            func look(_ b: Block, _ around: Spot.Kind) {
                let r = b.range.lowerBound + base..<b.range.upperBound + base
                guard r.lowerBound <= within.upperBound, r.upperBound >= within.lowerBound else { return }
                var around = around
                switch b.kind {
                case .quote: around.insert(.quote); add(r, .quote)
                case .heading: around.insert(.heading); add(r, .heading)
                case .code(let info, _):
                    add(r, [.code, .block])
                    if r.count <= longest * 2, let language = info.split(separator: " ").first.map(String.init), CodeColours.knows(language) {
                        // Colours are found in the bare code and brought back to their places
                        let leaf = Leaf(u, b.pieces, base - offset), code = leaf.string
                        for s in CodeColours.spots(code, language) {
                            var k = s.range.lowerBound
                            // Line by line: signs of quotes stand between
                            while k < s.range.upperBound {
                                var e = k
                                while e < s.range.upperBound, leaf.units[e] != 10 { e += 1 }
                                if e > k { let x = leaf.source(k..<e); add(x.lowerBound + offset..<x.upperBound + offset, [.code, .block], s.kind) }
                                k = e + 1
                            }
                        }
                    }
                case .html: add(r, [.html, .block])
                case .settings: add(r, [.html, .block])
                // First everything pale; the words in the cells come after it
                case .table: around.insert(.table); add(r, [.table, .sign])
                case .rule, .definitions: add(r, .sign)
                case .item(let isDone?, _) where isDone: around.insert(.done)
                case .paragraph, .cell: break
                default: break
                }
                switch b.kind {
                case .paragraph, .heading, .cell:
                    guard r.count <= longest else { break }
                    inline(b, around)
                default: for c in b.children { look(c, around) }
                }
                for s in b.signs { add(s.lowerBound + base..<s.upperBound + base, .sign) }
            }
            func inline(_ b: Block, _ around: Spot.Kind) {
                let tokens = InlineParser.parse(Leaf(u, b.pieces, base - offset, isCell: b.kind == .cell), paper.references)
                var now = around, counts = [Int](repeating: 0, count: 5)
                func change(_ k: Int, _ kind: Spot.Kind, _ by: Int) { counts[k] += by; if counts[k] > 0 { now.insert(kind) } else if !around.contains(kind) { now.remove(kind) } }
                for t in tokens {
                    let r = t.range.lowerBound + offset..<t.range.upperBound + offset
                    switch t.kind {
                    case .text: if now != [] { add(r, now) }
                    case .code: add(r, now.union(.code))
                    case .html: add(r, now.union(.html))
                    case .softBreak: break
                    case .hardBreak: add(r, .sign)
                    case .note: add(r, now.union([.link, .sign]))
                    case .open(let m), .close(let m):
                        var isOpen = false
                        if case .open = t.kind { isOpen = true }
                        let by = isOpen ? 1 : -1
                        switch m { case .emphasis: change(0, .emphasis, by); case .strong: change(1, .strong, by); case .strike: change(2, .strike, by); case .link, .image: change(3, .link, by) }
                        add(r, now.union(.sign))
                    }
                }
            }
            for b in paper.tops[n].blocks { look(b, []) }
        }
        return out
    }
}

extension Leaf { var string: String { String(decoding: units, as: UTF16.self) } }
