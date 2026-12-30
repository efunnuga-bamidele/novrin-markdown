import MarkdownCore
import NovrinUI
import SwiftUI

struct RootView: View {
    @Bindable var model: MarkdownModel

    var body: some View {
        ZStack(alignment: .top) {
            Backdrop(.teal)
            VStack(spacing: 10) {
                if let d = model.current { ForEach(d.notices) { n in NoticeView(notice: n) { d.notices.removeAll { $0.id == n.id } } } }
                ForEach(model.notices) { n in NoticeView(notice: n) { model.notices.removeAll { $0.id == n.id } } }
                Toolbar(model: model)
                HStack(spacing: 12) {
                    if model.desk.kept.showsSide, model.current != nil || model.folderURL != nil { SideBar(model: model).frame(width: 210) }
                    VStack(spacing: 8) {
                        if model.docs.count > 1 { Tabs(model: model) }
                        if model.find.isOpen, model.current != nil { FindBar(model: model) }
                        if let d = model.current { Sheets(doc: d, mode: model.desk.kept.mode, isDark: model.isDark).id(d.id); StatusBar(model: model, doc: d) } else { StartView(model: model) }
                    }
                }
            }
            .padding(EdgeInsets(top: 40, leading: 14, bottom: 10, trailing: 14))
            if let b = model.busy {
                HStack(spacing: 10) { ProgressView().controlSize(.small); Text(b).font(.system(size: 13)) }
                    .padding(.horizontal, 16).padding(.vertical, 10).background(Palette.teal.dark, in: .rect(cornerRadius: 12)).padding(.top, 90)
            }
        }
        .ignoresSafeArea()
        .foregroundStyle(.white)
        .tint(Palette.teal.bright)
        .environment(\.palette, .teal)
        .environment(\.colorScheme, .dark)
        .sheet(item: $model.sheet) { s in
            Group {
                switch s {
                case .web(let u, let shown): WebSheet(model: model, url: u, shown: shown)
                case .outside(let u): OutsideSheet(model: model, url: u)
                case .export: ExportSheet(model: model)
                case .looks: LooksSheet(model: model)
                }
            }
            .padding(22).frame(width: 440).background(Backdrop(.teal)).foregroundStyle(.white).environment(\.colorScheme, .dark).environment(\.palette, .teal).tint(Palette.teal.bright)
        }
    }
}

/// The text and the page beside it. The views belong to the document, so nothing is lost when a tab is changed.
private struct Sheets: View {
    let doc: Doc
    let mode: Kept.Mode, isDark: Bool
    var body: some View {
        HStack(spacing: 0) {
            if mode != .page, !doc.isGone { Holder(view: doc.editor.scroll, first: doc.editor).frame(minWidth: 200) }
            if mode == .both { Rectangle().fill(isDark ? Color(white: 0.24) : Color(white: 0.86)).frame(width: 1) }
            if mode != .write, !doc.isGone { Holder(view: doc.page.scroll, first: mode == .page ? doc.page : nil).frame(minWidth: 200) }
        }
        .clipShape(.rect(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Tone.edge))
    }
}
private struct Holder: NSViewRepresentable {
    let view: NSScrollView
    let first: NSView?
    /// The view of a document can only be in one place; a box of its own can be made and thrown away as SwiftUI likes.
    final class Box: NSView {
        // Nothing has a size at first; a text squeezed to nothing would lose its place
        override func layout() { super.layout(); if bounds.width > 1, bounds.height > 1, let v = subviews.first, v.frame != bounds { v.frame = bounds } }
    }
    func makeNSView(context: Context) -> Box {
        let b = Box()
        put(b)
        DispatchQueue.main.async { if let first, let w = first.window, !(w.firstResponder is NSTextField), !(w.firstResponder is NSText && (w.firstResponder as? NSText)?.isFieldEditor == true) { w.makeFirstResponder(first) } }
        return b
    }
    func updateNSView(_ b: Box, context: Context) { put(b) }
    private func put(_ b: Box) { if view.superview !== b { b.addSubview(view); b.needsLayout = true } }
}

/// What the user should know. Stays until it is dismissed or solved.
private struct NoticeView: View {
    let notice: Notice
    let dismiss: () -> Void
    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: notice.kind == .warning ? "exclamationmark.triangle.fill" : "info.circle.fill").foregroundStyle(notice.kind == .warning ? Tone.warning : Palette.teal.bright).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(notice.title).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                Text(notice.text).font(.system(size: 12)).foregroundStyle(.white.opacity(0.85)).lineLimit(4).textSelection(.enabled)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            ForEach(notice.actions) { a in Button(a.title, action: a.run).buttonStyle(.chip) }
            if notice.canClose { Button("OK", action: dismiss).buttonStyle(.chip) }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(Palette.teal.dark.opacity(0.75), in: .rect(cornerRadius: 12))
    }
}

// MARK: Buttons

/// A small button for a command, lit when it is on.
struct Tool: View {
    let model: MarkdownModel
    let command: Command
    let symbol: String
    init(_ model: MarkdownModel, _ command: Command, _ symbol: String) { self.model = model; self.command = command; self.symbol = symbol }
    var body: some View {
        let on = command.isOn(model) == true, can = command.isPossible(model)
        Button { command.run(model) } label: { Image(systemName: symbol).font(.system(size: 13, weight: .medium)).frame(width: 32, height: 28).background(.white.opacity(on ? 0.3 : 0), in: .rect(cornerRadius: 8)).contentShape(Rectangle()) }
            .buttonStyle(.plain).disabled(!can).opacity(can ? 1 : 0.4)
            .help(command.title + (command.keys.isEmpty ? "" : " (\(command.keys))")).accessibilityLabel(command.title).accessibilityAddTraits(on ? .isSelected : [])
    }
}
struct Glass<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View { HStack(spacing: 0) { content }.frame(height: 28).background(.white.opacity(0.13), in: .rect(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Tone.edge)) }
}

private struct Toolbar: View {
    let model: MarkdownModel
    var body: some View {
        HStack(spacing: 10) {
            Glass { Tool(model, .side, "sidebar.left") }
            Glass { Tool(model, .newTab, "square.and.pencil"); Tool(model, .open, "folder"); Tool(model, .save, "square.and.arrow.down") }
            if model.current != nil, model.desk.kept.mode != .page {
                Glass { Tool(model, .bold, "bold"); Tool(model, .italic, "italic"); Tool(model, .code, "chevron.left.forwardslash.chevron.right"); Tool(model, .link, "link"); Tool(model, .picture, "photo") }
                Glass {
                    Menu { ForEach([Command.heading1, .heading2, .heading3, .heading4, .body], id: \.rawValue) { c in Button(c.title) { c.run(model) } } } label: { Image(systemName: "number").font(.system(size: 13, weight: .medium)).frame(width: 32, height: 28).contentShape(Rectangle()) }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).frame(width: 32).accessibilityLabel("Heading").help("Heading")
                    Tool(model, .bullets, "list.bullet"); Tool(model, .numbers, "list.number"); Tool(model, .tasks, "checklist"); Tool(model, .quote, "text.quote"); Tool(model, .table, "tablecells")
                }
            }
            Spacer(minLength: 0)
            if model.current != nil {
                Glass { Tool(model, .find, "magnifyingglass"); Tool(model, .exportFile, "square.and.arrow.up") }
                Glass { Tool(model, .write, "text.alignleft"); Tool(model, .both, "rectangle.split.2x1"); Tool(model, .page, "doc.richtext") }
            }
            Glass { Tool(model, .looks, "textformat.size") }
        }
    }
}

private struct Tabs: View {
    let model: MarkdownModel
    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) { ForEach(model.docs) { tab($0).id($0.id) } }
            }
            .onChange(of: model.currentID) { _, n in reader.scrollTo(n) }
        }
        .frame(height: 28)
    }
    private func tab(_ d: Doc) -> some View {
        let on = d.id == model.currentID
        return HStack(spacing: 4) {
            Button { model.currentID = d.id } label: {
                HStack(spacing: 6) {
                    if d.isChanged { Circle().fill(Palette.teal.bright).frame(width: 7, height: 7).accessibilityHidden(true) }
                    Text(d.title).font(.system(size: 12, weight: on ? .semibold : .regular)).lineLimit(1).truncationMode(.middle)
                }
                .padding(.leading, 11).frame(maxWidth: 190, minHeight: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(d.file?.path(percentEncoded: false) ?? d.title).accessibilityLabel(d.title + (d.isChanged ? ", not saved" : "")).accessibilityAddTraits(on ? .isSelected : [])
            Button { Task { await model.close(d) } } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 22, height: 28).contentShape(Rectangle()) }
                .buttonStyle(.plain).opacity(0.7).accessibilityLabel("Close \(d.title)")
        }
        .background(.white.opacity(on ? 0.26 : 0.1), in: .rect(cornerRadius: 9))
    }
}

// MARK: Side bar

private struct SideBar: View {
    @Bindable var model: MarkdownModel
    @FocusState private var isWriting: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 0) {
                ForEach([(Kept.Side.files, "Files", "folder"), (.outline, "Outline", "list.bullet.indent"), (.search, "Search in folder", "magnifyingglass")], id: \.0) { s, name, symbol in
                    let on = model.desk.kept.side == s
                    Button { model.set { $0.side = s } } label: { Image(systemName: symbol).font(.system(size: 12, weight: .medium)).frame(maxWidth: .infinity).frame(height: 26).background(.white.opacity(on ? 0.3 : 0), in: .rect(cornerRadius: 8)).contentShape(Rectangle()) }
                        .buttonStyle(.plain).help(name).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .background(.white.opacity(0.1), in: .rect(cornerRadius: 8))
            switch model.desk.kept.side { case .files: files; case .outline: outline; case .search: search }
        }
        .padding(12)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(.white.opacity(0.08), in: .rect(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Tone.edge))
    }

    @ViewBuilder private var files: some View {
        if let u = model.folderURL {
            HStack(spacing: 2) {
                Text(u.lastPathComponent).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle).accessibilityAddTraits(.isHeader).help(u.path(percentEncoded: false))
                Spacer(minLength: 0)
                small("arrow.clockwise", "Read the folder again") { model.refreshFolder() }
                small("xmark", "Close the folder") { model.closeFolder() }
            }
            if model.folder == nil { note(model.isReadingFolder ? "Reading…" : "This folder cannot be read.") } else if model.folder?.items.isEmpty == true { note("There are no Markdown or text files in it.") } else {
                let open = Set(model.docs.compactMap(\.file?.path)), now = model.current?.file?.path
                ScrollView {
                    // Every row has the same height, so only what is seen is made
                    LazyVStack(alignment: .leading, spacing: 0) { ForEach(model.rows) { row($0, open, now) } }
                }
                .padding(.horizontal, -6)
                if model.folder?.isCut == true { note("The folder is very large. Not everything is shown.") }
            }
        } else {
            note("A folder shows all its Markdown files here.")
            Button("Open Folder…") { Command.openFolder.run(model) }.buttonStyle(.chip)
        }
    }
    private func row(_ i: Folder.Item, _ open: Set<String>, _ now: String?) -> some View {
        let isClosed = model.closed.contains(i.id), on = !i.isFolder && i.url.path == now
        return Button {
            if i.isFolder { if isClosed { model.closed.remove(i.id) } else { model.closed.insert(i.id) } } else { Task { await model.open([i.url]) } }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: i.isFolder ? (isClosed ? "chevron.right" : "chevron.down") : "doc.text").font(.system(size: i.isFolder ? 9 : 11, weight: i.isFolder ? .bold : .regular)).frame(width: 14).opacity(0.75)
                Text(i.name).font(.system(size: 12, weight: open.contains(i.url.path) ? .semibold : .regular)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.leading, 6 + CGFloat(min(i.level, 8)) * 12).padding(.trailing, 4).frame(height: 24).background(.white.opacity(on ? 0.24 : 0), in: .rect(cornerRadius: 7)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(i.name).accessibilityLabel(i.name + (i.isFolder ? ", folder, \(isClosed ? "closed" : "open")" : "")).accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private var outline: some View {
        if let d = model.current, !d.headings.isEmpty {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(d.headings.enumerated()), id: \.offset) { n, h in
                            Button { model.go(to: h, in: d) } label: {
                                Text(h.text.isEmpty ? "–" : h.text).font(.system(size: 12, weight: h.level == 1 ? .semibold : .regular)).lineLimit(1).truncationMode(.tail)
                                    .padding(.leading, 6 + CGFloat(h.level - 1) * 11).padding(.trailing, 4).frame(maxWidth: .infinity, minHeight: 24, maxHeight: 24, alignment: .leading)
                                    .background(.white.opacity(n == d.here ? 0.24 : 0), in: .rect(cornerRadius: 7)).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).help(h.text).accessibilityLabel("\(h.text), level \(h.level)").id(n)
                        }
                    }
                }
                .padding(.horizontal, -6)
                .onChange(of: d.here) { _, n in reader.scrollTo(n) }
            }
        } else { note(model.current == nil ? "Open a text to see its headings." : "This text has no headings yet. A line that begins with # is one.") }
    }

    @ViewBuilder private var search: some View {
        if model.folderURL == nil { note("Open a folder to search in all its files."); Button("Open Folder…") { Command.openFolder.run(model) }.buttonStyle(.chip) } else {
            TextField("Search in all files", text: $model.searchWords).textFieldStyle(.plain).font(.system(size: 13)).focused($isWriting).padding(.horizontal, 9).frame(height: 28).background(.black.opacity(0.25), in: .rect(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Tone.edge)).onAppear { isWriting = true }
            if model.isSearching { note("Searching…") }
            if let f = model.found, !model.searchWords.isEmpty {
                if !model.isSearching { note(f.hits.isEmpty && f.names.isEmpty ? "Nothing found." : "\(f.hits.count)\(f.isCut || f.isLate ? "+" : "") \(f.hits.count == 1 ? "place" : "places")" + (f.unread > 0 ? ". \(f.unread) \(f.unread == 1 ? "file" : "files") could not be read." : "")) }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(f.names.enumerated()), id: \.offset) { _, u in
                            Button { Task { await model.open([u]) } } label: { Label(u.lastPathComponent, systemImage: "doc.text").font(.system(size: 12, weight: .semibold)).lineLimit(1).padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 24, maxHeight: 24, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain)
                        }
                        ForEach(Array(f.hits.enumerated()), id: \.offset) { _, h in
                            Button { Task { await model.show(h) } } label: {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("\(h.url.lastPathComponent), line \(h.number)").font(.system(size: 10)).foregroundStyle(Tone.secondary).lineLimit(1).truncationMode(.middle)
                                    marked(h).font(.system(size: 12)).lineLimit(1)
                                }
                                .padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 36, maxHeight: 36, alignment: .leading).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, -6)
            }
        }
    }
    private func marked(_ h: Finder.Hit) -> Text {
        let s = h.line as NSString, r = NSRange(h.mark.clamped(to: 0..<s.length))
        // The column is narrow: only a little of what stands before, so that the found words are seen
        let from = r.location > 14 ? s.rangeOfComposedCharacterSequence(at: r.location - 12).location : 0
        return Text((from > 0 ? "…" : "") + s.substring(with: NSRange(location: from, length: r.location - from))) + Text(s.substring(with: r)).bold().foregroundStyle(Palette.teal.bright) + Text(s.substring(from: NSMaxRange(r)))
    }
    private func note(_ t: String) -> some View { Text(t).font(.system(size: 12)).foregroundStyle(Tone.secondary).fixedSize(horizontal: false, vertical: true) }
    private func small(_ s: String, _ name: String, _ run: @escaping () -> Void) -> some View { Button(action: run) { Image(systemName: s).font(.system(size: 10, weight: .semibold)).frame(width: 22, height: 22).contentShape(Rectangle()) }.buttonStyle(.plain).help(name).accessibilityLabel(name) }
}

// MARK: Finding

private struct FindBar: View {
    @Bindable var model: MarkdownModel
    @FocusState private var isWriting: Bool
    var body: some View {
        HStack(spacing: 8) {
            field("Find", $model.find.words).focused($isWriting).onSubmit { Task { await model.findStep(1); isWriting = true } }
            Text(status).font(.system(size: 11)).monospacedDigit().foregroundStyle(Tone.secondary).lineLimit(1).truncationMode(.tail).frame(minWidth: 40, maxWidth: 170, alignment: .leading).help(status)
            Glass { Tool(model, .findPrevious, "chevron.up"); Tool(model, .findNext, "chevron.down") }
            if model.current?.why == nil {
                field("Replace with", $model.find.with).onSubmit { Task { await model.replaceOne() } }
                Button("Replace") { Task { await model.replaceOne() } }.buttonStyle(.chip).disabled(model.find.places.isEmpty)
                Button("All") { Task { await model.replaceAll() } }.buttonStyle(.chip).disabled(model.find.places.isEmpty).help("Replace all")
            }
            sign("Aa", "Capital and small letters must match", $model.find.minds)
            sign("W", "Whole words only", $model.find.isWhole)
            sign(".*", "Pattern (regular expression); $1 stands for the first group", $model.find.isPattern)
            Button { model.closeFind() } label: { Image(systemName: "xmark").frame(width: 24, height: 28).contentShape(Rectangle()) }.buttonStyle(.plain).keyboardShortcut(.cancelAction).accessibilityLabel("Close")
        }
        .onAppear { isWriting = true }
        .onChange(of: [model.find.words, "\(model.find.minds)\(model.find.isWhole)\(model.find.isPattern)"]) { model.findSoon() }
    }
    private var status: String {
        let f = model.find
        if f.places.isEmpty || !f.note.isEmpty { return f.note }
        return "\(f.now.map { "\($0 + 1) of " } ?? "")\(f.places.count)"
    }
    private func sign(_ t: String, _ help: String, _ on: Binding<Bool>) -> some View {
        Button { on.wrappedValue.toggle() } label: { Text(t).font(.system(size: 12, weight: .semibold, design: .monospaced)).frame(width: 28, height: 28).background(.white.opacity(on.wrappedValue ? 0.32 : 0.1), in: .rect(cornerRadius: 8)).contentShape(Rectangle()) }
            .buttonStyle(.plain).help(help).accessibilityLabel(help).accessibilityAddTraits(on.wrappedValue ? .isSelected : [])
    }
    private func field(_ t: String, _ s: Binding<String>) -> some View {
        TextField(t, text: s).textFieldStyle(.plain).font(.system(size: 13)).padding(.horizontal, 9).frame(minWidth: 80, maxWidth: 230).frame(height: 28).background(.black.opacity(0.25), in: .rect(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Tone.edge))
    }
}

private struct StatusBar: View {
    let model: MarkdownModel, doc: Doc
    var body: some View {
        let n = doc.picked ?? doc.words, m = Words.minutes(n)
        HStack(spacing: 14) {
            Text(doc.why != nil ? "Only for reading" : doc.isChanged ? "Not saved" : doc.file == nil ? "New" : "Saved")
            Spacer(minLength: 0)
            if doc.isMixed { Text("Different line ends").help("The file has more than one kind of line end. What you do not touch stays as it is; new lines get \(doc.lineEnd.name).") }
            Text(doc.lineEnd.name).help("How lines end in this file")
            Text(doc.letters.name).help("How letters are written in this file")
            Text("\(n.formatted()) \(n == 1 ? "word" : "words")\(doc.picked == nil ? "" : " selected")").monospacedDigit()
            Text("\(m) min to read").monospacedDigit()
        }
        .font(.system(size: 12)).foregroundStyle(Tone.secondary).lineLimit(1).frame(height: 18)
    }
}

// MARK: Start

private struct StartView: View {
    let model: MarkdownModel
    var body: some View {
        VStack(spacing: 28) {
            Spacer(minLength: 0)
            HStack(spacing: 22) {
                EmblemView(.markdown, moving: true).frame(width: 104, height: 104)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Markdown").font(.system(size: 40, weight: .light)).accessibilityAddTraits(.isHeader)
                    Text("Write plain text and see the page beside it.").font(.system(size: 16, weight: .light)).foregroundStyle(Tone.secondary)
                }
            }
            HStack(spacing: 12) {
                Button { Command.newTab.run(model) } label: { Label("New text", systemImage: "square.and.pencil") }.buttonStyle(.chip)
                Button { Command.open.run(model) } label: { Label("Open a file…", systemImage: "doc.text") }.buttonStyle(.chip)
                Button { Command.openFolder.run(model) } label: { Label("Open a folder…", systemImage: "folder") }.buttonStyle(.chip)
            }
            if !model.desk.kept.recent.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Last used").font(.system(size: 13)).foregroundStyle(Tone.secondary)
                    ForEach(model.desk.kept.recent.prefix(5), id: \.self) { p in
                        Button { Task { await model.open([URL(fileURLWithPath: p)]) } } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "doc.text").opacity(0.7)
                                Text((p as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
                                Text(((p as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath).foregroundStyle(Tone.secondary).lineLimit(1).truncationMode(.head)
                                Spacer(minLength: 0)
                            }
                            .font(.system(size: 13)).padding(.horizontal, 12).frame(height: 30).background(.white.opacity(0.1), in: .rect(cornerRadius: 9)).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: 520)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
