import AppKit
import MarkdownCore
import NovrinKit
import NovrinUI

/// One window with tabs.
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation, NSMenuDelegate, NSWindowDelegate {
    private(set) var model: MarkdownModel!
    private(set) var window: NSWindow!
    private var waiting: [URL] = []
    private var isReady = false, isQuitting = false, hasWaited = false
    private let recentMenu = NSMenu(title: "Open Recent")
    private var looks: NSKeyValueObservation?

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        let desk = Demo.desk() ?? Desk(folder: AppFolder(app: "Novrin Markdown"))
        #else
        let desk = Desk(folder: AppFolder(app: "Novrin Markdown"))
        #endif
        recentMenu.delegate = self
        // Our tabs, not the system's
        NSWindow.allowsAutomaticWindowTabbing = false
        model = MarkdownModel(desk)
        window = AppWindow.make(title: "Novrin Markdown", minimum: NSSize(width: 980, height: 600), content: RootView(model: model))
        window.delegate = self
        window.isRestorable = false
        model.window = window
        NSApp.mainMenu = menu()
        looks = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in Task { @MainActor in self?.model.restyle() } }
        #if DEBUG
        if Snapshot.runIfAsked(self) || SelfTest.runIfAsked(self) { return }
        #endif
        window.makeKeyAndOrderFront(nil)
        Task {
            await model.bringBack()
            if let f = desk.kept.folder { model.openFolderAgain(URL(fileURLWithPath: f)) }
            isReady = true
            let all = waiting
            waiting = []
            await model.open(all)
            NSApp.activate()
        }
        // Files on a server tell nobody that they were changed
        Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { if NSApp.isActive { self?.model.look() } } }.tolerance = 2
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard isReady else { waiting += urls; return }
        window.makeKeyAndOrderFront(nil)
        Task { await model.open(urls) }
    }
    func applicationDidBecomeActive(_ notification: Notification) { guard isReady else { return }; model.look(); model.refreshFolder() }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// The red button closes the app, as there is only this window.
    func windowShouldClose(_ sender: NSWindow) -> Bool { NSApp.terminate(nil); return false }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        // Without open work nothing may hold up logging out
        model.docs.forEach { $0.editor.finish() }
        if model.docs.allSatisfy(\.isDone), model.desk.copying == 0 || hasWaited { return .terminateNow }
        guard !isQuitting else { return .terminateCancel }
        isQuitting = true
        // Not terminateLater: that would stop the window's own questions from being drawn on some systems
        Task {
            let isFine = await model.readyToQuit()
            // A copy that is not wanted any more must be gone, or it would come back at the next start
            for _ in 0..<150 where isFine && model.desk.copying > 0 { try? await Task.sleep(for: .milliseconds(20)) }
            hasWaited = isFine
            isQuitting = false
            if isFine { model.docs = []; NSApp.terminate(nil) }
        }
        return .terminateCancel
    }

    // MARK: Menu

    private func menu() -> NSMenu {
        let main = MainMenu.make(app: "Novrin Markdown", extra: Command.menus(recent: recentMenu))
        guard let edit = main.items.first(where: { $0.submenu?.title == "Edit" }), let e = edit.submenu else { return main }
        // File, Edit, then ours
        main.removeItem(edit)
        main.insertItem(edit, at: 2)
        e.item(withTitle: "Undo")?.action = #selector(undoText(_:))
        e.item(withTitle: "Redo")?.action = #selector(redoText(_:))
        e.item(withTitle: "Redo")?.keyEquivalent = "Z"
        if let n = e.items.firstIndex(where: { $0.title == "Copy" }) { e.insertItem(Command.copyFormatted.item(), at: n + 1) }
        for c in [nil, Command.find, .findNext, .findPrevious, .useSelection, .searchFolder, nil, .spells] { e.addItem(c?.item() ?? .separator()) }
        return main
    }
    @objc func command(_ sender: NSMenuItem) { if let c = Command(rawValue: sender.tag) { c.run(model) } }

    /// A search field has its own way back; everything else is the text's.
    private var manager: UndoManager? {
        if let t = NSApp.keyWindow?.firstResponder as? NSText, t.isFieldEditor { return t.undoManager }
        return model?.current?.undo
    }
    @objc func undoText(_ sender: Any?) { model.current?.editor.finish(); manager?.undo() }
    @objc func redoText(_ sender: Any?) { model.current?.editor.finish(); manager?.redo() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(undoText(_:)): item.title = manager?.undoMenuItemTitle ?? "Undo"; return manager?.canUndo == true && model.sheet == nil
        case #selector(redoText(_:)): item.title = manager?.redoMenuItemTitle ?? "Redo"; return manager?.canRedo == true && model.sheet == nil
        case #selector(command(_:)):
            guard let c = Command(rawValue: item.tag) else { return false }
            if let on = c.isOn(model) { item.state = on ? .on : .off }
            return c.isPossible(model)
        default: return true
        }
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for f in model?.desk.kept.recent ?? [] {
            let i = NSMenuItem(title: (f as NSString).lastPathComponent, action: #selector(openRecent(_:)), keyEquivalent: "")
            i.target = self; i.representedObject = f; i.toolTip = f
            menu.addItem(i)
        }
        if menu.items.isEmpty { menu.addItem(NSMenuItem(title: "Nothing yet", action: nil, keyEquivalent: "")) }
    }
    @objc private func openRecent(_ sender: NSMenuItem) { if let f = sender.representedObject as? String { Task { await model.open([URL(fileURLWithPath: f)]) } } }
}

IconExport.runIfAsked(emblem: .markdown, palette: .teal)
let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApp.setActivationPolicy(.regular)
NSApp.run()
