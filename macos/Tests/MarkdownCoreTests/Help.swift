import Foundation
@testable import MarkdownCore

/// The plain HTML of a text, as CommonMark writes it.
func html(_ s: String) -> String { let u = Array(s.utf16); return HTMLWriter.write(u, Paper(u), .plain) }

/// `text ⟹ html`, for many small cases in one test. `→` stands for a tab, `·` for a space at an end, `⏎` for nothing but a line end.
func text(_ s: String) -> String { s.replacingOccurrences(of: "→", with: "\t").replacingOccurrences(of: "·", with: " ") }

struct Dice: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
    mutating func next() -> UInt64 { state ^= state << 13; state ^= state >> 7; state ^= state << 17; return state }
}

final class Place {
    let url: URL
    init() { url = FileManager.default.temporaryDirectory.appendingPathComponent("novrin-markdown-test-\(UUID().uuidString)", isDirectory: true); try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: url) }
    func file(_ name: String) -> URL { url.appendingPathComponent(name) }
}
