import Foundation

/// One change to a text, and what is selected after it. One step of undo.
public struct Edit: Equatable, Sendable {
    public var range: Range<Int>
    public var text: String
    public var select: Range<Int>
    public init(_ range: Range<Int>, _ text: String, select: Range<Int>) { self.range = range; self.text = text; self.select = select }

    /// The same without what does not change at both ends, so that only what is needed is read again.
    public func trimmed(_ s: NSString) -> Edit {
        let new = text as NSString
        var a = 0, b = 0
        let most = min(range.count, new.length)
        while a < most, s.character(at: range.lowerBound + a) == new.character(at: a) { a += 1 }
        while b < most - a, s.character(at: range.upperBound - 1 - b) == new.character(at: new.length - 1 - b) { b += 1 }
        // Never through the middle of a sign or of a line end
        func splits(_ k: Int, _ s: NSString) -> Bool { k > 0 && k < s.length && (s.character(at: k) & 0xFC00 == 0xDC00 || s.character(at: k) == 10 && s.character(at: k - 1) == 13) }
        while a > 0, splits(range.lowerBound + a, s) || splits(a, new) { a -= 1 }
        while b > 0, splits(range.upperBound - b, s) || splits(new.length - b, new) { b -= 1 }
        return Edit(range.lowerBound + a..<range.upperBound - b, new.substring(with: NSRange(location: a, length: new.length - a - b)), select: select)
    }
    /// For tests.
    func applied(to s: String) -> String { (s as NSString).replacingCharacters(in: NSRange(location: range.lowerBound, length: range.count), with: text) }
}

/// Help while writing. Every function looks at the text around the selection and gives one change, or nil when there is nothing to do.
public enum Writing {
    /// The start of a line: quotes, spaces, and the sign of a point.
    struct Head {
        /// `> > `
        var quote: String
        var indent: String
        /// `-`, `12.` and the like. nil when it is no point.
        var marker: String?
        var gap = ""
        /// `[ ] `
        var box = ""
        var isDone = false
        var length: Int { (quote + indent + (marker ?? "") + gap + box).utf16.count }
        /// Where the text of the point begins, counted from the end of the quote. Tabs count to the next fourth place.
        var inner: Int { Writing.width(indent) + (marker.map { $0.utf16.count + max(1, min(Writing.width(gap), 4)) } ?? 0) }
    }
    private static let head = try! NSRegularExpression(pattern: #"^((?:[ \t]{0,3}>[ \t]?)*)([ \t]*)(?:([-+*]|\d{1,9}[.)])([ \t]+|$)(\[[ xX]\](?:[ \t]+|$))?)?"#)
    private static let rule = try! NSRegularExpression(pattern: #"^[ \t]*(?:(?:\*[ \t]*){3,}|(?:-[ \t]*){3,}|(?:_[ \t]*){3,})$"#)

    static func width(_ s: String) -> Int { var n = 0; for c in s.utf16 { n += c == 9 ? 4 - n % 4 : 1 }; return n }

    static func head(_ line: String) -> Head {
        let s = String(line.prefix(2_000)), n = s as NSString
        guard let m = head.firstMatch(in: s, range: NSRange(location: 0, length: n.length)) else { return Head(quote: "", indent: "") }
        func group(_ k: Int) -> String { m.range(at: k).location == NSNotFound ? "" : n.substring(with: m.range(at: k)) }
        var h = Head(quote: group(1), indent: group(2))
        let rest = n.substring(from: m.range(at: 1).upperBound)
        guard m.range(at: 3).location != NSNotFound, rule.firstMatch(in: rest, range: NSRange(location: 0, length: rest.utf16.count)) == nil else { return h }
        h.marker = group(3); h.gap = group(4); h.box = group(5)
        h.isDone = h.box.lowercased().hasPrefix("[x")
        return h
    }

    /// The line in which a place lies: where it begins, where its end begins, and where the next one begins.
    /// Not macOS's own way: that ends lines at signs like U+2028, too, where Markdown goes on in the same line.
    public static func bounds(_ s: NSString, at place: Int) -> (start: Int, end: Int, next: Int) {
        let most = 512
        var p = max(0, min(place, s.length)), u = [UInt16](repeating: 0, count: most)
        // Between the two halves of a line end one is still in the line before
        if p > 0, p < s.length, s.character(at: p) == 10, s.character(at: p - 1) == 13 { p -= 1 }
        var a = p
        back: while a > 0 {
            let n = min(most, a)
            s.getCharacters(&u, range: NSRange(location: a - n, length: n))
            for k in stride(from: n - 1, through: 0, by: -1) where u[k] == 10 || u[k] == 13 { a = a - n + k + 1; break back }
            a -= n
        }
        var e = p
        ahead: while e < s.length {
            let n = min(most, s.length - e)
            s.getCharacters(&u, range: NSRange(location: e, length: n))
            for k in 0..<n where u[k] == 10 || u[k] == 13 { e += k; break ahead }
            e += n
        }
        guard e < s.length else { return (a, e, e) }
        return (a, e, s.character(at: e) == 13 && e + 1 < s.length && s.character(at: e + 1) == 10 ? e + 2 : e + 1)
    }
    /// A line without its end, where it begins, and where its end begins.
    static func line(_ s: NSString, at place: Int) -> (text: String, start: Int, end: Int) {
        let b = bounds(s, at: place)
        return (s.substring(with: NSRange(location: b.start, length: b.end - b.start)), b.start, b.end)
    }
    /// All lines the selection touches. An end at the very start of a line does not count.
    static func lines(_ s: NSString, _ r: Range<Int>) -> [(text: String, start: Int, end: Int)] {
        var out: [(String, Int, Int)] = [], k = r.lowerBound
        while true {
            let l = line(s, at: k)
            out.append(l)
            let b = bounds(s, at: l.end).next
            if b <= l.end || b >= r.upperBound || b >= s.length { break }
            k = b
        }
        return out
    }

    // MARK: Return

    /// ↩ goes on with a point, a task or a quote. On an empty one it takes the sign away. `isCode`: only the spaces at the start go along.
    public static func newLine(_ s: NSString, _ r: Range<Int>, end: LineEnd, isCode: Bool = false) -> Edit {
        func plain(_ extra: String = "") -> Edit { let t = end.rawValue + extra; return Edit(r, t, select: r.lowerBound + t.utf16.count..<r.lowerBound + t.utf16.count) }
        let l = line(s, at: r.lowerBound), before = r.lowerBound - l.start
        if isCode {
            let spaces = String(l.text.prefix { $0 == " " || $0 == "\t" })
            return plain(String(spaces.prefix(before)))
        }
        let h = head(l.text)
        guard before >= h.length, h.marker != nil || !h.quote.isEmpty else {
            // The text of a point goes on below its text
            let spaces = h.marker == nil ? h.quote + h.indent : ""
            return plain(before >= spaces.utf16.count && !l.text.allSatisfy({ $0 == " " || $0 == "\t" }) ? spaces : "")
        }
        let isEmpty = l.text.utf16.dropFirst(h.length).allSatisfy { $0 == 32 || $0 == 9 }
        if isEmpty, r.isEmpty {
            if h.marker != nil {
                // One level up, when it lies in another point
                if let up = parent(s, l.start, h) { return Edit(l.start..<l.end, up, select: l.start + up.utf16.count..<l.start + up.utf16.count) }
                return Edit(l.start..<l.end, h.quote, select: l.start + h.quote.utf16.count..<l.start + h.quote.utf16.count)
            }
            // `> > ` becomes `> `
            var q = h.quote
            if let k = q.lastIndex(of: ">") { q = String(q[..<k]) }
            return Edit(l.start..<l.end, q, select: l.start + q.utf16.count..<l.start + q.utf16.count)
        }
        guard let m = h.marker else { return plain(h.quote + h.indent) }
        return plain(h.quote + h.indent + following(m) + (h.gap.isEmpty ? " " : h.gap) + (h.box.isEmpty ? "" : "[ ] "))
    }
    private static func following(_ marker: String) -> String {
        guard let n = Int(marker.dropLast()), let sign = marker.last else { return marker }
        return n >= 999_999_999 ? marker : "\(n + 1)\(sign)"
    }
    /// The head of a new point of the list in which this one's list lies.
    private static func parent(_ s: NSString, _ start: Int, _ h: Head) -> String? {
        let own = width(h.indent)
        guard own > 0 else { return nil }
        for l in above(s, start) {
            let x = head(l)
            guard x.quote.filter({ $0 == ">" }).count == h.quote.filter({ $0 == ">" }).count else { return nil }
            if let m = x.marker, width(x.indent) < own { return x.quote + x.indent + following(m) + (x.gap.isEmpty ? " " : x.gap) + (x.box.isEmpty ? "" : "[ ] ") }
            if x.marker == nil, width(x.indent) == 0, !isBlank(l) { return nil }
        }
        return nil
    }
    private static func isBlank(_ s: String) -> Bool { s.allSatisfy { $0 == " " || $0 == "\t" || $0 == ">" } }
    /// The lines before a place, the nearest first. Not more than 2,000.
    private static func above(_ s: NSString, _ start: Int) -> AnySequence<String> {
        AnySequence { () -> AnyIterator<String> in
            var k = start, n = 0
            return AnyIterator { guard k > 0, n < 2_000 else { return nil }; n += 1; let l = line(s, at: k - 1); k = l.start; return l.text }
        }
    }

    // MARK: Deeper and back

    /// Tab moves points with everything in them. Other lines get a tab, or lose one.
    public static func indent(_ s: NSString, _ r: Range<Int>, back: Bool) -> Edit? {
        var all = lines(s, r)
        let first = head(all[0].text)
        guard first.marker != nil else {
            if all.count == 1, !back { return Edit(r, "\t", select: r.lowerBound + 1..<r.lowerBound + 1) }
            return change(s, r, all) { l in
                if !back { return l.isEmpty ? l : "\t" + l }
                return l.hasPrefix("\t") ? String(l.dropFirst()) : String(l.dropFirst(l.prefix(4).prefix { $0 == " " }.count))
            }
        }
        let own = width(first.indent), depth = first.quote.utf16.count { $0 == 62 }
        // The quote in which the list lies, and the spaces behind it. A deeper quote is what stands in the point.
        func parts(_ l: String) -> (quote: String, spaces: String, rest: String) {
            let u = Array(l.utf16), h = head(l)
            var k = 0
            if h.quote.utf16.count(where: { $0 == 62 }) > depth {
                var n = 0
                while n < depth { if u[k] == 62 { n += 1 }; k += 1 }
                if depth > 0, k < u.count, u[k] == 32 { k += 1 }
            } else { k = h.quote.utf16.count }
            var e = k
            while e < u.count, u[e] == 32 || u[e] == 9 { e += 1 }
            func piece(_ r: Range<Int>) -> String { String(decoding: u[r], as: UTF16.self) }
            return (piece(0..<k), piece(k..<e), piece(e..<u.count))
        }
        // What lies in the last point goes along
        var next = s.length
        func after(_ e: Int) -> Int { bounds(s, at: e).next }
        next = after(all.last!.end)
        var blank: [(String, Int, Int)] = []
        while next < s.length, all.count < 20_000 {
            let l = line(s, at: next), h = parts(l.text)
            if h.rest.isEmpty { blank.append(l) } else if width(h.spaces) > own { all += blank; blank = []; all.append(l) } else { break }
            let n = after(l.end)
            if n <= l.end { break }
            next = n
        }
        var to: Int?
        for l in above(s, all[0].start) {
            let x = head(l), p = parts(l), w = width(p.spaces)
            if x.marker != nil, !p.rest.hasPrefix(">") {
                if back { if w < own { to = w; break } } else if w <= own { to = x.inner; break } else { continue }
            } else if !p.rest.isEmpty, w == 0 { break }
        }
        if back, to == nil, own > 0 { to = 0 }
        guard let to, to != own else { return nil }
        let by = to - own
        return change(s, r, all) { l in
            let h = parts(l)
            return h.rest.isEmpty ? l : h.quote + String(repeating: " ", count: max(0, width(h.spaces) + by)) + h.rest
        }
    }
    /// Changes whole lines and keeps the selection on the same words.
    private static func change(_ s: NSString, _ r: Range<Int>, _ all: [(text: String, start: Int, end: Int)], _ f: (String) -> String) -> Edit? {
        // Between the two halves of a line end is at the end of the line
        func whole(_ k: Int) -> Int { k > 0 && k < s.length && s.character(at: k) == 10 && s.character(at: k - 1) == 13 ? k - 1 : k }
        let r = whole(r.lowerBound)..<whole(r.upperBound)
        var out = "", from = all[0].start, a = r.lowerBound, b = r.upperBound, shift = 0
        let start = from
        var isSame = true
        for l in all {
            out += s.substring(with: NSRange(location: from, length: l.start - from))
            let n = f(l.text), d = n.utf16.count - l.text.utf16.count
            if n != l.text { isSame = false }
            // Changes are at the start of the line: what is behind moves along
            if r.lowerBound >= l.start, r.lowerBound <= l.end { a = max(l.start + shift, r.lowerBound + shift + d) }
            if r.upperBound >= l.start, r.upperBound <= l.end { b = max(l.start + shift, r.upperBound + shift + d) } else if r.upperBound > l.end { b = r.upperBound + shift + d }
            shift += d
            out += n
            from = l.end
        }
        return isSame ? nil : Edit(start..<from, out, select: min(a, b)..<max(a, b))
    }

    // MARK: Bold, italic and the like

    /// Puts signs around the selection or the word, or takes them away.
    public static func wrap(_ s: NSString, _ r: Range<Int>, _ sign: String) -> Edit? {
        let u = Array(sign.utf16)[0], size = sign.utf16.count
        var r = r
        if r.isEmpty { r = word(s, r.lowerBound) } else {
            // Signs with a space inside do nothing
            while r.lowerBound < r.upperBound, isSpace(s.character(at: r.lowerBound)) { r = r.lowerBound + 1..<r.upperBound }
            while r.lowerBound < r.upperBound, isSpace(s.character(at: r.upperBound - 1)) { r = r.lowerBound..<r.upperBound - 1 }
        }
        let all = lines(s, r)
        if all.count > 1 {
            // Every line by itself: signs do not reach over empty lines or points
            let parts = all.map { l -> Range<Int> in
                let a = max(r.lowerBound, l.start + head(l.text).length), b = min(r.upperBound, l.end)
                return a..<max(a, b)
            }.filter { !$0.isEmpty }
            guard !parts.isEmpty else { return nil }
            let isOn = parts.allSatisfy { p in let x = s.substring(with: NSRange(location: p.lowerBound, length: p.count)); return x.hasPrefix(sign) && x.hasSuffix(sign) && p.count >= 2 * size }
            var out = "", k = parts[0].lowerBound
            for p in parts {
                out += s.substring(with: NSRange(location: k, length: p.lowerBound - k))
                let x = s.substring(with: NSRange(location: p.lowerBound, length: p.count))
                out += isOn ? String(decoding: Array(x.utf16)[size..<p.count - size], as: UTF16.self) : sign + x + sign
                k = p.upperBound
            }
            return Edit(parts[0].lowerBound..<k, out, select: parts[0].lowerBound..<parts[0].lowerBound + out.utf16.count)
        }
        func run(_ k: Int, _ step: Int, _ stop: Int) -> Int { var n = 0, k = k; while k != stop, k >= 0, k < s.length, s.character(at: k) == u, n < 4 { n += 1; k += step }; return n }
        func isOn(_ n: Int) -> Bool { size == 1 && u != 96 ? n % 2 == 1 : n >= size }
        let l = all[0], outside = min(run(r.lowerBound - 1, -1, l.start - 1), run(r.upperBound, 1, l.end))
        if isOn(outside) {
            let inner = s.substring(with: NSRange(location: r.lowerBound, length: r.count))
            return Edit(r.lowerBound - size..<r.upperBound + size, inner, select: r.lowerBound - size..<r.upperBound - size)
        }
        let inside = min(run(r.lowerBound, 1, r.upperBound), run(r.upperBound - 1, -1, r.lowerBound - 1))
        if r.count > 2 * size, isOn(inside) {
            return Edit(r, s.substring(with: NSRange(location: r.lowerBound + size, length: r.count - 2 * size)), select: r.lowerBound..<r.upperBound - 2 * size)
        }
        return Edit(r, sign + s.substring(with: NSRange(location: r.lowerBound, length: r.count)) + sign, select: r.lowerBound + size..<r.upperBound + size)
    }
    private static func isSpace(_ c: UInt16) -> Bool { c == 32 || c == 9 || c == 10 || c == 13 }
    /// The word around a place; empty between two spaces.
    static func word(_ s: NSString, _ place: Int) -> Range<Int> {
        func isPart(_ k: Int) -> Bool {
            let c = s.character(at: k)
            if c < 128 { return UInt16(c).isLetter || UInt16(c).isDigit || (c == 39 || c == 45) && k > 0 && k + 1 < s.length && isLetter(k - 1) && isLetter(k + 1) }
            return isLetter(k)
        }
        func isLetter(_ k: Int) -> Bool { let c = s.character(at: k); return c & 0xF800 == 0xD800 || Unicode.Scalar(c).map { $0.properties.isAlphabetic || $0.properties.numericType != nil || $0.properties.generalCategory == .nonspacingMark || $0.value == 0x2019 } ?? false }
        var a = place, b = place
        while a > 0, place - a < 1_000, isPart(a - 1) { a -= 1 }
        while b < s.length, b - place < 1_000, isPart(b) { b += 1 }
        // The limit may lie in the middle of a sign, and signs are joined of several
        let r = a < b ? s.rangeOfComposedCharacterSequences(for: NSRange(a..<b)) : NSRange(a..<b)
        return r.lowerBound..<r.upperBound
    }

    // MARK: Links and pictures

    /// `[words](address)`. A selected address becomes the address, and the words are to be written.
    public static func link(_ s: NSString, _ r: Range<Int>) -> Edit {
        let r = r.isEmpty ? word(s, r.lowerBound) : r, t = s.substring(with: NSRange(location: r.lowerBound, length: r.count))
        if Links.isWeb(t) || Links.scheme(t) == "mailto", !t.contains(where: \.isWhitespace) { return Edit(r, "[](\(t))", select: r.lowerBound + 1..<r.lowerBound + 1) }
        let place = r.lowerBound + 3 + r.count
        return Edit(r, "[\(t)]()", select: t.isEmpty ? r.lowerBound + 1..<r.lowerBound + 1 : place..<place)
    }
    /// A picture as text. The path is written so that spaces and brackets in it do no harm.
    public static func picture(_ path: String, words: String) -> String { "![\(escaped(words))](\(address(path)))" }
    /// A path as address: whatever could end it is written with `%`.
    public static func address(_ path: String) -> String {
        var o = ""
        for (n, c) in path.unicodeScalars.enumerated() {
            if c.value <= 32 || c.value == 127 || "()<>\\%#?\"'*_`[]~&".unicodeScalars.contains(c) && c != "_" || c == ":" && !path.prefix(n).contains("/") { for b in String(c).utf8 { o += "%" + (b < 16 ? "0" : "") + String(b, radix: 16, uppercase: true) } } else { o.unicodeScalars.append(c) }
        }
        return o
    }
    static func escaped(_ s: String) -> String {
        var o = ""
        for c in s.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ").unicodeScalars { if "\\[]*_`<>&!~".unicodeScalars.contains(c) { o += "\\" }; o.unicodeScalars.append(c) }
        return o
    }

    // MARK: Lines

    /// Headings up (towards 1) and down, or one level. 0 takes the signs away.
    public static func heading(_ s: NSString, _ r: Range<Int>, level: Int? = nil, by: Int = 0) -> Edit? {
        let all = lines(s, r)
        return change(s, r, all) { l in
            if isBlank(l), all.count > 1 { return l }
            let n = l.prefix { $0 == "#" }.count, rest = l.dropFirst(n), isHead = n >= 1 && n <= 6 && (rest.isEmpty || rest.first == " " || rest.first == "\t")
            let now = isHead ? n : 0, words = isHead ? String(rest.drop { $0 == " " || $0 == "\t" }) : l
            // Up from plain text begins at the smallest; down from the smallest ends in plain text
            let new = level ?? (now == 0 ? (by < 0 ? 6 : 1) : now + by)
            if new == now || new < 1 && level == nil { return l }
            return new < 1 || new > 6 ? words : String(repeating: "#", count: new) + " " + words
        }
    }
    public enum LineKind: Sendable { case bullets, numbers, tasks, quote }
    /// Makes points, tasks or a quote of the lines, or takes that away when all of them are so already.
    public static func lines(_ s: NSString, _ r: Range<Int>, as kind: LineKind) -> Edit? {
        let all = lines(s, r), full = all.filter { !isBlank($0.text) }
        func matches(_ h: Head) -> Bool { switch kind { case .bullets: h.marker.map { $0.count == 1 } == true && h.box.isEmpty; case .numbers: h.marker.map { $0.count > 1 } == true && h.box.isEmpty; case .tasks: !h.box.isEmpty; case .quote: !h.quote.isEmpty } }
        let isOn = !full.isEmpty && full.allSatisfy { matches(head($0.text)) }
        var n = 0
        return change(s, r, all) { l in
            if kind == .quote {
                if !isOn { return "> " + l }
                // Sign by sign: `>` with an accent on it would not be found as a letter
                let u = Array(l.utf16)
                guard let k = u.firstIndex(where: { $0 != 32 && $0 != 9 }), u[k] == 62 else { return l }
                return String(decoding: u[(k + 1 < u.count && u[k + 1] == 32 ? k + 2 : k + 1)...], as: UTF16.self)
            }
            if isBlank(l), !full.isEmpty { return l }
            let h = head(l), words = String(decoding: Array(l.utf16).dropFirst(h.length), as: UTF16.self)
            n += 1
            let sign = switch kind { case .bullets: "- "; case .numbers: "\(n). "; case .tasks: "- [\(h.isDone ? "x" : " ")] "; case .quote: "" }
            return h.quote + h.indent + (isOn ? "" : sign) + words
        }
    }
    /// Ticks a task, given the place of its box.
    public static func tick(_ s: NSString, at mark: Int, select: Range<Int>) -> Edit? {
        guard mark >= 0, mark + 2 < s.length, s.character(at: mark) == 91, s.character(at: mark + 2) == 93 else { return nil }
        return Edit(mark + 1..<mark + 2, s.character(at: mark + 1) == 32 || s.character(at: mark + 1) == 9 ? "x" : " ", select: select)
    }
}
