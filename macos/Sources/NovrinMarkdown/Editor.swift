import AppKit
import MarkdownCore
import SwiftUI
import UniformTypeIdentifiers

/// The text view for writing. Holds the text of the file as it is; colours are only put on it.
@MainActor final class Editor: NSTextView, NSTextViewDelegate {
    private let doc: Doc
    let scroll = NSScrollView()
    private let layout = NSLayoutManager()
    /// Parts of the text that have their colours.
    private var painted = IndexSet()
    private var inks = Inks(.clean, false)
    private(set) var base: [NSAttributedString.Key: Any] = [:]
    private var fonts: [Int: NSFont] = [:]
    /// What is dimmed around the sentence or paragraph: nil when nothing is.
    private var bright: Range<Int>?

    struct Inks {
        var text, soft, accent, strong, box: NSColor, isDark: Bool
        init(_ s: PageStyle, _ d: Bool) { let i = s.ink(d); text = NSColor(ink: i.text); soft = NSColor(ink: i.soft).withAlphaComponent(0.75); accent = NSColor(ink: i.accent); strong = NSColor(ink: i.strong); box = NSColor(ink: i.box); isDark = d }
    }

    init(_ doc: Doc) {
        self.doc = doc
        let c = NSTextContainer(size: NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude))
        c.widthTracksTextView = true
        layout.allowsNonContiguousLayout = true
        // Only what is seen is laid out. macOS would do the rest in its spare time, and with long texts it finds none.
        layout.backgroundLayoutEnabled = false
        layout.addTextContainer(c)
        doc.storage.addLayoutManager(layout)
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 400), textContainer: c)
        delegate = self
        isRichText = false; importsGraphics = false; allowsUndo = true; usesFontPanel = false; usesRuler = false
        // Nothing is changed that the user did not write
        isAutomaticQuoteSubstitutionEnabled = false; isAutomaticDashSubstitutionEnabled = false; isAutomaticTextReplacementEnabled = false; isAutomaticSpellingCorrectionEnabled = false
        isAutomaticLinkDetectionEnabled = false; isAutomaticDataDetectionEnabled = false; smartInsertDeleteEnabled = false; isAutomaticTextCompletionEnabled = false
        if #available(macOS 15.1, *) { writingToolsBehavior = .none }
        isVerticallyResizable = true; isHorizontallyResizable = false; autoresizingMask = [.width]
        minSize = .zero; maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        setAccessibilityLabel("Text")
        scroll.documentView = self
        scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.scrollerStyle = .overlay; scroll.drawsBackground = true
        scroll.contentView.postsBoundsChangedNotifications = true
        scroll.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        NotificationCenter.default.addObserver(self, selector: #selector(resized), name: NSView.frameDidChangeNotification, object: scroll)
        NotificationCenter.default.addObserver(self, selector: #selector(leads), name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        restyle()
    }
    @objc private func leads() { doc.model?.pageLeads = false }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private var kept: Kept { doc.desk.kept }
    func undoManager(for view: NSTextView) -> UndoManager? { doc.undo }
    override var acceptsFirstResponder: Bool { true }

    // MARK: Looks

    /// Fonts, colours and width as they are set.
    func restyle() {
        let k = kept, isDark = doc.model?.isDark ?? false, size = k.size * k.zoom
        inks = Inks(doc.desk.style, isDark)
        fonts = [:]
        let p = NSMutableParagraphStyle()
        p.lineSpacing = size * 0.38
        p.defaultTabInterval = size * 2
        base = [.font: font([]), .foregroundColor: inks.text, .paragraphStyle: p]
        typingAttributes = base
        defaultParagraphStyle = p
        appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        scroll.appearance = appearance
        let back = NSColor(ink: doc.desk.style.ink(isDark).paper)
        backgroundColor = back; scroll.backgroundColor = back
        insertionPointColor = inks.accent
        selectedTextAttributes = [.backgroundColor: inks.accent.withAlphaComponent(isDark ? 0.35 : 0.22)]
        if isContinuousSpellCheckingEnabled != (k.spells && doc.why == nil) { isContinuousSpellCheckingEnabled = k.spells && doc.why == nil }
        if doc.storage.length > 0 {
            doc.storage.beginEditing()
            doc.storage.setAttributes(base, range: NSRange(location: 0, length: doc.storage.length))
            doc.storage.endEditing()
        }
        repaint()
        resized()
        paint()
        bright = nil
        look()
    }
    private func font(_ k: Spot.Kind) -> NSFont {
        let isCode = !k.isDisjoint(with: [.code, .html, .table]), bold = !k.isDisjoint(with: [.heading, .strong]), italic = k.contains(.emphasis)
        let key = (isCode ? 4 : 0) + (bold ? 2 : 0) + (italic ? 1 : 0)
        if let f = fonts[key] { return f }
        let size = kept.size * kept.zoom, weight = bold ? NSFont.Weight.semibold : .regular
        var f = isCode || kept.letter == .mono ? NSFont.monospacedSystemFont(ofSize: isCode && kept.letter != .mono ? size * 0.92 : size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
        if !isCode { switch kept.letter { case .serif: f = f.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) } ?? f; case .round: f = f.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? f; default: break } }
        if italic { f = NSFont(descriptor: f.fontDescriptor.withSymbolicTraits(f.fontDescriptor.symbolicTraits.union(.italic)), size: f.pointSize) ?? f }
        fonts[key] = f
        return f
    }

    /// The text is another one.
    func renew() { painted = IndexSet(); bright = nil; typingAttributes = base; setSelectedRange(NSRange(location: 0, length: 0)); found = []; mark = nil; scroll(to: 0) }
    func repaint(_ r: Range<Int>? = nil) { if let r { painted.remove(integersIn: r) } else { painted = IndexSet() } }
    /// Keeps the places right after a change.
    func moved(_ old: Range<Int>, _ count: Int) {
        if !old.isEmpty { painted.remove(integersIn: old) }
        let by = count - old.count
        if by != 0 { painted.shift(startingAt: old.upperBound, by: by) }
        if count > 0 { painted.remove(integersIn: old.lowerBound..<old.lowerBound + count) }
        bright = nil
        if !found.isEmpty { clearFound() }
    }

    /// The part of the text that is seen, with some room around it.
    var seen: Range<Int> {
        guard doc.storage.length > 0, let c = textContainer else { return 0..<0 }
        let v = visibleRect.offsetBy(dx: -textContainerOrigin.x, dy: -textContainerOrigin.y).insetBy(dx: 0, dy: -300)
        let r = layout.characterRange(forGlyphRange: layout.glyphRange(forBoundingRectWithoutAdditionalLayout: v, in: c), actualGlyphRange: nil)
        return r.location..<NSMaxRange(r)
    }
    /// Puts colours on what is seen and has none yet.
    func paint() {
        // Half a letter of an input method has looks of its own; painting waits for the whole one
        guard !doc.isBehind, !hasMarkedText(), doc.storage.length > 0, !doc.paper.starts.isEmpty else { return }
        let s = seen
        guard !s.isEmpty || doc.storage.length < 5_000 else { return }
        let wide = s.isEmpty ? 0..<doc.storage.length : max(0, s.lowerBound - 500)..<min(doc.storage.length, s.upperBound + 500)
        guard !painted.contains(integersIn: wide) else { return }
        let p = doc.paper
        guard let a = p.index(at: wide.lowerBound), let b = p.index(at: wide.upperBound - 1), a <= b else { return }
        doc.storage.beginEditing()
        for n in a...b {
            var r = p.range(n)
            if n == 0 { r = 0..<r.upperBound }
            // Of a very long block only the part that is seen
            let within = r.count > 30_000 ? doc.text.rangeOfComposedCharacterSequences(for: NSRange(wide.clamped(to: r))).swift.clamped(to: r) : r
            guard !within.isEmpty, !painted.contains(integersIn: within) else { continue }
            // Setting looks makes the system lay the line out again, and a line can be very long: only where there are none
            doc.storage.setAttributes(base, range: NSRange(within))
            for s in Painter.spots(doc.units(p.range(n)), offset: p.range(n).lowerBound, p, n, within: within) {
                let x = s.range.clamped(to: within)
                guard !x.isEmpty else { continue }
                let r = NSRange(x), k = s.kind
                if !k.isDisjoint(with: [.heading, .strong, .emphasis, .code, .html, .table]) { doc.storage.addAttribute(.font, value: font(k), range: r) }
                let ink: NSColor? = if let c = s.colour { NSColor(ink: c.ink(inks.isDark)) } else if k.contains(.sign) { k.contains(.link) ? inks.accent.withAlphaComponent(0.6) : inks.soft } else if k.contains(.link) { inks.accent } else if !k.isDisjoint(with: [.html, .quote, .done, .strike]) { inks.soft.withAlphaComponent(1) } else if !k.isDisjoint(with: [.heading, .strong]) { inks.strong } else if k.contains(.table) { inks.text } else { nil }
                if let ink { doc.storage.addAttribute(.foregroundColor, value: ink, range: r) }
                // Signs, addresses and code are not checked for spelling
                if !k.isDisjoint(with: [.sign, .code, .html]) { doc.storage.addAttribute(.quiet, value: true, range: r) } else { doc.storage.removeAttribute(.quiet, range: r) }
                if k.contains(.strike), !k.contains(.sign) { doc.storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: r) }
            }
            painted.insert(integersIn: within)
        }
        doc.storage.endEditing()
        typingAttributes = base
    }

    // MARK: Places

    @objc private func scrolled() { paint(); if !isLed { doc.model?.editorScrolled(doc) } }
    /// It is being scrolled along with the page, so the page must not follow it back.
    var isLed = false
    @objc private func resized() {
        let w = scroll.contentSize.width, h = scroll.contentSize.height, wanted = kept.width * kept.size * kept.zoom * 0.5 + 10
        let side = max(28, ((w - wanted) / 2).rounded()), up = kept.isTypewriter ? max(28, (h * 0.42).rounded()) : 30
        if textContainerInset != NSSize(width: side, height: up) { textContainerInset = NSSize(width: side, height: up) }
        if frame.width != w { setFrameSize(NSSize(width: w, height: max(frame.height, h))) }
        minSize = NSSize(width: 0, height: h)
        paint()
    }
    func showPlace(_ r: Range<Int>, select: Bool = true, atTop: Bool = false) {
        let r = r.clamped(to: 0..<doc.storage.length)
        if select { setSelectedRange(NSRange(r)) }
        layout.ensureLayout(forCharacterRange: NSRange(location: r.lowerBound, length: min(max(r.count, 1), doc.storage.length - r.lowerBound)))
        let y = rect(of: r.lowerBound).minY
        if atTop { scroll(to: y - 24) } else if !visibleRect.insetBy(dx: 0, dy: 40).contains(NSPoint(x: visibleRect.midX, y: y)) { scroll(to: y - visibleRect.height * 0.35) }
        // What was only guessed before is laid out now
        paint()
        layout.ensureLayout(forCharacterRange: NSRange(location: r.lowerBound, length: 0))
        let now = rect(of: r.lowerBound).minY
        if atTop, abs(now - y) > 4 { scroll(to: now - 24) } else if !atTop { scrollRangeToVisible(NSRange(location: r.lowerBound, length: 0)) }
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
    /// The line in which a place lies, in the view.
    func rect(of place: Int) -> NSRect {
        guard doc.storage.length > 0 else { return NSRect(x: textContainerOrigin.x, y: textContainerOrigin.y, width: 1, height: 20) }
        if place >= doc.storage.length, layout.extraLineFragmentTextContainer != nil { return layout.extraLineFragmentRect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y) }
        let g = layout.glyphIndexForCharacter(at: min(place, doc.storage.length - 1))
        return layout.lineFragmentRect(forGlyphAt: g, effectiveRange: nil).offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
    }
    /// The first place that is seen, and how far down in the view something is.
    func place(atY y: Double) -> Int {
        guard doc.storage.length > 0, let c = textContainer else { return 0 }
        return layout.characterIndexForGlyph(at: layout.glyphIndex(for: NSPoint(x: 2, y: max(0, y - textContainerOrigin.y)), in: c))
    }

    func textView(_ view: NSTextView, shouldSetSpellingState value: Int, range: NSRange) -> Int {
        guard value != 0, range.location < doc.storage.length else { return value }
        return doc.storage.attribute(.quiet, at: range.location, effectiveRange: nil) == nil ? value : 0
    }

    // MARK: Following the caret

    func textDidChange(_ notification: Notification) { leads(); doc.changed(); centre() }
    func textViewDidChangeSelection(_ notification: Notification) { look(); centre() }

    /// Dims what is around the sentence or paragraph, and notes where the caret is.
    func look() {
        let r = selectedRange()
        let picked = r.length > 0 && r.length < 2_000_000 ? Words(doc.text.substring(with: r)).words : nil
        if doc.picked != picked { doc.picked = picked }
        let here = doc.headings.lastIndex { $0.place <= r.location } ?? -1
        if doc.here != here { doc.here = here }
        dim()
    }
    private func dim() {
        let whole = NSRange(location: 0, length: doc.storage.length)
        guard kept.focus != .off, whole.length > 0 else {
            if bright != nil { bright = nil; layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: whole) }
            return
        }
        let now = around()
        guard now != bright else { return }
        let pale = inks.soft.withAlphaComponent(0.42)
        if let b = bright, b.upperBound <= whole.length {
            layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: NSRange(now))
            for p in [b.lowerBound..<min(b.upperBound, max(now.lowerBound, b.lowerBound)), max(now.upperBound, b.lowerBound)..<max(b.upperBound, now.upperBound, b.lowerBound)] where !p.isEmpty { layout.addTemporaryAttribute(.foregroundColor, value: pale, forCharacterRange: NSRange(p.clamped(to: 0..<whole.length))) }
        } else {
            layout.addTemporaryAttribute(.foregroundColor, value: pale, forCharacterRange: whole)
            layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: NSRange(now))
        }
        bright = now
    }
    /// The sentence or paragraph in which the caret is.
    private func around() -> Range<Int> {
        let at = selectedRange().location
        var r = doc.text.paragraphRange(for: selectedRange()).swift
        if !doc.isBehind, let (all, base) = doc.paper.blocks(at: at), let b = all.last(where: { [.paragraph, .cell].contains($0.kind) || { if case .code = $0.kind { true } else { false } }($0) }) { r = min(r.lowerBound, b.range.lowerBound + base)..<max(r.upperBound, b.range.upperBound + base) }
        r = r.clamped(to: 0..<doc.storage.length)
        guard kept.focus == .sentence, r.count < 20_000 else { return r }
        var out = r
        doc.text.enumerateSubstrings(in: NSRange(r), options: [.bySentences, .substringNotRequired]) { _, s, _, stop in
            if s.location <= at, at <= NSMaxRange(s) { out = s.swift; if at < NSMaxRange(s) { stop.pointee = true } }
        }
        return out
    }
    private func centre() {
        guard kept.isTypewriter, window != nil, selectedRange().length == 0 else { return }
        let r = rect(of: selectedRange().location)
        scroll(to: r.midY - scroll.contentSize.height * 0.45)
    }

    // MARK: Writing

    /// One change, with undo, as if the user had written it.
    func apply(_ e: Edit?, _ name: String) {
        guard let e, isEditable else { NSSound.beep(); return }
        finish()
        let t = e.trimmed(doc.text), r = NSRange(t.range)
        guard shouldChangeText(in: r, replacementString: t.text) else { return }
        breakUndoCoalescing()
        doc.storage.replaceCharacters(in: r, with: NSAttributedString(string: t.text, attributes: base))
        didChangeText()
        doc.undo.setActionName(name)
        setSelectedRange(NSRange(e.select))
        scrollRangeToVisible(NSRange(e.select))
        breakUndoCoalescing()
    }
    /// Half a letter of an input method becomes a whole one.
    func finish() { if hasMarkedText() { inputContext?.discardMarkedText(); unmarkText() } }

    private var isCode: Bool {
        guard !doc.isBehind, let (all, _) = doc.paper.blocks(at: selectedRange().location) else { return false }
        return all.contains { switch $0.kind { case .code, .html, .settings: true; default: false } }
    }
    /// The table in which the caret is.
    func table() -> TableWork? {
        let at = selectedRange().location
        guard !doc.isBehind, let (all, base) = doc.paper.blocks(at: at), let b = all.last(where: { if case .table = $0.kind { true } else { false } }) else { return nil }
        let l = TableWork.lines(doc.text, b, base)
        var t = TableWork(doc.text, l, at: at)
        t?.measure(l)
        return t
    }
    override func insertNewline(_ sender: Any?) {
        let r = selectedRange().swift
        if r.isEmpty, var t = table(), t.isSmall { apply(t.isOnEmptyLast ? t.left(doc.lineEnd) : t.down(), "Table"); return }
        apply(Writing.newLine(doc.text, r, end: doc.lineEnd, isCode: isCode), "Typing")
    }
    /// ⌥↩ and ⇧↩: only a new line.
    override func insertLineBreak(_ sender: Any?) { insertText(doc.lineEnd.rawValue, replacementRange: selectedRange()) }
    override func insertNewlineIgnoringFieldEditor(_ sender: Any?) { insertLineBreak(sender) }
    override func insertParagraphSeparator(_ sender: Any?) { insertNewline(sender) }
    override func insertTab(_ sender: Any?) { tab(back: false) }
    override func insertBacktab(_ sender: Any?) { tab(back: true) }
    private func tab(back: Bool) {
        if var t = table(), t.isSmall { apply(t.move(back: back), "Table"); return }
        if isCode, !back, selectedRange().length == 0 { insertText("\t", replacementRange: selectedRange()); return }
        if let e = Writing.indent(doc.text, selectedRange().swift, back: back) { apply(e, back ? "Move Back" : "Move Deeper") }
    }

    // MARK: Clipboard and dragging

    override func copy(_ sender: Any?) { put(selectedRange()) }
    override func cut(_ sender: Any?) {
        let r = selectedRange()
        guard r.length > 0, isEditable else { return }
        put(r)
        insertText("", replacementRange: r)
    }
    private func put(_ r: NSRange) {
        guard r.length > 0 else { return }
        doc.desk.board.clearContents()
        doc.desk.board.setString(doc.text.substring(with: r), forType: .string)
    }
    override func paste(_ sender: Any?) {
        let b = doc.desk.board
        guard isEditable else { return }
        if let s = b.string(forType: .string), b.availableType(from: [.fileURL]) == nil { insertText(even(s), replacementRange: selectedRange()); breakUndoCoalescing(); return }
        if doc.model?.takePictures(from: b, at: selectedRange().swift, in: doc) == true { return }
        if let s = b.string(forType: .string) { insertText(even(s), replacementRange: selectedRange()) }
    }
    override func pasteAsPlainText(_ sender: Any?) { paste(sender) }
    override func pasteAsRichText(_ sender: Any?) { paste(sender) }
    /// Line ends as the file has them.
    private func even(_ s: String) -> String { let n = s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"); return doc.lineEnd == .lf ? n : n.replacingOccurrences(of: "\n", with: doc.lineEnd.rawValue) }

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { [.string, .fileURL, .png, .tiff] }
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string, .fileURL, .png, .tiff] }
    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }
    override func draggingEntered(_ s: any NSDraggingInfo) -> NSDragOperation { hasFiles(s.draggingPasteboard) ? .copy : super.draggingEntered(s) }
    override func draggingUpdated(_ s: any NSDraggingInfo) -> NSDragOperation { hasFiles(s.draggingPasteboard) ? .copy : super.draggingUpdated(s) }
    private func hasFiles(_ b: NSPasteboard) -> Bool { b.availableType(from: [.fileURL, .png, .tiff]) != nil && b.availableType(from: [.string]) == nil || b.availableType(from: [.fileURL]) != nil }
    override func performDragOperation(_ s: any NSDraggingInfo) -> Bool {
        if hasFiles(s.draggingPasteboard) {
            let at = characterIndexForInsertion(at: convert(s.draggingLocation, from: nil))
            return doc.model?.take(s.draggingPasteboard, at: at..<at, in: doc) ?? false
        }
        return super.performDragOperation(s)
    }
    override func readSelection(from b: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard type == .string, let s = b.string(forType: .string) else { return false }
        insertText(even(s), replacementRange: rangeForUserTextChange)
        return true
    }

    // MARK: Finding

    private(set) var found: [Range<Int>] = []
    private var mark: Range<Int>?
    /// Marks all places, and one of them stronger.
    func show(_ all: [Range<Int>], now: Range<Int>?) {
        clearFound()
        found = all; mark = now
        for r in all.prefix(3_000) where r.upperBound <= doc.storage.length { layout.addTemporaryAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(r == now ? 0.6 : 0.25), forCharacterRange: NSRange(r)) }
        if let now, now.upperBound <= doc.storage.length, !all.prefix(3_000).contains(now) { layout.addTemporaryAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(0.6), forCharacterRange: NSRange(now)) }
    }
    func clearFound() {
        found = []; mark = nil
        layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: doc.storage.length))
    }

    override func keyDown(with event: NSEvent) { leads(); super.keyDown(with: event) }

    override func menu(for event: NSEvent) -> NSMenu? {
        let m = super.menu(for: event) ?? NSMenu()
        // Only what fits a plain text
        for i in m.items where [#selector(NSFontManager.orderFrontFontPanel(_:)), #selector(NSText.changeFont(_:))].contains(i.action) || ["Font", "Substitutions", "Transformations", "Layout Orientation", "Share…"].contains(i.title) { m.removeItem(i) }
        if table() != nil { m.addItem(.separator()); let t = NSMenuItem(title: "Table", action: nil, keyEquivalent: ""); t.submenu = Command.menu("Table", Command.tables); m.addItem(t) }
        return m
    }
}

extension NSRange { var swift: Range<Int> { location..<location + length } }
extension NSAttributedString.Key { static let quiet = NSAttributedString.Key("novrinQuiet") }
