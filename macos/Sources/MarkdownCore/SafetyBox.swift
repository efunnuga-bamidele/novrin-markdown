import Darwin
import Foundation

/// What is needed to bring an open text back after a crash.
public struct SafetyCopy: Codable, Equatable, Sendable {
    /// The file it belongs to, and what we knew to be in it.
    public var file: String?
    public var stamp: Stamp?
    public var title: String
    public var letters: Letters
    public var lineEnd: LineEnd
    public init(file: URL?, stamp: Stamp?, title: String, letters: Letters, lineEnd: LineEnd) { self.file = file?.path; self.stamp = stamp; self.title = title; self.letters = letters; self.lineEnd = lineEnd }
}

/// Safety copies of the texts that are open. Every run of the app has a folder of its own and holds a lock in it,
/// so a second run can tell what a crash left from what is in use.
public final class SafetyBox: Sendable {
    public struct Found: Sendable {
        public let url: URL
        /// The text and where it belongs. The label is nil when only the text could be read.
        public let text: [UInt16]?
        public let copy: SafetyCopy?
    }
    /// One file holds both, so that a crash between two can never put a text to the wrong file: a line of JSON, then the text in UTF-8.
    static let ending = "novrinsafety"

    private let root, mine: URL
    private let lock: Int32

    public init(_ root: URL) throws(Trouble) {
        self.root = root
        mine = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do { try FileManager.default.createDirectory(at: mine, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) } catch { throw .refused(error.localizedDescription) }
        // Made and locked in one step, so another run never finds it without its lock
        lock = Darwin.open(mine.appendingPathComponent("lock").path, O_CREAT | O_RDWR | O_CLOEXEC | O_EXLOCK | O_NONBLOCK, 0o600)
        guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw .refused(Keeper.reason()) }
    }
    deinit { close(lock) }

    public func put(_ text: [UInt16], _ copy: SafetyCopy, for id: String) throws(Trouble) {
        do {
            var data = try JSONEncoder().encode(copy)
            data.append(10)
            data.append(contentsOf: String(decoding: text, as: UTF16.self).utf8)
            let temporary = mine.appendingPathComponent(".\(id)\(Keeper.partial)")
            guard FileManager.default.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]) else { throw Trouble.refused(Keeper.reason()) }
            let f = Darwin.open(temporary.path, O_RDONLY)
            if f >= 0 { fsync(f); close(f) }
            guard rename(temporary.path, place(id).path) == 0 else { throw Trouble.refused(Keeper.reason()) }
        } catch { throw error as? Trouble ?? .refused(error.localizedDescription) }
    }
    /// Only when the work is safe somewhere else, or the user does not want it.
    public func remove(_ id: String) { try? FileManager.default.removeItem(at: place(id)) }
    private func place(_ id: String) -> URL { mine.appendingPathComponent(id).appendingPathExtension(Self.ending) }

    /// What earlier runs left behind. Nothing that has a text is removed.
    public func leftBehind() -> [Found] {
        let manager = FileManager.default
        var found: [Found] = []
        for folder in (try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] where folder.lastPathComponent != mine.lastPathComponent {
            let f = Darwin.open(folder.appendingPathComponent("lock").path, O_RDWR | O_CLOEXEC)
            guard f >= 0 else { continue }
            defer { close(f) }
            guard flock(f, LOCK_EX | LOCK_NB) == 0 else { continue }
            let all = (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [], copies = all.filter { $0.pathExtension == Self.ending }
            // Killed in the middle of the very first copy: what is whole counts
            let parts = all.filter { p in p.lastPathComponent.hasSuffix(Keeper.partial) && !copies.contains { $0.deletingPathExtension().lastPathComponent == p.lastPathComponent.dropFirst().dropLast(Keeper.partial.count) } }.filter { Self.read($0).copy != nil }
            if copies.isEmpty, parts.isEmpty { try? manager.removeItem(at: folder); continue }
            found += (copies + parts).sorted { $0.path < $1.path }.map(Self.read)
        }
        return found
    }
    /// Takes away one that `leftBehind` found, once it is safe elsewhere.
    public func discard(_ found: Found) { try? FileManager.default.removeItem(at: found.url) }
    /// Moves one that cannot be read to a folder where it stays.
    public func setAside(_ found: Found, in folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let place = folder.appendingPathComponent(found.url.lastPathComponent)
        try FileManager.default.moveItem(at: found.url, to: place)
        return place
    }
    private static func read(_ url: URL) -> Found {
        guard let d = try? Data(contentsOf: url) else { return Found(url: url, text: nil, copy: nil) }
        guard let n = d.firstIndex(of: 10), let c = try? JSONDecoder().decode(SafetyCopy.self, from: d[..<n]) else { return Found(url: url, text: nil, copy: nil) }
        guard let u = goodUTF8(d[(n + 1)...]) else { return Found(url: url, text: nil, copy: nil) }
        return Found(url: url, text: u, copy: c)
    }
}
