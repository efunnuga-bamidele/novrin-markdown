import Foundation

/// UTF-16 units, as macOS counts them.
public typealias Units = UnsafeBufferPointer<UInt16>

/// The signs that Markdown is made of.
enum Sign {
    static let tab: UInt16 = 9, lf: UInt16 = 10, cr: UInt16 = 13, space: UInt16 = 32, bang: UInt16 = 33, quote: UInt16 = 34, hash: UInt16 = 35, amp: UInt16 = 38, apostrophe: UInt16 = 39
    static let open: UInt16 = 40, close: UInt16 = 41, star: UInt16 = 42, plus: UInt16 = 43, minus: UInt16 = 45, dot: UInt16 = 46, slash: UInt16 = 47, colon: UInt16 = 58, semicolon: UInt16 = 59
    static let less: UInt16 = 60, equals: UInt16 = 61, greater: UInt16 = 62, question: UInt16 = 63, at: UInt16 = 64, left: UInt16 = 91, backslash: UInt16 = 92, right: UInt16 = 93, caret: UInt16 = 94
    static let underscore: UInt16 = 95, backtick: UInt16 = 96, pipe: UInt16 = 124, tilde: UInt16 = 126
}

extension UInt16 {
    @inline(__always) var isLineEnd: Bool { self == 10 || self == 13 }
    @inline(__always) var isBlank: Bool { self == 32 || self == 9 }
    /// Space, tab, line ends, vertical tab and form feed.
    @inline(__always) var isSpace: Bool { self == 32 || self >= 9 && self <= 13 }
    @inline(__always) var isDigit: Bool { self >= 48 && self <= 57 }
    @inline(__always) var isLetter: Bool { let l = self | 32; return l >= 97 && l <= 122 }
    @inline(__always) var isHex: Bool { let l = self | 32; return isDigit || l >= 97 && l <= 102 }
    @inline(__always) var isPunctuation: Bool { self >= 33 && self <= 47 || self >= 58 && self <= 64 || self >= 91 && self <= 96 || self >= 123 && self <= 126 }
}

extension Units {
    func string(_ a: Int, _ b: Int) -> String { a < b ? String(decoding: UnsafeBufferPointer(rebasing: self[a..<b]), as: UTF16.self).replacingNull : "" }

    /// The whole sign that begins at a place, or ends before it.
    func scalar(at k: Int) -> Unicode.Scalar? {
        guard k >= 0, k < count else { return nil }
        let u = self[k]
        if u & 0xFC00 == 0xD800, k + 1 < count, self[k + 1] & 0xFC00 == 0xDC00 { return Unicode.Scalar(0x10000 + (UInt32(u & 0x3FF) << 10 | UInt32(self[k + 1] & 0x3FF))) }
        return Unicode.Scalar(u) ?? "\u{FFFD}"
    }
    func scalar(before k: Int) -> Unicode.Scalar? {
        guard k > 0, k <= count else { return nil }
        if self[k - 1] & 0xFC00 == 0xDC00, k > 1, self[k - 2] & 0xFC00 == 0xD800 { return scalar(at: k - 2) }
        return scalar(at: k - 1)
    }
    func has(_ word: StaticString, at k: Int, anyCase: Bool = false) -> Bool {
        let n = word.utf8CodeUnitCount
        guard k >= 0, k + n <= count else { return false }
        let w = word.utf8Start
        for i in 0..<n {
            let a = self[k + i], b = UInt16(w[i])
            if a != b, !(anyCase && a.isLetter && b.isLetter && a | 32 == b | 32) { return false }
        }
        return true
    }
}

private extension String {
    /// CommonMark wants a replacement sign for U+0000.
    var replacingNull: String { utf8.contains(0) ? replacingOccurrences(of: "\0", with: "\u{FFFD}") : self }
}

/// Finding the parts of links and HTML. Everything here goes over its signs once and never back.
enum Scan {
    static func isUnicodeSpace(_ s: Unicode.Scalar) -> Bool {
        if s.value < 128 { return UInt16(s.value).isSpace && s.value != 11 }
        return s.properties.generalCategory == .spaceSeparator
    }
    static func isUnicodePunctuation(_ s: Unicode.Scalar) -> Bool {
        if s.value < 128 { return UInt16(s.value).isPunctuation }
        switch s.properties.generalCategory {
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation, .initialPunctuation, .finalPunctuation, .otherPunctuation, .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol: return true
        default: return false
        }
    }

    /// Over spaces and at most one line end.
    static func spaces(_ u: Units, _ k: Int) -> Int {
        var k = k, hasEnd = false
        while k < u.count {
            if u[k].isBlank { k += 1 } else if u[k].isLineEnd {
                if hasEnd { return k }
                hasEnd = true
                k += u[k] == 13 && k + 1 < u.count && u[k + 1] == 10 ? 2 : 1
            } else { return k }
        }
        return k
    }

    /// `<address>` or `address`. The end, and where the address itself lies.
    static func destination(_ u: Units, _ start: Int) -> (end: Int, inner: Range<Int>)? {
        guard start < u.count else { return nil }
        var k = start
        if u[k] == Sign.less {
            k += 1
            while k < u.count {
                let c = u[k]
                if c == Sign.greater { return (k + 1, start + 1..<k) }
                if c.isLineEnd || c == Sign.less { return nil }
                k += c == Sign.backslash && k + 1 < u.count && u[k + 1].isPunctuation ? 2 : 1
            }
            return nil
        }
        var depth = 0
        while k < u.count {
            let c = u[k]
            if c == Sign.backslash, k + 1 < u.count, u[k + 1].isPunctuation { k += 2; continue }
            if c == Sign.open { depth += 1; if depth > 32 { return nil } }
            if c == Sign.close { if depth == 0 { break }; depth -= 1 }
            if c <= 32 || c == 127 { break }
            k += 1
        }
        return depth == 0 && k > start ? (k, start..<k) : nil
    }

    /// `"title"`, `'title'` or `(title)`.
    static func title(_ u: Units, _ start: Int) -> (end: Int, inner: Range<Int>)? {
        guard start < u.count else { return nil }
        let first = u[start], last: UInt16
        switch first { case Sign.quote, Sign.apostrophe: last = first; case Sign.open: last = Sign.close; default: return nil }
        var k = start + 1
        while k < u.count {
            let c = u[k]
            if c == last { return (k + 1, start + 1..<k) }
            if first == Sign.open, c == Sign.open { return nil }
            k += c == Sign.backslash && k + 1 < u.count && u[k + 1].isPunctuation ? 2 : 1
        }
        return nil
    }

    /// `[label]`, at most 999 signs, not only spaces.
    static func label(_ u: Units, _ start: Int) -> (end: Int, inner: Range<Int>)? {
        guard start < u.count, u[start] == Sign.left else { return nil }
        var k = start + 1, hasMore = false
        while k < u.count, k - start <= 1_000 {
            let c = u[k]
            if c == Sign.right { return hasMore ? (k + 1, start + 1..<k) : nil }
            if c == Sign.left { return nil }
            if !c.isSpace { hasMore = true }
            k += c == Sign.backslash && k + 1 < u.count && u[k + 1].isPunctuation ? 2 : 1
        }
        return nil
    }

    /// Labels are the same without regard to case and to how many spaces are in them.
    static func normal(_ label: String) -> String {
        label.split(whereSeparator: { $0.unicodeScalars.allSatisfy { isUnicodeSpace($0) || $0.value == 11 } }).joined(separator: " ").lowercased().uppercased()
    }

    /// Text with `\*` and `&amp;` solved, as in addresses and titles.
    static func plain(_ u: Units, _ r: Range<Int>) -> String {
        var out = "", from = r.lowerBound, k = from
        while k < r.upperBound {
            if u[k] == Sign.backslash, k + 1 < r.upperBound, u[k + 1].isPunctuation {
                out += u.string(from, k)
                from = k + 1
                k += 2
            } else if u[k] == Sign.amp, let e = entity(u, k), e.end <= r.upperBound {
                out += u.string(from, k) + e.text
                k = e.end
                from = k
            } else { k += 1 }
        }
        return out + u.string(from, r.upperBound)
    }

    /// `&name;`, `&#123;` or `&#x7B;`
    static func entity(_ u: Units, _ start: Int) -> (end: Int, text: String)? {
        var k = start + 1
        guard k < u.count else { return nil }
        if u[k] == Sign.hash {
            k += 1
            let isHex = k < u.count && u[k] | 32 == 120
            if isHex { k += 1 }
            let first = k
            var n: UInt32 = 0
            while k < u.count, k - first < (isHex ? 6 : 7), isHex ? u[k].isHex : u[k].isDigit {
                let d = UInt32(u[k].isDigit ? u[k] - 48 : (u[k] | 32) - 87)
                n = n * (isHex ? 16 : 10) + d
                k += 1
            }
            guard k > first, k < u.count, u[k] == Sign.semicolon else { return nil }
            return (k + 1, Entities.numbered(n))
        }
        let first = k
        while k < u.count, k - first <= Entities.longest, u[k].isLetter || u[k].isDigit { k += 1 }
        guard k > first, k < u.count, u[k] == Sign.semicolon, let s = Entities.named(u.string(first, k)) else { return nil }
        return (k + 1, s)
    }

    // MARK: HTML

    static func tagName(_ u: Units, _ start: Int) -> Int? {
        guard start < u.count, u[start].isLetter else { return nil }
        var k = start + 1
        while k < u.count, u[k].isLetter || u[k].isDigit || u[k] == Sign.minus { k += 1 }
        return k
    }

    /// A whole opening or closing tag that begins with `<` at `start`. Gives where it ends.
    static func tag(_ u: Units, _ start: Int) -> Int? {
        var k = start + 1
        guard k < u.count else { return nil }
        func blank(_ k: Int) -> Int { var k = k; while k < u.count, u[k].isSpace { k += 1 }; return k }
        if u[k] == Sign.slash {
            guard let n = tagName(u, k + 1) else { return nil }
            k = blank(n)
            return k < u.count && u[k] == Sign.greater ? k + 1 : nil
        }
        guard let n = tagName(u, k) else { return nil }
        k = n
        while true {
            let b = blank(k)
            guard b < u.count else { return nil }
            if u[b] == Sign.greater { return b + 1 }
            if u[b] == Sign.slash { return b + 1 < u.count && u[b + 1] == Sign.greater ? b + 2 : nil }
            // An attribute needs space before it
            guard b > k, u[b].isLetter || u[b] == Sign.underscore || u[b] == Sign.colon else { return nil }
            k = b + 1
            while k < u.count, u[k].isLetter || u[k].isDigit || u[k] == Sign.underscore || u[k] == Sign.colon || u[k] == Sign.dot || u[k] == Sign.minus { k += 1 }
            let e = blank(k)
            guard e < u.count, u[e] == Sign.equals else { continue }
            k = blank(e + 1)
            guard k < u.count else { return nil }
            if u[k] == Sign.quote || u[k] == Sign.apostrophe {
                let q = u[k]
                k += 1
                while k < u.count, u[k] != q { k += 1 }
                guard k < u.count else { return nil }
                k += 1
            } else {
                let first = k
                while k < u.count, !u[k].isSpace, u[k] != Sign.quote, u[k] != Sign.apostrophe, u[k] != Sign.equals, u[k] != Sign.less, u[k] != Sign.greater, u[k] != Sign.backtick { k += 1 }
                guard k > first else { return nil }
            }
        }
    }
}
