import AppKit
import SwiftTerm

/// A terminál színei a két módhoz. A 16 alapszín saját, a Snapdash narancsához hangolva.
@MainActor
enum TermTheme {
    private static let dark: [Int] = [
        0x3A3D44, 0xFF6B60, 0x7ED491, 0xFFC46B, 0x7AB8FF, 0xD9A1FF, 0x6FDCD5, 0xD5D7DC,
        0x777C86, 0xFF8F85, 0xA2E6B0, 0xFFD993, 0xA3CEFF, 0xE6C2FF, 0x9AECE6, 0xFFFFFF,
    ]
    private static let light: [Int] = [
        0x2B2D31, 0xC93A2E, 0x23834A, 0xA8660A, 0x1F66C2, 0x8A45BF, 0x0F7F7A, 0x5E626B,
        0x7D828C, 0xDE4B3E, 0x2D9A59, 0xC27A12, 0x2F7BE0, 0xA05AD6, 0x17948E, 0x17181A,
    ]
    static let green = Look.dynamic(light: Look.rgb(0x23834A), dark: Look.rgb(0x7ED491))
    static let red = Look.dynamic(light: Look.rgb(0xC93A2E), dark: Look.rgb(0xFF6B60))

    static func font(_ size: CGFloat) -> NSFont {
        // Ha van ikonos (Nerd) betűkészleted, a promptod jelei is rendesen látszanak.
        let have = NSFontManager.shared.availableFontFamilies
        let wish = ["MesloLGS NF", "JetBrainsMono Nerd Font Mono", "JetBrainsMono Nerd Font", "FiraCode Nerd Font", "Hack Nerd Font"]
        if let f = wish.first(where: { have.contains($0) }) ?? have.first(where: { $0.hasSuffix("Nerd Font Mono") }),
           let font = NSFont(descriptor: NSFontDescriptor(fontAttributes: [.family: f]), size: size) { return font }
        return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    static func apply(to v: TerminalView, dark isDark: Bool) {
        v.installColors((isDark ? dark : light).map {
            SwiftTerm.Color(red: UInt16($0 >> 16 & 255) * 257, green: UInt16($0 >> 8 & 255) * 257, blue: UInt16($0 & 255) * 257)
        })
        v.nativeForegroundColor = Look.rgb(isDark ? 0xE9EAED : 0x1C1D20)
        v.nativeBackgroundColor = Look.rgb(isDark ? 0x1B1C1F : 0xF7F7F8, 0) // átlátszó: az ablak üvege látszik mögötte
        v.selectedTextBackgroundColor = Look.rgb(Theme.accentHex, 0.32)
        v.caretColor = Look.accent
    }
}

final class ShellView: LocalProcessTerminalView {
    var onOutput: ((ArraySlice<UInt8>) -> Void)?
    var onAppearance: (() -> Void)?

    override func dataReceived(slice: ArraySlice<UInt8>) {
        super.dataReceived(slice: slice)
        onOutput?(slice)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearance?()
    }
}

struct TermState {
    var cwd = ""
    var command: String?     // épp ez fut
    var since = Date()
    var last: (code: Int, seconds: Double)?
    var git: GitInfo?
    var server: URL?
}

/// Egy futó shell. Az ablak bezárása után is él, a háttérben.
@MainActor
final class TermSession: NSObject, @preconcurrency LocalProcessTerminalViewDelegate {
    let view: ShellView
    private(set) var state = TermState()
    private(set) var size = ""
    private var finder = ServerFinder()
    private var pending: [String] = []
    private var ready = false
    private var zsh = false
    private var blank = false     // üres a beírt sor
    private var searching = false // Ctrl-R: ilyenkor a Backspace a keresésé
    private(set) var line: String? // ⌘A után a kijelölt, beírt sor
    private var prefSize = CGFloat(Prefs.number("termFont"))
    private var fontSize = CGFloat(Prefs.number("termFont"))
    private let gitQueue = DispatchQueue(label: "hu.noctra.snapdash.git", qos: .utility)
    var onChange: (() -> Void)?
    var onExit: (() -> Void)?

    var busy: Bool { state.command != nil }

    /// Rövid név a fülre: ami fut, vagy a mappa.
    var tabName: String {
        if let c = state.command { return c.split(separator: " ").first.map(String.init) ?? c }
        let n = (state.cwd as NSString).lastPathComponent
        return state.cwd == NSHomeDirectory() ? "~" : n.isEmpty ? "/" : n
    }

    var atBlankPrompt: Bool { zsh && ready && !busy && blank && !searching && line == nil }

    /// A futó program maga olvassa-e a billentyűket (vim, htop, Claude Code). Ezeknél az Esc az övék marad.
    var programReadsKeys: Bool {
        guard busy else { return false }
        var t = termios()
        guard tcgetattr(view.process.childfd, &t) == 0 else { return true }
        return t.c_lflag & tcflag_t(ICANON) == 0
    }

    init(frame: NSRect, cwd: String, support: String) {
        view = ShellView(frame: frame, font: TermTheme.font(CGFloat(Prefs.number("termFont"))), options: TerminalOptions(cursorStyle: .steadyBar, scrollback: 5000))
        super.init()
        state.cwd = cwd
        view.optionAsMetaKey = Prefs.bool("termMeta") // magyar kiosztáson az Option írja a @ # { } [ ] jeleket
        view.bellStyle = .none
        view.processDelegate = self
        view.onAppearance = { [weak self] in self?.recolor() }
        view.onOutput = { [weak self] bytes in
            guard let self = self, self.busy, self.state.server == nil, let u = self.finder.scan(bytes) else { return }
            self.state.server = u
            self.onChange?()
        }
        recolor()
        view.terminal.registerOscHandler(code: ZshIntegration.code) { [weak self] bytes in
            if let e = ZshIntegration.event(bytes) { self?.handle(e) }
        }

        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        var env = SwiftTerm.Terminal.getEnvironmentVariables(termName: "xterm-256color")
        env += ["SNAPDASH_ACCENT=#" + String(format: "%06x", Theme.accentHex), "SHELL=\(shell)", "TERM_PROGRAM=Snapdash", "PATH=/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"]
        let own = ProcessInfo.processInfo.environment
        for k in ["TMPDIR", "SSH_AUTH_SOCK"] { if let v = own[k] { env.append("\(k)=\(v)") } }
        let dir = support + "/zsh"
        if shell.hasSuffix("/zsh"), ZshIntegration.install(in: dir) {
            zsh = true
            env.append("ZDOTDIR=\(dir)")
            if let z = own["ZDOTDIR"] { env.append("SNAPDASH_ZDOTDIR=\(z)") }
        } else { ready = true }
        // A kötőjeles név jelzi a shellnek, hogy bejelentkező shell: így áll be a rendes PATH.
        view.startProcess(executable: shell, args: [], environment: env,
                          execName: "-" + (shell as NSString).lastPathComponent, currentDirectory: cwd)
        updateSize()
        readGit()
    }

    // MARK: Parancsok

    func run(_ command: String) {
        if ready && !busy { type(command + "\n") } else { pending.append(command) }
    }

    private func type(_ s: String) { view.process.send(data: ArraySlice(Array(s.utf8))) }

    /// Ctrl-L: a képernyő törlése, a félig beírt parancs megmarad.
    func clear() { view.process.send(data: [12]) }

    func zoom(_ d: CGFloat) {
        fontSize = d == 0 ? CGFloat(Prefs.number("termFont")) : min(22, max(9, fontSize + d))
        view.font = TermTheme.font(fontSize)
        updateSize()
        onChange?()
    }

    /// Mint amikor egy terminálablakot bezársz: a shell és ami benne fut, leáll.
    /// Beállítás változott: színek, betűméret, Option billentyű.
    func restyle() {
        recolor()
        view.optionAsMetaKey = Prefs.bool("termMeta")
        let f = CGFloat(Prefs.number("termFont"))
        if f != prefSize { prefSize = f; zoom(0) }
    }

    func stop() { if view.process.shellPid > 0 { kill(view.process.shellPid, SIGHUP) } }

    // MARK: A beírt sor kijelölése

    /// ⌘A: a promptnál a beírt parancs, futó programnál a kurzor sora.
    func selectLine() {
        view.selectNone()
        if zsh && ready && !busy { type(ZshIntegration.select); return }
        view.selection.select(row: view.terminal.buffer.yDisp + view.terminal.getCursorLocation().y)
        view.needsDisplay = true
    }

    func dropLine(toStart: Bool = false) {
        guard line != nil else { return }
        line = nil
        type(toStart ? ZshIntegration.left : ZshIntegration.right)
    }

    func eraseLine() {
        guard line != nil else { return }
        line = nil
        type(ZshIntegration.erase)
    }

    /// Kijelölt sornál a billentyűk úgy működnek, mint egy szövegmezőben. Igaz, ha a terminálnak már nem kell megkapnia.
    func key(_ e: NSEvent) -> Bool {
        if e.modifierFlags.contains(.control), e.charactersIgnoringModifiers == "r" || e.charactersIgnoringModifiers == "s" { searching = true }
        guard line != nil, !e.modifierFlags.contains(.command) else { return false }
        switch e.keyCode {
        case 51, 117: eraseLine(); return true      // törlés
        case 53: dropLine(); return true            // Esc
        case 123: dropLine(toStart: true); return true
        case 124: dropLine(); return true
        default: break
        }
        let c = e.characters?.unicodeScalars.first?.value
        let printable = c == nil || (c! >= 32 && c! != 127 && !(0xF700...0xF8FF).contains(c!)) // nil: ékezetet váró billentyű
        if printable && !e.modifierFlags.contains(.control) { eraseLine() } else { dropLine() }
        return false
    }

    // MARK: Események

    private func handle(_ e: ZshIntegration.Event) {
        switch e {
        case .blank(let b):
            blank = b
            return
        case .line(let l):
            line = l
            return
        case .run(let c):
            line = nil
            state.command = c
            state.since = Date()
            state.server = nil
            finder.reset()
        case .done(let code, let dir):
            if busy { state.last = (code, Date().timeIntervalSince(state.since)) }
            state.command = nil
            state.server = nil
            state.cwd = dir
            blank = true
            searching = false
            readGit()
            if !ready || !pending.isEmpty {
                ready = true
                let next = pending
                pending = []
                // Megvárjuk, amíg a prompt kirajzolódik.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in next.forEach { self?.type($0 + "\n") } }
            }
        }
        onChange?()
    }

    private func readGit() {
        let dir = state.cwd
        gitQueue.async { [weak self] in
            let g = GitInfo.read(dir)
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.state.cwd == dir, self.state.git != g else { return }
                self.state.git = g
                self.onChange?()
            }
        }
    }

    private func recolor() {
        TermTheme.apply(to: view, dark: view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
    }

    private func updateSize() { size = "\(view.terminal.cols) × \(view.terminal.rows)" }

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) { updateSize(); onChange?() }
    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func processTerminated(source: TerminalView, exitCode: Int32?) { onExit?() }
}

/// A terminál fejléce: vissza, hol vagyok, git, helyi szerver, mi fut vagy hogyan végződött.
final class TermHeader: NSView {
    private struct Pill { let symbol: String, text: String, color: NSColor; var frame = NSRect.zero; var url: URL? }
    private var pills: [Pill] = []
    private var path: [String] = []
    private let back = NSRect(x: 14, y: 15, width: 26, height: 26)
    var onBack: (() -> Void)?
    var home = ""

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    func show(_ s: TermState) {
        let short = s.cwd == home ? "~" : s.cwd.hasPrefix(home + "/") ? String(s.cwd.dropFirst(home.count + 1)) : s.cwd
        path = short.split(separator: "/").map(String.init)
        if path.isEmpty { path = ["/"] }
        var p: [Pill] = []
        if let c = s.command {
            let name = c.count > 26 ? c.prefix(25) + "…" : c[...]
            p.append(Pill(symbol: "play.fill", text: name + "  " + shortDuration(max(1, Date().timeIntervalSince(s.since).rounded(.down))), color: Look.accent))
        } else if let l = s.last {
            p.append(l.code == 0 ? Pill(symbol: "checkmark", text: shortDuration(l.seconds), color: TermTheme.green)
                                 : Pill(symbol: "xmark", text: "\(l.code)  " + shortDuration(l.seconds), color: TermTheme.red))
        }
        if let u = s.server { p.append(Pill(symbol: "globe", text: "localhost:\(u.port ?? 80)", color: TermTheme.green, url: u)) }
        if let g = s.git { p.append(Pill(symbol: "arrow.triangle.branch", text: g.text, color: g.changed > 0 ? Look.accent : .secondaryLabelColor)) }
        var x = Look.width - 14
        for i in p.indices {
            let w = min(230, ceil(text(p[i].text).size().width) + 38)
            x -= w
            p[i].frame = NSRect(x: x, y: 15, width: w, height: 26)
            x -= 7
        }
        pills = p
        needsDisplay = true
    }

    private func text(_ s: String, _ font: NSFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium), _ c: NSColor = .labelColor) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        return NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: c, .paragraphStyle: style])
    }

    private func symbol(_ name: String, _ size: CGFloat, _ color: NSColor, center: NSPoint) {
        let c = NSImage.SymbolConfiguration(pointSize: size, weight: .semibold).applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        guard let i = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(c) else { return }
        i.draw(in: NSRect(x: center.x - i.size.width / 2, y: center.y - i.size.height / 2, width: i.size.width, height: i.size.height),
               from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private func plate(_ r: NSRect) {
        Look.ink(0.08).setFill()
        NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8).fill()
    }

    override func draw(_ dirtyRect: NSRect) {
        plate(back)
        symbol("chevron.left", 11, .secondaryLabelColor, center: NSPoint(x: back.midX, y: back.midY))
        for p in pills {
            plate(p.frame)
            symbol(p.symbol, 10, p.color, center: NSPoint(x: p.frame.minX + 15, y: p.frame.midY))
            text(p.text).draw(in: NSRect(x: p.frame.minX + 28, y: p.frame.minY + 5, width: p.frame.width - 34, height: 17))
        }
        // Az aktuális mappa erős, a szülők halványak; ha nem fér ki, elölről fogy.
        let room = (pills.last?.frame.minX ?? Look.width) - 16 - 52
        let bold = Look.font(14, .semibold), thin = Look.font(14, .regular)
        var parents = Array(path.dropLast())
        func line() -> NSMutableAttributedString {
            let m = NSMutableAttributedString(string: "")
            for d in parents { m.append(text(d + "  ›  ", thin, .secondaryLabelColor)) }
            m.append(text(path.last ?? "", bold))
            return m
        }
        var l = line()
        while l.size().width > room, !parents.isEmpty {
            parents.removeFirst()
            if !parents.isEmpty { parents[0] = "…" }
            l = line()
            if parents == ["…"] { break }
        }
        l.draw(in: NSRect(x: 52, y: 19, width: max(40, room), height: 20))
    }

    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if back.contains(p) { onBack?(); return }
        if let u = pills.first(where: { $0.frame.contains(p) })?.url { NSWorkspace.shared.open(u) }
    }
}

/// Fülek a láblécben, ha egynél több terminál van nyitva. Narancs, amelyikben fut valami.
final class TermTabs: NSView {
    private var tabs: [(name: String, busy: Bool)] = []
    private var frames: [NSRect] = []
    private var current = 0
    var onPick: ((Int) -> Void)?

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    private func text(_ i: Int) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let color: NSColor = tabs[i].busy ? Look.accent : i == current ? .labelColor : .secondaryLabelColor
        return NSAttributedString(string: "\(i + 1)  \(tabs[i].name)", attributes: [
            .font: Look.font(12, .medium), .foregroundColor: color, .paragraphStyle: style,
        ])
    }

    func show(_ list: [(name: String, busy: Bool)], current i: Int) {
        tabs = list
        current = i
        var x: CGFloat = 0
        let most = (bounds.width + 5) / CGFloat(max(1, list.count)) - 5
        frames = list.indices.map { k in
            let r = NSRect(x: x, y: 8, width: min(most, 130, ceil(text(k).size().width) + 20), height: 24)
            x = r.maxX + 5
            return r
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        for (i, r) in frames.enumerated() {
            Look.ink(i == current ? 0.17 : 0.05).setFill()
            NSBezierPath(roundedRect: r, xRadius: 7, yRadius: 7).fill()
            text(i).draw(in: NSRect(x: r.minX + 10, y: r.minY + 4, width: r.width - 16, height: 17))
        }
    }

    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let i = frames.firstIndex(where: { $0.contains(p) }) { onPick?(i) }
    }
}
