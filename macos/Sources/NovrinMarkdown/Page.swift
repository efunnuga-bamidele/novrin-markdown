import AppKit
import MarkdownCore

/// The page beside the text: only for reading. Made anew part by part as the text changes.
@MainActor final class Page: NSTextView, NSTextViewDelegate {
    private let doc: Doc
    let scroll = NSScrollView()
    private var own = NSTextStorage()
    private let layout = PageLayout()
    /// What is shown, block by block, and how long each is.
    private var shown: [Top] = []
    private var lengths: [Int] = []
    /// Where each block began in the text when it was made: marks in it are counted from there.
    private var origins: [Int] = []
    private var budget = Pictures.Budget()
    private var notesLength = 0
    private var generation = -1
    private var hasNotes = false
    /// A long page is being made on another thread.
    private var making: Task<Void, Never>?
    private(set) var isMaking = false
    // Pictures
    private var pictures: [String: PictureState] = [:]
    private var askers: [ObjectIdentifier: Set<String>] = [:]
    private var loading: Task<Void, Never>?
    private var isGone = false
    var isLed = false
    /// Not shown at all: then it is not made either.
    var isHiddenNow = false { didSet { if oldValue, !isHiddenNow { follow() } } }

    init(_ doc: Doc) {
        self.doc = doc
        let c = NSTextContainer(size: NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude))
        c.widthTracksTextView = true
        c.lineFragmentPadding = 0
        layout.allowsNonContiguousLayout = true
        layout.backgroundLayoutEnabled = false
        layout.addTextContainer(c)
        own.addLayoutManager(layout)
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 400), textContainer: c)
        delegate = self
        isEditable = false; isSelectable = true; isRichText = true; usesFontPanel = false; usesRuler = false
        isAutomaticLinkDetectionEnabled = false; isAutomaticDataDetectionEnabled = false; isContinuousSpellCheckingEnabled = false
        if #available(macOS 15.1, *) { writingToolsBehavior = .none }
        isVerticallyResizable = true; autoresizingMask = [.width]
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        setAccessibilityLabel("Preview")
        scroll.documentView = self
        scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.scrollerStyle = .overlay
        scroll.contentView.postsBoundsChangedNotifications = true
        scroll.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        NotificationCenter.default.addObserver(self, selector: #selector(resized), name: NSView.frameDidChangeNotification, object: scroll)
        NotificationCenter.default.addObserver(self, selector: #selector(leads), name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        restyle()
    }
    @objc private func leads() { doc.model?.pageLeads = true }
    override func keyDown(with event: NSEvent) { leads(); super.keyDown(with: event) }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    var string_: NSString { own.mutableString }
    func gone() { isGone = true; making?.cancel(); loading?.cancel() }

    private var options: Render.Options {
        var o = Render.Options()
        o.style = doc.desk.style; o.isDark = doc.model?.isDark ?? false; o.zoom = doc.desk.kept.zoom
        return o
    }
    func restyle() {
        let isDark = doc.model?.isDark ?? false, back = NSColor(ink: doc.desk.style.ink(isDark).paper)
        appearance = NSAppearance(named: isDark ? .darkAqua : .aqua); scroll.appearance = appearance
        backgroundColor = back; scroll.backgroundColor = back; scroll.drawsBackground = true
        selectedTextAttributes = [.backgroundColor: NSColor(ink: doc.desk.style.ink(isDark).accent).withAlphaComponent(isDark ? 0.35 : 0.22)]
        generation = -1
        resized()
        follow()
    }
    @objc private func resized() {
        let w = scroll.contentSize.width, h = scroll.contentSize.height, s = doc.desk.style, side = max(28, ((w - s.measure * s.size * doc.desk.kept.zoom) / 2).rounded())
        if textContainerInset != NSSize(width: side, height: 32) { textContainerInset = NSSize(width: side, height: 32) }
        if frame.width != w { setFrameSize(NSSize(width: w, height: max(frame.height, h))) }
        minSize = NSSize(width: 0, height: h)
    }

    // MARK: Following the text

    @objc private func scrolled() { if !isLed { doc.model?.pageScrolled(doc) } }

    /// Brings the page to what the document is now.
    func follow() {
        guard !isGone, !isHiddenNow, !doc.isBehind, !isMaking else { return }
        let paper = doc.paper, new = paper.tops, isNew = generation != doc.generation
        var a = 0, b = 0
        if !isNew {
            let most = min(shown.count, new.count)
            while a < most, shown[a] === new[a] { a += 1 }
            while b < most - a, shown[shown.count - 1 - b] === new[new.count - 1 - b] { b += 1 }
        }
        let old = a..<shown.count - b, now = a..<new.count - b
        let from = now.isEmpty ? 0 : paper.starts[now.lowerBound], to = now.isEmpty ? 0 : paper.range(now.upperBound - 1).upperBound
        // The numbers of notes may be others now
        let touchesNotes = shown[old].contains(where: \.hasNotes) || new[now].contains(where: \.hasNotes)
        if touchesNotes, !isNew, !paper.notes.isEmpty, a > 0 || b > 0 { generation = -1; follow(); return }
        if to - from > 60_000 { make(); return }
        generation = doc.generation
        guard !old.isEmpty || !now.isEmpty || hasNotes || !paper.notes.isEmpty else { return }
        let pics = Asked(pictures)
        let text = doc.units(from..<to)
        var r = Render(text, paper, options, picture: pics.state)
        let s = NSMutableAttributedString()
        var l: [Int] = []
        l.reserveCapacity(now.count)
        for n in now { pics.now = []; let t = r.top(n, offset: from); s.append(t); l.append(t.length); note(new[n], pics.now) }
        let at = lengths[..<a].reduce(0, +), gone = lengths[old].reduce(0, +)
        own.beginEditing()
        if (hasNotes || !paper.notes.isEmpty) && (touchesNotes || isNew || notesLength < 20_000) {
            // Notes are few: all of them again. When they are many, only if they are concerned.
            notesRevision = doc.revision
            var q = Render(doc.all, paper, options, picture: pics.state)
            pics.now = []
            let t = q.notes()
            own.replaceCharacters(in: NSRange(location: own.length - notesLength, length: notesLength), with: t)
            notesLength = t.length; hasNotes = t.length > 0; notePictures = pics.now
        }
        own.replaceCharacters(in: NSRange(location: at, length: gone), with: s)
        own.endEditing()
        lengths.replaceSubrange(old, with: l)
        origins.replaceSubrange(old, with: paper.starts[now])
        shown.replaceSubrange(old, with: new[now])
        if askers.count > 4_000 { let there = Set(shown.map(ObjectIdentifier.init)); askers = askers.filter { there.contains($0.key) } }
        load(pics.unknown)
    }
    private var notePictures: Set<String> = []
    /// Marks in notes are places in the text of this revision.
    private var notesRevision = 0
    private func note(_ t: Top, _ s: Set<String>) { if !s.isEmpty { askers[ObjectIdentifier(t)] = s } }

    /// Notes which pictures are asked for while a part is made.
    private final class Asked {
        let known: [String: PictureState]
        var now: Set<String> = [], unknown: Set<String> = []
        init(_ k: [String: PictureState]) { known = k }
        func state(_ a: String) -> PictureState {
            now.insert(a)
            if let s = known[a] { return s }
            if Links.isWeb(a) { return .web }
            unknown.insert(a)
            return .loading
        }
    }

    /// The whole page on a thread of its own. Until then the old one stays.
    private func make() {
        isMaking = true
        making = Task {
            // Taking over a long page can be felt, so it waits for a moment without typing
            while !shown.isEmpty, !Task.isCancelled { let r = doc.revision; try? await Task.sleep(for: .milliseconds(500)); if r == doc.revision, !doc.isBehind { break } }
            guard !Task.isCancelled, !isGone else { return }
            let text = doc.all, paper = doc.paper, options = options, known = pictures, g = doc.generation, revision = doc.revision
            let m = await apart { () -> Handed<(NSTextStorage, [Int], [(Int, Set<String>)], Int, Set<String>, Set<String>)> in
                let pics = Asked(known)
                var r = Render(text, paper, options, picture: pics.state), l: [Int] = [], asked: [(Int, Set<String>)] = []
                let s = NSTextStorage()
                s.beginEditing()
                for n in paper.tops.indices {
                    autoreleasepool { pics.now = []; let t = r.top(n); s.append(t); l.append(t.length); if !pics.now.isEmpty { asked.append((n, pics.now)) } }
                }
                pics.now = []
                let t = r.notes()
                s.append(t)
                s.endEditing()
                return Handed((s, l, asked, t.length, pics.now, pics.unknown))
            }.it
            isMaking = false
            guard !Task.isCancelled, !isGone else { return }
            // Handed over whole: copied piece by piece, a long page would hold up the window for seconds
            setSelectedRange(NSRange(location: 0, length: 0))
            own = m.0
            layout.replaceTextStorage(own)
            shown = paper.tops; lengths = m.1; origins = paper.starts; notesLength = m.3; hasNotes = m.3 > 0; notesRevision = revision; notePictures = m.4; generation = g
            askers = [:]
            for (n, s) in m.2 { note(paper.tops[n], s) }
            load(m.5)
            follow()
            doc.model?.editorScrolled(doc)
        }
    }
    /// For tests and exports.
    func caughtUp() async { await doc.caughtUp(); while isMaking || loading != nil { await making?.value; await loading?.value; await Task.yield() } }

    // MARK: Pictures

    private func load(_ all: Set<String>) {
        guard !all.isEmpty else { return }
        for a in all { pictures[a] = .loading }
        let rules = doc.model?.rules(doc) ?? Pictures.Rules(file: nil, folder: nil), before = loading, budget = budget
        loading = Task {
            await before?.value
            for a in all {
                let s = await apart { () -> PictureState in
                    switch Pictures.place(a, rules) {
                    case .web: return .web
                    case .nowhere: return .failed("not a file on this Mac")
                    case .outside: return .outside
                    case .file(let u): do { let p = try Pictures.load(u); try budget.take(p.bytes); return .ready(p) } catch { return .failed(words(error)) }
                    }
                }
                guard !isGone, !Task.isCancelled else { return }
                pictures[a] = s
            }
            if all.isSubset(of: pictures.keys) { loading = nil }
            again(all)
        }
    }
    /// The parts with these pictures are made again.
    private func again(_ all: Set<String>) {
        guard !isMaking, !doc.isBehind else { return }
        follow()
        let paper = doc.paper
        guard !isMaking, shown.count == paper.tops.count else { return }
        let hits = shown.indices.filter { n in askers[ObjectIdentifier(shown[n])].map { !$0.isDisjoint(with: all) } == true }
        guard !hits.isEmpty || !notePictures.isDisjoint(with: all) else { return }
        if hits.count > 200 || !notePictures.isDisjoint(with: all) { generation = -1; follow(); return }
        let pics = Asked(pictures)
        own.beginEditing()
        for n in hits.reversed() {
            let r = paper.range(n)
            var q = Render(doc.units(r), paper, options, picture: pics.state)
            let t = q.top(n, offset: r.lowerBound)
            own.replaceCharacters(in: NSRange(location: lengths[..<n].reduce(0, +), length: lengths[n]), with: t)
            lengths[n] = t.length; origins[n] = r.lowerBound
        }
        own.endEditing()
    }
    /// The rules changed, or the user wants to see them: pictures that were not there are looked for again.
    func lookAgain() {
        pictures = [:]
        budget = Pictures.Budget()
        generation = -1
        follow()
    }

    // MARK: Places

    /// Where a block begins and how high it is.
    func span(_ n: Int) -> (top: Double, height: Double)? {
        guard n < lengths.count, let c = textContainer else { return nil }
        let at = lengths[..<n].reduce(0, +), r = NSRange(location: at, length: lengths[n])
        guard r.length > 0 else {
            // Shows nothing: where the next one begins
            return at < own.length ? (layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: at), effectiveRange: nil).minY + textContainerOrigin.y, 0) : nil
        }
        let q = layout.boundingRect(forGlyphRange: layout.glyphRange(forCharacterRange: r, actualCharacterRange: nil), in: c)
        return (q.minY + textContainerOrigin.y, q.height)
    }
    /// Which block is at a height of the view, and how far down in it.
    func block(atY y: Double) -> (Int, Double)? {
        guard own.length > 0, let c = textContainer else { return nil }
        let k = layout.characterIndexForGlyph(at: layout.glyphIndex(for: NSPoint(x: 2, y: max(0, y - textContainerOrigin.y)), in: c))
        var at = 0
        for (n, l) in lengths.enumerated() { if k < at + l, l > 0 { guard let s = span(n) else { return nil }; return (n, s.height > 0 ? min(max((y - s.top) / s.height, 0), 1) : 0) }; at += l }
        return nil
    }
    /// macOS scrolls to the cursor when the width changes. A text that stands at its top stays there.
    override func setFrameSize(_ new: NSSize) {
        let isAtTop = new.width != frame.width && scroll.contentView.bounds.minY <= 1
        super.setFrameSize(new)
        if isAtTop, scroll.contentView.bounds.minY > 0 { scroll(to: 0) }
    }
    func scroll(to y: Double) {
        let most = max(0, frame.height - scroll.contentView.bounds.height)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: min(max(0, y), most)))
        scroll.reflectScrolledClipView(scroll.contentView)
    }
    /// Shows the place of a mark: a note or its mention.
    private func show(_ key: NSAttributedString.Key, _ value: Int) {
        leads()
        var place: NSRange?
        own.enumerateAttribute(key, in: NSRange(location: 0, length: own.length)) { v, r, stop in if v as? Int == value { place = r; stop.pointee = true } }
        guard let place, let c = textContainer else { return }
        let q = layout.boundingRect(forGlyphRange: layout.glyphRange(forCharacterRange: place, actualCharacterRange: nil), in: c)
        scroll(to: q.minY + textContainerOrigin.y - scroll.contentSize.height * 0.3)
        showFindIndicator(for: place)
    }

    // MARK: Clicks

    /// What is under a point: a link, a task, a picture.
    private func key(at p: NSPoint) -> (Int, [NSAttributedString.Key: Any])? {
        guard own.length > 0, let c = textContainer else { return nil }
        let q = NSPoint(x: p.x - textContainerOrigin.x, y: p.y - textContainerOrigin.y), g = layout.glyphIndex(for: q, in: c)
        guard layout.boundingRect(forGlyphRange: NSRange(location: g, length: 1), in: c).insetBy(dx: -2, dy: -2).contains(q) else { return nil }
        let k = layout.characterIndexForGlyph(at: g)
        return k < own.length ? (k, own.attributes(at: k, effectiveRange: nil)) : nil
    }
    private var pressed: NSPoint?
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let (k, a) = key(at: p), event.clickCount == 1, act(a, at: k) { return }
        super.mouseDown(with: event)
    }
    @discardableResult func act(_ a: [NSAttributedString.Key: Any], at place: Int) -> Bool {
        if let t = a[.task] as? Int {
            // Text above it may have been written since, and what is shown may be older than the text
            guard !doc.isBehind, !isMaking, shown.count == doc.paper.tops.count else { return true }
            var n = 0, at = 0
            while n < lengths.count, place >= at + lengths[n] { at += lengths[n]; n += 1 }
            guard n < shown.count else {
                // Many notes are not made again with each change. Then first this, and the next click counts.
                if notesRevision == doc.revision { doc.model?.tick(doc, t) } else { generation = -1; follow() }
                return true
            }
            guard shown[n] === doc.paper.tops[n] else { return true }
            doc.model?.tick(doc, t - origins[n] + doc.paper.starts[n])
            return true
        }
        if let s = a[.show] as? String { doc.model?.allowPicture(s, doc); return true }
        guard let l = a[.address] as? String else { return false }
        if l.hasPrefix("novrin-note:"), let n = Int(l.dropFirst(12)) { show(.note, n) } else if l.hasPrefix("novrin-mention:"), let n = Int(l.dropFirst(15)) { show(.mention, n) } else { doc.model?.follow(l, from: doc) }
        return true
    }
    override func resetCursorRects() { super.resetCursorRects() }
    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        if let (_, a) = key(at: convert(event.locationInWindow, from: nil)), a[.address] != nil || a[.task] != nil || a[.show] != nil { NSCursor.pointingHand.set() }
    }
    /// A ticked task is taken back in the text.
    func undoManager(for view: NSTextView) -> UndoManager? { doc.undo }
    override func copy(_ sender: Any?) {
        let r = selectedRange()
        guard r.length > 0 else { return }
        Clipboard.put(own.attributedSubstring(from: r), html: nil, on: doc.desk.board)
    }
    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }
    func attributes(at n: Int) -> [NSAttributedString.Key: Any] { own.attributes(at: n, effectiveRange: nil) }
    /// For VoiceOver and the self-test: every link and box, one after the other.
    func things() -> [(NSRange, [NSAttributedString.Key: Any])] {
        var out: [(NSRange, [NSAttributedString.Key: Any])] = []
        own.enumerateAttributes(in: NSRange(location: 0, length: own.length)) { a, r, _ in if a[.address] != nil || a[.task] != nil || a[.show] != nil { out.append((r, a)) } }
        return out
    }
    /// Links and tasks can also be used without a mouse.
    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        let s = selectedRange()
        guard own.length > 0 else { return nil }
        let r = own.mutableString.paragraphRange(for: s)
        var out: [NSAccessibilityCustomAction] = []
        own.enumerateAttributes(in: r) { a, q, _ in
            guard out.count < 20, a[.address] != nil || a[.task] != nil || a[.show] != nil else { return }
            let w = own.mutableString.substring(with: q)
            out.append(NSAccessibilityCustomAction(name: a[.task] != nil ? "Tick or untick" : a[.show] != nil ? "Show picture" : "Follow \(w)") { [weak self] in MainActor.assumeIsolated { self?.act(a, at: q.location) ?? false } })
        }
        return out
    }
}

/// Formatted text for other apps.
@MainActor enum Clipboard {
    static func put(_ s: NSAttributedString, html: String?, on board: NSPasteboard) {
        let t = NSMutableAttributedString(attributedString: s), all = NSRange(location: 0, length: t.length)
        t.enumerateAttribute(.address, in: all) { v, r, _ in
            guard let a = v as? String, Links.isHarmless(a), Links.scheme(a) != nil, let u = URL(string: a) else { return }
            t.addAttribute(.link, value: u, range: r)
        }
        for k in [NSAttributedString.Key.address, .task, .show, .heading, .note, .mention, .toolTip] { t.removeAttribute(k, range: all) }
        // This kind of formatted text has no pictures; HTML names them
        while case let r = t.mutableString.range(of: "\u{FFFC}"), r.location != NSNotFound { t.deleteCharacters(in: r) }
        board.clearContents()
        if let rtf = t.rtf(from: NSRange(location: 0, length: t.length)) { board.setData(rtf, forType: .rtf) }
        if let html { board.setString(html, forType: .html) }
        board.setString(t.string.replacingOccurrences(of: "\u{FFFC}", with: "").replacingOccurrences(of: "\u{200B}", with: ""), forType: .string)
    }
}
