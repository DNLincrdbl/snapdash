import AppKit
@preconcurrency import ScreenCaptureKit

/// A sáv mozgása: egy lebegő index, ami követi az ujjat, elengedéskor a legközelebbi appra áll.
struct StripMotion {
    private(set) var position = 0.0
    private(set) var target = 0.0
    private(set) var focus = 0.0
    var focused = false
    var dragging = false
    var count = 0
    var circular = false // sok appnál körbeér: az utolsó után megint az első jön

    var selected: Int {
        guard count > 0 else { return 0 }
        let i = Int((dragging ? position : target).rounded())
        return circular ? ((i % count) + count) % count : min(count - 1, max(0, i))
    }

    /// Hány hellyel van az i. app a középponttól (körbeérve a rövidebb úton).
    func offset(_ i: Int) -> Double {
        let d = Double(i) - position
        return circular ? d - (d / Double(count)).rounded() * Double(count) : d
    }

    mutating func reset(count n: Int, circular c: Bool) { self = StripMotion(); count = n; circular = c && n > 1 }
    mutating func go(to i: Int) { target = Double(circular ? i : min(max(i, 0), max(0, count - 1))) }
    mutating func move(_ d: Int) { go(to: Int(target.rounded()) + d) }

    mutating func drag(_ tiles: Double) {
        dragging = true
        if circular { position += tiles; return }
        // A széleken túl gumiszerűen lassul.
        let end = Double(max(0, count - 1)), next = position + tiles
        position = next < 0 || next > end ? position + tiles * 0.3 : next
        position = min(max(position, -0.4), end + 0.4)
    }

    mutating func release() {
        guard dragging else { return }
        dragging = false
        go(to: Int(position.rounded()))
    }

    /// Egy képkocka. Hamis, ha minden nyugalomban van, és meg lehet állítani az órát.
    mutating func step(_ dt: Double) -> Bool {
        let t = min(max(dt, 0.001), 0.05)
        if !dragging { position += (target - position) * (1 - exp(-t * 17)) }
        let f = focused ? 1.0 : 0.0
        focus += (f - focus) * (1 - exp(-t * 20))
        if dragging { return true }
        if abs(target - position) < 0.002 && abs(f - focus) < 0.004 { position = target; focus = f; return false }
        return true
    }
}

@MainActor
private final class Tile {
    let app: NSRunningApplication
    let root = CALayer(), lift = CALayer(), shot = CALayer(), icon = CALayer(), badge = CALayer(), shade = CALayer(), pill = CALayer(), name = CATextLayer()

    init(_ a: NSRunningApplication) { app = a }
}

/// Futó appok sávja az ablak alatt, pillanatképpel. Minden mozgást a grafikus chip végez.
final class AppStrip: NSView {
    static let height: CGFloat = 210
    private static let wide: CGFloat = 214
    private static let shotSize = NSSize(width: 200, height: 130) // ebbe fér bele az ablak, a saját arányában
    private static let floor: CGFloat = 46 // itt „állnak” az ablakok
    private var step: CGFloat = 214

    private var tiles: [Tile] = []
    private var motion = StripMotion()
    private var link: CADisplayLink?
    private var lastSelected = -1
    private var order: [pid_t] = []
    private var shots: [pid_t: CGImage] = [:]
    private var capture: Task<Void, Never>?
    private let stage = CALayer()
    private let enable = Look.label(11, .medium, .secondaryLabelColor)
    private var tracking: NSTrackingArea?
    var onSelect: ((String?) -> Void)?
    var onOpen: ((NSRunningApplication) -> Void)?
    var onNeedsCapture: (() -> Void)?
    var onEmpty: (() -> Void)?

    var focused: Bool { motion.focused }

    override init(frame: NSRect) {
        super.init(frame: frame)
        let holder = NSView(frame: bounds)
        holder.wantsLayer = true
        addSubview(holder)
        // A kicsúszó képek a széleken elhalványulnak.
        let fade = CAGradientLayer()
        fade.frame = bounds
        fade.startPoint = CGPoint(x: 0, y: 0.5)
        fade.endPoint = CGPoint(x: 1, y: 0.5)
        fade.colors = [NSColor.clear.cgColor, NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
        fade.locations = [0, 0.17, 0.83, 1]
        holder.layer?.mask = fade
        stage.frame = bounds
        holder.layer?.addSublayer(stage)
        enable.stringValue = "Allow Screen Recording to see windows"
        enable.isHidden = true
        addSubview(enable)
        let w = Look.fit(enable)
        enable.frame = NSRect(x: (bounds.width - w) / 2, y: Self.height - 18, width: w, height: 16)

        if let a = NSWorkspace.shared.frontmostApplication { order = [a.processIdentifier] }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(activated(_:)),
                                                          name: NSWorkspace.didActivateApplicationNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func activated(_ n: Notification) {
        guard let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, a.activationPolicy == .regular else { return }
        order.removeAll { $0 == a.processIdentifier }
        order.insert(a.processIdentifier, at: 0)
    }

    func say(_ text: String) {
        enable.stringValue = text
        let w = Look.fit(enable)
        enable.frame = NSRect(x: (bounds.width - w) / 2, y: Self.height - 18, width: w, height: 16)
    }

    // MARK: Megnyitás, bezárás

    func open() {
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated }
        let ids = Set(running.map { $0.processIdentifier })
        order = order.filter { ids.contains($0) }
        shots = shots.filter { ids.contains($0.key) }
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let sorted = running.enumerated().sorted {
            (rank[$0.element.processIdentifier] ?? 1000 + $0.offset) < (rank[$1.element.processIdentifier] ?? 1000 + $1.offset)
        }.map { $0.element }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tiles.forEach { $0.root.removeFromSuperlayer() }
        tiles = sorted.map(make)
        // Ha mind elfér, egy csoportban állnak; ha nem, körbegördülnek.
        let many = CGFloat(tiles.count) * Self.wide > bounds.width * 0.78
        step = Self.wide
        motion.reset(count: tiles.count, circular: tiles.count >= 5)
        if many && !motion.circular { step = bounds.width * 0.78 / CGFloat(tiles.count) }
        lastSelected = -1
        recolor()
        place()
        CATransaction.commit()
        let allowed = CGPreflightScreenCaptureAccess()
        enable.isHidden = allowed
        if !allowed { if UserDefaults.standard.bool(forKey: "askedCapture") { onNeedsCapture?() } else { askForCapture() } }
        refreshShots()
    }

    func close() {
        capture?.cancel()
        capture = nil
        link?.invalidate()
        link = nil
    }

    private func make(_ a: NSRunningApplication) -> Tile {
        let t = Tile(a), w = Self.wide
        t.root.bounds = CGRect(x: 0, y: 0, width: w, height: Self.height)
        // Az emelés tartja az árnyékot és a nagyítást, alul rögzítve, hogy felfelé nőjön.
        t.lift.anchorPoint = CGPoint(x: 0.5, y: 0)
        t.lift.shadowColor = NSColor.black.cgColor
        t.lift.shadowOffset = CGSize(width: 0, height: -5)
        t.shot.cornerRadius = 8
        t.shot.cornerCurve = .continuous
        t.shot.masksToBounds = true
        t.shot.contentsGravity = .resizeAspectFill
        t.shot.borderWidth = 0.5
        t.shade.backgroundColor = NSColor.black.cgColor
        t.shot.addSublayer(t.shade)
        t.lift.addSublayer(t.shot)
        let image = Self.sharp(a)
        for l in [t.icon, t.badge] {
            l.contents = image
            l.contentsGravity = .resizeAspect
            l.minificationFilter = .trilinear // kicsiben is sima szélek
        }
        t.icon.frame = CGRect(x: w / 2 - 42, y: 40, width: 84, height: 84)
        t.badge.frame = CGRect(x: w / 2 - 15, y: Self.floor - 13, width: 30, height: 30)
        // Név csak a kijelölt alatt, kis sötét kapszulában: bármilyen háttér előtt olvasható.
        let text = a.localizedName ?? ""
        t.name.string = text
        t.name.font = Look.font(12, .medium)
        t.name.fontSize = 12
        t.name.alignmentMode = .center
        t.name.truncationMode = .end
        t.name.foregroundColor = NSColor.white.cgColor
        t.name.contentsScale = window?.backingScaleFactor ?? 2
        let tw = min(w - 40, ceil(NSAttributedString(string: text, attributes: [.font: Look.font(12, .medium)]).size().width) + 4)
        t.pill.frame = CGRect(x: ((w - tw) / 2 - 11).rounded(), y: 5, width: tw + 22, height: 23)
        t.pill.cornerRadius = 11.5
        t.pill.cornerCurve = .continuous
        t.pill.backgroundColor = NSColor(srgbRed: 0.09, green: 0.092, blue: 0.1, alpha: 0.86).cgColor
        t.pill.borderWidth = 0.5
        t.pill.borderColor = NSColor(white: 1, alpha: 0.18).cgColor
        t.name.frame = CGRect(x: 11, y: 4, width: tw, height: 16)
        t.pill.addSublayer(t.name)
        // A háttér itt az asztal, ezért az ikonoknak is saját árnyék kell.
        for l in [t.icon, t.badge] {
            l.shadowColor = NSColor.black.cgColor
            l.shadowOffset = CGSize(width: 0, height: -2)
            l.shadowRadius = 5
            l.shadowOpacity = 0.4
        }
        for l in [t.lift, t.icon, t.badge, t.pill] as [CALayer] { t.root.addSublayer(l) }
        stage.addSublayer(t.root)
        show(shots[a.processIdentifier], on: t)
        return t
    }

    /// Az ikon nagy felbontású változata; a rendszer alapból csak 32 pontosat ad.
    private static func sharp(_ a: NSRunningApplication) -> CGImage? {
        guard let i = a.bundleURL.map({ NSWorkspace.shared.icon(forFile: $0.path) }) ?? a.icon else { return nil }
        i.size = NSSize(width: 256, height: 256)
        var r = NSRect(x: 0, y: 0, width: 256, height: 256)
        return i.cgImage(forProposedRect: &r, context: nil, hints: nil)
    }

    /// Kép nélkül (nincs ablaka vagy nincs engedély) maga az ikon lebeg.
    private func show(_ image: CGImage?, on t: Tile) {
        t.shot.contents = image
        t.icon.isHidden = image != nil
        t.lift.isHidden = image == nil
        t.badge.isHidden = image == nil
        guard let i = image, i.height > 0 else { return }
        let ratio = min(2.4, max(0.55, CGFloat(i.width) / CGFloat(i.height))), box = Self.shotSize
        let s = ratio > box.width / box.height ? CGSize(width: box.width, height: box.width / ratio) : CGSize(width: box.height * ratio, height: box.height)
        t.lift.bounds = CGRect(origin: .zero, size: s)
        t.lift.position = CGPoint(x: Self.wide / 2, y: Self.floor)
        t.shot.frame = CGRect(origin: .zero, size: s)
        t.shade.frame = t.shot.bounds
        t.lift.shadowPath = CGPath(roundedRect: CGRect(origin: .zero, size: s), cornerWidth: 8, cornerHeight: 8, transform: nil)
    }

    private func recolor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            for t in tiles {
                t.shot.borderColor = Look.ink(0.24).cgColor
            }
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        recolor()
    }

    // MARK: Mozgás

    func moveSelection(_ d: Int) {
        guard !tiles.isEmpty else { return }
        let was = motion.focused
        motion.focused = true
        // Az első jobbra nyíl rögtön az előző appra visz, mint a ⌘Tab.
        if was || motion.circular { motion.move(d) } else { motion.go(to: d > 0 ? 1 : 0) }
        run()
    }

    func unfocus() {
        guard motion.focused else { return }
        motion.focused = false
        motion.release()
        lastSelected = -1
        onSelect?(nil)
        run()
    }

    func openSelected() {
        if motion.focused, tiles.indices.contains(motion.selected) { onOpen?(tiles[motion.selected].app) }
    }

    /// Vízszintes húzás a trackpaden. Az egész ablak fölött működik.
    func swipe(_ e: NSEvent) {
        guard !tiles.isEmpty, e.momentumPhase.isEmpty else { return }
        if e.phase.contains(.ended) || e.phase.contains(.cancelled) { motion.release(); run(); return }
        let right = e.isDirectionInvertedFromDevice ? e.scrollingDeltaX : -e.scrollingDeltaX
        motion.focused = true
        if e.hasPreciseScrollingDeltas {
            motion.drag(Double(right) / 75)
        } else if right != 0 || e.scrollingDeltaY != 0 { motion.move((right != 0 ? right : -e.scrollingDeltaY) > 0 ? 1 : -1) } // egérgörgő
        run()
    }

    private func run() {
        announce()
        guard link == nil else { return }
        let l = displayLink(target: self, selector: #selector(tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc private func tick(_ l: CADisplayLink) {
        let more = motion.step(l.targetTimestamp - l.timestamp)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        place()
        CATransaction.commit()
        announce()
        if !more {
            link?.invalidate()
            link = nil
        }
    }

    private func announce() {
        guard motion.focused, motion.selected != lastSelected, tiles.indices.contains(motion.selected) else { return }
        if lastSelected >= 0, motion.dragging {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        lastSelected = motion.selected
        onSelect?(tiles[lastSelected].app.localizedName ?? "")
    }

    /// Az i. app közepe. Körbegördülve a kijelölt van középen, különben az egész csoport.
    private func center(_ i: Int) -> CGFloat {
        motion.circular ? bounds.width / 2 + CGFloat(motion.offset(i)) * step
                        : bounds.width / 2 + (CGFloat(i) - CGFloat(tiles.count - 1) / 2) * step
    }

    private func place() {
        let f = CGFloat(motion.focus)
        for (i, t) in tiles.enumerated() {
            let d = abs(CGFloat(motion.offset(i)))
            let raw = max(0, 1 - d), near = raw * raw * (3 - 2 * raw) * f // lágyan ugrik előre
            t.root.position = CGPoint(x: center(i), y: Self.height / 2)
            t.root.zPosition = 10 - d
            t.shade.opacity = Float(0.22 * f * (1 - near)) // a többi kicsit elsötétül, de nem átlátszó
            let s = 0.9 + 0.22 * near
            t.lift.transform = CATransform3DMakeScale(s, s, 1)
            t.icon.transform = CATransform3DMakeScale(s, s, 1)
            t.lift.shadowOpacity = Float(0.38 + 0.17 * near)
            t.lift.shadowRadius = 10 + 10 * near
            t.pill.opacity = Float(near)
            t.pill.transform = CATransform3DMakeScale(0.9 + 0.1 * near, 0.9 + 0.1 * near, 1)
        }
    }

    // MARK: Pillanatképek

    /// Nyitáskor minden appról készül egy kép, utána csak a kijelölté frissül, másodpercenként.
    /// A képek a memóriában maradnak, lemezre sosem kerülnek. Bezárt ablaknál nem fut semmi.
    private func refreshShots() {
        guard CGPreflightScreenCaptureAccess() else { return }
        let ids = tiles.map { $0.app.processIdentifier }
        capture = Task { [weak self] in
            guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false) else { return }
            var windows: [pid_t: SCWindow] = [:]
            for id in ids {
                let mine = content.windows.filter {
                    $0.owningApplication?.processID == id && $0.windowLayer == 0 && $0.frame.width > 160 && $0.frame.height > 120
                }
                // Elöl a látható ablak; a rendszer elölről hátra sorolja őket.
                windows[id] = mine.first { $0.isOnScreen } ?? mine.max { $0.frame.width < $1.frame.width }
            }
            for id in ids {
                if Task.isCancelled { return }
                if let w = windows[id] { await self?.snap(w, id) }
            }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self = self, !Task.isCancelled else { return }
                if self.motion.focused, self.tiles.indices.contains(self.motion.selected) {
                    let id = self.tiles[self.motion.selected].app.processIdentifier
                    if let w = windows[id] { await self.snap(w, id) }
                }
            }
        }
    }

    private func snap(_ w: SCWindow, _ id: pid_t) async {
        let c = SCStreamConfiguration(), scale = window?.backingScaleFactor ?? 2
        let k = min(1, max(Self.shotSize.width / w.frame.width, Self.shotSize.height / w.frame.height) * 1.15) * scale
        c.width = max(2, Int(w.frame.width * k))
        c.height = max(2, Int(w.frame.height * k))
        c.showsCursor = false
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: w), configuration: c),
              !Task.isCancelled else { return }
        shots[id] = image
        guard let t = tiles.first(where: { $0.app.processIdentifier == id }) else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.2) // lágy átúszás a régi képből
        show(image, on: t)
        CATransaction.commit()
    }

    /// Elsőre a rendszer kérdez. Ha már kérdezett, a beállítások megfelelő lapja nyílik.
    private func askForCapture() {
        if !CGRequestScreenCaptureAccess(), UserDefaults.standard.bool(forKey: "askedCapture"),
           let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") { NSWorkspace.shared.open(u) }
        UserDefaults.standard.set(true, forKey: "askedCapture")
    }

    // MARK: Egér

    private func index(_ e: NSEvent) -> Int? {
        let p = convert(e.locationInWindow, from: nil)
        guard bounds.contains(p), let i = tiles.indices.min(by: { abs(center($0) - p.x) < abs(center($1) - p.x) }) else { return nil }
        return abs(center(i) - p.x) < step / 2 ? i : nil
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
    override func mouseMoved(with event: NSEvent) {
        // Csak akkor vált, ha a sor nem mozdul el az egér alól.
        guard !motion.circular, let i = index(event), !motion.focused || i != motion.selected else { return }
        motion.focused = true
        motion.go(to: i)
        run()
    }
    override func scrollWheel(with event: NSEvent) { swipe(event) }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if !enable.isHidden, enable.frame.insetBy(dx: -8, dy: -6).contains(convert(event.locationInWindow, from: nil)) {
            askForCapture()
            return
        }
        if let i = index(event) { onOpen?(tiles[i].app) } else { onEmpty?() } // üres helyre kattintva bezár, mint eddig
    }
}
