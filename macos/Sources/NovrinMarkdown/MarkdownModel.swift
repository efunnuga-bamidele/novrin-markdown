import AppKit
import MarkdownCore
import Observation
import PDFKit
import UniformTypeIdentifiers

/// The window: its tabs, the folder beside them, and everything that can be done.
@MainActor @Observable final class MarkdownModel {
    enum Sheet: Identifiable { case web(URL, String), outside(URL), export, looks; var id: String { switch self { case .web: "web"; case .outside: "outside"; case .export: "export"; case .looks: "looks" } } }
    enum Answer { case save, drop, cancel }
    enum Kind: String, CaseIterable { case pdf, html, word; var ending: String { self == .word ? "docx" : rawValue }; var title: String { switch self { case .pdf: "PDF"; case .html: "Web page"; case .word: "Word" } } }

    @ObservationIgnored let desk: Desk
    @ObservationIgnored weak var window: NSWindow?
    var docs: [Doc] = []
    var currentID: UUID? { didSet { if currentID != oldValue { switched() } } }
    var sheet: Sheet?
    /// What the window itself has to say, without a text.
    var notices: [Notice] = []
    var busy: String?
    private(set) var isDark = false
    /// Asks before unsaved work goes. The self-test answers itself.
    @ObservationIgnored var ask: ((Doc) async -> Answer)?

    init(_ desk: Desk) {
        self.desk = desk
        isDark = Self.dark(desk.kept.look)
        if desk.safety == nil { say("Safety copies cannot be written", "The app’s own folder cannot be written. Save often.", kind: .warning) }
    }

    var current: Doc? { docs.first { $0.id == currentID } }
    /// The text of the outside must be able to say something also when no text is open.
    func say(_ title: String, _ text: String, kind: Notice.Kind = .info, actions: [Notice.Action] = []) {
        if let c = current { c.say(title, text, kind: kind, actions: actions) } else { notices.append(Notice(kind: kind, title: title, text: text, actions: actions)); if notices.count > 3 { notices.removeFirst() } }
    }

    // MARK: Settings

    private static func dark(_ l: Kept.Look) -> Bool { switch l { case .light: false; case .dark: true; case .system: NSApp?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua } }
    func set(_ f: (inout Kept) -> Void) {
        let old = desk.kept
        var k = old
        f(&k)
        guard k != old else { return }
        desk.kept = k
        let looks = k.look != old.look || k.letter != old.letter || k.size != old.size || k.width != old.width || k.zoom != old.zoom || k.style != old.style || k.spells != old.spells || k.isTypewriter != old.isTypewriter
        if looks { restyle() } else if k.focus != old.focus { docs.forEach { $0.editor.look() } }
        if k.mode != old.mode { applyMode() }
    }
    func restyle() {
        isDark = Self.dark(desk.kept.look)
        for d in docs { d.editor.restyle(); d.page.restyle() }
        if let c = current { editorScrolled(c) }
    }
    func applyMode() {
        for d in docs { d.page.isHiddenNow = desk.kept.mode == .write || d !== current }
        guard let c = current else { return }
        if desk.kept.mode == .page { window?.makeFirstResponder(c.page) } else { window?.makeFirstResponder(c.editor) }
        // Only when the views have their new sizes
        DispatchQueue.main.async { [weak self, weak c] in if let self, let c, !c.isGone { self.editorScrolled(c) } }
    }

    // MARK: Tabs

    private func switched() {
        pageLeads = false
        // These were in the other text
        find.places = []; find.now = nil
        if find.isOpen { findNow() }
        applyMode()
        window?.title = current?.title ?? "Novrin Markdown"
        window?.isDocumentEdited = docs.contains(where: \.isChanged)
        look()
    }
    @discardableResult func newTab(select: Bool = true) -> Doc {
        let d = Doc(self)
        docs.append(d)
        d.page.isHiddenNow = true
        if select { currentID = d.id }
        return d
    }
    func step(_ by: Int) { if let k = docs.firstIndex(where: { $0.id == currentID }), docs.count > 1 { currentID = docs[(k + by + docs.count) % docs.count].id } }
    func changed(_ d: Doc) {
        if window?.isDocumentEdited != true { window?.isDocumentEdited = true }
        if find.isOpen, d === current { findSoon() }
    }

    /// The tab that has a file open, also under another name.
    private func owner(of u: URL, but not: Doc? = nil) async -> Doc? {
        let all = docs.compactMap { d in d === not ? nil : d.file.map { (d.id, $0) } }
        if let d = all.first(where: { $0.1.path == u.path }) { return docs.first { $0.id == d.0 } }
        guard !all.isEmpty else { return nil }
        // Only the new one is asked about: the others may lie on a server that is gone
        guard let me = await apart({ Identity(u) }) else { return nil }
        return docs.first { $0 !== not && $0.identity?.isSame(me) == true }
    }

    @ObservationIgnored private var opening: Set<String> = []
    /// A server that does not answer holds up only its own file.
    func open(_ files: [URL]) async {
        for f in files where f.isFileURL && !opening.contains(f.path) { opening.insert(f.path); await openNow(f); opening.remove(f.path) }
    }
    private func openNow(_ f: URL) async {
        if let d = await owner(of: f) { currentID = d.id; return }
        let keeper = desk.keeper
        do {
            enum Got: Sendable { case folder, text(Letters.Read, Stamp, Identity?) }
            let got = try await apart { () -> Got in
                if (try? f.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { return .folder }
                let (d, s) = try keeper.open(f)
                return .text(try Letters.read(d), s, Identity(f))
            }
            switch got {
            case .folder: openFolder(f)
            case .text(let r, let s, let i):
                if let d = docs.first(where: { $0.file?.path == f.path }) { currentID = d.id; return }
                let d = current.flatMap { $0.isEmpty ? $0 : nil } ?? newTab(select: false)
                d.take(r, file: f, stamp: s)
                d.identity = i
                d.editor.restyle()
                if let why = r.why { d.say("This text can only be read", "\(why) The file is not changed. “Save As…” makes a copy that can be.", kind: .warning, key: "why") }
                currentID = d.id
                desk.note(f)
                switched()
                await openedNow()
            }
        } catch { say("“\(f.lastPathComponent)” cannot be opened", "\(words(error)) The file was not touched.", kind: .warning) }
    }
    private func openedNow() async { await Task.yield() }

    /// Closes a tab; asks first when its work is not saved.
    @discardableResult func close(_ d: Doc) async -> Bool {
        guard docs.contains(where: { $0 === d }) else { return false }
        guard !d.isSaving else { d.say("Still saving", "The disk or server has not answered yet. This tab can be closed as soon as it has.", key: "saving"); return false }
        d.editor.finish()
        if d.isChanged {
            currentID = d.id
            switch await answer(d) {
            case .cancel: return false
            case .drop: break
            case .save: guard await save(d), !d.isChanged else { return false }
            }
        }
        shut(d)
        return true
    }
    private func shut(_ d: Doc) {
        guard let k = docs.firstIndex(where: { $0 === d }) else { return }
        d.gone()
        docs.remove(at: k)
        if currentID == d.id { currentID = docs.isEmpty ? nil : docs[min(k, docs.count - 1)].id }
        if docs.isEmpty { find.isOpen = false }
        window?.isDocumentEdited = docs.contains(where: \.isChanged)
    }
    @ObservationIgnored private var isAsking = false
    private func answer(_ d: Doc) async -> Answer {
        if let ask { return await ask(d) }
        guard let window, !isAsking, window.attachedSheet == nil else { return .cancel }
        isAsking = true
        defer { isAsking = false }
        let a = NSAlert()
        a.messageText = "Save the changes in “\(d.title)”?"
        a.informativeText = "If you do not save, your changes are lost."
        a.addButton(withTitle: "Save"); a.addButton(withTitle: "Cancel"); a.addButton(withTitle: "Don’t Save").hasDestructiveAction = true
        switch await a.beginSheetModal(for: window) { case .alertFirstButtonReturn: return .save; case .alertThirdButtonReturn: return .drop; default: return .cancel }
    }
    /// Before quitting: every text with unsaved work is asked about, and only when all said yes is anything given up.
    func readyToQuit() async -> Bool {
        for d in docs where d.isChanged {
            d.editor.finish()
            currentID = d.id
            switch await answer(d) {
            case .cancel: return false
            case .save: guard await save(d), !d.isChanged else { return false }
            case .drop: given[d.id] = d.revision
            }
        }
        // Written on while another one was asked about: ask again
        if docs.contains(where: { $0.isChanged && given[$0.id] != $0.revision }) { return await readyToQuit() }
        for d in docs { d.gone(); await d.copiesDone() }
        return true
    }
    @ObservationIgnored private var given: [UUID: Int] = [:]

    /// What a crash left is opened again.
    func bringBack() async {
        guard let box = desk.safety else { return }
        let aside = desk.folder.file("Unreadable")
        for f in await apart({ box.leftBehind() }) {
            if let u = f.text, let c = f.copy {
                let d = current.flatMap { $0.isEmpty ? $0 : nil } ?? newTab()
                d.restored(c, u)
                d.editor.restyle()
                await d.copiesDone()
                d.say("Brought back", "The app did not close properly last time. This is your text as it was then. It is not saved in the file yet.", key: "back")
                // Only when the new copy is really there
                if d.isSafe { await apart { box.discard(f) } }
                switched()
            } else {
                let place = (try? box.setAside(f, in: aside)) ?? f.url
                say("A safety copy cannot be read", "It is kept at \(place.path(percentEncoded: false)).", kind: .warning, actions: [.init(title: "Show in Finder") { [desk] in desk.showInFinder(place) }])
            }
        }
    }

    // MARK: Saving

    @discardableResult func save(_ d: Doc) async -> Bool {
        if d.file == nil || d.why != nil { return await saveAs(d) }
        return await write(d, to: d.file!, .same)
    }
    /// `new`: the user was asked by the save panel. `again`: nothing should be there.
    private enum How { case same, new, again, over }
    func saveAs(_ d: Doc) async -> Bool {
        d.editor.finish()
        let p = NSSavePanel()
        p.nameFieldStringValue = d.file?.lastPathComponent ?? Self.name(d)
        p.directoryURL = d.file?.deletingLastPathComponent() ?? desk.kept.folder.map { URL(fileURLWithPath: $0) }
        p.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText, .plainText]
        p.allowsOtherFileTypes = true; p.isExtensionHidden = false; p.canSelectHiddenExtension = true
        guard let window, window.attachedSheet == nil, await p.beginSheetModal(for: window) == .OK, let u = p.url else { return false }
        return await save(d, to: u)
    }
    /// A name from the first heading or words.
    private static func name(_ d: Doc) -> String {
        let t = PageWriter.title(d.units(0..<min(d.storage.length, 20_000)), d.isBehind ? Paper() : d.paper, else: "Untitled").components(separatedBy: CharacterSet(charactersIn: "/:\\\n\r\t")).joined(separator: " ")
        return String(t.prefix(80)).trimmingCharacters(in: .whitespaces) + ".md"
    }
    func save(_ d: Doc, to u: URL) async -> Bool {
        if let other = await owner(of: u, but: d) { d.say("Not saved", "“\(other.title)” is open in another tab. Choose another name.", kind: .warning, key: "save"); return false }
        let own: Bool = if let f = d.file { f.path == u.path ? true : await apart { Identity(u) }.map { d.identity?.isSame($0) == true } ?? false } else { false }
        if let f = d.file, d.why == nil, own, !d.isStale { return await write(d, to: f, .same) }
        if d.why != nil, own { d.say("Not saved", "This file can only be read, and it must not be lost. Choose another name.", kind: .warning, key: "save"); return false }
        return await write(d, to: u, .new)
    }
    private func write(_ d: Doc, to u: URL, _ how: How, letters new: Letters? = nil) async -> Bool {
        guard !d.isSaving, !d.isGone else { return false }
        // What is shown of such a file is not what is in it
        guard d.why == nil || how == .new else { d.say("Not saved", "This file can only be read, and it must not be lost. Choose another name.", kind: .warning, key: "save"); return false }
        d.editor.finish()
        d.isSaving = true
        defer { d.isSaving = false }
        let text = d.all, r = d.revision, letters = d.why != nil ? Letters() : new ?? d.letters, keeper = desk.keeper, stamp = d.stamp, keepOld = !d.hasKeptOld
        do {
            let (s, data, me) = try await apart { () -> (Stamp, Data, Identity?) in
                func put(_ d: Data, _ b: Keeper.Before, _ keep: Bool = false) throws -> (Stamp, Data, Identity?) { let s = try keeper.save(d, to: u, before: b, keepOld: keep); return (s, d, Identity(u)) }
                let data = try letters.write(text)
                switch how {
                case .new: return try put(data, .replace)
                case .again: return try put(data, .nothing)
                case .same:
                    guard let stamp else { return try put(data, .nothing) }
                    return try put(data, .this(stamp), keepOld)
                // What the other program wrote is kept in the earlier versions
                case .over: return try put(data, .this(try keeper.open(u).1), true)
                }
            }
            if d.why != nil {
                d.take(try Letters.read(data), file: u, stamp: s)
                d.close("why"); d.editor.restyle()
                if let why = d.why { d.say("This copy can only be read, too", why, kind: .warning, key: "why") }
            } else { d.saved(r, to: u, stamp: s, letters: letters) }
            d.identity = me
            desk.note(u)
            if d === current { window?.title = d.title }
            window?.isDocumentEdited = docs.contains(where: \.isChanged)
            if how == .new || how == .again { d.page.lookAgain(); refreshFolder() }
            return true
        } catch {
            let isSafe = d.isSafe ? "Your text is in a safety copy." : "Your text is still here."
            switch error as? Trouble {
            case .changed?: askAboutChange(d)
            case .taken? where how != .new: askAboutChange(d)
            case .missing? where how != .new:
                d.say("The file is not there any more", "“\(u.lastPathComponent)” was moved or deleted. \(isSafe)", kind: .warning, key: "save", actions: [.init(title: "Save It There Again") { [weak self] in Task { d.isStale = false; _ = await self?.write(d, to: u, .again) } }, .init(title: "Save As…") { [weak self] in Task { _ = await self?.saveAs(d) } }])
            case .letters(let s)?:
                d.say("Not saved yet", "This file is written in \(letters.name), which has no sign for \(s). \(isSafe)", kind: .warning, key: "save", actions: [.init(title: "Save as UTF-8") { [weak self] in Task { _ = await self?.write(d, to: u, how, letters: Letters()) } }])
            default: d.say("Not saved", "\(words(error)) \(isSafe)", kind: .warning, key: "save", actions: [.init(title: "Save As…") { [weak self] in Task { _ = await self?.saveAs(d) } }])
            }
            return false
        }
    }

    // MARK: Changes by others

    private func askAboutChange(_ d: Doc) {
        d.isStale = true
        guard let f = d.file else { return }
        d.say("“\(d.title)” was changed by another program", d.isChanged ? "You have changes, too. Which text do you want to go on with? The other one is kept in Earlier Versions." : "Do you want to see what is in it now? The text in this window is kept in Earlier Versions then.", kind: .warning, key: "changed", actions: [
            .init(title: "Read Again") { [weak self] in Task { await self?.readAgain(d) } }] + (d.why != nil ? [] : [
            .init(title: "Save Mine Over It") { [weak self] in Task { _ = await self?.write(d, to: f, .over) } }]) + [
            .init(title: "Save As…") { [weak self] in Task { _ = await self?.saveAs(d) } }], canClose: true)
    }
    /// Takes the file as it is now. What was in the window is kept in the earlier versions.
    @discardableResult func readAgain(_ d: Doc) async -> Bool {
        guard let f = d.file, !d.isSaving else { return false }
        d.editor.finish()
        d.isSaving = true
        defer { d.isSaving = false }
        let keeper = desk.keeper, r = d.revision, old = d.all, name = d.title, place = d.editor.selectedRange().location
        do {
            let (n, s) = try await apart { () -> (Letters.Read, Stamp) in
                let (data, s) = try keeper.open(f), n = try Letters.read(data)
                // Also when it was saved: the file has something else now, and this may be the only copy
                if !old.isEmpty, old != n.text { try keeper.keep(try Letters().write(old), name: name) }
                return (n, s)
            }
            // Written on meanwhile: that is not in the earlier versions
            guard d.revision == r else { d.say("Not read again", "The text was changed meanwhile. Try once more.", kind: .warning, key: "changed"); return false }
            d.gone(keeping: true)
            d.take(n, file: f, stamp: s)
            d.editor.restyle()
            d.editor.showPlace(min(place, d.storage.length)..<min(place, d.storage.length))
            d.close("changed"); d.close("save"); d.close("why")
            if find.isOpen, d === current { findSoon() }
            if let why = d.why { d.say("This text can only be read", why, kind: .warning, key: "why") }
            window?.isDocumentEdited = docs.contains(where: \.isChanged)
            return true
        } catch { d.say("The file cannot be read", "\(words(error)) Your text stays as it is.", kind: .warning, key: "changed"); return false }
    }
    /// Looks whether files were changed by others. A server that does not answer holds up only its own text.
    func look() {
        let keeper = desk.keeper
        for d in docs where !d.isLooking && !d.isSaving {
            guard let f = d.file else { continue }
            let known = d.mark, stamp = d.stamp
            d.isLooking = true
            Task {
                enum News: Sendable { case none, missing, same(Mark), other(Mark) }
                let news = await apart { () -> News in
                    guard let m = Mark(f) else { return .missing }
                    if m == known { return .none }
                    guard let stamp else { return .same(m) }
                    // What cannot be read now is looked at again next time
                    guard let isSame = try? keeper.isUnchanged(f, stamp) else { return .none }
                    return isSame ? .same(m) : .other(m)
                }
                d.isLooking = false
                // Saved or read again meanwhile: then this is old
                guard !d.isGone, !d.isSaving, d.file == f, d.stamp == stamp else { return }
                switch news {
                case .none: break
                case .same(let m): d.mark = m; if d.isStale { d.isStale = false; d.close("changed") }
                case .other(let m): d.mark = m; askAboutChange(d)
                case .missing:
                    d.mark = nil
                    guard !d.isStale else { break }
                    d.isStale = true
                    d.say("The file is not there any more", "“\(d.title)” was moved or deleted. Your text is still here. Save it to make the file again.", kind: .warning, key: "changed")
                }
            }
        }
    }

    // MARK: Folder

    private(set) var folder: Folder?
    private(set) var folderURL: URL?
    var closed: Set<String> = []
    private(set) var isReadingFolder = false
    @ObservationIgnored private var folderJob = 0
    @ObservationIgnored private var readFolder: URL?
    func openFolder(_ u: URL) {
        folderURL = u; folder = nil; closed = []; found = nil
        set { $0.folder = u.path; $0.side = .files; $0.showsSide = true }
        refreshFolder()
        docs.forEach { $0.page.lookAgain() }
    }
    /// At the start of the app: without changing what is shown.
    func openFolderAgain(_ u: URL) { folderURL = u; refreshFolder() }
    func closeFolder() { folderURL = nil; folder = nil; found = nil; folderJob += 1; isReadingFolder = false; set { $0.folder = nil }; docs.forEach { $0.page.lookAgain() } }
    func refreshFolder() {
        // A server that does not answer is not asked again and again
        guard let u = folderURL, !isReadingFolder || readFolder != u else { return }
        readFolder = u
        folderJob += 1
        let job = folderJob
        isReadingFolder = true
        Task {
            let f = await apart { () -> Folder? in (try? u.checkResourceIsReachable()) == true ? Folder.read(u) : nil }
            guard job == folderJob else { return }
            isReadingFolder = false
            if f != folder { folder = f }
        }
    }
    /// What is shown when some folders are closed.
    var rows: [Folder.Item] {
        guard let folder else { return [] }
        guard !closed.isEmpty else { return folder.items }
        var out: [Folder.Item] = [], hidden: Int?
        for i in folder.items {
            if let h = hidden { if i.level > h { continue }; hidden = nil }
            out.append(i)
            if i.isFolder, closed.contains(i.id) { hidden = i.level }
        }
        return out
    }

    // MARK: Search in the folder

    var searchWords = "" { didSet { if searchWords != oldValue { searchSoon() } } }
    private(set) var found: Finder.Search?
    private(set) var isSearching = false
    @ObservationIgnored private var searchJob = Stopper()
    final class Stopper: @unchecked Sendable { private let lock = NSLock(); private var stopped = false; var isStopped: Bool { lock.withLock { stopped } }; func stop() { lock.withLock { stopped = true } } }
    private func searchSoon() {
        searchJob.stop()
        let s = Stopper()
        searchJob = s
        Task { try? await Task.sleep(for: .milliseconds(250)); if !s.isStopped { await search(s) } }
    }
    private func search(_ s: Stopper) async {
        let w = searchWords.trimmingCharacters(in: .whitespaces)
        guard !w.isEmpty, let folder else { found = nil; isSearching = false; return }
        isSearching = true
        let files = folder.items.filter { !$0.isFolder }.map(\.url)
        let r = await apart { try? Finder(w).search(files) { s.isStopped } }
        guard !s.isStopped else { return }
        isSearching = false
        found = r
    }
    func show(_ h: Finder.Hit) async {
        await open([h.url])
        guard let d = current, d.file == h.url else { return }
        if desk.kept.mode == .page { set { $0.mode = .both } }
        // The text may be another one by now
        let r = h.place.clamped(to: 0..<d.storage.length), w = d.text.substring(with: NSRange(r))
        d.editor.showPlace(w.lowercased() == searchWords.trimmingCharacters(in: .whitespaces).lowercased() ? r : r.lowerBound..<r.lowerBound)
        window?.makeFirstResponder(d.editor)
    }

    // MARK: Scrolling along

    /// The side the user moved last leads; the other one follows.
    @ObservationIgnored var pageLeads = false
    func editorScrolled(_ d: Doc) {
        guard !pageLeads, desk.kept.mode == .both, d === current, !d.isBehind, !d.page.isMaking, d.storage.length > 0 else { return }
        let e = d.editor, y = e.visibleRect.minY, bottom = e.frame.height - e.visibleRect.height
        d.page.isLed = true
        defer { d.page.isLed = false }
        if y <= 1 { d.page.scroll(to: 0); return }
        if bottom > 0, y >= bottom - 1 { d.page.scroll(to: .greatestFiniteMagnitude); return }
        let at = e.place(atY: y + 4)
        guard let n = d.paper.index(at: at) else { return }
        let r = d.paper.range(n), a = e.rect(of: r.lowerBound).minY, b = max(e.rect(of: max(r.lowerBound, r.upperBound - 1)).maxY, a + 1)
        guard let s = d.page.span(n) else { return }
        d.page.scroll(to: s.top + s.height * min(max((y + 4 - a) / (b - a), 0), 1) - 4)
    }
    func pageScrolled(_ d: Doc) {
        guard pageLeads, desk.kept.mode == .both, d === current, !d.isBehind, !d.page.isMaking, d.storage.length > 0 else { return }
        let y = d.page.visibleRect.minY, e = d.editor, bottom = d.page.frame.height - d.page.visibleRect.height
        e.isLed = true
        defer { e.isLed = false }
        if y <= 1 { e.scroll(to: 0); return }
        if bottom > 0, y >= bottom - 1 { e.scroll(to: .greatestFiniteMagnitude); return }
        guard let (n, f) = d.page.block(atY: y + 4), n < d.paper.tops.count else { return }
        let r = d.paper.range(n), a = e.rect(of: r.lowerBound).minY, b = e.rect(of: max(r.lowerBound, r.upperBound - 1)).maxY
        e.scroll(to: a + (b - a) * f - 4)
    }
    func go(to h: Paper.Mention, in d: Doc) {
        pageLeads = false
        if desk.kept.mode != .page { d.editor.showPlace(h.place..<h.place, atTop: true); window?.makeFirstResponder(d.editor) } else if let n = d.paper.index(at: h.place), let s = d.page.span(n) { d.page.scroll(to: s.top - 20) }
        if desk.kept.mode == .both { editorScrolled(d) }
    }

    // MARK: Links

    func follow(_ address: String, from d: Doc) {
        switch Links.goal(address, from: d.file) {
        case .heading(let s): jump(s, d)
        case .web(let u, let shown): sheet = .web(u, shown)
        case .refused(let why): d.say("This link is not followed", why, key: "link")
        case .file(let u, let heading):
            Task {
                enum What: Sendable { case text, other, missing }
                let what = await apart { () -> What in
                    guard let v = try? u.resourceValues(forKeys: [.isRegularFileKey]) else { return .missing }
                    return v.isRegularFile == true && Folder.endings.contains(u.pathExtension.lowercased()) ? .text : .other
                }
                switch what {
                case .missing: d.say("There is no such file", u.path(percentEncoded: false), key: "link")
                case .other: sheet = .outside(u)
                case .text:
                    await open([u])
                    if let heading, let c = await owner(of: u), c === current { await c.page.caughtUp(); jump(heading, c) }
                }
            }
        }
    }
    private func jump(_ slug: String, _ d: Doc) {
        if let h = d.paper.headings.first(where: { $0.slug == slug }) ?? d.paper.headings.first(where: { $0.slug == slug.lowercased() }) { go(to: h, in: d) } else { d.say("There is no such heading", "“\(slug.prefix(200))” is not in this text.", key: "link") }
    }

    // MARK: The page

    func rules(_ d: Doc) -> Pictures.Rules { Pictures.Rules(file: d.file, folder: folderURL, allowed: Set(desk.kept.pictures)) }
    func allowPicture(_ address: String, _ d: Doc) {
        let rules = rules(d)
        Task {
            guard case .outside(let u) = await apart({ Pictures.place(address, rules) }) else { return }
            set { $0.pictures = Array(([u.path] + $0.pictures.filter { $0 != u.path }).prefix(2_000)) }
            docs.forEach { $0.page.lookAgain() }
        }
    }
    func tick(_ d: Doc, _ place: Int) {
        guard d.why == nil, !d.isBehind else { return }
        d.editor.apply(Writing.tick(d.text, at: place, select: d.editor.selectedRange().swift), "Tick")
    }

    /// Pictures and files dropped on the text.
    func take(_ b: NSPasteboard, at r: Range<Int>, in d: Doc) -> Bool {
        let files = (b.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? [], isPicture = { (u: URL) in UTType(filenameExtension: u.pathExtension)?.conforms(to: .image) == true }
        let texts = files.filter { !isPicture($0) }
        if !texts.isEmpty { Task { await open(texts) } }
        return takePictures(from: b, at: r, in: d) || !texts.isEmpty
    }
    func takePictures(from b: NSPasteboard, at r: Range<Int>, in d: Doc) -> Bool {
        let files = ((b.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []).filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }
        guard d.why == nil else { return false }
        if !files.isEmpty { Task { await insert(files, at: r, in: d) }; return true }
        guard b.availableType(from: [.string, .fileURL]) == nil, let t = b.availableType(from: [.png, .tiff]), let data = b.data(forType: t), let png = t == .png ? data : NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) else { return false }
        Task { await insert(png, at: r, in: d) }
        return true
    }
    /// Copies the pictures beside the text, or links them where they are, as the user chose.
    func insert(_ files: [URL], at r: Range<Int>, in d: Doc) async {
        let copies = desk.kept.copiesPictures
        guard let f = d.file else { d.say("Save this text first", "Then it is clear where its pictures belong.", key: "picture"); return }
        let home = f.deletingLastPathComponent(), revision = d.revision
        do {
            let paths = try await apart { () -> [String] in
                try files.map { u in
                    if let p = Self.path(u, from: home), !p.hasPrefix("../") || !copies { return p }
                    guard copies else { return u.standardizedFileURL.path }
                    guard (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { throw Trouble.refused("“\(u.lastPathComponent)” is not a file.") }
                    let to = Self.free(home.appendingPathComponent(u.lastPathComponent))
                    do { try FileManager.default.copyItem(at: u, to: to) } catch { throw Trouble.refused(error.localizedDescription) }
                    return to.lastPathComponent
                }
            }
            put(paths, at: r, revision, in: d)
        } catch { d.say("The picture was not put in", words(error), kind: .warning, key: "picture") }
    }
    private func insert(_ png: Data, at r: Range<Int>, in d: Doc) async {
        guard let f = d.file else { d.say("Save this text first", "Then it is clear where its pictures belong.", key: "picture"); return }
        let home = f.deletingLastPathComponent(), revision = d.revision, keeper = Keeper()
        do {
            let name = try await apart { () -> String in
                let to = Self.free(home.appendingPathComponent("Picture.png"))
                // A name that is free, so nothing goes to the Trash
                _ = try keeper.save(png, to: to, before: .replace)
                return to.lastPathComponent
            }
            put([name], at: r, revision, in: d)
        } catch { d.say("The picture was not put in", words(error), kind: .warning, key: "picture") }
    }
    private func put(_ paths: [String], at r: Range<Int>, _ revision: Int, in d: Doc) {
        guard !d.isGone else { return }
        // Written on meanwhile: at the caret then
        let r = d.revision == revision ? r : d.editor.selectedRange().swift, s = paths.map { Writing.picture($0, words: (($0 as NSString).lastPathComponent as NSString).deletingPathExtension) }.joined(separator: d.lineEnd.rawValue + d.lineEnd.rawValue), n = r.lowerBound + s.utf16.count
        d.editor.apply(Edit(r, s, select: n..<n), "Picture")
        d.page.lookAgain()
        refreshFolder()
    }
    nonisolated static func free(_ u: URL) -> URL {
        var to = u, n = 2
        let name = u.deletingPathExtension().lastPathComponent, end = u.pathExtension
        while (try? FileManager.default.attributesOfItem(atPath: to.path)) != nil { to = u.deletingLastPathComponent().appendingPathComponent("\(name) \(n)" + (end.isEmpty ? "" : ".\(end)")); n += 1 }
        return to
    }
    /// The way from a folder to a file. nil when they share nothing.
    nonisolated static func path(_ u: URL, from home: URL) -> String? {
        let a = u.standardizedFileURL.pathComponents, b = home.standardizedFileURL.pathComponents
        var n = 0
        while n < min(a.count - 1, b.count), a[n] == b[n] { n += 1 }
        guard n > 1 else { return nil }
        return (Array(repeating: "..", count: b.count - n) + a[n...]).joined(separator: "/")
    }

    // MARK: Exports

    /// Makes the file on a thread of its own. The page style and choices are the user's.
    func made(_ kind: Kind, _ d: Doc) async throws -> Data {
        d.editor.finish()
        await d.caughtUp()
        guard !d.isGone else { throw Trouble.refused("The tab was closed.") }
        let text = d.all, paper = d.paper, k = desk.kept, style = desk.style, rules = rules(d)
        let title = PageWriter.title(text, paper, else: d.file?.deletingPathExtension().lastPathComponent ?? d.title)
        return try await apart {
            let budget = Pictures.Budget()
            var files: [String: Pictures.File] = [:]
            func file(_ a: String) -> Pictures.File? {
                if let f = files[a] { return f }
                guard case .file(let u) = Pictures.place(a, rules), let f = try? Pictures.export(u), (try? budget.take(f.data.count)) != nil else { return nil }
                files[a] = f
                return f
            }
            switch kind {
            case .html:
                var o = PageWriter.Options()
                o.usesHTML = k.usesHTML; o.loadsWeb = k.loadsWeb
                return Data(PageWriter.write(text, paper, style, title: title, o, picture: file).utf8)
            case .word: return try WordWriter.write(text, paper, style, title: title, picture: file)
            case .pdf:
                var r = Render.Options(), o = Pager.Options()
                r.style = style; o.sheet = Pager.Sheet(rawValue: k.sheet) ?? .usual; o.hasNumbers = k.hasNumbers; o.title = title
                var known: [String: PictureState] = [:]
                return try Pager.pdf(text, paper, r, o) { a in
                    if let s = known[a] { return s }
                    let s: PictureState
                    switch Pictures.place(a, rules) { case .web: s = .web; case .outside: s = .outside; case .nowhere: s = .failed(""); case .file(let u): if let p = try? Pictures.load(u, most: 2_400), (try? budget.take(p.bytes)) != nil { s = .ready(p) } else { s = .failed("") } }
                    known[a] = s
                    return s
                }
            }
        }
    }
    func export(_ kind: Kind, _ d: Doc) async {
        sheet = nil
        let p = NSSavePanel()
        p.nameFieldStringValue = (d.file?.deletingPathExtension().lastPathComponent ?? (Self.name(d) as NSString).deletingPathExtension) + "." + kind.ending
        p.directoryURL = d.file?.deletingLastPathComponent()
        p.allowedContentTypes = [UTType(filenameExtension: kind.ending) ?? .data]; p.isExtensionHidden = false
        // The sheet before must be gone first
        while window?.attachedSheet != nil { try? await Task.sleep(for: .milliseconds(50)) }
        guard let window, await p.beginSheetModal(for: window) == .OK, let u = p.url else { return }
        await export(kind, d, to: u)
    }
    @discardableResult func export(_ kind: Kind, _ d: Doc, to u: URL) async -> Bool {
        if await owner(of: u) != nil { d.say("Not exported", "This file is open here. Choose another name.", kind: .warning, key: "export"); return false }
        busy = "Making the \(kind.title)…"
        defer { busy = nil }
        do {
            let data = try await made(kind, d), keeper = desk.keeper
            _ = try await apart { try keeper.save(data, to: u, before: .replace) }
            d.say("Exported", "“\(u.lastPathComponent)” is ready.", key: "export", actions: [.init(title: "Show in Finder") { [desk] in desk.showInFinder(u) }])
            return true
        } catch { d.say("Not exported", words(error), kind: .warning, key: "export"); return false }
    }
    func print(_ d: Doc) async {
        busy = "Making the pages…"
        defer { busy = nil }
        do {
            guard let window, let p = PDFDocument(data: try await made(.pdf, d)), let o = p.printOperation(for: .shared, scalingMode: .pageScaleToFit, autoRotate: true) else { return }
            o.jobTitle = d.title
            o.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } catch { d.say("Not printed", words(error), kind: .warning, key: "export") }
    }
    /// The whole text, or what is selected in it, as formatted text.
    func copyFormatted(_ d: Doc) async {
        d.editor.finish()
        await d.caughtUp()
        guard !d.isGone else { return }
        let r = d.editor.selectedRange(), text = r.length > 0 ? d.units(r.swift) : d.all, whole = d.paper.references, style = desk.style, rules = rules(d)
        let made = await apart { () -> Handed<(NSAttributedString, String)> in
            let p = Paper(text, knowing: whole), budget = Pictures.Budget()
            var o = Render.Options()
            o.style = style; o.isPlain = true
            var q = Render(text, p, o) { a in if case .file(let u) = Pictures.place(a, rules), let x = try? Pictures.load(u, most: 1_200), (try? budget.take(x.bytes)) != nil { .ready(x) } else { .web } }
            var h = HTMLWriter.Options()
            h.isRich = false
            return Handed((q.all(), "<meta charset=\"utf-8\">" + HTMLWriter.write(text, p, h)))
        }.it
        Clipboard.put(made.0, html: made.1, on: desk.board)
        d.say("Copied", "The formatted text is on the clipboard.", key: "copied")
    }

    // MARK: Finding

    struct Find: Equatable { var isOpen = false, words = "", with = "", isPattern = false, minds = false, isWhole = false, places: [Range<Int>] = [], now: Int?, note = "" }
    var find = Find()
    @ObservationIgnored private var findJob = 0
    var finder: Finder { Finder(find.words, isPattern: find.isPattern, minds: find.minds, isWhole: find.isWhole) }
    func openFind() {
        guard let d = current else { return }
        if desk.kept.mode == .page { set { $0.mode = .both } }
        let r = d.editor.selectedRange()
        if r.length > 0, r.length < 200 { let s = d.text.substring(with: r); if !s.contains(where: \.isNewline) { find.words = s } }
        find.isOpen = true
        findNow()
    }
    func closeFind() { find.isOpen = false; find.places = []; find.now = nil; findJob += 1; docs.forEach { $0.editor.clearFound() }; if let d = current { window?.makeFirstResponder(d.editor) } }
    func findSoon() { findJob += 1; let j = findJob; find.places = []; find.now = nil; Task { try? await Task.sleep(for: .milliseconds(200)); if j == findJob { findNow() } } }
    func findNow() { Task { await findAll() } }
    func findAll() async {
        guard let d = current else { return }
        findJob += 1
        let j = findJob, f = finder, r = d.revision
        guard !f.words.isEmpty else { find.places = []; find.now = nil; find.note = ""; d.editor.clearFound(); return }
        let text = d.all
        do {
            let x = try await apart { try f.find(String(decoding: text, as: UTF16.self)) }
            guard j == findJob, d === current, d.revision == r, find.isOpen else { return }
            find.places = x.places
            let at = d.editor.selectedRange().location
            find.now = x.places.isEmpty ? nil : x.places.firstIndex { $0.lowerBound >= at } ?? 0
            find.note = x.isLate ? "stopped, the pattern takes too long" : x.isCut ? "more than \(x.places.count)" : x.places.isEmpty ? "nothing found" : ""
            d.editor.show(find.places, now: find.now.map { find.places[$0] })
        } catch { guard j == findJob else { return }; find.places = []; find.now = nil; find.note = words(error); d.editor.clearFound() }
    }
    func findStep(_ by: Int) async {
        guard let d = current else { return }
        if !find.isOpen { openFind() }
        if find.places.isEmpty { await findAll() }
        guard !find.places.isEmpty else { return }
        let r = d.editor.selectedRange().swift
        // From where the caret is
        let n = by > 0 ? find.places.firstIndex { $0.lowerBound >= r.upperBound && $0 != r } ?? 0 : find.places.lastIndex { $0.upperBound <= r.lowerBound } ?? find.places.count - 1
        find.now = n
        d.editor.show(find.places, now: find.places[n])
        d.editor.showPlace(find.places[n])
    }
    func replaceOne() async {
        guard let d = current, d.why == nil else { return }
        if find.places.isEmpty { await findAll() }
        guard let n = find.now, n < find.places.count else { return }
        let p = find.places[n]
        // First show what would be replaced
        guard d.editor.selectedRange().swift == p else { d.editor.showPlace(p); return }
        do {
            // Looks around count, but not more than the lines near by
            let a = max(0, p.lowerBound - 2_000), b = min(d.storage.length, p.upperBound + 2_000), near = d.text.rangeOfComposedCharacterSequences(for: NSRange(a..<b)), s = d.text.substring(with: near)
            let new = finder.replacement(find.with, for: p.lowerBound - near.location..<p.upperBound - near.location, in: s, try finder.expression()), end = p.lowerBound + new.utf16.count
            d.editor.apply(Edit(p, new, select: end..<end), "Replace")
            await findAll()
            if let n = find.now, n < find.places.count { d.editor.showPlace(find.places[n]) }
        } catch { find.note = words(error) }
    }
    func replaceAll() async {
        guard let d = current, d.why == nil else { return }
        d.editor.finish()
        let f = finder, with = find.with, text = d.all, r = d.revision
        do {
            let (e, n, late) = try await apart { () -> (Edit?, Int, Bool) in
                let s = String(decoding: text, as: UTF16.self), x = try f.find(s, most: 1_000_000)
                return (try f.replaceAll(x, with: with, in: s), x.places.count, x.isLate || x.isCut)
            }
            guard d.revision == r, let e else { find.note = e == nil ? "nothing found" : "the text was changed meanwhile"; return }
            if late { find.note = "not replaced, the pattern takes too long"; return }
            d.editor.apply(e, "Replace All")
            await findAll()
            find.note = n == 1 ? "one place replaced" : "\(n) places replaced"
        } catch { find.note = words(error) }
    }
}
