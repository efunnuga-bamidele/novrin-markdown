import Foundation

/// The Markdown and text files of a folder.
public struct Folder: Sendable, Equatable {
    public struct Item: Sendable, Equatable, Identifiable {
        public var url: URL
        public var name: String
        /// 0 for what lies in the folder itself.
        public var level: Int
        public var isFolder: Bool
        public var id: String { url.path }
    }
    public static let most = 50_000, deepest = 32
    /// Every folder comes right before what is in it. Folders without such files are left out.
    public var items: [Item] = []
    /// There are more files than are shown.
    public var isCut = false

    public static let endings: Set<String> = ["md", "markdown", "mdown", "mkd", "mkdn", "mdwn", "mdtxt", "txt", "text"]
    public static func isMarkdown(_ u: URL) -> Bool { let e = u.pathExtension.lowercased(); return endings.contains(e) && e != "txt" && e != "text" }

    /// Looks through a folder. Links are not followed and nothing hidden is shown, nor the insides of programs. For a thread of its own.
    public static func read(_ root: URL, isStopped: () -> Bool = { false }) -> Folder {
        var out = Folder(), seen = 0
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isPackageKey]
        func look(_ f: URL, _ level: Int) -> [Item] {
            guard level < deepest, !isStopped(), !out.isCut, let all = try? FileManager.default.contentsOfDirectory(at: f, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return [] }
            var folders: [(URL, String)] = [], files: [(URL, String)] = []
            for u in all {
                seen += 1
                // Also a folder with a million pictures ends
                if seen > 500_000 { out.isCut = true; break }
                guard let v = try? u.resourceValues(forKeys: Set(keys)), v.isSymbolicLink != true else { continue }
                let name = u.lastPathComponent
                if v.isDirectory == true { if v.isPackage != true, name != "node_modules" { folders.append((u, name)) } } else if v.isRegularFile == true, endings.contains(u.pathExtension.lowercased()) { files.append((u, name)) }
            }
            // Like the Finder: 2 before 10
            func sorted(_ x: [(URL, String)]) -> [(URL, String)] { x.sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending } }
            var items: [Item] = []
            for (u, name) in sorted(folders) {
                let inner = look(u, level + 1)
                if !inner.isEmpty { items.append(Item(url: u, name: name, level: level, isFolder: true)); items += inner }
            }
            for (u, name) in sorted(files) {
                if count >= most { out.isCut = true; break }
                count += 1
                items.append(Item(url: u, name: name, level: level, isFolder: false))
            }
            return items
        }
        var count = 0
        out.items = look(root, 0)
        return out
    }
}
