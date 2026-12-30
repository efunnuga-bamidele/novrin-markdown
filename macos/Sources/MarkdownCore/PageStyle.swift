import AppKit

/// How a page looks. The preview, the exported page, the PDF and the Word file all follow it.
public struct PageStyle: Sendable, Equatable, Identifiable {
    public struct Ink: Sendable, Equatable {
        public var paper, text, soft, accent, box, line, strong: UInt32
    }
    public var id: String
    public var name: String
    /// Families in the order in which they are looked for. Empty: the font of macOS.
    var body: [String], heads: [String]
    /// For Word, which has fonts of its own.
    var wordBody, wordHeads: String
    var css: String, cssHeads: String
    public var size: Double
    /// Height of a line and room after a paragraph, as parts of the size.
    var line, gap: Double
    /// Size of the six headings, as parts of the size.
    var scale: [Double]
    /// Widest text, in sizes.
    public var measure: Double
    var hasRules = false, isJustified = false, isCentred = false
    var light: Ink, dark: Ink

    public static let all: [PageStyle] = [clean, book, report, compact]
    public static func named(_ id: String) -> PageStyle { all.first { $0.id == id } ?? clean }

    private static let system = "-apple-system, BlinkMacSystemFont, \"Segoe UI\", Roboto, \"Helvetica Neue\", Arial, sans-serif", serif = "\"Iowan Old Style\", \"Palatino Linotype\", Palatino, Georgia, serif", helvetica = "\"Helvetica Neue\", Helvetica, Arial, sans-serif"
    public static let clean = PageStyle(id: "clean", name: "Clean", body: [], heads: [], wordBody: "Helvetica Neue", wordHeads: "Helvetica Neue", css: system, cssHeads: system, size: 15, line: 1.6, gap: 0.9, scale: [2.0, 1.5, 1.22, 1.06, 1, 0.92], measure: 44,
        light: Ink(paper: 0xFFFFFF, text: 0x23202B, soft: 0x6F6A7D, accent: 0x3554D1, box: 0xF5F4F8, line: 0xDFDBE8, strong: 0x14121A), dark: Ink(paper: 0x17151E, text: 0xDDD9E6, soft: 0x9A94A9, accent: 0x9DB4FF, box: 0x211F2B, line: 0x3A3647, strong: 0xF6F4FB))
    public static let book = PageStyle(id: "book", name: "Book", body: ["Iowan Old Style", "Palatino", "Georgia"], heads: ["Iowan Old Style", "Palatino", "Georgia"], wordBody: "Palatino Linotype", wordHeads: "Palatino Linotype", css: serif, cssHeads: serif, size: 16, line: 1.55, gap: 0.7, scale: [1.9, 1.45, 1.2, 1.05, 1, 0.95], measure: 38, isJustified: true, isCentred: true,
        light: Ink(paper: 0xFDFBF6, text: 0x2B2620, soft: 0x7A7061, accent: 0x8A3B1F, box: 0xF5F0E5, line: 0xE0D8C6, strong: 0x1A1611), dark: Ink(paper: 0x1B1815, text: 0xDFD7CA, soft: 0xA19684, accent: 0xE5A07E, box: 0x26221D, line: 0x443D33, strong: 0xF7F0E4))
    public static let report = PageStyle(id: "report", name: "Report", body: ["Helvetica Neue"], heads: ["Helvetica Neue"], wordBody: "Arial", wordHeads: "Arial", css: helvetica, cssHeads: helvetica, size: 14, line: 1.5, gap: 0.8, scale: [1.85, 1.4, 1.18, 1.05, 1, 0.92], measure: 48, hasRules: true,
        light: Ink(paper: 0xFFFFFF, text: 0x222831, soft: 0x68707C, accent: 0x1C5D99, box: 0xF3F6F9, line: 0xD5DCE4, strong: 0x10233A), dark: Ink(paper: 0x14181D, text: 0xD5DBE2, soft: 0x909AA6, accent: 0x86BDF0, box: 0x1D232A, line: 0x37414C, strong: 0xEEF4FA))
    public static let compact = PageStyle(id: "compact", name: "Compact", body: [], heads: [], wordBody: "Helvetica Neue", wordHeads: "Helvetica Neue", css: system, cssHeads: system, size: 12.5, line: 1.4, gap: 0.55, scale: [1.55, 1.28, 1.12, 1.02, 1, 0.95], measure: 56,
        light: Ink(paper: 0xFFFFFF, text: 0x242424, soft: 0x707070, accent: 0x14616B, box: 0xF4F5F5, line: 0xDADDDD, strong: 0x111111), dark: Ink(paper: 0x161818, text: 0xD9DCDC, soft: 0x949A9A, accent: 0x7FD3CB, box: 0x202323, line: 0x393E3E, strong: 0xF3F5F5))

    public func ink(_ isDark: Bool) -> Ink { isDark ? dark : light }

    func font(_ size: Double, isHead: Bool = false, bold: Bool = false, italic: Bool = false) -> NSFont {
        var f = NSFont.systemFont(ofSize: size, weight: bold ? (isHead ? .bold : .semibold) : .regular)
        for name in isHead ? heads : body {
            if let x = NSFont(descriptor: NSFontDescriptor(fontAttributes: [.family: name]), size: size), x.familyName == name { f = bold ? NSFontManager.shared.convert(x, toHaveTrait: .boldFontMask) : x; break }
        }
        return italic ? NSFontManager.shared.convert(f, toHaveTrait: .italicFontMask) : f
    }
    static func code(_ size: Double, bold: Bool = false, italic: Bool = false) -> NSFont {
        let f = NSFont.monospacedSystemFont(ofSize: size, weight: bold ? .semibold : .regular)
        return italic ? NSFont(descriptor: f.fontDescriptor.withSymbolicTraits(.italic), size: size) ?? f : f
    }
}

public extension NSColor {
    convenience init(ink v: UInt32) { self.init(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1) }
}

public extension CodeColours.Kind {
    func ink(_ isDark: Bool) -> UInt32 {
        switch self {
        case .word: isDark ? 0xFF9CCB : 0xA5246B
        case .text: isDark ? 0xA8DDA0 : 0x2B7A3A
        case .number: isDark ? 0xFFC98A : 0xA85A12
        case .remark: isDark ? 0x8F899E : 0x817B8E
        case .name: isDark ? 0xA5BDFF : 0x3554D1
        case .added: isDark ? 0x9FE0A6 : 0x23713A
        case .removed: isDark ? 0xFFAFA6 : 0xB03527
        }
    }
}
