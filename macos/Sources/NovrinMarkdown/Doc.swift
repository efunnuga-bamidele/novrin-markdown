import AppKit
import MarkdownCore
import Observation

/// One open text: the text itself, its parsed document, and its two views.
@MainActor @Observable final class Doc: NSObject, Identifiable, @preconcurrency NSTextStorageDelegate {
    nonisolated let id = UUID()
    @ObservationIgnored let desk: Desk
    @ObservationIgnored weak var model: MarkdownModel?

    // The file
    var file: URL?
    @ObservationIgnored var stamp: Stamp?
    /// Which file this is, also when it is reached by another name.
    @ObservationIgnored var identity: Identity?
    var letters = Letters()
    var lineEnd = LineEnd.lf
    var isMixed = false
    /// Why it can only be read. nil: it can be changed.
    var why: String?
    private var name = "Untitled"
    /// The file on the disk when it was looked at last.
    @ObservationIgnored var mark: Mark?
    /// Another program changed the file, and the user was asked.
    @ObservationIgnored var isStale = false
    @ObservationIgnored var isLooking = false
    @ObservationIgnored var hasKeptOld = false

    // The text. It is the text of the file, sign for sign.
    @ObservationIgnored let storage = NSTextStorage()
    @ObservationIgnored private(set) var revision = 0
    @ObservationIgnored private(set) var savedRevision = 0
    private(set) var isChanged = false
    @ObservationIgnored let undo = UndoManager()

    // The document
    @ObservationIgnored private(set) var paper = Paper()
    /// Goes up when everything has to be shown again.
    @ObservationIgnored private(set) var generation = 0
    /// The paper is older than the text: a long text is being read on another thread.
    @ObservationIgnored private(set) var isBehind = false
    /// What was changed since then, as one change: a part of the old text and how long it is now.
    @ObservationIgnored private var since: (old: Range<Int>, count: Int)?
    @ObservationIgnored private var reading: Task<Void, Never>?

    private(set) var headings: [Paper.Mention] = []
    private(set) var words = 0
    /// Of what is selected.
    var picked: Int?
    /// The heading above the caret.
    var here = -1
    var notices: [Notice] = []

    // The views hold their document: the system still asks them things after a tab was closed.
    // The document lets go of them then, and when the last view goes, everything goes.
    @ObservationIgnored private var ownEditor: Editor?
    @ObservationIgnored private var ownPage: Page?
    var editor: Editor { if let ownEditor { return ownEditor }; let e = Editor(self); ownEditor = e; return e }
    var page: Page { if let ownPage { return ownPage }; let p = Page(self); ownPage = p; return p }

    // Safety copies
    @ObservationIgnored private var safeRevision = 0
    @ObservationIgnored private var isWaiting = false
    @ObservationIgnored private var copies: Task<Void, Never>?
    @ObservationIgnored var isSaving = false
    private(set) var isGone = false

    init(_ model: MarkdownModel) {
        self.model = model
        desk = model.desk
        super.init()
        undo.levelsOfUndo = 1_000
        storage.delegate = self
    }

    var title: String { file?.lastPathComponent ?? name }
    var isEmpty: Bool { file == nil && storage.length == 0 && !isChanged }
    var text: NSString { storage.mutableString }
    func units(_ r: Range<Int>) -> [UInt16] {
        guard !r.isEmpty else { return [] }
        return [UInt16](unsafeUninitializedCapacity: r.count) { b, n in text.getCharacters(b.baseAddress!, range: NSRange(location: r.lowerBound, length: r.count)); n = r.count }
    }
    var all: [UInt16] { units(0..<storage.length) }

    // MARK: Contents

    /// Takes a whole text over. Nothing of the old one stays, also not in undo.
    func take(_ r: Letters.Read, file: URL?, stamp: Stamp?, name: String? = nil) {
        if self.file != file { identity = nil }
        self.file = file; self.stamp = stamp; letters = r.letters; lineEnd = r.lineEnd; isMixed = r.isMixed; why = r.why
        if let name { self.name = name }
        hasKeptOld = false; isStale = false
        // Asked for at the next look, on another thread: a server may not answer
        mark = nil
        fill(r.text)
        savedRevision = revision; safeRevision = revision; isChanged = false
        editor.isEditable = why == nil
    }
    private func fill(_ given: [UInt16]) {
        reading?.cancel(); reading = nil; since = nil; isBehind = false
        undo.removeAllActions()
        isFilling = true
        storage.setAttributedString(NSAttributedString(string: String(decoding: given, as: UTF16.self), attributes: editor.base))
        isFilling = false
        // The text on the screen is what will be saved. Should macOS have changed a sign, it must not be.
        let u = all
        if u != given, why == nil { why = "macOS shows some of its signs differently, so it could not be saved as it is." }
        editor.renew()
        revision += 1
        if u.count <= 60_000 { paper = Paper(u); settle() } else { paper = Paper(); isBehind = true; readAll() }
    }
    @ObservationIgnored private var isFilling = false

    func textStorage(_ textStorage: NSTextStorage, didProcessEditing mask: NSTextStorageEditActions, range: NSRange, changeInLength delta: Int) {
        guard mask.contains(.editedCharacters), !isFilling else { return }
        revision += 1
        let old = range.location..<NSMaxRange(range) - delta
        editor.moved(old, range.length)
        if let s = since {
            // Both changes as one
            let a = min(s.old.lowerBound, old.lowerBound), end = max(s.old.lowerBound + s.count, old.upperBound), oldEnd = end - s.count + s.old.count
            since = (a..<oldEnd, end - a + delta)
        } else if isBehind { since = (old, range.length) } else if let c = paper.edit(old, count: range.length, read: { units($0) }) {
            if c.isWide {
                // What a definition changes may stand anywhere
                if storage.length <= 60_000 { paper = Paper(all); generation += 1; editor.repaint() } else { isBehind = true; readAll() }
            } else if !paper.starts.isEmpty { let n = min(c.old.lowerBound, paper.starts.count - 1), m = min(max(c.old.lowerBound + c.count - 1, n), paper.starts.count - 1); editor.repaint(paper.range(n).lowerBound..<paper.range(m).upperBound) }
        } else { isBehind = true; readAll() }
    }
    /// After every change by the user, when the text view is done with it.
    func changed() {
        if !isChanged { isChanged = true }
        editor.paint()
        if !isBehind { settle() }
        scheduleCopy()
        model?.changed(self)
    }

    /// Reads the whole text on a thread of its own. What is written meanwhile is brought in at the end.
    private func readAll() {
        since = nil
        let u = all
        reading = Task {
            let p = await apart { Paper(u) }
            guard !Task.isCancelled else { return }
            paper = p
            if let s = since {
                since = nil
                guard let c = paper.edit(s.old, count: s.count, read: { units($0) }), !c.isWide else { readAll(); return }
            }
            isBehind = false
            generation += 1
            editor.repaint()
            settle()
        }
    }
    /// Waits until the document fits the text. For exports and tests.
    func caughtUp() async { while isBehind, !isGone { await reading?.value; await Task.yield() } }

    @ObservationIgnored private var listing: Task<Void, Never>?
    /// The document fits the text again: the page, the outline and the counts follow.
    private func settle() {
        editor.paint()
        page.follow()
        guard listing == nil else { return }
        listing = Task {
            if storage.length > 20_000 { try? await Task.sleep(for: .milliseconds(250)) }
            listing = nil
            guard !isGone else { return }
            let h = paper.headings
            if h != headings { headings = h }
            let w = paper.words
            if w != words { words = w }
            editor.look()
        }
    }

    // MARK: Safety

    private func scheduleCopy() {
        guard !isWaiting, desk.safety != nil else { return }
        isWaiting = true
        // Not put off by more typing, so a copy is never older than this
        Task { try? await Task.sleep(for: .seconds(desk.saveDelay)); isWaiting = false; copyNow() }
    }
    /// Puts the text into the safety copy when it is newer.
    func copyNow() {
        guard isChanged, !isGone, safeRevision != revision, let box = desk.safety else { return }
        copying += 1
        let u = all, r = revision, copy = SafetyCopy(file: file, stamp: stamp, title: title, letters: letters, lineEnd: lineEnd), id = id.uuidString, before = copies
        copies = Task {
            defer { copying -= 1 }
            await before?.value
            guard !isGone else { return }
            do {
                try await apart { try box.put(u, copy, for: id) }
                safeRevision = max(safeRevision, r)
                close("safety")
            } catch { say("Your text could not be put into a safety copy", "\(NovrinMarkdown.words(error)) Save it soon.", kind: .warning, key: "safety") }
        }
    }
    private func dropCopy() {
        guard let box = desk.safety else { return }
        let id = id.uuidString, before = copies
        copying += 1
        copies = Task { await before?.value; await apart { box.remove(id) }; copying -= 1 }
    }
    @ObservationIgnored private var copying = 0
    /// Nothing is lost or left behind when the app goes now.
    var isDone: Bool { !isChanged && !isSaving && copying == 0 }
    var isSafe: Bool { !isChanged || safeRevision == revision }
    func copiesDone() async { await copies?.value }

    /// The text of this revision is in the file.
    func saved(_ r: Int, to url: URL, stamp: Stamp, letters: Letters) {
        // Nothing was written when nothing was different, so nothing was kept either
        if stamp != self.stamp || file != url { hasKeptOld = true }
        file = url; self.stamp = stamp; self.letters = letters; mark = nil
        savedRevision = r; isStale = false
        isChanged = revision != r
        close("changed"); close("save")
        if isChanged { safeRevision = -1; copyNow() } else { safeRevision = r; dropCopy() }
    }
    /// The text came from a safety copy, so it is not in the file.
    func restored(_ c: SafetyCopy, _ u: [UInt16]) {
        take(Letters.Read(text: u, letters: c.letters, lineEnd: c.lineEnd), file: c.file.map { URL(fileURLWithPath: $0) }, stamp: c.stamp, name: c.title)
        isChanged = true; savedRevision = -1; safeRevision = -1
        copyNow()
    }
    /// Its work is safe elsewhere, or not wanted. `keeping`: only the safety copy goes, the text stays open.
    func gone(keeping: Bool = false) {
        if keeping { dropCopy(); return }
        isGone = true
        reading?.cancel()
        dropCopy()
        ownPage?.gone()
        undo.removeAllActions()
        notices = []
        // SwiftUI may remember a closed tab for a while: then only an empty shell
        Task { try? await Task.sleep(for: .seconds(1)); ownEditor?.letGo(); ownPage?.letGo(); ownEditor = nil; ownPage = nil; storage.delegate = nil; storage.setAttributedString(NSAttributedString()); paper = Paper(); headings = [] }
    }

    // MARK: Notices

    func say(_ title: String, _ text: String, kind: Notice.Kind = .info, key: String = "", actions: [Notice.Action] = [], canClose: Bool = true) {
        let n = Notice(kind: kind, key: key, title: title, text: text, actions: actions, canClose: canClose)
        if !key.isEmpty, let k = notices.firstIndex(where: { $0.key == key }) { notices[k] = n } else { notices.append(n) }
        if notices.count > 3 { notices.removeFirst() }
    }
    func close(_ key: String) { if notices.contains(where: { $0.key == key }) { notices.removeAll { $0.key == key } } }
}

/// A quick look at a file, to see whether it may have changed.
struct Mark: Equatable, Sendable {
    var size: Int64, seconds: Int, nanos: Int, node: UInt64
    init?(_ url: URL) {
        var s = stat()
        guard stat(url.path, &s) == 0 else { return nil }
        size = s.st_size; seconds = s.st_mtimespec.tv_sec; nanos = s.st_mtimespec.tv_nsec; node = s.st_ino
    }
}

/// A file under any of its names. Asks the disk: not for the main thread.
struct Identity: Sendable {
    let path: String
    let device: Int32, node: UInt64
    init?(_ url: URL) {
        var s = stat()
        guard stat(url.path, &s) == 0 else { return nil }
        path = url.resolvingSymlinksInPath().path; device = s.st_dev; node = s.st_ino
    }
    func isSame(_ o: Identity) -> Bool { path == o.path || (device == o.device && node == o.node) }
}
