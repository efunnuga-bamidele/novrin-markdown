import Foundation

/// Finds words or patterns in a text and in the files of a folder.
public struct Finder: Sendable, Equatable {
    public var words: String
    public var isPattern = false
    public var minds: Bool = false
    public var isWhole = false
    public init(_ words: String, isPattern: Bool = false, minds: Bool = false, isWhole: Bool = false) { self.words = words; self.isPattern = isPattern; self.minds = minds; self.isWhole = isWhole }

    public static let most = 20_000
    public struct Found: Sendable, Equatable {
        public var places: [Range<Int>] = []
        /// There are more than are listed.
        public var isCut = false
        /// Stopped, because the pattern took too long.
        public var isLate = false
        public init() {}
    }

    public func expression() throws(Trouble) -> NSRegularExpression {
        var p = isPattern ? words : NSRegularExpression.escapedPattern(for: words)
        if isWhole { p = "(?<![\\p{L}\\p{N}_])(?:\(p))(?![\\p{L}\\p{N}_])" }
        var o: NSRegularExpression.Options = minds ? [] : [.caseInsensitive]
        // `^` and `$` are for lines
        if isPattern { o.insert(.anchorsMatchLines) }
        do { return try NSRegularExpression(pattern: p, options: o) } catch { throw .refused("This pattern is not complete or not right.") }
    }
    /// Patterns can take for ever by nature, so there is an end. For a thread of its own.
    public func find(_ text: String, in range: Range<Int>? = nil, seconds: Double = 2, most: Int = Finder.most) throws(Trouble) -> Found {
        var f = Found()
        guard !words.isEmpty else { return f }
        let x = try expression(), end = ContinuousClock.now + .seconds(seconds), n = text.utf16.count
        x.enumerateMatches(in: text, options: [.reportProgress, .reportCompletion, .withTransparentBounds, .withoutAnchoringBounds], range: range.map { NSRange(location: $0.lowerBound, length: $0.count) } ?? NSRange(location: 0, length: n)) { m, flags, stop in
            if let m, m.range.length > 0 {
                if f.places.count >= most { f.isCut = true; stop.pointee = true; return }
                f.places.append(m.range.location..<NSMaxRange(m.range))
            }
            // macOS gives up when a pattern needs too much memory, and what was found until then is not all
            if flags.contains(.internalError) { f.isLate = true; stop.pointee = true; return }
            if flags.contains(.progress) || f.places.count % 64 == 0, ContinuousClock.now > end { f.isLate = true; stop.pointee = true }
        }
        return f
    }
    /// What stands there instead. In patterns `$1` is the first group.
    public func replacement(_ with: String, for place: Range<Int>, in text: String, _ x: NSRegularExpression) -> String {
        guard isPattern, with.contains("$") || with.contains("\\") else { return with }
        let r = NSRange(location: place.lowerBound, length: place.count)
        // The place was found already: looking only there is quick, and what is around still counts
        guard let m = x.firstMatch(in: text, options: [.withTransparentBounds, .withoutAnchoringBounds, .anchored], range: r) else { return with }
        return x.replacementString(for: m, in: text, offset: 0, template: with)
    }
    /// All places replaced, as one change. nil when the result would be larger than a file may be.
    public func replaceAll(_ f: Found, with: String, in text: String) throws(Trouble) -> Edit? {
        guard let first = f.places.first, let last = f.places.last else { return nil }
        let x = try expression(), s = text as NSString, end = ContinuousClock.now + .seconds(5)
        var out = "", k = first.lowerBound, size = 0
        for p in f.places {
            let a = s.substring(with: NSRange(location: k, length: p.lowerBound - k)), b = replacement(with, for: p, in: text, x)
            size += a.utf16.count + b.utf16.count
            guard size < Letters.limit else { throw .refused("The text would become larger than 50 MB.") }
            guard ContinuousClock.now < end else { throw .refused("This pattern takes too long.") }
            out += a; out += b
            k = p.upperBound
        }
        return Edit(first.lowerBound..<last.upperBound, out, select: first.lowerBound..<first.lowerBound)
    }

    // MARK: In a folder

    public struct Hit: Sendable, Equatable, Identifiable {
        public var url: URL
        /// The line, cut around the words, and where they stand in it.
        public var line: String
        public var mark: Range<Int>
        /// Counted from 1.
        public var number: Int
        public var place: Range<Int>
        public var id: String { "\(url.path)\n\(place.lowerBound)" }
    }
    public struct Search: Sendable, Equatable { public var names: [URL] = []; public var hits: [Hit] = []; public var isCut = false; public var isLate = false; public var unread = 0; public init() {} }

    /// Looks in names and texts. For a thread of its own; `isStopped` when something else is looked for already.
    public func search(_ files: [URL], most: Int = 1_000, each: Int = 100, isStopped: @Sendable () -> Bool = { false }) throws(Trouble) -> Search {
        var s = Search()
        guard !words.isEmpty else { return s }
        _ = try expression()
        let keeper = Keeper()
        for u in files {
            if isStopped() { return s }
            if s.names.count < 200, let f = try? find(u.lastPathComponent, seconds: 0.2, most: 1), !f.places.isEmpty { s.names.append(u) }
            let isFull = autoreleasepool { () -> Bool in
                // Reading like opening, so that places are the same
                guard let d = try? keeper.open(u).0, let r = try? Letters.read(d) else { s.unread += 1; return false }
                let text = String(decoding: r.text, as: UTF16.self)
                guard let f = try? find(text, most: each) else { return false }
                if f.isLate { s.isLate = true }
                if f.isCut { s.isCut = true }
                var number = 1, k = 0
                for p in f.places {
                    if s.hits.count >= most { s.isCut = true; return true }
                    while k < p.lowerBound { if r.text[k] == 10 || r.text[k] == 13 && (k + 1 >= r.text.count || r.text[k + 1] != 10) { number += 1 }; k += 1 }
                    var a = p.lowerBound, b = p.upperBound
                    while a > 0, p.lowerBound - a < 40, r.text[a - 1] != 10, r.text[a - 1] != 13 { a -= 1 }
                    while b < r.text.count, b - p.lowerBound < 160, r.text[b] != 10, r.text[b] != 13 { b += 1 }
                    b = min(b, p.lowerBound + 160)
                    if a < r.text.count, r.text[a] & 0xFC00 == 0xDC00 { a += 1 }
                    if b < r.text.count, r.text[b] & 0xFC00 == 0xDC00 { b -= 1 }
                    a = min(a, p.lowerBound)
                    let line = r.text[a..<max(a, b)].map { $0 < 32 ? 32 : $0 }
                    s.hits.append(Hit(url: u, line: String(decoding: line, as: UTF16.self), mark: p.lowerBound - a..<min(p.upperBound - a, line.count), number: number, place: p))
                }
                return false
            }
            if isFull { break }
        }
        return s
    }
}
