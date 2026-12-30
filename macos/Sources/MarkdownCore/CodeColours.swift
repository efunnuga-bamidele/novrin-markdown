import Foundation

/// Colours for code: words of the language, texts, numbers and remarks. One simple reader for all languages, that goes over the text once.
public enum CodeColours {
    public enum Kind: String, Sendable { case word, text, number, remark, name, added, removed }
    public struct Spot: Sendable, Equatable { public var range: Range<Int>; public var kind: Kind }

    private struct Language: Sendable {
        var words: Set<String> = []
        var line: [String] = []
        var block: (String, String)?
        var quotes = "\"'"
        /// Texts in these may go over several lines.
        var long: [String] = []
        var anyCase = false
        /// `name:` or `name =` at the start of a line.
        var hasKeys = false
        var isMarkup = false, isDiff = false
    }
    private static func set(_ s: String) -> Set<String> { Set(s.split(separator: " ").map(String.init)) }
    private static let c = "auto break case char const continue default do double else enum extern float for goto if inline int long register return short signed sizeof static struct switch typedef union unsigned void volatile while bool true false NULL nullptr"
    private static let languages: [String: Language] = {
        var l: [String: Language] = [:]
        func add(_ names: String, _ x: Language) { for n in names.split(separator: " ") { l[String(n)] = x } }
        let slashes = (line: ["//"], block: ("/*", "*/"))
        func like(_ words: String, quotes: String = "\"'", long: [String] = []) -> Language { Language(words: set(words), line: slashes.line, block: slashes.block, quotes: quotes, long: long) }
        add("swift", like("actor any as associatedtype async await break case catch class continue default defer deinit do else enum extension fallthrough false fileprivate final for func get guard if import in indirect init inout internal is lazy let mutating nil nonisolated open operator override private protocol public repeat rethrows return self Self set some static struct subscript super switch throw throws true try typealias unowned var weak where while", quotes: "\"", long: ["\"\"\""]))
        add("js javascript jsx mjs ts typescript tsx", like("abstract any as async await boolean break case catch class const continue debugger declare default delete do else enum export extends false finally for from function get if implements import in instanceof interface keyof let namespace new null number of private protected public readonly return set static string super switch this throw true try type typeof undefined var void while yield", long: ["`"]))
        add("c h", like(c))
        add("cpp c++ cc hpp cxx objc objective-c objectivec", like(c + " alignas alignof and catch class concept consteval constexpr constinit co_await co_return co_yield decltype delete explicit export final friend mutable namespace new noexcept not operator or override private protected public requires static_assert template this throw try typeid typename using virtual id self nil YES NO"))
        add("java", like("abstract assert boolean break byte case catch char class const continue default do double else enum extends false final finally float for if implements import instanceof int interface long native new null package private protected public record return sealed short static strictfp super switch synchronized this throw throws transient true try var void volatile while yield", long: ["\"\"\""]))
        add("kotlin kt", like("abstract as break by catch class companion const continue constructor crossinline data do else enum external false final finally for fun if import in infix init inline inner interface internal is lateinit null object open operator out override package private protected public reified return sealed super suspend tailrec this throw true try typealias val var vararg when where while", long: ["\"\"\""]))
        add("cs csharp c#", like("abstract as async await base bool break byte case catch char checked class const continue decimal default delegate do double else enum event explicit extern false finally fixed float for foreach get if implicit in init int interface internal is lock long namespace new null object operator out override params private protected public readonly record ref return sbyte sealed set short sizeof stackalloc static string struct switch this throw true try typeof uint ulong unchecked unsafe ushort using var virtual void volatile while yield"))
        add("go golang", like("break case chan const continue default defer else fallthrough false for func go goto if import interface map nil package range return select struct switch true type var string int int64 bool byte rune error float64", long: ["`"]))
        add("rust rs", like("as async await break const continue crate dyn else enum extern false fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait true type unsafe use where while", quotes: "\""))
        add("dart", like("abstract as assert async await break case catch class const continue default do dynamic else enum extends extension false final finally for get if implements import in is late library mixin new null operator part required return set static super switch sync this throw true try typedef var void while with yield"))
        add("php", Language(words: set("abstract and array as break case catch class clone const continue declare default do echo else elseif empty endfor endforeach endif endswitch endwhile enum extends false final finally fn for foreach function global if implements include instanceof interface isset list match namespace new null or print private protected public readonly require return static switch this throw trait true try unset use var while yield"), line: ["//", "#"], block: ("/*", "*/")))
        add("py python", Language(words: set("and as assert async await break case class continue def del elif else except False finally for from global if import in is lambda match None nonlocal not or pass raise return self True try while with yield"), line: ["#"], long: ["\"\"\"", "'''"]))
        add("rb ruby", Language(words: set("alias and begin break case class def defined do else elsif end ensure false for if in module next nil not or redo rescue retry return self super then true undef unless until when while yield require attr_reader attr_accessor"), line: ["#"]))
        add("sh bash zsh shell console fish", Language(words: set("alias break case cd continue do done echo elif else esac eval exec exit export fi for function if in local read readonly return select set shift source then trap unset until while"), line: ["#"], long: []))
        add("sql", Language(words: set("add all alter and as asc begin between by case check column commit constraint create cross default delete desc distinct drop else end exists foreign from full group having if in index inner insert into is join key left like limit not null offset on or order outer primary references right rollback select set table then transaction union unique update values view when where with"), line: ["--"], block: ("/*", "*/"), anyCase: true))
        add("lua", Language(words: set("and break do else elseif end false for function goto if in local nil not or repeat return then true until while"), line: ["--"], block: ("--[[", "]]")))
        add("r", Language(words: set("break else FALSE for function if in Inf NA NaN next NULL repeat return TRUE while library"), line: ["#"]))
        add("json jsonc", Language(words: set("true false null"), line: ["//"], block: ("/*", "*/"), quotes: "\"", hasKeys: true))
        add("yaml yml", Language(words: set("true false null yes no on off"), line: ["#"], hasKeys: true))
        add("toml ini conf properties env", Language(words: set("true false"), line: ["#", ";"], long: ["\"\"\""], hasKeys: true))
        add("css scss less", Language(words: set("important inherit initial none auto"), block: ("/*", "*/"), hasKeys: true))
        add("html xml svg xhtml vue plist", Language(block: ("<!--", "-->"), isMarkup: true))
        add("diff patch", Language(isDiff: true))
        add("make makefile dockerfile docker", Language(words: set("FROM RUN CMD COPY ADD ENV ARG EXPOSE WORKDIR ENTRYPOINT VOLUME USER LABEL ifeq ifneq else endif include define endef"), line: ["#"]))
        return l
    }()
    public static func knows(_ language: String) -> Bool { languages[language.lowercased()] != nil }

    /// More than this is shown in one colour.
    static let limit = 400_000

    /// Places count in UTF-16 units.
    public static func spots(_ text: String, _ language: String) -> [Spot] {
        guard let l = languages[language.lowercased()] else { return [] }
        let all = Array(text.utf16)
        guard all.count <= limit else { return [] }
        return all.withUnsafeBufferPointer { l.isDiff ? diff($0) : l.isMarkup ? markup($0) : code($0, l) }
    }
    private static func diff(_ u: Units) -> [Spot] {
        var out: [Spot] = [], k = 0
        while k < u.count {
            var e = k
            while e < u.count, u[e] != 10 { e += 1 }
            if k < e { switch u[k] { case Sign.plus: out.append(Spot(range: k..<e, kind: .added)); case Sign.minus: out.append(Spot(range: k..<e, kind: .removed)); case Sign.at: out.append(Spot(range: k..<e, kind: .remark)); default: break } }
            k = e + 1
        }
        return out
    }
    private static func markup(_ u: Units) -> [Spot] {
        var out: [Spot] = [], k = 0
        while k < u.count {
            guard u[k] == Sign.less else { k += 1; continue }
            if u.has("<!--", at: k) {
                var e = k + 4
                while e < u.count, !u.has("-->", at: e) { e += 1 }
                e = min(e + 3, u.count)
                out.append(Spot(range: k..<e, kind: .remark))
                k = e
                continue
            }
            let s = k
            k += 1
            while k < u.count, u[k] == Sign.slash || u[k] == Sign.bang || u[k] == Sign.question { k += 1 }
            while k < u.count, u[k].isLetter || u[k].isDigit || u[k] == Sign.minus || u[k] == Sign.colon { k += 1 }
            out.append(Spot(range: s..<k, kind: .word))
            while k < u.count, u[k] != Sign.greater, u[k] != Sign.less {
                if u[k] == Sign.quote || u[k] == Sign.apostrophe {
                    let q = u[k], a = k
                    k += 1
                    while k < u.count, u[k] != q { k += 1 }
                    k = min(k + 1, u.count)
                    out.append(Spot(range: a..<k, kind: .text))
                } else if u[k].isLetter {
                    let a = k
                    while k < u.count, u[k].isLetter || u[k].isDigit || u[k] == Sign.minus || u[k] == Sign.colon || u[k] == Sign.underscore { k += 1 }
                    out.append(Spot(range: a..<k, kind: .name))
                } else { k += 1 }
            }
            if k < u.count, u[k] == Sign.greater { out.append(Spot(range: k..<k + 1, kind: .word)); k += 1 }
        }
        return out
    }
    private static func code(_ u: Units, _ l: Language) -> [Spot] {
        var out: [Spot] = [], k = 0
        let lines = l.line.map { Array($0.utf16) }, long = l.long.map { Array($0.utf16) }, open = l.block.map { Array($0.0.utf16) }, close = l.block.map { Array($0.1.utf16) }, quotes = Set(l.quotes.utf16)
        func has(_ w: [UInt16], _ k: Int) -> Bool { k + w.count <= u.count && !w.indices.contains { u[k + $0] != w[$0] } }
        func isWord(_ c: UInt16) -> Bool { c.isLetter || c.isDigit || c == Sign.underscore || c > 127 }
        while k < u.count {
            let c = u[k]
            if c.isSpace { k += 1; continue }
            if let o = open, has(o, k) {
                var e = k + o.count
                while e < u.count, !has(close!, e) { e += 1 }
                e = min(e + close!.count, u.count)
                out.append(Spot(range: k..<e, kind: .remark)); k = e
            } else if lines.contains(where: { has($0, k) }), c != Sign.hash || k == 0 || !isWord(u[k - 1]) && u[k - 1] != 36 {
                var e = k
                while e < u.count, u[e] != 10 { e += 1 }
                out.append(Spot(range: k..<e, kind: .remark)); k = e
            } else if let q = long.first(where: { has($0, k) }) {
                var e = k + q.count
                while e < u.count, !has(q, e) { e += u[e] == Sign.backslash ? 2 : 1 }
                e = min(e + q.count, u.count)
                out.append(Spot(range: k..<e, kind: .text)); k = e
            } else if quotes.contains(c) {
                var e = k + 1
                while e < u.count, u[e] != c, u[e] != 10 { e += u[e] == Sign.backslash ? 2 : 1 }
                e = min(e < u.count && u[e] == c ? e + 1 : e, u.count)
                var isKey = false
                if l.hasKeys { var x = e; while x < u.count, u[x].isBlank { x += 1 }; isKey = x < u.count && u[x] == Sign.colon }
                out.append(Spot(range: k..<e, kind: isKey ? .name : .text)); k = e
            } else if c.isDigit {
                var e = k
                while e < u.count, isWord(u[e]) || u[e] == Sign.dot && e + 1 < u.count && u[e + 1].isDigit { e += 1 }
                out.append(Spot(range: k..<e, kind: .number)); k = e
            } else if isWord(c) {
                var e = k
                while e < u.count, isWord(u[e]) || l.hasKeys && u[e] == Sign.minus { e += 1 }
                if e - k <= 24 {
                    let w = u.string(k, e)
                    var x = e
                    if l.hasKeys { while x < u.count, u[x].isBlank { x += 1 } }
                    if l.hasKeys, x < u.count, u[x] == Sign.colon || u[x] == Sign.equals { out.append(Spot(range: k..<e, kind: .name)) } else if l.words.contains(l.anyCase ? w.lowercased() : w) { out.append(Spot(range: k..<e, kind: .word)) }
                }
                k = e
            } else { k += 1 }
        }
        return out
    }

    /// For exported pages: spans with a class for each kind.
    static func html(_ text: String, _ language: String) -> String {
        let spots = spots(text, language)
        guard !spots.isEmpty else { return HTMLWriter.escaped(text) }
        var out = "", at = 0
        let u = Array(text.utf16)
        func part(_ a: Int, _ b: Int) -> String { HTMLWriter.escaped(String(decoding: u[a..<b], as: UTF16.self)) }
        for s in spots {
            out += part(at, s.range.lowerBound) + "<span class=\"\(s.kind.rawValue)\">\(part(s.range.lowerBound, s.range.upperBound))</span>"
            at = s.range.upperBound
        }
        return out + part(at, u.count)
    }
}
