import AppKit
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, @preconcurrency NSApplicationDelegate, @preconcurrency NSMenuDelegate {
    private let home = NSHomeDirectory()
    private let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    private var engine: Engine!
    private var search: SearchPanel!
    private var hotKey: HotKey!
    private var status: NSStatusItem!
    private var indexer: Indexer!
    private var activity: NSObjectProtocol?
    private let runningItem = NSMenuItem(title: "", action: #selector(AppDelegate.openTerminal), keyEquivalent: "")
    private var lastAppScan = Date.distantPast
    private let shortcutMenu = NSMenu()
    private let loginItem = NSMenuItem(title: "Launch at Login", action: #selector(AppDelegate.toggleLogin), keyEquivalent: "")
    private let countItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        engine = Engine(usage: Usage(url: support.appendingPathComponent("Snapdash/usage.json")), commands: Self.commands, home: home)
        search = SearchPanel(engine: engine, home: home, support: support.appendingPathComponent("Snapdash").path)
        search.onOpen = { [weak self] in self?.scanAppsIfOld() }
        search.runCommand = { [weak self] in self?.run($0) }
        search.onRunning = { [weak self] in self?.runningChanged() }
        hotKey = HotKey { [weak self] in self?.search.toggle() }
        buildMenus()
        applyShortcut()

        let d = UserDefaults.standard
        if !d.bool(forKey: "firstRunDone") {
            d.set(true, forKey: "firstRunDone")
            try? SMAppService.mainApp.register()
            search.show()
        }
        if CommandLine.arguments.contains("--show") { search.show() }
        runningChanged()
        scanAppsIfOld()
        indexer = Indexer(engine: engine, home: home)
    }

    /// Ha fut valami a terminálban, kilépés előtt rákérdez, mert azzal együtt leállna.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let list = search.running
        guard !list.isEmpty else { return .terminateNow }
        let a = NSAlert()
        a.messageText = list.count == 1 ? "“\(list[0].command)” is still running" : "\(list.count) commands are still running"
        a.informativeText = "Quitting Snapdash stops everything running in its terminals."
        a.addButton(withTitle: "Cancel")
        a.addButton(withTitle: "Quit Anyway")
        NSApp.activate(ignoringOtherApps: true)
        return a.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    private func runningChanged() {
        let list = search.running
        status.button?.image = Look.symbol(list.isEmpty ? "magnifyingglass.circle.fill" : "terminal.fill", list.isEmpty ? 15 : 13, .semibold)
        // Amíg fut valami, a rendszer ne altassa el a háttérben lévő appot. A Mac elalvását ez nem gátolja.
        if list.isEmpty, let a = activity {
            ProcessInfo.processInfo.endActivity(a)
            activity = nil
        } else if !list.isEmpty, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Terminal command running")
        }
        // A build.sh ebből látja, hogy ne lője ki kérdés nélkül.
        try? list.map { $0.command }.joined(separator: "\n").write(to: support.appendingPathComponent("Snapdash/running"), atomically: true, encoding: .utf8)
    }

    func applicationWillTerminate(_ notification: Notification) { search.stop() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        search.show()
        return false
    }

    // MARK: Index

    private func scanAppsIfOld() {
        guard Date().timeIntervalSince(lastAppScan) > 60 else { return }
        lastAppScan = Date()
        let engine = self.engine!, home = self.home
        DispatchQueue.global(qos: .userInitiated).async {
            let apps = Apps.scan(home: home, known: engine.apps)
            engine.apps = apps
            for a in apps { _ = IconCache.shared.icon(a.path) }
        }
    }

    // MARK: Parancsok

    private static let commands = [
        Command(id: Engine.appsCommand, title: "Apps", symbol: "square.grid.3x3.fill", names: ["Apps", "Applications", "Launchpad", "Alkalmazások"].map(Name.init)),
        Command(id: Engine.termCommand, title: "Terminal", symbol: "terminal.fill", names: ["Terminal", "Shell", "Console"].map(Name.init)),
        Command(id: "dark", title: "Toggle Dark Mode", symbol: "circle.lefthalf.filled", names: ["Toggle Dark Mode", "Light Mode", "Sötét mód", "Világos mód"].map(Name.init)),
        Command(id: "display", title: "Turn Off Display", symbol: "display", names: ["Turn Off Display", "Képernyő kikapcsolása"].map(Name.init)),
        Command(id: "sleep", title: "Sleep", symbol: "moon.fill", names: ["Sleep", "Alvás"].map(Name.init)),
        Command(id: "reindex", title: "Rebuild File Index", symbol: "arrow.clockwise", names: ["Rebuild File Index", "Reindex"].map(Name.init)),
        Command(id: "quit", title: "Quit Snapdash", symbol: "power", names: [Name("Quit Snapdash")]),
    ]

    private func run(_ id: String) {
        switch id {
        case "dark": launch("/usr/bin/osascript", ["-e", "tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode"])
        case "display": launch("/usr/bin/pmset", ["displaysleepnow"])
        case "sleep": launch("/usr/bin/pmset", ["sleepnow"])
        case "reindex": indexer.rebuild()
        case "quit": NSApp.terminate(nil)
        default: break
        }
    }

    private func launch(_ path: String, _ args: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        try? p.run()
    }

    // MARK: Menü

    private func buildMenus() {
        // Láthatatlan főmenü: ettől működik a ⌘A, ⌘V, ⌘X és ⌘Z a keresőben.
        let main = NSMenu(), editItem = NSMenuItem(), edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main

        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = Look.symbol("magnifyingglass.circle.fill", 15, .semibold)
        let menu = NSMenu()
        menu.delegate = self
        add(menu, "Open Snapdash", #selector(openSearch))
        runningItem.target = self
        runningItem.isHidden = true
        menu.addItem(runningItem)
        menu.addItem(.separator())
        let s = NSMenuItem(title: "Shortcut", action: nil, keyEquivalent: "")
        for (i, x) in Shortcut.all.enumerated() {
            let item = NSMenuItem(title: x.label, action: #selector(pickShortcut(_:)), keyEquivalent: "")
            item.target = self
            item.tag = i
            shortcutMenu.addItem(item)
        }
        s.submenu = shortcutMenu
        menu.addItem(s)
        loginItem.target = self
        menu.addItem(loginItem)
        menu.addItem(.separator())
        countItem.isEnabled = false
        menu.addItem(countItem)
        add(menu, "Quit", #selector(quit))
        status.menu = menu
    }

    private func add(_ menu: NSMenu, _ title: String, _ action: Selector) {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
        i.target = self
        menu.addItem(i)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        let list = search.running
        runningItem.isHidden = list.isEmpty
        if let r = list.first {
            runningItem.title = "Running: \(r.command.prefix(40))  " + shortDuration(Date().timeIntervalSince(r.since)) + (list.count > 1 ? "  +\(list.count - 1)" : "")
        }
        let n = engine.index?.count ?? 0
        countItem.title = n == 0 ? "Indexing files…" : "\(Calculator.format(Double(n), grouping: true)) files and folders"
    }

    private func applyShortcut() {
        let id = UserDefaults.standard.string(forKey: "shortcut") ?? "cmdshift"
        let i = Shortcut.all.firstIndex { $0.id == id } ?? 0
        hotKey.set(Shortcut.all[i])
        for item in shortcutMenu.items { item.state = item.tag == i ? .on : .off }
    }

    @objc private func openTerminal() { search.showTerminal() }
    @objc private func openSearch() { search.show() }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func pickShortcut(_ sender: NSMenuItem) {
        UserDefaults.standard.set(Shortcut.all[sender.tag].id, forKey: "shortcut")
        applyShortcut()
    }
    @objc private func toggleLogin() {
        let s = SMAppService.mainApp
        if s.status == .enabled { try? s.unregister() } else { try? s.register() }
    }
}

// Egy friss folyamat rögtön látja az új engedélyt, a már futó app csak újraindítás után.
if CommandLine.arguments.contains("--capture-check") { exit(CGPreflightScreenCaptureAccess() ? 0 : 1) }

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate // gyenge hivatkozás, ezért kell alább életben tartani
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
