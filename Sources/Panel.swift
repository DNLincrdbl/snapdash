import AppKit

final class KeyPanel: NSPanel {
    var onCommand: ((NSEvent) -> Bool)?
    var onSwipe: ((NSEvent) -> Void)?
    var onEvent: ((NSEvent) -> Bool)?
    private var swiping = false
    override var canBecomeKey: Bool { true }

    /// Egy mozdulat vagy vízszintes, vagy függőleges: az elején eldől, és végig az marad.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .scrollWheel {
            if event.phase.contains(.began) || event.phase.contains(.mayBegin) || (event.phase.isEmpty && event.momentumPhase.isEmpty) { swiping = false }
            if !swiping, event.momentumPhase.isEmpty, abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) { swiping = true }
            if swiping { onSwipe?(event); return }
        }
        if event.type == .keyDown || event.type == .leftMouseDown, onEvent?(event) == true { return }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if onCommand?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }
}

final class Generation {
    private let lock = NSLock()
    private var value = 0
    func next() -> Int { lock.lock(); defer { lock.unlock() }; value += 1; return value }
    func isCurrent(_ v: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return v == value }
}

@MainActor
final class SearchPanel: NSObject, @preconcurrency NSTextFieldDelegate, @preconcurrency NSWindowDelegate {
    private let engine: Engine
    private let panel: KeyPanel
    private let root: RootView
    private let column = StatsColumn(frame: .zero)
    private static let width = Look.width + StatCard.gap + StatCard.width // a sáv szélessége
    private let favorites = FavoritesColumn(frame: NSRect(x: 0, y: 0, width: FavoritesColumn.width, height: Look.height))
    private let glass: GlassView
    private let content = NSView(frame: .zero)
    private var collapsed = false
    private var top: CGFloat = 0
    private static let height = Look.height + AppStrip.height // a kereső és alatta a futó appok
    // A sáv külön, árnyék nélküli ablak: a mozgó képek alatt így nem marad ott a rendszer árnyéka.
    private let stripPanel: NSPanel
    private let strip = AppStrip(frame: NSRect(x: 0, y: 0, width: Look.width + StatCard.gap + StatCard.width, height: AppStrip.height))
    private let queue = DispatchQueue(label: "hu.noctra.snapdash.search", qos: .userInteractive)
    private let generation = Generation()
    private var results: [Result] = []
    private var selected = 0
    private let home: String
    private let support: String
    private var terms: [TermSession] = []
    private var current = 0
    private var term: TermSession? { terms.indices.contains(current) ? terms[current] : nil }
    private var lastEsc = Date.distantPast
    var onRunning: (() -> Void)?
    var onSettings: (() -> Void)?

    /// Ami a háttérben fut a terminálokban, a menüsornak.
    var running: [(command: String, since: Date)] { terms.compactMap { t in t.state.command.map { ($0, t.state.since) } } }

    private var inTerminal = false
    private var hiddenAt = Date.distantPast
    private var clock: Timer?
    private var category = "All"
    private var shownFor = ""        // ehhez a szöveghez tartoznak a kint lévő találatok
    private var stats: SystemStats!
    private var pendingEnter = false // Enter még a találatok megérkezése előtt
    var onOpen: (() -> Void)?
    var runCommand: ((String) -> Void)?

    init(engine: Engine, home: String, support: String) {
        self.engine = engine
        self.home = home
        self.support = support
        let rect = NSRect(x: 0, y: 0, width: Look.width, height: Look.height)
        panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: Look.height), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        root = RootView(frame: rect)
        glass = GlassView(rect, radius: Look.radius)
        stripPanel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: AppStrip.height),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        panel.level = .modalPanel
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = false // a kereső és a kártyák közti rés se engedje át a görgetést
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.delegate = self
        glass.addSubview(root)
        for v in [favorites, glass, column] as [NSView] { content.addSubview(v) }
        column.setFrameSize(NSSize(width: StatCard.width, height: Look.height))
        favorites.onOpen = { [weak self] r in self?.openFavorite(r) }
        panel.contentView = content
        stripPanel.level = panel.level
        stripPanel.collectionBehavior = panel.collectionBehavior
        stripPanel.isOpaque = false
        // A macOS az átlátszó részeken átengedné az egeret a mögöttes appnak. Kimondott hamis érték kell,
        // meg egy szemmel láthatatlan alap, hogy a képek közötti hely is a sávé legyen.
        stripPanel.ignoresMouseEvents = false
        stripPanel.backgroundColor = NSColor(white: 0.5, alpha: 0.01)
        stripPanel.hasShadow = false
        stripPanel.hidesOnDeactivate = false
        stripPanel.isReleasedWhenClosed = false
        stripPanel.animationBehavior = .none
        stripPanel.contentView = strip
        root.field.delegate = self
        root.chips.onPick = { [weak self] i in self?.pickCategory(i) }
        let hover: (Int) -> Void = { [weak self] i in
            guard let self = self, self.root.actionMenu.isHidden else { return }
            self.select(i, scroll: false)
        }
        let click: (Int) -> Void = { [weak self] i in
            guard let self = self else { return }
            if !self.root.actionMenu.isHidden { self.root.actionMenu.isHidden = true; return }
            self.select(i, scroll: false)
            self.act(.open)
        }
        root.list.onHover = hover
        root.list.onClick = click
        root.grid.onHover = hover
        root.grid.onClick = click
        root.actionMenu.onPick = { [weak self] a in self?.act(a.kind) }
        stats = SystemStats { [weak self] s in
            DispatchQueue.main.async { self?.column.show(s) }
        }
        strip.onSelect = { [weak self] name in
            guard let self = self, !self.inTerminal else { return }
            if let n = name { self.root.stripFooter("Switch to " + n) } else { self.root.select(self.selected, action: self.actions().first?.title, scroll: false) }
        }
        strip.onOpen = { [weak self] a in self?.switchTo(a) }
        strip.onEmpty = { [weak self] in self?.hide() }
        strip.onNeedsCapture = { [weak self] in self?.checkCapture() }
        panel.onEvent = { [weak self] e in
            guard let self = self, self.inTerminal, let t = self.term else { return false }
            if e.type == .keyDown { return self.leaves(e, t) || t.key(e) }
            t.dropLine()
            return false
        }
        panel.onSwipe = { [weak self] e in if Prefs.bool("showStrip") { self?.strip.swipe(e) } }
        root.tabs.onPick = { [weak self] i in self?.pickTab(i) }
        root.header.home = home
        root.header.onBack = { [weak self] in self?.closeTerminal() }
        panel.onCommand = { [weak self] e in self?.shortcut(e) ?? false }
        panel.layoutIfNeeded()
    }

    // MARK: Megjelenés

    /// A beállítások azonnal látszanak, nyitott ablaknál is.
    func restyle() {
        engine.searchFiles = Prefs.bool("searchFiles")
        engine.webResults = Prefs.bool("webResults")
        panel.appearance = Theme.current.appearance
        stripPanel.appearance = Theme.current.appearance
        column.isHidden = !Prefs.bool("showStats")
        favorites.isHidden = !Prefs.bool("showFavorites")
        terms.forEach { $0.restyle() }
        refreshFavorites()
        if panel.isVisible { layoutPanels() }
    }

    /// A látható részek együtt állnak a képernyő közepén.
    private func layoutPanels() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let f = screen?.visibleFrame else { return }
        let strip = Prefs.bool("showStrip")
        let left = Prefs.bool("showFavorites") ? FavoritesColumn.width + FavoritesColumn.gap : 0
        let right = Prefs.bool("showStats") ? StatCard.gap + StatCard.width : 0
        let width = left + Look.width + right, height = Look.height + (strip ? AppStrip.height : 0)
        // Kis kijelzőn sem lóg a menüsor alá.
        let middle = min(screen?.frame.midY ?? f.midY, f.maxY - 8 - height / 2), center = screen?.frame.midX ?? f.midX
        top = (middle + height / 2).rounded()
        let h = collapsed ? Look.bar : Look.height
        panel.setFrame(NSRect(x: (center - width / 2).rounded(), y: top - h, width: width, height: h), display: false)
        content.frame = NSRect(x: 0, y: 0, width: width, height: h)
        favorites.setFrameOrigin(NSPoint(x: 0, y: h - Look.height))
        glass.frame = NSRect(x: left, y: 0, width: Look.width, height: h)
        root.frame = NSRect(x: 0, y: h - Look.height, width: Look.width, height: Look.height) // felül marad, alul vágódik
        column.setFrameOrigin(NSPoint(x: left + Look.width + StatCard.gap, y: h - Look.height))
        root.collapse(collapsed)
        stripPanel.setFrame(NSRect(x: (center - Self.width / 2).rounded(), y: top - Look.height - AppStrip.height,
                                   width: Self.width, height: AppStrip.height), display: true)
        panel.display()
        panel.invalidateShadow()
    }

    /// Kompakt módban üresen csak a sáv van kint; gépelésre vagy ↓-ra kinyílik.
    private func setCollapsed(_ on: Bool) {
        guard on != collapsed else { return }
        collapsed = on
        if panel.isVisible { layoutPanels() }
    }

    // MARK: Kedvencek

    private func currentFavorites() -> [Result] {
        engine.favorites(auto: Prefs.bool("favoritesAuto"), picks: Prefs.list("favorites"), running: runningApps())
    }

    private func refreshFavorites() {
        if Prefs.bool("showFavorites") { favorites.show(currentFavorites(), running: Set(runningApps())) }
    }

    private func openFavorite(_ r: Result) {
        guard let p = r.path else { return }
        hide()
        let usage = engine.usage
        queue.async { usage.record(r.key, query: "") }
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: p), configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }

    /// Automatikus listánál a mostani lista lesz az alap, így semmi nem tűnik el, amikor hozzáadsz egyet.
    private func toggleFavorite(_ path: String) {
        var list = currentFavorites().compactMap { $0.path }
        if let i = list.firstIndex(of: path) { list.remove(at: i) } else {
            if list.count >= Engine.maxFavorites { list.removeLast() }
            list.append(path)
        }
        Prefs.set("favorites", list)
        Prefs.set("favoritesAuto", false)
    }

    func toggle() { panel.isVisible ? hide() : show() }

    func show() {
        onOpen?()
        // Ha a terminálból kattintottál el és még fut valami (vagy csak most volt), oda térsz vissza.
        let back = inTerminal && term != nil && (term!.busy || Date().timeIntervalSince(hiddenAt) < 120)
        if !back {
            inTerminal = false
            root.field.stringValue = ""
            clear()
        }
        refreshFavorites()
        layoutPanels()
        if Prefs.bool("showStats") { stats.start() }
        if Prefs.bool("showStrip") { strip.open() }
        panel.makeKeyAndOrderFront(nil)
        if Prefs.bool("showStrip") { panel.addChildWindow(stripPanel, ordered: .above) }
        if back { focusTerminal() } else { focusField() }
    }

    private func focusField() {
        panel.makeFirstResponder(root.field)
        (root.field.currentEditor() as? NSTextView)?.insertionPointColor = Look.accent
    }

    /// A ⌘Tab nyitott kereső fölött is működik: előbb a kereső csukódik be.
    func dismiss() { if panel.isVisible { hide() } }

    func hide() {
        _ = generation.next()
        pendingEnter = false
        stats.stop()
        strip.close()
        clock?.invalidate()
        clock = nil
        hiddenAt = Date()
        panel.removeChildWindow(stripPanel)
        stripPanel.orderOut(nil)
        panel.orderOut(nil)
    }

    func windowDidResignKey(_ notification: Notification) { hide() }

    private func clear() {
        _ = generation.next()
        pendingEnter = false
        category = "All"
        if Prefs.collapses {
            apply([], for: "", collapse: true)
            return
        }
        showSuggestions()
    }

    private func showSuggestions() {
        var list = engine.suggestions(running: runningApps())
        if !running.isEmpty {
            list.insert(Result(kind: .command, key: "cmd:" + Engine.termCommand, title: "Terminal",
                               subtitle: running.map { $0.command }.joined(separator: "  ·  "), symbol: "terminal.fill", section: "Running"), at: 0)
        }
        apply(list, for: "")
    }

    private func runningApps() -> [String] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap { $0.bundleURL?.path }
    }

    private func switchTo(_ a: NSRunningApplication) {
        hide()
        guard let u = a.bundleURL else { a.activate(); return }
        NSWorkspace.shared.openApplication(at: u, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }

    /// Ha időközben megadtad a képernyőfelvételi engedélyt, az app magától újraindul, hogy élni tudjon vele.
    private func checkCapture() {
        guard let exe = Bundle.main.executableURL else { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let c = Process()
            c.executableURL = exe
            c.arguments = ["--capture-check"]
            guard (try? c.run()) != nil else { return }
            c.waitUntilExit()
            guard c.terminationStatus == 0 else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                // Futó terminált nem szakítunk meg, és egy indulásnál csak egyszer próbáljuk.
                if !self.terms.isEmpty || CommandLine.arguments.contains("--show") {
                    self.strip.say("Quit and reopen Snapdash to see windows")
                } else { self.relaunch() }
            }
        }
    }

    private func relaunch() {
        let c = NSWorkspace.OpenConfiguration()
        c.createsNewApplicationInstance = true
        c.arguments = ["--show"]
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: c) { _, error in
            if error == nil { DispatchQueue.main.async { NSApp.terminate(nil) } }
        }
    }

    // MARK: Terminál

    func stop() { terms.forEach { $0.stop() } }

    /// Kilépés a keresőbe: dupla Esc, vagy Backspace üres sornál. Ami fut, fut tovább.
    private func leaves(_ e: NSEvent, _ t: TermSession) -> Bool {
        let plain = e.modifierFlags.intersection([.command, .control, .option]).isEmpty
        if e.keyCode == 53, plain, !e.isARepeat, !t.programReadsKeys {
            if Date().timeIntervalSince(lastEsc) < 0.45 {
                lastEsc = .distantPast
                closeTerminal()
                return true
            }
            lastEsc = Date()
            return false
        }
        lastEsc = .distantPast
        // Nyomva tartott Backspace nem lép ki, hogy sortörlés közben ne dobjon ki véletlenül.
        if e.keyCode == 51, plain, !e.isARepeat, t.atBlankPrompt { closeTerminal(); return true }
        return false
    }

    /// Parancshoz és mappához szabad terminált keres; ha mindben fut valami, újat nyit.
    private func openTerminal(command: String = "", at dir: String? = nil) {
        _ = generation.next()
        engine.usage.record("cmd:" + Engine.termCommand, query: "")
        if term == nil || (!command.isEmpty || dir != nil) && term!.busy {
            if term != nil, let i = terms.firstIndex(where: { !$0.busy }) { current = i } else { addTerminal(at: dir ?? home) }
        }
        if let t = term {
            if let d = dir, d != t.state.cwd { t.run("cd " + shellQuote(d)) }
            if !command.isEmpty { t.run(command) }
        }
        inTerminal = true
        focusTerminal()
    }

    private func addTerminal(at dir: String) {
        let s = TermSession(frame: RootView.termFrame, cwd: dir, support: support)
        s.onChange = { [weak self] in
            self?.refreshTerminal()
            self?.onRunning?()
        }
        s.onExit = { [weak self, weak s] in
            guard let self = self, let i = self.terms.firstIndex(where: { $0 === s }) else { return }
            self.terms.remove(at: i)
            if i < self.current || self.current >= self.terms.count { self.current = max(0, self.current - 1) }
            self.onRunning?()
            guard self.inTerminal else { return }
            if self.terms.isEmpty { self.closeTerminal() } else { self.focusTerminal() }
        }
        terms.append(s)
        current = terms.count - 1
    }

    private func pickTab(_ i: Int) {
        guard terms.indices.contains(i) else { return }
        current = i
        focusTerminal()
    }

    func showTerminal() {
        if !panel.isVisible { show() }
        if let i = terms.firstIndex(where: { $0.busy }), term?.busy != true { current = i }
        openTerminal()
    }

    private func focusTerminal() {
        guard let t = term else { return }
        setCollapsed(false)
        root.showTerminal(t.view)
        panel.makeFirstResponder(t.view)
        refreshTerminal()
    }

    private func closeTerminal() {
        inTerminal = false
        clock?.invalidate()
        clock = nil
        root.field.stringValue = ""
        clear()
        focusField()
    }

    private func refreshTerminal() {
        guard inTerminal, panel.isVisible, let t = term else { return }
        root.header.show(t.state)
        root.terminalFooter("zsh  ·  " + t.size, tabs: terms.map { ($0.tabName, $0.busy) }, current: current)
        // Másodpercenként csak akkor ketyeg, ha látszik és fut valami.
        if t.busy, clock == nil {
            let c = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshTerminal() }
            }
            c.tolerance = 0.2
            RunLoop.main.add(c, forMode: .common)
            clock = c
        } else if !t.busy, clock != nil {
            clock?.invalidate()
            clock = nil
        }
    }

    private func terminalShortcut(_ e: NSEvent) -> Bool {
        guard let t = term, e.modifierFlags.contains(.command), !e.modifierFlags.contains(.control) else { return false }
        switch e.charactersIgnoringModifiers ?? "" {
        case "w": closeTerminal()
        case "W": t.stop() // ⌘⇧W: a fül bezárása, leáll, ami benne fut
        case "t":
            addTerminal(at: t.state.cwd)
            focusTerminal()
        case let n where Int(n).map { $0 >= 1 && $0 <= 9 } ?? false: pickTab(Int(n)! - 1)
        case "k": t.clear()
        case "c": if let l = t.line { copy(l) } else { t.view.copy(self) }
        case "x":
            guard let l = t.line else { return true }
            copy(l)
            t.eraseLine()
        case "v":
            t.eraseLine()
            t.view.paste(self)
        case "a": t.selectLine()
        case "+", "=": t.zoom(1)
        case "-": t.zoom(-1)
        case "0": t.zoom(0)
        default: return false
        }
        return true
    }

    // MARK: Apprács

    private func showGrid(_ filter: String) {
        _ = generation.next()
        setCollapsed(false)
        let categories = engine.usedCategories()
        if !categories.contains(category) { category = "All" }
        let g = engine.appGrid(filter: filter, category: category, running: runningApps(), columns: GridView.columns)
        results = g.items
        shownFor = root.field.stringValue
        selected = 0
        root.actionMenu.isHidden = true
        root.showGrid(g.items, frequent: g.frequent, categories: categories, category: categories.firstIndex(of: category) ?? 0)
        root.select(0, action: actions().first?.title, scroll: true)
    }

    private func pickCategory(_ i: Int) {
        let all = engine.usedCategories()
        guard let filter = Engine.gridFilter(root.field.stringValue), !all.isEmpty else { return }
        category = all[(i + all.count) % all.count]
        showGrid(filter)
    }

    private func stepCategory(_ d: Int) {
        pickCategory((engine.usedCategories().firstIndex(of: category) ?? 0) + d)
    }

    private func moveInGrid(_ dx: Int, _ dy: Int) {
        guard !results.isEmpty else { return }
        select(root.grid.neighbour(of: selected, dx: dx, dy: dy), scroll: true)
    }

    private func apply(_ r: [Result], for text: String, collapse: Bool = false) {
        setCollapsed(collapse)
        results = r
        shownFor = text
        selected = 0
        root.actionMenu.isHidden = true
        root.show(r)
        root.select(0, action: actions().first?.title, scroll: true)
    }

    // MARK: Keresés

    func controlTextDidChange(_ obj: Notification) {
        pendingEnter = false
        strip.unfocus()
        root.actionMenu.isHidden = true
        let text = root.field.stringValue
        if text.trimmingCharacters(in: .whitespaces).isEmpty { clear(); return }
        if let filter = Engine.gridFilter(text) { showGrid(filter); return }
        category = "All"
        let g = generation.next()
        let gen = generation, engine = self.engine
        queue.async { [weak self] in
            guard gen.isCurrent(g) else { return }
            let r = engine.search(text) { !gen.isCurrent(g) }
            DispatchQueue.main.async { [weak self] in
                guard let self = self, gen.isCurrent(g) else { return }
                self.apply(r, for: text)
                if self.pendingEnter { self.pendingEnter = false; self.act(.open) }
            }
        }
    }

    // MARK: Billentyűk

    func control(_ control: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
        let menu = root.actionMenu
        if menu.isHidden, !root.showsGrid, Prefs.bool("showStrip") {
            let left = s == #selector(NSResponder.moveLeft(_:)), right = s == #selector(NSResponder.moveRight(_:))
            if left || right, strip.focused || root.field.stringValue.isEmpty { strip.moveSelection(right ? 1 : -1); return true }
        }
        if collapsed, s == #selector(NSResponder.moveDown(_:)) { showSuggestions(); return true }
        if strip.focused {
            if s == #selector(NSResponder.insertNewline(_:)) { strip.openSelected(); return true }
            strip.unfocus()
            if s == #selector(NSResponder.cancelOperation(_:)) { return true }
        }
        if s == #selector(NSResponder.insertTab(_:)), menu.isHidden, let c = Engine.terminalQuery(root.field.stringValue) {
            openTerminal(command: c)
            return true
        }
        if root.showsGrid && menu.isHidden {
            switch s {
            case #selector(NSResponder.moveDown(_:)): moveInGrid(0, 1); return true
            case #selector(NSResponder.moveUp(_:)): moveInGrid(0, -1); return true
            case #selector(NSResponder.moveLeft(_:)): moveInGrid(-1, 0); return true
            case #selector(NSResponder.moveRight(_:)): moveInGrid(1, 0); return true
            case #selector(NSResponder.insertTab(_:)): stepCategory(1); return true
            case #selector(NSResponder.insertBacktab(_:)): stepCategory(-1); return true
            default: break
            }
        }
        switch s {
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertTab(_:)):
            menu.isHidden ? move(1) : menu.select(menu.selected + 1)
        case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.insertBacktab(_:)):
            menu.isHidden ? move(-1) : menu.select(menu.selected - 1)
        case #selector(NSResponder.insertNewline(_:)):
            if !menu.isHidden { act(menu.actions[menu.selected].kind)
            } else if shownFor == root.field.stringValue { act(.open)
            } else { pendingEnter = true }
        case #selector(NSResponder.cancelOperation(_:)):
            if !menu.isHidden { menu.isHidden = true
            } else if root.field.stringValue.isEmpty { hide()
            } else { root.field.stringValue = ""; clear() }
        default: return false
        }
        return true
    }

    private func shortcut(_ e: NSEvent) -> Bool {
        if e.modifierFlags.contains(.command), e.charactersIgnoringModifiers == "," { hide(); onSettings?(); return true }
        if inTerminal { return terminalShortcut(e) }
        guard e.modifierFlags.intersection([.command, .shift, .option, .control]) == .command else { return false }
        strip.unfocus()
        if e.keyCode == 36 || e.keyCode == 76 { act(.reveal); return true }
        let ch = e.charactersIgnoringModifiers ?? ""
        if ch == "k" {
            if root.actionMenu.isHidden, results.indices.contains(selected) { root.actionMenu.show(actions()) } else { root.actionMenu.isHidden = true }
            return true
        }
        if ch == "t", results.indices.contains(selected), results[selected].kind == .folder || results[selected].kind == .file {
            act(.terminal)
            return true
        }
        if let n = Int(ch), n >= 1, n <= Engine.maxFavorites, Prefs.bool("showFavorites") { favorites.open(n - 1); return true }
        if ch == "d", results.indices.contains(selected), results[selected].kind == .app { act(.favorite); return true }
        if let n = Int(ch), n >= 1, n <= results.count { select(n - 1, scroll: true); act(.open); return true }
        if ch == "c", (root.field.currentEditor()?.selectedRange.length ?? 0) == 0, results.indices.contains(selected) {
            act(.copy)
            return true
        }
        return false
    }

    private func move(_ d: Int) {
        guard !results.isEmpty else { return }
        select((selected + d + results.count) % results.count, scroll: true)
    }

    private func select(_ i: Int, scroll: Bool) {
        guard results.indices.contains(i), i != selected || scroll else { return }
        selected = i
        root.select(i, action: actions().first?.title, scroll: scroll)
    }

    // MARK: Műveletek

    private func actions() -> [Action] {
        guard results.indices.contains(selected) else { return [] }
        switch results[selected].kind {
        case .app, .file, .folder:
            let term = results[selected].kind == .app ? [] : [Action(kind: .terminal, title: "Open in Terminal", keys: ["⌘", "T"])]
            let path = results[selected].path ?? "", isFavorite = currentFavorites().contains { $0.path == path }
            let favorite = results[selected].kind == .app ? [Action(kind: .favorite, title: isFavorite ? "Remove from Favorites" : "Add to Favorites", keys: ["⌘", "D"])] : []
            return [Action(kind: .open, title: "Open", keys: ["↩"]),
                    Action(kind: .reveal, title: "Show in Finder", keys: ["⌘", "↩"])] + term + favorite + [
                    Action(kind: .copy, title: "Copy Path", keys: ["⌘", "C"]),
                    Action(kind: .copyName, title: "Copy Name", keys: [])]
        case .command: return [Action(kind: .open, title: "Run", keys: ["↩"])]
        case .calc: return [Action(kind: .open, title: "Copy Result", keys: ["↩"])]
        case .web: return [Action(kind: .open, title: "Open in Browser", keys: ["↩"]),
                           Action(kind: .copy, title: "Copy Link", keys: ["⌘", "C"])]
        }
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }

    private func act(_ action: Action.Kind) {
        guard results.indices.contains(selected) else { return }
        let r = results[selected], query = root.showsGrid ? "" : shownFor
        if action == .open, r.key == "cmd:" + Engine.appsCommand { // helyben vált, az ablak nyitva marad
            root.field.stringValue = "apps"
            root.field.currentEditor()?.selectedRange = NSRange(location: 4, length: 0)
            showGrid("")
            return
        }
        if action == .open, r.key == "cmd:" + Engine.termCommand {
            openTerminal(command: Engine.terminalQuery(shownFor) ?? "")
            return
        }
        if action == .favorite, let p = r.path {
            root.actionMenu.isHidden = true
            toggleFavorite(p)
            return
        }
        if action == .terminal, let p = r.path {
            openTerminal(at: r.kind == .folder ? p : (p as NSString).deletingLastPathComponent)
            return
        }
        hide()
        switch action {
        case .copy: copy(r.copy ?? r.path ?? r.url?.absoluteString ?? r.title); return
        case .copyName: copy(r.title); return
        case .open, .reveal, .terminal, .favorite: break
        }
        if let c = r.copy { copy(c); return }
        if let u = r.url { NSWorkspace.shared.open(u); return }
        let usage = engine.usage
        queue.async { usage.record(r.key, query: query) }
        if r.kind == .command { runCommand?(String(r.key.dropFirst(4))); return }
        guard let p = r.path else { return }
        let url = URL(fileURLWithPath: p)
        if action == .reveal {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else if r.kind == .app {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
        } else {
            NSWorkspace.shared.open(url)
        }
    }
}
