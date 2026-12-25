import AppKit
import ApplicationServices
@preconcurrency import ScreenCaptureKit

/// Egy ablak a váltóban, vagy egy app, aminek most nincs látható ablaka.
struct SwitchItem {
    let window: CGWindowID // 0: nincs látható ablaka
    let app: NSRunningApplication
    let title: String
    let bounds: CGRect
    var ratio: Double { bounds.height > 0 ? Double(bounds.width / bounds.height) : 1.5 }
    /// A gyorsítótár kulcsa: ablak nélkül az appé.
    var key: Int { window != 0 ? Int(window) : -Int(app.processIdentifier) }

    /// A látható ablakok elölről hátra, vagyis a legutóbb használt van legelöl; utánuk a többi futó app.
    static func current() -> [SwitchItem] {
        var apps: [pid_t: NSRunningApplication] = [:]
        let regular = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated }
        for a in regular { apps[a.processIdentifier] = a }
        let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var out: [SwitchItem] = [], seen = Set<pid_t>()
        for w in raw {
            guard (w[kCGWindowLayer as String] as? Int) == 0, (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.05,
                  let pid = w[kCGWindowOwnerPID as String] as? pid_t, let app = apps[pid],
                  let id = w[kCGWindowNumber as String] as? CGWindowID,
                  let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b as CFDictionary),
                  r.width > 120, r.height > 80 else { continue }
            let t = w[kCGWindowName as String] as? String ?? ""
            out.append(SwitchItem(window: id, app: app, title: t.isEmpty ? app.localizedName ?? "" : t, bounds: r))
            seen.insert(pid)
        }
        guard Prefs.bool("switchAll") else { return out }
        for a in regular where !seen.contains(a.processIdentifier) {
            out.append(SwitchItem(window: 0, app: a, title: a.localizedName ?? "", bounds: .zero))
        }
        return out
    }

    /// Pont ezt az ablakot hozza előre, nem csak az appot.
    func focus() {
        let el = AXUIElementCreateApplication(app.processIdentifier)
        if window != 0 {
            var list: CFTypeRef?
            AXUIElementCopyAttributeValue(el, kAXWindowsAttribute as CFString, &list)
            let all = (list as? [AXUIElement]) ?? []
            let same = all.filter { Self.frame($0).map { abs($0.minX - bounds.minX) < 3 && abs($0.minY - bounds.minY) < 3 && abs($0.width - bounds.width) < 3 } ?? false }
            if let w = same.first(where: { Self.title($0) == title }) ?? same.first {
                AXUIElementSetAttributeValue(w, kAXMainAttribute as CFString, kCFBooleanTrue)
                AXUIElementPerformAction(w, kAXRaiseAction as CFString)
            }
            AXUIElementSetAttributeValue(el, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        }
        // Ablak nélküli appnál, vagy ha a fenti nem hatott: ugyanaz, mintha a Dockban kattintanál rá.
        let app = self.app
        DispatchQueue.main.asyncAfter(deadline: .now() + (window == 0 ? 0 : 0.15)) {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier != app.processIdentifier, let u = app.bundleURL else { return }
            NSWorkspace.shared.openApplication(at: u, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
        }
    }

    private static func title(_ w: AXUIElement) -> String? {
        var v: CFTypeRef?
        AXUIElementCopyAttributeValue(w, kAXTitleAttribute as CFString, &v)
        return v as? String
    }

    private static func frame(_ w: AXUIElement) -> CGRect? {
        var p: CFTypeRef?, s: CFTypeRef?
        guard AXUIElementCopyAttributeValue(w, kAXPositionAttribute as CFString, &p) == .success,
              AXUIElementCopyAttributeValue(w, kAXSizeAttribute as CFString, &s) == .success, let pv = p, let sv = s else { return nil }
        var o = CGPoint.zero, z = CGSize.zero
        AXValueGetValue(pv as! AXValue, .cgPoint, &o)
        AXValueGetValue(sv as! AXValue, .cgSize, &z)
        return CGRect(origin: o, size: z)
    }
}

@MainActor
private final class SwitchTile {
    let root = CALayer(), lift = CALayer(), shot = CALayer(), shade = CALayer(), icon = CALayer(), badge = CALayer(), name = CATextLayer()
}

/// A ⌘Tab nézete: elhomályosított képernyő, rajta lebegő ablakok.
@MainActor
final class Switcher {
    private let panel: NSPanel
    private let stage = SwitchView(frame: .zero)
    private let blur = NSVisualEffectView(frame: .zero)
    private let dim = FillView(NSColor(white: 0, alpha: 0.3))
    private var items: [SwitchItem] = []
    private var selected = 0
    private var shots: [Int: CGImage] = [:]
    private var active = false
    private var showing: DispatchWorkItem?
    private var capture: Task<Void, Never>?
    var onMousePick: (() -> Void)?

    init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.appearance = NSAppearance(named: .darkAqua)
        blur.material = .fullScreenUI
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.addSubview(dim)
        blur.addSubview(stage)
        panel.contentView = blur
        stage.onHover = { [weak self] i in self?.select(i) }
        stage.onClick = { [weak self] i in
            guard let self = self else { return }
            self.onMousePick?()
            if let i = i { self.selected = i; self.commit() } else { self.cancel() }
        }
    }

    func perform(_ a: KeyTap.Action) {
        switch a {
        case .next, .previous:
            if active { step(a == .next ? 1 : -1, 0) } else { begin(a == .next) }
        case .left: step(-1, 0)
        case .right: step(1, 0)
        case .up: step(0, -1)
        case .down: step(0, 1)
        case .commit: commit()
        case .cancel: cancel()
        case .quit: quitSelected()
        }
    }

    private func begin(_ forward: Bool) {
        items = SwitchItem.current()
        guard !items.isEmpty else { return }
        active = true
        selected = items.count < 2 ? 0 : forward ? 1 : items.count - 1
        let keep = Set(items.map { $0.key })
        shots = shots.filter { keep.contains($0.key) }
        refreshShots()
        // Gyors ⌘Tabnál villanás nélkül vált; csak akkor jelenik meg, ha nyomva tartod.
        let w = DispatchWorkItem { [weak self] in self?.show() }
        showing = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09, execute: w)
    }

    private func show() {
        let mouse = NSEvent.mouseLocation
        guard active, let f = (NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main)?.frame else { return }
        panel.setFrame(f, display: false)
        let r = NSRect(origin: .zero, size: f.size)
        dim.frame = r
        stage.frame = r
        stage.load(items, shots: shots, selected: selected, scale: panel.backingScaleFactor)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0.12
            panel.animator().alphaValue = 1
        }
    }

    private func step(_ dx: Int, _ dy: Int) {
        guard active, !items.isEmpty else { return }
        // Amíg nem látszik, nincs elrendezés: csak a sorrendben lép.
        select(panel.isVisible ? stage.neighbour(of: selected, dx: dx, dy: dy) : (selected + dx + items.count) % items.count)
    }

    private func select(_ i: Int) {
        guard active, items.indices.contains(i) else { return }
        selected = i
        if panel.isVisible { stage.select(i, animated: true) }
    }

    private func close() {
        active = false
        showing?.cancel()
        showing = nil
        capture?.cancel()
        capture = nil
        panel.orderOut(nil)
        stage.clear()
    }

    private func commit() {
        guard active else { return }
        let item = items.indices.contains(selected) ? items[selected] : nil
        close()
        item?.focus()
    }

    func cancel() { if active { close() } }

    private func quitSelected() {
        guard active, panel.isVisible, items.indices.contains(selected) else { return }
        let app = items[selected].app
        app.terminate() // rendes kilépés: a nem mentett munkára rákérdez
        items.removeAll { $0.app.processIdentifier == app.processIdentifier }
        if items.isEmpty { close(); return }
        selected = min(selected, items.count - 1)
        stage.load(items, shots: shots, selected: selected, scale: panel.backingScaleFactor)
    }

    /// Minden ablakról párhuzamosan készül friss kép; addig az előző látszik. Csak a memóriában.
    private func refreshShots() {
        guard CGPreflightScreenCaptureAccess() else { return }
        let list = items
        capture = Task { [weak self] in
            guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false) else { return }
            for item in list {
                let w: SCWindow?
                if item.window != 0 { w = content.windows.first { $0.windowID == item.window } } else {
                    w = content.windows.filter { $0.owningApplication?.processID == item.app.processIdentifier && $0.windowLayer == 0 && $0.frame.width > 160 && $0.frame.height > 120 }
                        .max { $0.frame.width < $1.frame.width }
                }
                guard let win = w, !Task.isCancelled else { continue }
                Task { [weak self] in await self?.snap(win, item.key) }
            }
        }
    }

    private func snap(_ w: SCWindow, _ key: Int) async {
        let c = SCStreamConfiguration(), scale = panel.screen?.backingScaleFactor ?? 2
        let k = min(1, 330 / max(1, w.frame.height)) * scale
        c.width = max(2, Int(w.frame.width * k))
        c.height = max(2, Int(w.frame.height * k))
        c.showsCursor = false
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: w), configuration: c) else { return }
        shots[key] = image
        if active, let i = items.firstIndex(where: { $0.key == key }) { stage.update(i, image) }
    }
}

private final class SwitchView: NSView {
    private var tiles: [SwitchTile] = []
    private var layout_ = SwitchLayout(ratios: [], in: .zero)
    private var frames: [NSRect] = []
    private var selected = 0
    private let ring = CALayer()
    private var tracking: NSTrackingArea?
    private var firstMouse: NSPoint?
    var onHover: ((Int) -> Void)?
    var onClick: ((Int?) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        ring.borderWidth = 3
        ring.borderColor = Look.accent.cgColor
        ring.cornerRadius = 15
        ring.cornerCurve = .continuous
    }

    required init?(coder: NSCoder) { fatalError() }

    func clear() {
        tiles.forEach { $0.root.removeFromSuperlayer() }
        ring.removeFromSuperlayer()
        tiles = []
        frames = []
    }

    func load(_ items: [SwitchItem], shots: [Int: CGImage], selected i: Int, scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        clear()
        firstMouse = nil
        let area = NSSize(width: bounds.width * 0.88, height: bounds.height * 0.84)
        layout_ = SwitchLayout(ratios: items.map { $0.ratio }, in: area)
        let ox = (bounds.width - area.width) / 2, oy = (bounds.height - area.height) / 2
        frames = layout_.frames.map { NSRect(x: ox + $0.minX, y: bounds.height - oy - $0.maxY, width: $0.width, height: $0.height) }
        ring.borderColor = Look.accent.cgColor
        layer?.addSublayer(ring)
        for (k, item) in items.enumerated() {
            let t = make(item, frames[k], scale)
            tiles.append(t)
            show(shots[item.key], t)
            layer?.addSublayer(t.root)
        }
        select(i, animated: false)
        CATransaction.commit()
    }

    private func make(_ item: SwitchItem, _ f: NSRect, _ scale: CGFloat) -> SwitchTile {
        let t = SwitchTile(), full = CGRect(origin: .zero, size: f.size)
        t.root.frame = f
        t.lift.frame = full
        t.lift.shadowColor = NSColor.black.cgColor
        t.lift.shadowOpacity = 0.45
        t.lift.shadowRadius = 16
        t.lift.shadowOffset = CGSize(width: 0, height: -8)
        t.lift.shadowPath = CGPath(roundedRect: full, cornerWidth: 10, cornerHeight: 10, transform: nil)
        t.shot.frame = full
        t.shot.cornerRadius = 10
        t.shot.cornerCurve = .continuous
        t.shot.masksToBounds = true
        t.shot.contentsGravity = .resizeAspectFill
        t.shot.minificationFilter = .trilinear
        t.shot.borderWidth = 0.5
        t.shot.borderColor = NSColor(white: 1, alpha: 0.2).cgColor
        t.shade.frame = full
        t.shade.backgroundColor = NSColor.black.cgColor
        t.shot.addSublayer(t.shade)
        t.lift.addSublayer(t.shot)
        let image = AppStrip.sharp(item.app)
        for l in [t.icon, t.badge] { l.contents = image; l.contentsGravity = .resizeAspect; l.minificationFilter = .trilinear }
        let side = min(110, f.height * 0.6)
        t.icon.frame = CGRect(x: (f.width - side) / 2, y: (f.height - side) / 2, width: side, height: side)
        // Felirat: kis ikon és az ablak címe, a kép alatt középen.
        let font = Look.font(13, .medium)
        t.name.string = item.title
        t.name.font = font
        t.name.fontSize = 13
        t.name.truncationMode = .end
        t.name.foregroundColor = NSColor.white.cgColor
        t.name.contentsScale = scale
        let w = min(max(40, f.width - 34), ceil(NSAttributedString(string: item.title, attributes: [.font: font]).size().width) + 3)
        let x = (f.width - w - 28) / 2
        t.badge.frame = CGRect(x: x, y: -34, width: 22, height: 22)
        t.name.frame = CGRect(x: x + 28, y: -32, width: w, height: 18)
        for l in [t.lift, t.icon, t.badge, t.name] as [CALayer] { t.root.addSublayer(l) }
        return t
    }

    private func show(_ image: CGImage?, _ t: SwitchTile) {
        t.shot.contents = image
        t.icon.isHidden = image != nil
        t.lift.isHidden = image == nil
    }

    func update(_ i: Int, _ image: CGImage) {
        guard tiles.indices.contains(i) else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.15)
        show(image, tiles[i])
        CATransaction.commit()
    }

    func neighbour(of i: Int, dx: Int, dy: Int) -> Int { layout_.neighbour(of: i, dx: dx, dy: dy) }

    func select(_ i: Int, animated: Bool) {
        guard frames.indices.contains(i) else { return }
        selected = i
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.16)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        ring.frame = frames[i].insetBy(dx: -8, dy: -8)
        for (k, t) in tiles.enumerated() {
            t.shade.opacity = k == i ? 0 : 0.3
            t.name.opacity = k == i ? 1 : 0.65
        }
        CATransaction.commit()
    }

    // MARK: Egér

    private func index(_ e: NSEvent) -> Int? {
        let p = convert(e.locationInWindow, from: nil)
        return frames.firstIndex { NSRect(x: $0.minX - 10, y: $0.minY - 38, width: $0.width + 20, height: $0.height + 48).contains(p) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseMoved(with event: NSEvent) {
        // Az álló egér ne válasszon helyetted: csak valódi mozdulat után számít.
        let p = event.locationInWindow
        guard let f = firstMouse else { firstMouse = p; return }
        guard hypot(p.x - f.x, p.y - f.y) > 6, let i = index(event), i != selected else { return }
        onHover?(i)
    }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) { onClick?(index(event)) }
}
