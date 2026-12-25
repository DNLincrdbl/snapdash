import AppKit

/// Kedvenc appok oszlopa a kereső bal oldalán. ⌘1–7 is megnyitja őket.
final class FavoritesColumn: NSView {
    static let width: CGFloat = 78, gap: CGFloat = 10
    private static let cell: CGFloat = 64, icon: CGFloat = 46
    private var items: [Result] = []
    private var running = Set<String>()
    private var hover: Int?
    private var tracking: NSTrackingArea?
    private let board = Board(frame: .zero)
    var onOpen: ((Result) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        let blur = GlassView(bounds, radius: Look.radius), edge = FillView(.clear, radius: Look.radius, border: Look.ink(0.22))
        board.frame = bounds
        edge.frame = bounds
        board.owner = self
        for v in [blur, board, edge] as [NSView] { addSubview(v) }
        NotificationCenter.default.addObserver(self, selector: #selector(redraw), name: Prefs.changed, object: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func redraw() { board.needsDisplay = true }

    func show(_ list: [Result], running r: Set<String>) {
        items = Array(list.prefix(Engine.maxFavorites))
        running = r
        hover = nil
        redraw()
    }

    func open(_ i: Int) { if items.indices.contains(i) { onOpen?(items[i]) } }

    private func frame(_ i: Int) -> NSRect {
        NSRect(x: 7, y: 13 + CGFloat(i) * Self.cell, width: Self.width - 14, height: Self.cell)
    }

    /// Egy nézet rajzolja az egészet, ezért olcsó.
    private final class Board: NSView {
        weak var owner: FavoritesColumn?
        override var isFlipped: Bool { true }
        override func draw(_ dirtyRect: NSRect) { owner?.paint() }
    }

    private func paint() {
        for (i, r) in items.enumerated() {
            let f = frame(i)
            if i == hover {
                Look.ink(0.12).setFill()
                NSBezierPath(roundedRect: f.insetBy(dx: 1, dy: 2), xRadius: 13, yRadius: 13).fill()
            }
            guard let p = r.path else { continue }
            let side = Self.icon
            IconCache.shared.icon(p).draw(in: NSRect(x: f.midX - side / 2, y: f.midY - side / 2, width: side, height: side),
                                          from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            if running.contains(p) { // ami fut, annál kis vonal a szélen
                Look.accent.setFill()
                NSBezierPath(roundedRect: NSRect(x: 2.5, y: f.midY - 8, width: 3, height: 16), xRadius: 1.5, yRadius: 1.5).fill()
            }
        }
    }

    private func index(_ e: NSEvent) -> Int? {
        let p = board.convert(e.locationInWindow, from: nil)
        return items.indices.first { frame($0).contains(p) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
    }

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseMoved(with event: NSEvent) {
        let i = index(event)
        guard i != hover else { return }
        hover = i
        toolTip = i.map { "\(items[$0].title)  ⌘\($0 + 1)" }
        redraw()
    }
    override func mouseExited(with event: NSEvent) { hover = nil; redraw() }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) { if let i = index(event) { open(i) } }
}
