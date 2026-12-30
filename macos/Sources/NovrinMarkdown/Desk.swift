import AppKit
import MarkdownCore
import NovrinKit
import Observation

/// What the user has set. Every part has a value when it is missing in the file.
struct Kept: Codable, Equatable {
    enum Mode: String, Codable, CaseIterable { case write, both, page }
    enum Look: String, Codable, CaseIterable { case system, light, dark }
    enum Letter: String, Codable, CaseIterable { case sans, serif, mono, round }
    enum Focus: String, Codable, CaseIterable { case off, sentence, paragraph }
    enum Side: String, Codable, CaseIterable { case files, outline, search }

    var recent: [String] = []
    var folder: String?
    var mode = Mode.both, look = Look.system, letter = Letter.sans, focus = Focus.off, side = Side.files
    var size = 16.0, width = 70.0, zoom = 1.0
    var isTypewriter = false, spells = true, showsSide = true, copiesPictures = true
    var style = "clean", sheet = Pager.Sheet.usual.rawValue
    var hasNumbers = true, usesHTML = false, loadsWeb = false
    /// Pictures outside the folder the user wanted to see.
    var pictures: [String] = []

    init() {}
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self), d = Kept()
        func get<T: Decodable>(_ k: CodingKeys, _ or: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? or }
        recent = get(.recent, d.recent); folder = get(.folder, d.folder); mode = get(.mode, d.mode); look = get(.look, d.look); letter = get(.letter, d.letter); focus = get(.focus, d.focus); side = get(.side, d.side)
        size = min(max(get(.size, d.size), 10), 40); width = min(max(get(.width, d.width), 40), 140); zoom = min(max(get(.zoom, d.zoom), 0.5), 3)
        isTypewriter = get(.isTypewriter, d.isTypewriter); spells = get(.spells, d.spells); showsSide = get(.showsSide, d.showsSide); copiesPictures = get(.copiesPictures, d.copiesPictures)
        style = get(.style, d.style); sheet = get(.sheet, d.sheet); hasNumbers = get(.hasNumbers, d.hasNumbers); usesHTML = get(.usesHTML, d.usesHTML); loadsWeb = get(.loadsWeb, d.loadsWeb); pictures = get(.pictures, d.pictures)
    }
}

/// Where the app keeps its things.
@MainActor @Observable final class Desk {
    let folder: AppFolder
    @ObservationIgnored let keeper: Keeper
    /// nil when even the app's own folder cannot be written. Said in the window.
    @ObservationIgnored let safety: SafetyBox?
    @ObservationIgnored let isReal: Bool
    var kept = Kept() { didSet { if kept != oldValue { try? store.save(kept) } } }
    @ObservationIgnored private let store: JSONStore<Kept>
    /// The clipboard; a demo has its own.
    @ObservationIgnored var board = NSPasteboard.general
    @ObservationIgnored var saveDelay = 1.0
    /// Safety copies being written or removed, also those of tabs that are closed already.
    @ObservationIgnored var copying = 0
    /// Opens a web address or a file in another app. A demo only notes it.
    @ObservationIgnored var openOutside: (URL) -> Void = { NSWorkspace.shared.open($0) }
    @ObservationIgnored var showInFinder: (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }

    init(folder: AppFolder, isReal: Bool = true, keeper: Keeper? = nil) {
        self.folder = folder
        self.isReal = isReal
        self.keeper = keeper ?? Keeper(earlier: folder.file("Earlier versions"))
        safety = try? SafetyBox(folder.file("Safety copies"))
        store = JSONStore(folder: folder, name: "settings.json")
        if case .value(let k)? = try? store.load() { kept = k }
    }
    func note(_ file: URL) {
        kept.recent = Array(([file.path] + kept.recent.filter { $0 != file.path }).prefix(12))
        if isReal { NSDocumentController.shared.noteNewRecentDocumentURL(file) }
    }
    var style: PageStyle { .named(kept.style) }
}

struct Notice: Identifiable {
    enum Kind { case info, warning }
    struct Action: Identifiable { let title: String; let run: @MainActor () -> Void; var id: String { title } }
    let id = UUID()
    var kind = Kind.info
    /// A new one with the same key takes the place of the old one.
    var key = ""
    let title, text: String
    var actions: [Action] = []
    var canClose = true
}

func words(_ error: any Error) -> String { (error as? Trouble)?.text ?? error.localizedDescription }

/// Hands a value to another thread that nobody else holds.
struct Handed<T>: @unchecked Sendable { let it: T; init(_ x: T) { it = x } }

extension NSTextView {
    /// Text, layout and view hold each other in a ring. This opens it.
    func letGo() {
        enclosingScrollView?.removeFromSuperview()
        enclosingScrollView?.documentView = nil
        guard let c = textContainer, let l = layoutManager else { return }
        textStorage?.removeLayoutManager(l)
        c.textView = nil
    }
}
