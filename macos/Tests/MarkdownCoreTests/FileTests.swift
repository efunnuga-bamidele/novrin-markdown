import Darwin
import Foundation
import Testing
@testable import MarkdownCore

@Suite struct LettersTests {
    /// Reading and writing gives the same bytes.
    @Test func sameBytes() throws {
        let mark: [UInt8] = [0xEF, 0xBB, 0xBF]
        let texts = ["", "a", "a\n", "a\r\nb\nc\rd", "  spaces  \n\t\n", "\n\n\n", "ä€😀 e\u{301} \u{FEFF}in the middle", "\u{0}no".replacingOccurrences(of: "\u{0}", with: ""), "a\u{2028}b\u{85}c\u{C}d", "\r", "\n\r", "\r\n"]
        for t in texts {
            for l in [Letters(), Letters(.utf8, hasMark: true), Letters(.utf16Little, hasMark: true), Letters(.utf16Big, hasMark: true), Letters(.utf32Little, hasMark: true), Letters(.utf32Big, hasMark: true)] {
                let d = try l.write(Array(t.utf16)), r = try Letters.read(d)
                #expect(r.why == nil && r.letters == l && r.text == Array(t.utf16), "\(l) \(t.debugDescription)")
                #expect(try r.letters.write(r.text) == d)
            }
        }
        // A second mark is a sign of the text
        let two = Data(mark + mark + [65]), r = try Letters.read(two)
        #expect(r.why == nil && r.text == [0xFEFF, 65])
        #expect(try r.letters.write(r.text) == two)
    }
    @Test func oldSets() throws {
        let w = try Letters.read(Data([0x47, 0x72, 0xFC, 0xDF, 0x65, 0x20, 0x80, 0x93]))
        #expect(w.letters.kind == .windowsLatin && w.why == nil && String(decoding: w.text, as: UTF16.self) == "Grüße €“")
        // 0x81 has no sign there
        let l = try Letters.read(Data([0xFC, 0x81, 10]))
        #expect(l.letters.kind == .latin1 && l.why == nil)
        #expect(try l.letters.write(l.text) == Data([0xFC, 0x81, 10]))
        #expect(throws: Trouble.letters("“Ж”, “😀”")) { try w.letters.write(Array("aЖ😀Ж".utf16)) }
        #expect(try Letters(.windowsLatin).write(Array("€".utf16)) == Data([0x80]))
        #expect(throws: Trouble.letters("“€”")) { try Letters(.latin1).write(Array("€".utf16)) }
    }
    @Test func brokenIsOnlyRead() throws {
        for b: [UInt8] in [Array("gut ä ö ü ".utf8) + [0xFF] + Array(" weiter".utf8), [0xFF, 0xFE, 65, 0, 66], [0xFF, 0xFE, 0, 0xD8, 65, 0], [0xFF, 0xFE, 0, 0, 0, 0xD8, 0, 0], [0xFE, 0xFF, 0xDC, 0], Array("ää".utf8) + [0xC3]] {
            let r = try Letters.read(Data(b))
            #expect(r.why != nil, "\(b)")
            #expect(isWhole(r.text))
        }
        #expect(throws: Trouble.self) { try Letters.read(Data([65, 0, 66])) }
        #expect(throws: Trouble.self) { try Letters.read(Data(count: Letters.limit + 1)) }
    }
    /// Whatever bytes come: either they can be written back, or the file is only read.
    @Test func anyBytes() throws {
        var dice = Dice(5)
        for n in 0..<20_000 {
            var b = (0..<Int.random(in: 0...12, using: &dice)).map { _ in [UInt8.random(in: 0...255, using: &dice), [0xC3, 0xA4, 0xE2, 0x82, 0xAC, 10, 13, 65].randomElement(using: &dice)!].randomElement(using: &dice)! }
            if n % 4 == 0 { b = [[0xEF, 0xBB, 0xBF], [0xFF, 0xFE], [0xFE, 0xFF], [0xFF, 0xFE, 0, 0], [0, 0, 0xFE, 0xFF]].randomElement(using: &dice)! + b }
            guard let r = try? Letters.read(Data(b)) else { continue }
            #expect(isWhole(r.text))
            if r.why == nil { #expect(try r.letters.write(r.text) == Data(b), "\(b)") }
        }
    }
    @Test func lineEnds() throws {
        func end(_ s: String) throws -> (LineEnd, Bool) { let r = try Letters.read(Data(s.utf8)); return (r.lineEnd, r.isMixed) }
        #expect(try end("a\r\nb\r\nc\n") == (.crlf, true))
        #expect(try end("a\rb\rc") == (.cr, false))
        #expect(try end("a") == (.lf, false))
        #expect(try Letters.read(Data(repeating: 97, count: Letters.longestLine + 1)).why != nil)
        #expect(try Letters.read(Data(repeating: 97, count: Letters.longestLine)).why == nil)
    }
}

@Suite struct KeeperTests {
    let place = Place()
    func names() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: place.url.path)) ?? []).sorted() }

    @Test func savesAndKeepsMarks() throws {
        let f = place.file("a.md")
        try Data("one".utf8).write(to: f)
        chmod(f.path, 0o640)
        setxattr(f.path, "com.example.mark", "x", 1, 0, 0)
        let born = Date(timeIntervalSince1970: 1_000_000_000)
        try FileManager.default.setAttributes([.creationDate: born], ofItemAtPath: f.path)
        let k = Keeper(earlier: place.file("earlier")), (d, s) = try k.open(f)
        #expect(d == Data("one".utf8))
        let t = try k.save(Data("two".utf8), to: f, before: .this(s), keepOld: true)
        #expect(try k.isUnchanged(f, t))
        let a = try FileManager.default.attributesOfItem(atPath: f.path)
        #expect(a[.posixPermissions] as? Int == 0o640)
        #expect(a[.creationDate] as? Date == born)
        #expect(getxattr(f.path, "com.example.mark", nil, 0, 0, 0) == 1)
        #expect(names() == ["a.md", "earlier"])
        let old = try FileManager.default.contentsOfDirectory(at: place.file("earlier"), includingPropertiesForKeys: nil)
        #expect(try old.map { try Data(contentsOf: $0) } == [Data("one".utf8)])
    }
    /// Other programs see by the date that the file was changed.
    @Test func newDate() throws {
        let f = place.file("a.md")
        try Data("one".utf8).write(to: f)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000_000)], ofItemAtPath: f.path)
        let k = Keeper()
        _ = try k.save(Data("two".utf8), to: f, before: .this(try k.open(f).1))
        let d = try #require(try FileManager.default.attributesOfItem(atPath: f.path)[.modificationDate] as? Date)
        #expect(abs(d.timeIntervalSinceNow) < 600, "\(d)")
    }
    /// A name may have 255 bytes. The kept version needs room for its date.
    @Test func longNames() throws {
        for n in [String(repeating: "あ", count: 80) + ".md", String(repeating: "👨‍👩‍👧", count: 13) + ".md", "a." + String(repeating: "b", count: 240)] {
            let f = place.file(n), k = Keeper(earlier: place.file("earlier"))
            try Data("one".utf8).write(to: f)
            _ = try k.save(Data("two".utf8), to: f, before: .this(try k.open(f).1), keepOld: true)
            #expect(try Data(contentsOf: f) == Data("two".utf8))
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: place.file("earlier").path).count == 3)
    }
    @Test func neverOverSomethingElse() throws {
        let f = place.file("a.md")
        try Data("one".utf8).write(to: f)
        var k = Keeper()
        let s = try k.open(f).1
        try Data("other".utf8).write(to: f)
        #expect(throws: Trouble.changed) { try k.save(Data("two".utf8), to: f, before: .this(s)) }
        #expect(try Data(contentsOf: f) == Data("other".utf8))
        // Changed at the very last moment: the swap is taken back
        let now = try k.open(f).1
        k.beforeSwap = { _ in try! Data("last moment".utf8).write(to: f) }
        #expect(throws: Trouble.changed) { try k.save(Data("two".utf8), to: f, before: .this(now)) }
        #expect(try Data(contentsOf: f) == Data("last moment".utf8))
        #expect(names() == ["a.md"])
        try FileManager.default.removeItem(at: f)
        k.beforeSwap = { _ in }
        #expect(throws: Trouble.missing) { try k.save(Data("two".utf8), to: f, before: .this(now)) }
    }
    @Test func newNamesAndLinks() throws {
        let trashed = place.file("trash"), f = place.file("a.md")
        try FileManager.default.createDirectory(at: trashed, withIntermediateDirectories: true)
        var k = Keeper()
        k.trash = { try FileManager.default.moveItem(at: $0, to: trashed.appendingPathComponent($0.lastPathComponent)) }
        _ = try k.save(Data("one".utf8), to: f, before: .replace)
        #expect((try FileManager.default.attributesOfItem(atPath: f.path)[.posixPermissions] as? Int) == 0o644)
        _ = try k.save(Data("two".utf8), to: f, before: .replace)
        #expect(try Data(contentsOf: trashed.appendingPathComponent("a.md")) == Data("one".utf8))
        // A link stays a link; the file behind it is saved
        let l = place.file("link.md")
        try FileManager.default.createSymbolicLink(at: l, withDestinationURL: f)
        let s = try k.open(l).1
        _ = try k.save(Data("three".utf8), to: l, before: .this(s))
        #expect(try Data(contentsOf: f) == Data("three".utf8))
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: l.path)) != nil)
        chmod(f.path, 0o444)
        let t = try k.open(f).1
        #expect(throws: Trouble.self) { try k.save(Data("x".utf8), to: f, before: .this(t)) }
        #expect(throws: Trouble.self) { try k.open(place.url) }
        mkfifo(place.file("pipe").path, 0o600)
        #expect(throws: Trouble.self) { try k.open(place.file("pipe")) }
    }
}

@Suite struct SafetyTests {
    let place = Place()
    func copy(_ t: String) -> SafetyCopy { SafetyCopy(file: URL(fileURLWithPath: "/x/a.md"), stamp: Stamp(Data()), title: t, letters: Letters(.windowsLatin), lineEnd: .crlf) }

    @Test func survives() throws {
        let text = Array("a\r\nb\n ä😀\n".utf16)
        var box: SafetyBox? = try SafetyBox(place.url)
        try box!.put(text, copy("a"), for: "1")
        try box!.put(Array("b".utf16), copy("b"), for: "2")
        try box!.put(Array("newer".utf16), copy("b"), for: "2")
        try box!.put(text, copy("c"), for: "3")
        box!.remove("3")
        let second = try SafetyBox(place.url)
        // Still in use
        #expect(second.leftBehind().isEmpty)
        box = nil
        let found = second.leftBehind()
        #expect(found.map(\.text) == [text, Array("newer".utf16)])
        #expect(found[0].copy == copy("a"))
        second.discard(found[0])
        #expect(second.leftBehind().count == 1)
    }
    @Test func brokenIsKept() throws {
        var box: SafetyBox? = try SafetyBox(place.url)
        try box!.put([65], copy("a"), for: "1")
        box = nil
        let second = try SafetyBox(place.url), f = second.leftBehind()[0].url
        try Data([1, 2, 3]).write(to: f)
        let bad = second.leftBehind()
        #expect(bad.count == 1 && bad[0].text == nil)
        #expect(FileManager.default.fileExists(atPath: try second.setAside(bad[0], in: place.file("aside")).path))
    }
}
