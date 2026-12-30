import Foundation

public enum Trouble: Error, Equatable, Sendable {
    /// The file cannot be shown.
    case damaged(String)
    /// Another program changed the file.
    case changed
    case missing
    /// Something has this name already.
    case taken
    case refused(String)
    /// Signs that the character set of the file does not have.
    case letters(String)

    public var text: String {
        switch self {
        case .damaged(let s), .refused(let s): s
        case .changed: "Another program changed the file."
        case .missing: "The file is not there any more."
        case .taken: "Something with this name is there already."
        case .letters(let s): "The character set of this file has no sign for \(s)."
        }
    }
}

public enum LineEnd: String, Codable, Sendable, CaseIterable {
    case lf = "\n", crlf = "\r\n", cr = "\r"
    public var name: String { switch self { case .lf: "LF"; case .crlf: "CRLF"; case .cr: "CR" } }
}

/// How the signs of a file are written as bytes.
public struct Letters: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case utf8, utf16Little, utf16Big, utf32Little, utf32Big, windowsLatin, latin1 }
    public var kind: Kind
    /// The bytes at the very start that say what kind it is.
    public var hasMark: Bool
    public init(_ kind: Kind = .utf8, hasMark: Bool = false) { self.kind = kind; self.hasMark = hasMark }

    public static let limit = 50_000_000
    /// A line longer than this is too slow to write in.
    public static let longestLine = 500_000

    public var name: String {
        switch kind {
        case .utf8: hasMark ? "UTF-8 with mark" : "UTF-8"
        case .utf16Little, .utf16Big: "UTF-16"
        case .utf32Little, .utf32Big: "UTF-32"
        case .windowsLatin: "Windows Latin"
        case .latin1: "Latin 1"
        }
    }
    private var mark: [UInt8] {
        switch kind { case .utf8: [0xEF, 0xBB, 0xBF]; case .utf16Little: [0xFF, 0xFE]; case .utf16Big: [0xFE, 0xFF]; case .utf32Little: [0xFF, 0xFE, 0, 0]; case .utf32Big: [0, 0, 0xFE, 0xFF]; default: [] }
    }

    /// A file as text. `why` says why it must not be changed.
    public struct Read: Sendable, Equatable {
        public var text: [UInt16]
        public var letters: Letters
        public var lineEnd: LineEnd
        public var isMixed: Bool
        public var why: String?
        public init(text: [UInt16], letters: Letters, lineEnd: LineEnd, isMixed: Bool = false, why: String? = nil) { self.text = text; self.letters = letters; self.lineEnd = lineEnd; self.isMixed = isMixed; self.why = why }
    }

    public static func read(_ data: Data) throws(Trouble) -> Read {
        guard data.count <= limit else { throw .damaged("It is larger than 50 MB. That is more than Novrin Markdown opens.") }
        let bytes = [UInt8](data)
        // The longer mark first: that of UTF-32 begins like that of UTF-16
        for l in [Letters(.utf32Little, hasMark: true), Letters(.utf32Big, hasMark: true), Letters(.utf8, hasMark: true), Letters(.utf16Little, hasMark: true), Letters(.utf16Big, hasMark: true)] where bytes.starts(with: l.mark) {
            let rest = bytes[l.mark.count...]
            return finish(l.decode(rest), l, data)
        }
        if bytes.contains(0) { throw .damaged("It is not a text: it has zero bytes in it.") }
        let plain = Letters(.utf8)
        if let s = strict(bytes[...]) { return finish((s, nil), plain, data) }
        // Good UTF-8 with a few broken places is damaged. Without any good place it is an old character set.
        if hasGoodPlaces(bytes) { return finish(plain.decode(bytes[...]), plain, data) }
        for l in [Letters(.windowsLatin), Letters(.latin1)] {
            let r = l.decode(bytes[...])
            if r.1 == nil { return finish(r, l, data) }
        }
        throw .damaged("Its character set is not known.")
    }
    private static func finish(_ r: ([UInt16], String?), _ l: Letters, _ data: Data) -> Read {
        var why = r.1
        // The proof that saving gives the same file
        if why == nil, (try? l.write(r.0)) != data { why = "Some places in it cannot be written back as they were." }
        let (end, isMixed, longest) = lines(r.0)
        if why == nil, longest > longestLine { why = "One of its lines has more than 500,000 signs. macOS is too slow with such lines to write in them." }
        return Read(text: r.0, letters: l, lineEnd: end, isMixed: isMixed, why: why)
    }
    /// The kind of line end used most, whether there are others too, and the length of the longest line.
    static func lines(_ u: [UInt16]) -> (LineEnd, Bool, Int) {
        var lf = 0, crlf = 0, cr = 0, k = 0, start = 0, longest = 0
        u.withUnsafeBufferPointer { u in
            while k < u.count {
                if u[k] == 10 { lf += 1 } else if u[k] == 13 { if k + 1 < u.count, u[k + 1] == 10 { crlf += 1; k += 1 } else { cr += 1 } } else { k += 1; continue }
                longest = max(longest, k - start)
                k += 1
                start = k
            }
        }
        longest = max(longest, u.count - start)
        let most = max(lf, crlf, cr)
        return (most == 0 || lf == most ? .lf : crlf == most ? .crlf : .cr, [lf, crlf, cr].filter { $0 > 0 }.count > 1, longest)
    }
    private static func strict(_ b: ArraySlice<UInt8>) -> [UInt16]? {
        goodUTF8(b)
    }
    private static func hasGoodPlaces(_ b: [UInt8]) -> Bool {
        var good = 0, bad = 0, k = 0
        while k < b.count {
            let c = b[k]
            if c < 0x80 { k += 1; continue }
            let n = c >= 0xC2 && c < 0xE0 ? 1 : c >= 0xE0 && c < 0xF0 ? 2 : c >= 0xF0 && c < 0xF5 ? 3 : 0
            if n > 0, k + n < b.count, b[(k + 1)...(k + n)].allSatisfy({ $0 & 0xC0 == 0x80 }) { good += 1; k += n + 1 } else { bad += 1; k += 1 }
        }
        return good > 0 && good >= bad
    }

    private func decode(_ b: ArraySlice<UInt8>) -> ([UInt16], String?) {
        let broken = "It has places that are not \(name). They are shown as \u{FFFD}."
        switch kind {
        case .utf8:
            if let s = Self.strict(b) { return (s, nil) }
            return (Array(String(decoding: b, as: UTF8.self).utf16), broken)
        case .utf16Little, .utf16Big:
            var u: [UInt16] = [], k = b.startIndex
            u.reserveCapacity(b.count / 2)
            while k + 1 < b.endIndex { u.append(kind == .utf16Little ? UInt16(b[k]) | UInt16(b[k + 1]) << 8 : UInt16(b[k]) << 8 | UInt16(b[k + 1])); k += 2 }
            // Halves of signs without the other half cannot be held by a text field
            if !isWhole(u) { return (Array(String(decoding: u, as: UTF16.self).utf16), broken) }
            return (u, k < b.endIndex ? "It ends in the middle of a sign." : nil)
        case .utf32Little, .utf32Big:
            var u: [UInt16] = [], k = b.startIndex, isBroken = b.count % 4 != 0
            while k + 3 < b.endIndex {
                let q = (0..<4).map { UInt32(b[k + (kind == .utf32Little ? 3 - $0 : $0)]) }, v = q[0] << 24 | q[1] << 16 | q[2] << 8 | q[3]
                if let s = Unicode.Scalar(v) { u += Array(String(Character(s)).utf16) } else { u.append(0xFFFD); isBroken = true }
                k += 4
            }
            return (u, isBroken ? broken : nil)
        case .windowsLatin:
            var u: [UInt16] = []
            u.reserveCapacity(b.count)
            for c in b { if (0x80...0x9F).contains(c) { let x = Self.windows[Int(c) - 0x80]; if x == 0 { return ([], broken) }; u.append(x) } else { u.append(UInt16(c)) } }
            return (u, nil)
        case .latin1: return (b.map(UInt16.init), nil)
        }
    }
    /// 0x80 to 0x9F in Windows Latin. Five places have no sign.
    private static let windows: [UInt16] = [0x20AC, 0, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0, 0x017D, 0, 0, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0, 0x017E, 0x0178]

    /// The bytes for a text. Throws when a sign cannot be written.
    public func write(_ u: [UInt16]) throws(Trouble) -> Data {
        var out = hasMark ? mark : []
        switch kind {
        case .utf8:
            out.reserveCapacity(u.count + 16)
            guard isWhole(u) else { throw .refused("The text has half of a sign in it.") }
            let s = String(decoding: u, as: UTF16.self)
            out += s.utf8
        case .utf16Little: for x in u { out.append(UInt8(x & 0xFF)); out.append(UInt8(x >> 8)) }
        case .utf16Big: for x in u { out.append(UInt8(x >> 8)); out.append(UInt8(x & 0xFF)) }
        case .utf32Little, .utf32Big:
            guard isWhole(u) else { throw .refused("The text has half of a sign in it.") }
            let s = String(decoding: u, as: UTF16.self)
            for c in s.unicodeScalars { for n in 0..<4 { out.append(UInt8(truncatingIfNeeded: c.value >> UInt32(8 * (kind == .utf32Little ? n : 3 - n)))) } }
        case .windowsLatin, .latin1:
            var missing: [String] = []
            for (n, x) in u.enumerated() {
                if kind == .latin1 ? x < 0x100 : x < 0x80 || x >= 0xA0 && x < 0x100 { out.append(UInt8(x)) } else if kind == .windowsLatin, let k = Self.windows.firstIndex(of: x), x != 0 { out.append(UInt8(0x80 + k)) } else {
                    if x & 0xFC00 == 0xDC00 { continue }
                    let s = String(decoding: u[n..<min(n + 2, u.count)], as: UTF16.self).first.map(String.init) ?? "?"
                    if !missing.contains(s) { missing.append(s) }
                    if missing.count > 5 { break }
                }
            }
            if !missing.isEmpty { throw .letters(missing.prefix(5).map { "“\($0)”" }.joined(separator: ", ")) }
        }
        return Data(out)
    }
}

/// Bytes as UTF-16 when all of them are good UTF-8. (`String(validating:as:)` is only there from macOS 15 on.)
func goodUTF8<C: Collection>(_ b: C) -> [UInt16]? where C.Element == UInt8 {
    let s = String(decoding: b, as: UTF8.self)
    // A broken place becomes another sign, so the bytes differ
    return s.utf8.elementsEqual(b) ? Array(s.utf16) : nil
}
/// Whether no half of a sign stands alone.
func isWhole(_ u: [UInt16]) -> Bool {
    var k = 0
    while k < u.count {
        if u[k] & 0xF800 == 0xD800 {
            guard u[k] & 0xFC00 == 0xD800, k + 1 < u.count, u[k + 1] & 0xFC00 == 0xDC00 else { return false }
            k += 1
        }
        k += 1
    }
    return true
}
