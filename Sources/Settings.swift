import AppKit

/// Amit a beállításablak az apptól kér.
@MainActor
protocol SettingsHost: AnyObject {
    var launchesAtLogin: Bool { get set }
    var shortcutIndex: Int { get set }
    var replacesTab: Bool { get set }
    var tabWorks: Bool { get }
    var fileCount: Int { get }
    func rebuildIndex()
    func clearHistory()
}

// MARK: Kezelőelemek

class SettingsControl: NSView {
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}

    override init(frame: NSRect) {
        super.init(frame: frame)
        NotificationCenter.default.addObserver(self, selector: #selector(redraw), name: Prefs.changed, object: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc func redraw() { needsDisplay = true }

    func fill(_ r: NSRect, _ radius: CGFloat, _ c: NSColor) {
        c.setFill()
        NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).fill()
    }

    func text(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ c: NSColor) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: Look.font(size, weight), .foregroundColor: c])
    }

    func center(_ s: NSAttributedString, in r: NSRect) {
        let z = s.size()
        s.draw(at: NSPoint(x: r.midX - z.width / 2, y: r.midY - z.height / 2))
    }
}

/// Csúszós kapcsoló, a választott színnel.
final class ToggleView: SettingsControl {
    private var on: Bool
    private let track = CALayer(), knob = CALayer()
    private let onChange: (Bool) -> Void

    init(_ on: Bool, onChange: @escaping (Bool) -> Void) {
        self.on = on
        self.onChange = onChange
        super.init(frame: NSRect(x: 0, y: 0, width: 44, height: 26))
        wantsLayer = true
        track.frame = bounds
        track.cornerRadius = 13
        knob.bounds = CGRect(x: 0, y: 0, width: 22, height: 22)
        knob.cornerRadius = 11
        knob.backgroundColor = NSColor.white.cgColor
        knob.shadowColor = NSColor.black.cgColor
        knob.shadowOpacity = 0.25
        knob.shadowRadius = 2
        knob.shadowOffset = CGSize(width: 0, height: 1)
        layer?.addSublayer(track)
        layer?.addSublayer(knob)
        place(animated: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func place(animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.18)
        effectiveAppearance.performAsCurrentDrawingAppearance { track.backgroundColor = (on ? Look.accent : Look.ink(0.22)).cgColor }
        knob.position = CGPoint(x: on ? 31 : 13, y: 13)
        CATransaction.commit()
    }

    override func redraw() { place(animated: false) }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); place(animated: false) }
    override func mouseUp(with event: NSEvent) {
        on.toggle()
        place(animated: true)
        onChange(on)
    }
}

final class SegmentView: SettingsControl {
    private let titles: [String]
    private var selected: Int
    private var frames: [NSRect] = []
    private let onChange: (Int) -> Void

    init(_ titles: [String], selected: Int, onChange: @escaping (Int) -> Void) {
        self.titles = titles
        self.selected = selected
        self.onChange = onChange
        super.init(frame: .zero)
        var x: CGFloat = 3
        for t in titles {
            let w = ceil(text(t, 12.5, .medium, .labelColor).size().width) + 24
            frames.append(NSRect(x: x, y: 3, width: w, height: 24))
            x += w
        }
        setFrameSize(NSSize(width: x + 3, height: 30))
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        fill(bounds, 9, Look.ink(0.09))
        for (i, r) in frames.enumerated() {
            if i == selected { fill(r, 7, Look.accent) }
            center(text(titles[i], 12.5, .medium, i == selected ? Look.onAccent : .secondaryLabelColor), in: r)
        }
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let i = frames.firstIndex(where: { $0.contains(p) }), i != selected else { return }
        selected = i
        needsDisplay = true
        onChange(i)
    }
}

final class PushView: SettingsControl {
    private let title: String
    private let strong: Bool
    private let action: () -> Void

    init(_ title: String, strong: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.strong = strong
        self.action = action
        super.init(frame: .zero)
        setFrameSize(NSSize(width: ceil(text(title, 12.5, .medium, .labelColor).size().width) + 28, height: 30))
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        fill(bounds, 9, strong ? Look.accent : Look.ink(0.12))
        center(text(title, 12.5, .medium, strong ? Look.onAccent : .labelColor), in: bounds)
    }

    override func mouseUp(with event: NSEvent) { if bounds.contains(convert(event.locationInWindow, from: nil)) { action() } }
}

final class SliderView: SettingsControl {
    private var value: Double
    private let onChange: (Double) -> Void

    init(_ value: Double, onChange: @escaping (Double) -> Void) {
        self.value = value
        self.onChange = onChange
        super.init(frame: NSRect(x: 0, y: 0, width: 220, height: 26))
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width - 22, x = 11 + w * CGFloat(value)
        fill(NSRect(x: 0, y: 10, width: bounds.width, height: 6), 3, Look.ink(0.16))
        fill(NSRect(x: 0, y: 10, width: x, height: 6), 3, Look.accent)
        fill(NSRect(x: x - 11, y: 2, width: 22, height: 22), 11, .white)
    }

    private func move(_ e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        value = Double(min(1, max(0, (p.x - 11) / (bounds.width - 22))))
        needsDisplay = true
        onChange(value)
    }

    override func mouseDown(with event: NSEvent) { move(event) }
    override func mouseDragged(with event: NSEvent) { move(event) }
}

/// A témák kis előnézetei: háttérkép, rajta a téma üvegével rajzolt mini Snapdash.
final class ThemePicker: SettingsControl {
    private static let size = NSSize(width: 176, height: 142), gap: CGFloat = 14, columns = 3

    init() {
        let rows = (Theme.all.count + Self.columns - 1) / Self.columns
        super.init(frame: NSRect(x: 0, y: 0, width: CGFloat(Self.columns) * (Self.size.width + Self.gap) - Self.gap,
                                 height: CGFloat(rows) * (Self.size.height + Self.gap) - Self.gap))
    }

    required init?(coder: NSCoder) { fatalError() }

    private func frame(_ i: Int) -> NSRect {
        NSRect(x: CGFloat(i % Self.columns) * (Self.size.width + Self.gap), y: CGFloat(i / Self.columns) * (Self.size.height + Self.gap),
               width: Self.size.width, height: Self.size.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let systemDark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        for (i, t) in Theme.all.enumerated() {
            let f = frame(i), on = t.id == Theme.current.id
            let shot = NSRect(x: f.minX + 4, y: f.minY + 4, width: f.width - 8, height: 106)
            if on { fill(NSRect(x: f.minX, y: f.minY, width: f.width, height: 114), 15, Look.accent) }
            NSGradient(colors: [Look.rgb(0xF0863C), Look.rgb(0x7A3B22), Look.rgb(0x14332A)])?
                .draw(in: NSBezierPath(roundedRect: shot, xRadius: 11, yRadius: 11), angle: 125)
            let dark = t.dark ?? systemDark
            let base = dark ? Look.rgb(t.darkTint, max(0.6, t.darkAlpha)) : Look.rgb(t.light, 0.8)
            let ink = { (a: CGFloat) in NSColor(white: dark ? 1 : 0, alpha: a) }
            let panel = NSRect(x: shot.minX + 16, y: shot.minY + 16, width: shot.width - 32, height: 74)
            fill(panel.insetBy(dx: -0.5, dy: -0.5), 8.5, ink(0.25))
            fill(panel, 8, dark ? Look.rgb(t.darkTint) .withAlphaComponent(0.55) : base)
            fill(panel, 8, base)
            if t.sheen > 0 {
                NSGradient(colors: [NSColor(white: 1, alpha: t.sheen * 1.6), NSColor(white: 1, alpha: 0)])?
                    .draw(in: NSBezierPath(roundedRect: panel, xRadius: 8, yRadius: 8), angle: 90)
            }
            fill(NSRect(x: panel.minX + 10, y: panel.minY + 10, width: 46, height: 5), 2.5, ink(0.55))
            fill(NSRect(x: panel.minX, y: panel.minY + 23, width: panel.width, height: 0.5), 0, ink(0.2))
            fill(NSRect(x: panel.minX + 6, y: panel.minY + 29, width: panel.width - 12, height: 15), 4, ink(0.13))
            for k in 0..<2 {
                let y = panel.minY + 32 + CGFloat(k) * 18
                fill(NSRect(x: panel.minX + 11, y: y, width: 9, height: 9), 2.5, k == 0 ? Look.accent : ink(0.35))
                fill(NSRect(x: panel.minX + 26, y: y + 2, width: k == 0 ? 52 : 38, height: 5), 2.5, ink(k == 0 ? 0.8 : 0.45))
            }
            center(text(t.name, 12.5, on ? .semibold : .medium, on ? .labelColor : .secondaryLabelColor),
                   in: NSRect(x: f.minX, y: f.minY + 118, width: f.width, height: 22))
        }
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let i = Theme.all.indices.first(where: { frame($0).contains(p) }) { Prefs.set("theme", Theme.all[i].id) }
    }
}

/// Elrendezések egy kattintásra, kis rajzzal.
final class LayoutPicker: SettingsControl {
    private struct Mode { let name: String, compact: Bool, panels: Bool }
    private static let modes = [Mode(name: "Compact", compact: true, panels: false), Mode(name: "Classic", compact: false, panels: false), Mode(name: "Full", compact: false, panels: true)]
    private static let keys = ["showFavorites", "showStats", "showStrip"]

    init() { super.init(frame: NSRect(x: 0, y: 0, width: 556, height: 142)) }
    required init?(coder: NSCoder) { fatalError() }

    private func frame(_ i: Int) -> NSRect { NSRect(x: CGFloat(i) * 190, y: 0, width: 176, height: 142) }
    private func isOn(_ m: Mode) -> Bool { Prefs.bool("compact") == m.compact && Self.keys.allSatisfy { Prefs.bool($0) == m.panels } }

    override func draw(_ dirtyRect: NSRect) {
        for (i, m) in Self.modes.enumerated() {
            let f = frame(i), on = isOn(m), box = NSRect(x: f.minX + 4, y: 4, width: 168, height: 106)
            if on { fill(NSRect(x: f.minX, y: 0, width: 176, height: 114), 15, Look.accent) }
            fill(box, 11, NSColor.windowBackgroundColor)
            fill(box, 11, Look.ink(0.1))
            let c = Look.ink(0.3)
            if m.compact { fill(NSRect(x: box.midX - 44, y: box.midY - 6, width: 88, height: 12), 5, c) } else {
                let y = m.panels ? box.minY + 15 : box.minY + 25
                fill(NSRect(x: box.midX - 42, y: y, width: 84, height: 54), 6, c)
                fill(NSRect(x: box.midX - 36, y: y + 6, width: 30, height: 4), 2, Look.ink(0.6))
                if m.panels {
                    fill(NSRect(x: box.midX - 56, y: y, width: 11, height: 54), 4, Look.accent)
                    for k in 0..<3 { fill(NSRect(x: box.midX + 45, y: y + CGFloat(k) * 18.7, width: 18, height: 16.6), 4, Look.accent) }
                    for k in 0..<4 { fill(NSRect(x: box.midX - 52 + CGFloat(k) * 27, y: y + 59, width: 23, height: 15), 3, Look.accent) }
                }
            }
            center(text(m.name, 12.5, on ? .semibold : .medium, on ? .labelColor : .secondaryLabelColor), in: NSRect(x: f.minX, y: 118, width: f.width, height: 22))
        }
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let i = Self.modes.indices.first(where: { frame($0).contains(p) }) else { return }
        for k in Self.keys { Prefs.set(k, Self.modes[i].panels) }
        Prefs.set("compact", Self.modes[i].compact)
        onPick?()
    }

    var onPick: (() -> Void)?
}

final class AccentPicker: SettingsControl {
    init() { super.init(frame: NSRect(x: 0, y: 0, width: CGFloat(Theme.accents.count) * 34 - 6, height: 28)) }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        for (i, a) in Theme.accents.enumerated() {
            let r = NSRect(x: CGFloat(i) * 34, y: 0, width: 28, height: 28)
            if a.hex == Theme.accentHex {
                fill(r, 14, Look.ink(0.8))
                fill(r.insetBy(dx: 2, dy: 2), 12, NSColor.windowBackgroundColor)
            }
            fill(r.insetBy(dx: 4, dy: 4), 10, Look.rgb(a.hex))
        }
    }

    override func mouseUp(with event: NSEvent) {
        let i = Int(convert(event.locationInWindow, from: nil).x / 34)
        if Theme.accents.indices.contains(i) { Prefs.set("accent", Theme.accents[i].id) }
    }
}

// MARK: Oldalak

private final class Page: NSView {
    static let width: CGFloat = 590
    private(set) var y: CGFloat = 0
    override var isFlipped: Bool { true }

    func title(_ s: String) {
        let l = Look.label(24, .semibold, .labelColor)
        l.stringValue = s
        Look.put(l, x: 0, midY: y + 16, width: Self.width)
        addSubview(l)
        y += 50
    }

    func header(_ s: String) {
        let l = Look.label(12, .semibold, .secondaryLabelColor)
        l.stringValue = s
        Look.put(l, x: 2, midY: y + 9, width: Self.width)
        addSubview(l)
        y += 27
    }

    func free(_ v: NSView, gap: CGFloat = 26) {
        v.setFrameOrigin(NSPoint(x: 0, y: y))
        addSubview(v)
        y += v.frame.height + gap
    }

    /// Lekerekített lap, benne sorok: név, magyarázat, jobb oldalt a kezelőelem.
    func group(_ rows: [(String, String, NSView?)]) {
        let h: CGFloat = 60, plate = FillView(Look.ink(0.06), radius: 14, border: Look.ink(0.08))
        plate.frame = NSRect(x: 0, y: y, width: Self.width, height: CGFloat(rows.count) * h)
        addSubview(plate)
        for (i, r) in rows.enumerated() {
            let mid = y + CGFloat(i) * h + h / 2, room = Self.width - 48 - (r.2?.frame.width ?? 0)
            let a = Look.label(13.5, .medium, .labelColor), b = Look.label(12, .regular, .secondaryLabelColor)
            a.stringValue = r.0
            b.stringValue = r.1
            Look.put(a, x: 16, midY: r.1.isEmpty ? mid : mid - 9, width: room)
            Look.put(b, x: 16, midY: mid + 10, width: room)
            addSubview(a)
            addSubview(b)
            if let c = r.2 {
                c.setFrameOrigin(NSPoint(x: Self.width - 16 - c.frame.width, y: (mid - c.frame.height / 2).rounded()))
                addSubview(c)
            }
            if i > 0 {
                let line = FillView(Look.ink(0.08))
                line.frame = NSRect(x: 16, y: y + CGFloat(i) * h, width: Self.width - 32, height: 0.5)
                addSubview(line)
            }
        }
        y += CGFloat(rows.count) * h + 26
    }
}

private final class SideList: SettingsControl {
    static let items: [(String, String)] = [
        ("General", "gearshape.fill"), ("Appearance", "paintbrush.fill"), ("Layout", "rectangle.3.group.fill"), ("Favorites", "star.fill"),
        ("Search", "magnifyingglass"), ("Terminal", "terminal.fill"),
        ("Window Switcher", "rectangle.on.rectangle"), ("Permissions", "lock.fill"), ("About", "info.circle"),
    ]
    var selected = 0 { didSet { needsDisplay = true } }
    var onPick: ((Int) -> Void)?

    override func draw(_ dirtyRect: NSRect) {
        for (i, it) in Self.items.enumerated() {
            let r = NSRect(x: 0, y: CGFloat(i) * 38, width: bounds.width, height: 34), on = i == selected
            if on { fill(r, 9, Look.ink(0.13)) }
            let c = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
                .applying(NSImage.SymbolConfiguration(paletteColors: [on ? Look.accent : .secondaryLabelColor]))
            if let s = NSImage(systemSymbolName: it.1, accessibilityDescription: nil)?.withSymbolConfiguration(c) {
                s.draw(in: NSRect(x: 22 - s.size.width / 2, y: r.midY - s.size.height / 2, width: s.size.width, height: s.size.height),
                       from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
            let t = text(it.0, 13.5, .medium, on ? .labelColor : .secondaryLabelColor)
            t.draw(at: NSPoint(x: 42, y: r.midY - t.size().height / 2))
        }
    }

    override func mouseUp(with event: NSEvent) {
        let i = Int(convert(event.locationInWindow, from: nil).y / 38)
        if Self.items.indices.contains(i) { onPick?(i) }
    }
}

private final class FlippedView: NSView { override var isFlipped: Bool { true } }

@MainActor
final class SettingsWindow: NSObject, @preconcurrency NSWindowDelegate {
    private weak var host: SettingsHost?
    private let window: NSWindow
    private let side = SideList(frame: NSRect(x: 14, y: 58, width: 196, height: 360))
    private let scroll = NSScrollView()
    private static let size = NSSize(width: 880, height: 640)

    init(host: SettingsHost) {
        self.host = host
        let rect = NSRect(origin: .zero, size: Self.size)
        window = NSWindow(contentRect: rect, styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: true)
        super.init()
        window.title = "Snapdash Settings"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.delegate = self
        let glass = GlassView(rect, radius: 0), root = FlippedView(frame: rect)
        let shade = FillView(Look.ink(0.04)), line = FillView(Look.ink(0.1))
        shade.frame = NSRect(x: 0, y: 0, width: 224, height: rect.height)
        line.frame = NSRect(x: 224, y: 0, width: 0.5, height: rect.height)
        scroll.frame = NSRect(x: 225, y: 0, width: rect.width - 225, height: rect.height)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        for v in [shade, line, side, scroll] as [NSView] { root.addSubview(v) }
        glass.addSubview(root)
        window.contentView = glass
        side.onPick = { [weak self] i in self?.open(i) }
    }

    func show(_ page: Int? = nil) {
        window.appearance = Theme.current.appearance
        open(page ?? side.selected)
        if !window.isVisible { window.center() }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func restyle() { window.appearance = Theme.current.appearance }

    /// Engedélyadás után visszatérve frissüljön az állapot.
    func windowDidBecomeKey(_ notification: Notification) { if ["Permissions", "Window Switcher", "Favorites"].contains(SideList.items[side.selected].0) { open(side.selected) } }
    func windowDidResignKey(_ notification: Notification) {}

    private func toggle(_ key: String) -> ToggleView { ToggleView(Prefs.bool(key)) { Prefs.set(key, $0) } }

    private func open(_ i: Int) {
        guard let host = host else { return }
        side.selected = i
        let p = Page(frame: .zero)
        p.title(SideList.items[i].0)
        switch SideList.items[i].0 {
        case "General":
            p.group([
                ("Launch at login", "Snapdash is ready as soon as you sign in", ToggleView(host.launchesAtLogin) { [weak host] in host?.launchesAtLogin = $0 }),
                ("Shortcut", "Turn off Spotlight's own shortcut before using ⌘ Space",
                 SegmentView(Shortcut.all.map { $0.label }, selected: host.shortcutIndex) { [weak host] in host?.shortcutIndex = $0 }),
            ])
        case "Appearance":
            p.header("Theme")
            p.free(ThemePicker())
            p.group([
                ("Accent color", "", AccentPicker()),
                ("Transparency", "How much of your desktop shows through the glass", SliderView(Prefs.number("glass")) { Prefs.set("glass", $0) }),
            ])
        case "Layout":
            p.header("Mode")
            let picker = LayoutPicker()
            picker.onPick = { [weak self] in self?.open(i) } // a kapcsolók is kövessék
            p.free(picker)
            p.header("Panels")
            p.group([
                ("Left: Favorites", "Your apps, one click or ⌘1–7 away", toggle("showFavorites")),
                ("Right: System stats", "CPU, memory and GPU", toggle("showStats")),
                ("Bottom: Running apps", "Window previews you can swipe through", toggle("showStrip")),
            ])
            p.group([("Collapse when empty", "Only the search bar until you type. Works without side panels", toggle("compact"))])
        case "Favorites":
            let auto = Prefs.bool("favoritesAuto"), picks = Prefs.list("favorites")
            p.group([("Show", "Up to \(Engine.maxFavorites) apps", SegmentView(["Most used", "My picks"], selected: auto ? 0 : 1) { [weak self] in
                Prefs.set("favoritesAuto", $0 == 0)
                self?.open(i)
            })])
            if !auto {
                if !picks.isEmpty {
                    p.group(picks.enumerated().map { k, path in
                        (((path as NSString).lastPathComponent as NSString).deletingPathExtension, "", self.pickButtons(k, picks, page: i))
                    })
                }
                if picks.count < Engine.maxFavorites { p.free(PushView("Add App…", strong: true) { [weak self] in self?.addFavorite(page: i) }) }
            }
            p.header("Tip: select any app in search and press ⌘D")
        case "Search":
            let n = host.fileCount
            p.group([
                ("Search files", "Off shows only apps and commands", toggle("searchFiles")),
                ("Web suggestions", "Google and YouTube at the end of the list", toggle("webResults")),
            ])
            p.group([
                ("File index", n == 0 ? "Indexing…" : "\(Calculator.format(Double(n), grouping: true)) files and folders",
                 PushView("Rebuild") { [weak host] in host?.rebuildIndex() }),
                ("Usage history", "What you open most is ranked higher", PushView("Clear") { [weak host] in host?.clearHistory() }),
            ])
        case "Terminal":
            let sizes = [11.0, 12.5, 14.0, 16.0]
            p.group([
                ("Text size", "", SegmentView(["Small", "Medium", "Large", "Extra Large"], selected: sizes.firstIndex(of: Prefs.number("termFont")) ?? 1) {
                    Prefs.set("termFont", sizes[$0])
                }),
                ("Option as Meta key", "Keep off if you type @ { } [ ] with Option", toggle("termMeta")),
            ])
        case "Window Switcher":
            p.group([
                ("Replace ⌘ Tab", host.replacesTab && !host.tabWorks ? "Needs Accessibility permission" : "Show every open window, large",
                 ToggleView(host.replacesTab) { [weak host] in host?.replacesTab = $0 }),
                ("Apps without windows", "Show them at the end", toggle("switchAll")),
            ])
        case "Permissions":
            let ax = AXIsProcessTrusted(), rec = CGPreflightScreenCaptureAccess()
            func row(_ t: String, _ s: String, _ ok: Bool, _ pane: String) -> (String, String, NSView?) {
                (t, s, PushView(ok ? "Allowed" : "Open Settings", strong: !ok) {
                    if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane) { NSWorkspace.shared.open(u) }
                })
            }
            p.group([
                row("Accessibility", "To replace ⌘ Tab. Keys are never stored", ax, "Privacy_Accessibility"),
                row("Screen Recording", "For window previews. Kept in memory only", rec, "Privacy_ScreenCapture"),
                row("Files and Folders", "To find files by name", true, "Privacy_FilesAndFolders"),
            ])
        default:
            let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
            let icon = NSImageView(frame: NSRect(x: 0, y: 0, width: 96, height: 96))
            icon.image = NSApp.applicationIconImage
            icon.imageScaling = .scaleProportionallyUpOrDown
            p.free(icon, gap: 14)
            p.group([
                ("Snapdash", "Version " + v, nil),
                ("Source code", "github.com/DNLincrdbl/snapdash", PushView("Open") { Self.open("https://github.com/DNLincrdbl/snapdash") }),
                ("Made by NOCTRA", "noctra.hu", PushView("Visit") { Self.open("https://noctra.hu") }),
                ("Terminal engine", "SwiftTerm by Miguel de Icaza and contributors, MIT", PushView("Open") { Self.open("https://github.com/migueldeicaza/SwiftTerm") }),
            ])
        }
        p.frame = NSRect(x: 32, y: 34, width: Page.width, height: p.y)
        let doc = FlippedView(frame: NSRect(x: 0, y: 0, width: scroll.frame.width, height: max(scroll.frame.height, p.y + 50)))
        doc.addSubview(p)
        scroll.documentView = doc
    }

    /// Feljebb és eltávolítás gomb egy kedvenc sorához.
    private func pickButtons(_ k: Int, _ picks: [String], page: Int) -> NSView {
        let box = FlippedView(frame: .zero)
        let up = PushView("↑") { [weak self] in
            guard k > 0 else { return }
            var l = picks
            l.swapAt(k, k - 1)
            Prefs.set("favorites", l)
            self?.open(page)
        }
        let remove = PushView("Remove") { [weak self] in
            var l = picks
            l.remove(at: k)
            Prefs.set("favorites", l)
            self?.open(page)
        }
        var x: CGFloat = 0
        for b in k == 0 ? [remove] : [up, remove] {
            b.setFrameOrigin(NSPoint(x: x, y: 0))
            box.addSubview(b)
            x += b.frame.width + 8
        }
        box.setFrameSize(NSSize(width: x - 8, height: 30))
        return box
    }

    private func addFavorite(page: Int) {
        let o = NSOpenPanel()
        o.directoryURL = URL(fileURLWithPath: "/Applications")
        o.canChooseFiles = true
        o.canChooseDirectories = false
        o.allowsMultipleSelection = true
        o.prompt = "Add"
        guard o.runModal() == .OK else { return }
        var l = Prefs.list("favorites")
        for u in o.urls where u.pathExtension == "app" && !l.contains(u.path) && l.count < Engine.maxFavorites { l.append(u.path) }
        Prefs.set("favorites", l)
        open(page)
    }

    private static func open(_ s: String) { if let u = URL(string: s) { NSWorkspace.shared.open(u) } }
}
