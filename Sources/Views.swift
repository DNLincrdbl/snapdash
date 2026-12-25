import AppKit

@MainActor
enum Look {
    static let width: CGFloat = 750, height: CGFloat = 474
    static let bar: CGFloat = 56, footer: CGFloat = 40, row: CGFloat = 40, header: CGFloat = 30
    static let pad: CGFloat = 8, radius: CGFloat = 14
    static var accent: NSColor { rgb(Theme.accentHex) }

    /// Felirat a kiemelőszínen: világos színre fekete kerül.
    static var onAccent: NSColor {
        let h = Theme.accentHex, l = 0.3 * Double(h >> 16 & 255) + 0.59 * Double(h >> 8 & 255) + 0.11 * Double(h & 255)
        return l > 165 ? .black : .white
    }

    static func rgb(_ h: Int, _ a: Double = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: CGFloat(a))
    }

    static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }
    }

    /// Halvány réteg: világosban fekete, sötétben fehér.
    static func ink(_ alpha: CGFloat) -> NSColor {
        dynamic(light: NSColor(white: 0, alpha: alpha * 0.8), dark: NSColor(white: 1, alpha: alpha))
    }

    static func font(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont { NSFont.systemFont(ofSize: size, weight: weight) }

    static func label(_ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor) -> NSTextField {
        let l = NSTextField(labelWithString: "")
        l.font = font(size, weight)
        l.textColor = color
        l.lineBreakMode = .byTruncatingMiddle
        l.maximumNumberOfLines = 1
        return l
    }

    static func symbol(_ name: String, _ size: CGFloat, _ weight: NSFont.Weight) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: weight))
    }

    /// Mennyi hely kell a szövegnek. A mező két oldalt 2-2 pontot elvesz, enélkül „Bl…der” lenne belőle.
    static func fit(_ l: NSTextField) -> CGFloat {
        ceil(NSAttributedString(string: l.stringValue, attributes: [.font: l.font ?? font(13, .regular)]).size().width) + 6
    }

    static func put(_ l: NSTextField, x: CGFloat, midY: CGFloat, width: CGFloat) {
        let h = ceil(l.intrinsicContentSize.height)
        l.frame = NSRect(x: x, y: (midY - h / 2).rounded(), width: max(0, width), height: h)
    }

    /// Kerek sarkú maszk, ami bármekkora ablakhoz nyúlik.
    static func mask(_ r: CGFloat) -> NSImage {
        let side = r * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.set()
            NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        image.resizingMode = .stretch
        return image
    }
}

final class IconCache {
    static let shared = IconCache()
    private let cache = NSCache<NSString, NSImage>()

    func icon(_ path: String) -> NSImage {
        if let i = cache.object(forKey: path as NSString) { return i }
        let i = NSWorkspace.shared.icon(forFile: path)
        i.size = NSSize(width: 32, height: 32)
        cache.setObject(i, forKey: path as NSString)
        return i
    }
}

/// Egyszínű felület, ami követi a világos és sötét módot.
final class FillView: NSView {
    enum Role { case fixed, tint, accent }
    private let color: NSColor
    private let role: Role
    private let radius: CGFloat
    private let border: NSColor?

    init(_ color: NSColor, radius: CGFloat = 0, border: NSColor? = nil) {
        self.color = color; self.radius = radius; self.border = border; role = .fixed
        super.init(frame: .zero)
        wantsLayer = true
    }

    /// A témával együtt változó felület.
    init(role: Role, radius: CGFloat) {
        color = .clear; self.radius = radius; border = nil; self.role = role
        super.init(frame: .zero)
        wantsLayer = true
        NotificationCenter.default.addObserver(self, selector: #selector(restyle), name: Prefs.changed, object: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func restyle() { needsDisplay = true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil } // csak dísz, a kattintás átmegy rajta
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.backgroundColor = (role == .tint ? Theme.current.tint : role == .accent ? Look.accent : color).cgColor
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        layer?.borderWidth = border == nil ? 0 : 0.5
        layer?.borderColor = border?.cgColor
    }
}

/// Kis billentyűk: ⌘ K
final class KeyCaps: NSView {
    var keys: [String] = [] { didSet { needsDisplay = true } }
    private static let cap: CGFloat = 21, gap: CGFloat = 3
    var fittingWidth: CGFloat { CGFloat(keys.count) * (Self.cap + Self.gap) - Self.gap }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let attrs: [NSAttributedString.Key: Any] = [.font: Look.font(11, .medium), .foregroundColor: NSColor.secondaryLabelColor]
        var x: CGFloat = 0
        for k in keys {
            let r = NSRect(x: x, y: (bounds.height - 19) / 2, width: Self.cap, height: 19)
            Look.ink(0.09).setFill()
            NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5).fill()
            let s = NSAttributedString(string: k, attributes: attrs), size = s.size()
            s.draw(at: NSPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2))
            x += Self.cap + Self.gap
        }
    }
}

final class RowView: NSView {
    private let icon = NSImageView()
    private let title = Look.label(13.5, .medium, .labelColor)
    private let sub = Look.label(12.5, .regular, .secondaryLabelColor)
    private let type = Look.label(12.5, .regular, .secondaryLabelColor)

    override init(frame: NSRect) {
        super.init(frame: frame)
        icon.imageScaling = .scaleProportionallyUpOrDown
        for v in [icon, title, sub, type] as [NSView] { addSubview(v) }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func show(_ r: Result) {
        if let p = r.path {
            icon.image = IconCache.shared.icon(p)
            icon.contentTintColor = nil
        } else {
            icon.image = Look.symbol(r.symbol ?? "magnifyingglass", 14, .medium)
            icon.contentTintColor = r.kind == .calc ? Look.accent : .secondaryLabelColor
        }
        icon.imageScaling = r.path == nil ? .scaleNone : .scaleProportionallyUpOrDown
        title.stringValue = r.title
        sub.stringValue = r.subtitle
        type.stringValue = r.type
        toolTip = r.kind == .app ? nil : r.path
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let mid = bounds.height / 2, w = bounds.width
        icon.frame = NSRect(x: 10, y: mid - 12, width: 24, height: 24)
        let tw = Look.fit(type)
        Look.put(type, x: w - 12 - tw, midY: mid, width: tw)
        let room = w - 12 - tw - 20 - 44
        let title_ = min(Look.fit(title), sub.stringValue.isEmpty ? room : room * 0.7)
        Look.put(title, x: 44, midY: mid, width: title_)
        Look.put(sub, x: 44 + title_ + 8, midY: mid, width: min(Look.fit(sub), room - title_ - 8))
    }
}

/// A görgethető lista. A sorok újrahasznosulnak, gépelés közben nem jön létre új nézet.
final class ListView: NSView {
    private let rows: [RowView] = (0..<Engine.maxResults).map { _ in RowView(frame: .zero) }
    private let headers: [NSTextField] = (0..<6).map { _ in Look.label(11.5, .semibold, .secondaryLabelColor) }
    private let selection = FillView(Look.ink(0.09), radius: 9)
    private var frames: [NSRect] = []
    private var tracking: NSTrackingArea?
    var onHover: ((Int) -> Void)?
    var onClick: ((Int) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(selection)
        for v in headers + rows as [NSView] { v.isHidden = true; addSubview(v) }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func show(_ results: [Result], minHeight: CGFloat) {
        frames = []
        var y: CGFloat = 3, section = "", h = 0
        let w = Look.width - 2 * Look.pad
        for (i, r) in results.prefix(rows.count).enumerated() {
            if r.section != section, h < headers.count {
                section = r.section
                headers[h].stringValue = section
                headers[h].isHidden = false
                Look.put(headers[h], x: Look.pad + 10, midY: y + Look.header / 2 + 1, width: w - 20)
                y += Look.header
                h += 1
            }
            let f = NSRect(x: Look.pad, y: y, width: w, height: Look.row)
            frames.append(f)
            rows[i].frame = f
            rows[i].show(r)
            rows[i].isHidden = false
            y += Look.row
        }
        for i in frames.count..<rows.count { rows[i].isHidden = true }
        for i in h..<headers.count { headers[i].isHidden = true }
        setFrameSize(NSSize(width: Look.width, height: max(minHeight, y + Look.pad)))
    }

    func select(_ i: Int, scroll: Bool) {
        selection.isHidden = !frames.indices.contains(i)
        guard frames.indices.contains(i) else { return }
        selection.frame = frames[i]
        guard scroll else { return }
        // Az első sornál a szekció címe is látszódjon.
        scrollToVisible(i == 0 ? NSRect(x: 0, y: 0, width: 1, height: frames[0].maxY) : frames[i].insetBy(dx: 0, dy: -Look.pad))
    }

    private func index(_ e: NSEvent) -> Int? {
        let p = convert(e.locationInWindow, from: nil)
        return frames.firstIndex { $0.contains(p) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
    }

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseMoved(with event: NSEvent) { if let i = index(event) { onHover?(i) } }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) { if let i = index(event) { onClick?(i) } }
}

struct Action {
    enum Kind { case open, reveal, copy, copyName, terminal, favorite }
    let kind: Kind
    let title: String
    let keys: [String]
}

/// A ⌘K-ra felugró műveletlista.
final class ActionMenu: NSView {
    private let back = FillView(Look.dynamic(light: NSColor(white: 1, alpha: 0.98), dark: NSColor(srgbRed: 0.165, green: 0.169, blue: 0.184, alpha: 0.98)), radius: 12, border: Look.ink(0.2))
    private let selection = FillView(Look.ink(0.09), radius: 7)
    private let titles: [NSTextField] = (0..<6).map { _ in Look.label(13, .medium, .labelColor) }
    private let caps: [KeyCaps] = (0..<6).map { _ in KeyCaps(frame: .zero) }
    private(set) var actions: [Action] = []
    private(set) var selected = 0
    var onPick: ((Action) -> Void)?
    static let width: CGFloat = 300, row: CGFloat = 36, pad: CGFloat = 6

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        let s = NSShadow()
        s.shadowColor = NSColor.black.withAlphaComponent(0.35)
        s.shadowBlurRadius = 22
        s.shadowOffset = NSSize(width: 0, height: -8)
        shadow = s
        for v in [back, selection] + titles + caps as [NSView] { addSubview(v) }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func show(_ list: [Action]) {
        actions = Array(list.prefix(titles.count))
        selected = 0
        let h = CGFloat(actions.count) * Self.row + 2 * Self.pad
        frame = NSRect(x: Look.width - Self.width - 9, y: Look.height - Look.footer - 9 - h, width: Self.width, height: h)
        back.frame = bounds
        for i in titles.indices {
            titles[i].isHidden = i >= actions.count
            caps[i].isHidden = i >= actions.count
            guard i < actions.count else { continue }
            let y = Self.pad + CGFloat(i) * Self.row
            caps[i].keys = actions[i].keys
            let w = caps[i].fittingWidth
            caps[i].frame = NSRect(x: Self.width - Self.pad - 8 - w, y: y, width: max(1, w), height: Self.row)
            titles[i].stringValue = actions[i].title
            Look.put(titles[i], x: Self.pad + 9, midY: y + Self.row / 2, width: Self.width - w - 40)
        }
        select(0)
        isHidden = false
    }

    func select(_ i: Int) {
        guard !actions.isEmpty else { return }
        selected = (i + actions.count) % actions.count
        selection.frame = NSRect(x: Self.pad, y: Self.pad + CGFloat(selected) * Self.row, width: Self.width - 2 * Self.pad, height: Self.row)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        let i = Int((convert(event.locationInWindow, from: nil).y - Self.pad) / Self.row)
        if actions.indices.contains(i) { onPick?(actions[i]) }
    }
}

final class RootView: NSView {
    let field = NSTextField()
    let list = ListView(frame: .zero)
    let actionMenu = ActionMenu(frame: .zero)
    let chips = ChipsView(frame: .zero)
    let grid = GridView(frame: .zero)
    private let scroller = NSScrollView()
    private let gridScroller = NSScrollView()
    private(set) var showsGrid = false
    let header = TermHeader(frame: .zero)
    let tabs = TermTabs(frame: .zero)
    private let pane = NSView(frame: .zero) // ebben ül a terminál
    private let info = Look.label(12, .medium, .tertiaryLabelColor)
    private let logo = NSImageView()
    private let primary = Look.label(12.5, .medium, .labelColor)
    private let more = Look.label(12.5, .medium, .secondaryLabelColor)
    private let enter = KeyCaps(frame: .zero)
    private let cmdK = KeyCaps(frame: .zero)
    private let foot = FillView(Look.ink(0.03))
    private let lines = (0..<3).map { _ in FillView(Look.ink(0.1)) }
    private let edge = FillView(.clear, radius: Look.radius, border: Look.ink(0.22))

    private static let listHeight = Look.height - Look.bar - Look.footer

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = Look.radius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        field.font = Look.font(17, .regular)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.textColor = .labelColor
        field.placeholderAttributedString = NSAttributedString(string: "Search apps and files, or calculate…", attributes: [
            .font: Look.font(17, .regular), .foregroundColor: NSColor.tertiaryLabelColor,
        ])
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        for (s, content) in [(scroller, list as NSView), (gridScroller, grid as NSView)] {
            s.drawsBackground = false
            s.hasVerticalScroller = true
            s.autohidesScrollers = true
            s.scrollerStyle = .overlay
            s.documentView = content
        }
        chips.isHidden = true
        header.isHidden = true
        tabs.isHidden = true
        pane.isHidden = true
        gridScroller.isHidden = true
        logo.image = NSApp.applicationIconImage
        logo.imageScaling = .scaleProportionallyUpOrDown
        more.stringValue = "Actions"
        enter.keys = ["↩"]
        cmdK.keys = ["⌘", "K"]
        actionMenu.isHidden = true
        for v in [field, scroller, chips, gridScroller, pane, header, foot] + lines + [logo, info, tabs, primary, enter, more, cmdK, actionMenu, edge] as [NSView] { addSubview(v) }
        layoutParts()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    private func layoutParts() {
        let w = Look.width, h = Look.height, footY = h - Look.footer, mid = footY + Look.footer / 2
        edge.frame = NSRect(x: 0, y: 0, width: w, height: h)
        Look.put(field, x: 16, midY: Look.bar / 2, width: w - 32)
        scroller.frame = NSRect(x: 0, y: Look.bar, width: w, height: Self.listHeight)
        chips.frame = NSRect(x: 0, y: Look.bar, width: w, height: ChipsView.height)
        gridScroller.frame = NSRect(x: 0, y: Look.bar + ChipsView.height, width: w, height: Self.listHeight - ChipsView.height)
        header.frame = NSRect(x: 0, y: 0, width: w, height: Look.bar)
        pane.frame = NSRect(x: 0, y: Look.bar, width: w, height: Self.listHeight)
        foot.frame = NSRect(x: 0, y: footY, width: w, height: Look.footer)
        lines[0].frame = NSRect(x: 0, y: Look.bar - 0.5, width: w, height: 0.5)
        lines[1].frame = NSRect(x: 0, y: footY, width: w, height: 0.5)
        logo.frame = NSRect(x: 12, y: mid - 11, width: 22, height: 22)
        tabs.frame = NSRect(x: 44, y: footY, width: 440, height: Look.footer)
        Look.put(info, x: 42, midY: mid, width: 260)
        var x = w - 10 - cmdK.fittingWidth
        cmdK.frame = NSRect(x: x, y: footY, width: cmdK.fittingWidth, height: Look.footer)
        let mw = Look.fit(more)
        x -= mw + 6
        Look.put(more, x: x, midY: mid, width: mw)
        x -= 12
        lines[2].frame = NSRect(x: x, y: mid - 7, width: 1, height: 14)
        x -= 12 + enter.fittingWidth
        enter.frame = NSRect(x: x, y: footY, width: enter.fittingWidth, height: Look.footer)
        let pw = Look.fit(primary)
        Look.put(primary, x: x - 6 - pw, midY: mid, width: pw)
    }

    /// Összecsukva csak a keresősáv látszik; a keret is annyira zsugorodik.
    func collapse(_ on: Bool) {
        edge.frame = NSRect(x: 0, y: 0, width: Look.width, height: on ? Look.bar : Look.height)
        layer?.cornerRadius = on ? 0 : Look.radius
        lines[0].isHidden = on
    }

    private func setGrid(_ on: Bool) {
        showsGrid = on
        scroller.isHidden = on
        gridScroller.isHidden = !on
        chips.isHidden = !on
    }

    /// A terminál helye a panelen belül.
    static let termFrame = NSRect(x: 14, y: 4, width: Look.width - 20, height: listHeight - 12)

    func showTerminal(_ term: NSView) {
        if term.superview !== pane {
            pane.subviews.forEach { $0.removeFromSuperview() }
            term.frame = Self.termFrame
            pane.addSubview(term)
        }
        for x in [field, scroller, gridScroller, chips] as [NSView] { x.isHidden = true }
        actionMenu.isHidden = true
        header.isHidden = false
        pane.isHidden = false
    }

    private func leaveTerminal() {
        field.isHidden = false
        header.isHidden = true
        pane.isHidden = true
        info.stringValue = ""
        tabs.isHidden = true
        enter.keys = ["↩"]
        cmdK.keys = ["⌘", "K"]
        more.stringValue = "Actions"
    }

    /// A futó appok sávján állsz: a listában addig nincs kijelölés.
    func stripFooter(_ text: String) {
        list.select(-1, scroll: false)
        for x in [more, cmdK, lines[2]] as [NSView] { x.isHidden = true }
        enter.isHidden = false
        primary.stringValue = text
        layoutParts()
    }

    func terminalFooter(_ text: String, tabs list: [(name: String, busy: Bool)], current: Int) {
        let many = list.count > 1
        tabs.isHidden = !many
        if many { tabs.show(list, current: current) }
        for x in [enter, more, cmdK, lines[2]] as [NSView] { x.isHidden = false }
        info.stringValue = many ? "" : text
        primary.stringValue = "Search"
        enter.keys = ["⌘", "W"]
        more.stringValue = "Clear"
        cmdK.keys = ["⌘", "K"]
        layoutParts()
    }

    func show(_ results: [Result]) {
        leaveTerminal()
        setGrid(false)
        list.show(results, minHeight: Self.listHeight)
    }

    func showGrid(_ apps: [Result], frequent: Int, categories: [String], category: Int) {
        leaveTerminal()
        setGrid(true)
        chips.show(categories, selected: category)
        grid.show(apps, frequent: frequent, minHeight: Self.listHeight - ChipsView.height)
    }

    func select(_ i: Int, action: String?, scroll: Bool) {
        if showsGrid { grid.select(i, scroll: scroll) } else { list.select(i, scroll: scroll) }
        for v in [enter, more, cmdK, lines[2]] as [NSView] { v.isHidden = action == nil }
        primary.stringValue = action ?? ""
        layoutParts()
    }
}
