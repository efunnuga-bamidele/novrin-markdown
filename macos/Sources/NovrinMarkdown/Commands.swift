import AppKit
import MarkdownCore

/// Everything the menus, the buttons and the keys can do.
@MainActor enum Command: Int, CaseIterable {
    case newTab = 1, open, openFolder, close, save, saveAs, readAgain, earlier, exportFile, print, copyFormatted
    case find, findNext, findPrevious, useSelection, searchFolder
    case bold, italic, strike, code, link, picture, body, heading1, heading2, heading3, heading4, bigger, smaller
    case bullets, numbers, tasks, tick, quote, deeper, higher
    case table, align, rowBelow, rowAbove, deleteRow, columnAfter, columnBefore, deleteColumn, columnLeft, columnCentre, columnRight
    case write, both, page, side, files, outline, focusOff, focusSentence, focusParagraph, typewriter, spells, zoomIn, zoomOut, actualSize, looks, nextTab, previousTab

    static let tables: [Command?] = [.align, nil, .rowAbove, .rowBelow, .deleteRow, nil, .columnBefore, .columnAfter, .deleteColumn, nil, .columnLeft, .columnCentre, .columnRight]

    var title: String {
        switch self {
        case .newTab: "New"
        case .open: "Open…"
        case .openFolder: "Open Folder…"
        case .close: "Close Tab"
        case .save: "Save"
        case .saveAs: "Save As…"
        case .readAgain: "Read Again from Disk"
        case .earlier: "Show Earlier Versions"
        case .exportFile: "Export…"
        case .print: "Print…"
        case .copyFormatted: "Copy as Formatted Text"
        case .find: "Find and Replace…"
        case .findNext: "Find Next"
        case .findPrevious: "Find Previous"
        case .useSelection: "Use Selection for Find"
        case .searchFolder: "Search in Folder"
        case .bold: "Bold"
        case .italic: "Italic"
        case .strike: "Struck Through"
        case .code: "Code"
        case .link: "Link"
        case .picture: "Picture…"
        case .body: "No Heading"
        case .heading1: "Heading 1"
        case .heading2: "Heading 2"
        case .heading3: "Heading 3"
        case .heading4: "Heading 4"
        case .bigger: "Heading Up"
        case .smaller: "Heading Down"
        case .bullets: "List"
        case .numbers: "Numbered List"
        case .tasks: "Task List"
        case .tick: "Tick Task"
        case .quote: "Quote"
        case .deeper: "Move Deeper"
        case .higher: "Move Back"
        case .table: "New Table"
        case .align: "Line Up Columns"
        case .rowBelow: "Row Below"
        case .rowAbove: "Row Above"
        case .deleteRow: "Delete Row"
        case .columnAfter: "Column After"
        case .columnBefore: "Column Before"
        case .deleteColumn: "Delete Column"
        case .columnLeft: "Column to the Left"
        case .columnCentre: "Column Centred"
        case .columnRight: "Column to the Right"
        case .write: "Only the Text"
        case .both: "Text and Preview"
        case .page: "Only the Preview"
        case .side: "Side Bar"
        case .files: "Files"
        case .outline: "Outline"
        case .focusOff: "No Focus"
        case .focusSentence: "Focus on the Sentence"
        case .focusParagraph: "Focus on the Paragraph"
        case .typewriter: "Keep the Line in the Middle"
        case .spells: "Check Spelling"
        case .zoomIn: "Larger"
        case .zoomOut: "Smaller"
        case .actualSize: "Normal Size"
        case .looks: "Looks and Writing…"
        case .nextTab: "Next Tab"
        case .previousTab: "Previous Tab"
        }
    }
    var shortcut: (String, NSEvent.ModifierFlags)? {
        switch self {
        case .newTab: ("n", .command)
        case .open: ("o", .command)
        case .openFolder: ("o", [.command, .shift])
        case .close: ("w", .command)
        case .save: ("s", .command)
        case .saveAs: ("s", [.command, .shift])
        case .exportFile: ("e", [.command, .shift])
        case .print: ("p", .command)
        case .copyFormatted: ("c", [.command, .shift])
        case .find: ("f", .command)
        case .findNext: ("g", .command)
        case .findPrevious: ("g", [.command, .shift])
        case .useSelection: ("e", .command)
        case .searchFolder: ("f", [.command, .shift])
        case .bold: ("b", .command)
        case .italic: ("i", .command)
        case .strike: ("x", [.command, .shift])
        case .code: ("k", [.command, .shift])
        case .link: ("k", .command)
        case .body: ("0", [.command, .option])
        case .heading1: ("1", [.command, .option])
        case .heading2: ("2", [.command, .option])
        case .heading3: ("3", [.command, .option])
        case .heading4: ("4", [.command, .option])
        case .bigger: ("+", [.command, .control])
        case .smaller: ("-", [.command, .control])
        case .bullets: ("8", [.command, .shift])
        case .numbers: ("7", [.command, .shift])
        case .tasks: ("9", [.command, .shift])
        case .tick: ("\r", .command)
        case .quote: ("'", .command)
        case .deeper: ("]", .command)
        case .higher: ("[", .command)
        case .table: ("t", [.command, .option])
        case .write: ("1", .command)
        case .both: ("2", .command)
        case .page: ("3", .command)
        case .side: ("s", [.command, .control])
        case .files: ("1", [.command, .control])
        case .outline: ("2", [.command, .control])
        case .typewriter: ("t", [.command, .control])
        case .zoomIn: ("+", .command)
        case .zoomOut: ("-", .command)
        case .actualSize: ("0", .command)
        case .looks: (",", .command)
        case .nextTab: ("\t", .control)
        case .previousTab: ("\t", [.control, .shift])
        default: nil
        }
    }
    /// As it is shown: ⇧⌘S
    var keys: String {
        guard let (k, f) = shortcut else { return "" }
        return (f.contains(.control) ? "⌃" : "") + (f.contains(.option) ? "⌥" : "") + (f.contains(.shift) ? "⇧" : "") + (f.contains(.command) ? "⌘" : "") + (k == "\r" ? "↩" : k == "\t" ? "⇥" : k.uppercased())
    }

    func isOn(_ m: MarkdownModel) -> Bool? {
        let k = m.desk.kept
        return switch self {
        case .write: k.mode == .write
        case .both: k.mode == .both
        case .page: k.mode == .page
        case .side: k.showsSide
        case .files: k.showsSide && k.side == .files
        case .outline: k.showsSide && k.side == .outline
        case .focusOff: k.focus == .off
        case .focusSentence: k.focus == .sentence
        case .focusParagraph: k.focus == .paragraph
        case .typewriter: k.isTypewriter
        case .spells: k.spells
        default: nil
        }
    }
    func isPossible(_ m: MarkdownModel) -> Bool {
        guard m.sheet == nil, m.window?.attachedSheet == nil else { return false }
        switch self {
        case .newTab, .open, .openFolder, .earlier, .looks, .side, .files, .outline, .write, .both, .page, .focusOff, .focusSentence, .focusParagraph, .typewriter, .spells, .zoomIn, .zoomOut, .actualSize: return true
        case .searchFolder: return m.folderURL != nil
        case .nextTab, .previousTab: return m.docs.count > 1
        default: break
        }
        guard let d = m.current else { return false }
        switch self {
        case .close, .save, .saveAs, .exportFile, .print, .copyFormatted, .find, .findNext, .findPrevious: return true
        case .useSelection: return d.editor.selectedRange().length > 0
        case .readAgain: return d.file != nil
        default: break
        }
        guard d.why == nil, m.desk.kept.mode != .page else { return false }
        switch self {
        case .align, .rowAbove, .rowBelow, .deleteRow, .columnBefore, .columnAfter, .deleteColumn, .columnLeft, .columnCentre, .columnRight: return d.editor.table() != nil
        default: return true
        }
    }

    func run(_ m: MarkdownModel) {
        guard isPossible(m) else { NSSound.beep(); return }
        let d = m.current
        switch self {
        case .newTab: m.newTab()
        case .open: Self.askToOpen(m)
        case .openFolder: Self.askForFolder(m)
        case .close: if let d { Task { await m.close(d) } }
        case .save: if let d { Task { await m.save(d) } }
        case .saveAs: if let d { Task { _ = await m.saveAs(d) } }
        case .readAgain: if let d { Task { await m.readAgain(d) } }
        case .earlier:
            let folder = m.desk.folder.file("Earlier versions")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            m.desk.openOutside(folder)
        case .exportFile: m.sheet = .export
        case .print: if let d { Task { await m.print(d) } }
        case .copyFormatted: if let d { Task { await m.copyFormatted(d) } }
        case .find: m.openFind()
        case .findNext: Task { await m.findStep(1) }
        case .findPrevious: Task { await m.findStep(-1) }
        case .useSelection: if let d { m.find.words = d.text.substring(with: d.editor.selectedRange()); if m.find.isOpen { m.findNow() } }
        case .searchFolder: m.set { $0.showsSide = true; $0.side = .search }
        case .bold: wrap(d, "**")
        case .italic: wrap(d, "*")
        case .strike: wrap(d, "~~")
        case .code: wrap(d, "`")
        case .link: edit(d) { Writing.link($0, $1) }
        case .picture: if let d { Self.askForPicture(m, d) }
        case .body: edit(d) { Writing.heading($0, $1, level: 0) }
        case .heading1: edit(d) { Writing.heading($0, $1, level: 1) }
        case .heading2: edit(d) { Writing.heading($0, $1, level: 2) }
        case .heading3: edit(d) { Writing.heading($0, $1, level: 3) }
        case .heading4: edit(d) { Writing.heading($0, $1, level: 4) }
        case .bigger: edit(d) { Writing.heading($0, $1, by: -1) }
        case .smaller: edit(d) { Writing.heading($0, $1, by: 1) }
        case .bullets: edit(d) { Writing.lines($0, $1, as: .bullets) }
        case .numbers: edit(d) { Writing.lines($0, $1, as: .numbers) }
        case .tasks: edit(d) { Writing.lines($0, $1, as: .tasks) }
        case .quote: edit(d) { Writing.lines($0, $1, as: .quote) }
        case .tick: edit(d) { Writing.tick($0, at: $1.lowerBound, select: $1) }
        case .deeper: edit(d) { Writing.indent($0, $1, back: false) }
        case .higher: edit(d) { Writing.indent($0, $1, back: true) }
        case .table:
            guard let d else { return }
            let r = d.editor.selectedRange(), w = Writing.bounds(d.text, at: r.location), line = NSRange(location: w.start, length: w.next - w.start), e = d.lineEnd.rawValue
            // On a line of its own, with room above it
            let isFree = d.text.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, at = isFree ? line.location : NSMaxRange(line), before = isFree ? "" : (d.text.substring(with: line).last?.isNewline == true ? e : e + e)
            let t = TableWork.new(columns: 3, rows: 2, end: d.lineEnd), n = at + before.utf16.count + 2
            d.editor.apply(Edit(at..<at, before + t + (isFree && NSMaxRange(line) > line.location ? "" : e), select: n..<n), title)
        case .align: if let d, let t = d.editor.table() { d.editor.apply(t.aligned(), title) }
        case .rowAbove: table(d, .rowAbove)
        case .rowBelow: table(d, .rowBelow)
        case .deleteRow: table(d, .deleteRow)
        case .columnBefore: table(d, .columnBefore)
        case .columnAfter: table(d, .columnAfter)
        case .deleteColumn: table(d, .deleteColumn)
        case .columnLeft: table(d, .left)
        case .columnCentre: table(d, .centre)
        case .columnRight: table(d, .right)
        case .write: m.set { $0.mode = .write }
        case .both: m.set { $0.mode = .both }
        case .page: m.closeFind(); m.set { $0.mode = .page }
        case .side: m.set { $0.showsSide.toggle() }
        case .files: m.set { $0.showsSide = true; $0.side = .files }
        case .outline: m.set { $0.showsSide = true; $0.side = .outline }
        case .focusOff: m.set { $0.focus = .off }
        case .focusSentence: m.set { $0.focus = .sentence }
        case .focusParagraph: m.set { $0.focus = .paragraph }
        case .typewriter: m.set { $0.isTypewriter.toggle() }
        case .spells: m.set { $0.spells.toggle() }
        case .zoomIn: m.set { $0.zoom = min($0.zoom * 1.1, 3) }
        case .zoomOut: m.set { $0.zoom = max($0.zoom / 1.1, 0.5) }
        case .actualSize: m.set { $0.zoom = 1 }
        case .looks: m.sheet = .looks
        case .nextTab: m.step(1)
        case .previousTab: m.step(-1)
        }
    }
    private func edit(_ d: Doc?, _ f: (NSString, Range<Int>) -> Edit?) { guard let d else { return }; d.editor.finish(); d.editor.apply(f(d.text, d.editor.selectedRange().swift), title) }
    private func wrap(_ d: Doc?, _ sign: String) { edit(d) { Writing.wrap($0, $1, sign) } }
    private func table(_ d: Doc?, _ s: TableWork.Step) { guard let d, var t = d.editor.table() else { return }; d.editor.apply(t.apply(s), title) }

    // MARK: Panels

    static func askToOpen(_ m: MarkdownModel) {
        guard let w = m.window else { return }
        let p = NSOpenPanel()
        // Any text may be opened; what is not a text says so
        p.allowsMultipleSelection = true; p.canChooseDirectories = true
        p.message = "Choose Markdown or text files, or a folder with them."
        p.beginSheetModal(for: w) { a in if a == .OK { let all = p.urls; Task { await m.open(all) } } }
    }
    static func askForFolder(_ m: MarkdownModel) {
        guard let w = m.window else { return }
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.beginSheetModal(for: w) { a in if a == .OK, let u = p.url { m.openFolder(u) } }
    }
    private static func askForPicture(_ m: MarkdownModel, _ d: Doc) {
        guard let w = m.window else { return }
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]; p.allowsMultipleSelection = true
        p.beginSheetModal(for: w) { a in if a == .OK { let all = p.urls; Task { await m.insert(all, at: d.editor.selectedRange().swift, in: d) } } }
    }

    // MARK: Menus

    func item() -> NSMenuItem {
        let i = NSMenuItem(title: title, action: #selector(AppDelegate.command(_:)), keyEquivalent: shortcut.map { $1.contains(.shift) ? $0.uppercased() : $0 } ?? "")
        i.keyEquivalentModifierMask = shortcut?.1 ?? []
        i.target = delegate
        i.tag = rawValue
        return i
    }
    static func menu(_ title: String, _ all: [Command?]) -> NSMenu {
        let m = NSMenu(title: title)
        for c in all { m.addItem(c?.item() ?? .separator()) }
        return m
    }
    static func menus(recent: NSMenu) -> [NSMenuItem] {
        let file = menu("File", [.newTab, .open, .openFolder, nil, .close, .save, .saveAs, nil, .readAgain, .earlier, nil, .exportFile, .print])
        let r = NSMenuItem(title: "Open Recent", action: nil, keyEquivalent: "")
        r.submenu = recent
        file.insertItem(r, at: 3)
        let write = menu("Write", [.bold, .italic, .strike, .code, .link, .picture, nil, .body, .heading1, .heading2, .heading3, .heading4, .bigger, .smaller, nil, .bullets, .numbers, .tasks, .tick, .quote, .deeper, .higher, nil, .table])
        let t = NSMenuItem(title: "Table", action: nil, keyEquivalent: "")
        t.submenu = menu("Table", tables)
        write.addItem(t)
        let view = menu("View", [.write, .both, .page, nil, .side, .files, .outline, nil, .focusOff, .focusSentence, .focusParagraph, .typewriter, nil, .zoomIn, .zoomOut, .actualSize, nil, .nextTab, .previousTab, nil, .looks])
        return [file, write, view].map { let i = NSMenuItem(title: $0.title, action: nil, keyEquivalent: ""); i.submenu = $0; return i }
    }
}
