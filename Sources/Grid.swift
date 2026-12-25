import AppKit

/// Kategóriaválasztó az apprács fölött.
final class ChipsView: NSView {
    private var titles: [String] = []
    private var frames: [NSRect] = []
    private var selected = 0
    var onPick: ((Int) -> Void)?
    static let height: CGFloat = 44

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    private func text(_ s: String, on: Bool) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [
            .font: Look.font(12, .medium), .foregroundColor: on ? NSColor.labelColor : NSColor.secondaryLabelColor,
        ])
    }

    func show(_ list: [String], selected i: Int) {
        titles = list
        selected = i
        var x: CGFloat = 16
        frames = list.map {
            let r = NSRect(x: x, y: 10, width: ceil(text($0, on: true).size().width) + 20, height: 25)
            x = r.maxX + 6
            return r
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        for (i, r) in frames.enumerated() {
            Look.ink(i == selected ? 0.2 : 0.07).setFill()
            NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8).fill()
            let t = text(titles[i], on: i == selected), s = t.size()
            t.draw(at: NSPoint(x: r.midX - s.width / 2, y: r.midY - s.height / 2))
        }
    }

    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let i = frames.firstIndex(where: { $0.contains(p) }) { onPick?(i) }
    }
}

/// Apprács. Egyetlen nézet rajzolja, és csak azt, ami épp látszik, így 200 appnál is könnyű.
final class GridView: NSView {
    static let columns = 7, cell: CGFloat = 104, icon: CGFloat = 60, side: CGFloat = 14
    private var items: [Result] = []
    private var labels: [NSAttributedString] = []
    private var frames: [NSRect] = []
    private var divider: CGFloat?
    private var selected = 0
    private var tracking: NSTrackingArea?
    var onHover: ((Int) -> Void)?
    var onClick: ((Int) -> Void)?

    override var isFlipped: Bool { true }

    /// Az első `frequent` darab külön sort kap, alatta vonal.
    func show(_ list: [Result], frequent: Int, minHeight: CGFloat) {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingTail
        items = list
        labels = list.map {
            NSAttributedString(string: $0.title, attributes: [
                .font: Look.font(11.5, .medium), .foregroundColor: NSColor.labelColor, .paragraphStyle: style,
            ])
        }
        frames = []
        divider = nil
        let w = (Look.width - 2 * Self.side) / CGFloat(Self.columns)
        var y: CGFloat = 4, col = 0
        for i in list.indices {
            if i == frequent, frequent > 0 {
                y += Self.cell + 6
                divider = y
                y += 8
                col = 0
            } else if col == Self.columns {
                col = 0
                y += Self.cell
            }
            frames.append(NSRect(x: Self.side + CGFloat(col) * w, y: y, width: w, height: Self.cell))
            col += 1
        }
        setFrameSize(NSSize(width: Look.width, height: max(minHeight, y + Self.cell + 10)))
        needsDisplay = true
    }

    func select(_ i: Int, scroll: Bool) {
        if frames.indices.contains(selected) { setNeedsDisplay(frames[selected]) }
        selected = i
        guard frames.indices.contains(i) else { return }
        setNeedsDisplay(frames[i])
        if scroll { scrollToVisible(frames[i].insetBy(dx: 0, dy: -8)) }
    }

    /// Hova lép a kijelölés a nyíllal. Fel-le a legközelebbi oszlopba, a rövidebb sorokat is figyelembe véve.
    func neighbour(of i: Int, dx: Int, dy: Int) -> Int {
        guard frames.indices.contains(i) else { return 0 }
        if dy == 0 { return min(max(i + dx, 0), frames.count - 1) }
        let from = frames[i]
        let rows = frames.map { $0.minY }.filter { dy > 0 ? $0 > from.minY : $0 < from.minY }
        guard let y = dy > 0 ? rows.min() : rows.max() else { return i }
        return frames.indices.filter { frames[$0].minY == y }
            .min { abs(frames[$0].midX - from.midX) < abs(frames[$1].midX - from.midX) } ?? i
    }

    override func draw(_ dirtyRect: NSRect) {
        if let d = divider {
            Look.ink(0.12).setFill()
            NSBezierPath(roundedRect: NSRect(x: 16, y: d, width: Look.width - 32, height: 1), xRadius: 0, yRadius: 0).fill()
        }
        for (i, f) in frames.enumerated() where f.intersects(dirtyRect) {
            if i == selected {
                Look.ink(0.11).setFill()
                NSBezierPath(roundedRect: f.insetBy(dx: 3, dy: 2), xRadius: 14, yRadius: 14).fill()
            }
            if let p = items[i].path {
                let r = NSRect(x: f.midX - Self.icon / 2, y: f.minY + 10, width: Self.icon, height: Self.icon)
                IconCache.shared.icon(p).draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
            labels[i].draw(in: NSRect(x: f.minX + 7, y: f.minY + 76, width: f.width - 14, height: 17))
        }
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

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseMoved(with event: NSEvent) { if let i = index(event) { onHover?(i) } }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) { if let i = index(event) { onClick?(i) } }
}
