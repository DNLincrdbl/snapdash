import AppKit

/// Minden beállítás egy helyen. A változásra a nézetek azonnal frissülnek.
enum Prefs {
    static let changed = Notification.Name("hu.noctra.snapdash.prefs")
    private static let d = UserDefaults.standard

    static func register() {
        d.register(defaults: ["theme": "auto", "accent": "orange", "glass": 0.5, "showStats": true, "showStrip": true,
                              "showFavorites": true, "compact": false, "favoritesAuto": true,
                              "searchFiles": true, "webResults": true, "termFont": 12.5, "termMeta": false,
                              "replaceTab": true, "switchAll": true])
    }

    static func bool(_ k: String) -> Bool { d.bool(forKey: k) }
    static func number(_ k: String) -> Double { d.double(forKey: k) }
    static func text(_ k: String) -> String { d.string(forKey: k) ?? "" }
    static func list(_ k: String) -> [String] { d.stringArray(forKey: k) ?? [] }

    /// Csak a keresősáv látszik, amíg nem gépelsz. Oldalpanelek mellett nem csukódik össze.
    static var collapses: Bool { bool("compact") && !bool("showStats") && !bool("showFavorites") }

    static func set(_ k: String, _ v: Any) {
        d.set(v, forKey: k)
        NotificationCenter.default.post(name: changed, object: nil)
    }
}

struct Theme {
    let id: String, name: String
    let dark: Bool?       // nil: a rendszert követi
    let light: Int, darkTint: Int
    let lightAlpha: Double, darkAlpha: Double
    let sheen: Double     // a felső fény erőssége, ettől lesz „üveg”

    static let all = [
        Theme(id: "auto", name: "System", dark: nil, light: 0xFFFFFF, darkTint: 0x16161A, lightAlpha: 0.64, darkAlpha: 0.78, sheen: 0),
        Theme(id: "black", name: "Black Glass", dark: true, light: 0, darkTint: 0x000000, lightAlpha: 0.8, darkAlpha: 0.8, sheen: 0.10),
        Theme(id: "graphite", name: "Graphite", dark: true, light: 0, darkTint: 0x2A2B30, lightAlpha: 0.7, darkAlpha: 0.72, sheen: 0.05),
        Theme(id: "ember", name: "Ember", dark: true, light: 0, darkTint: 0x2A0F04, lightAlpha: 0.7, darkAlpha: 0.74, sheen: 0.08),
        Theme(id: "light", name: "Light Glass", dark: false, light: 0xFFFFFF, darkTint: 0xFFFFFF, lightAlpha: 0.58, darkAlpha: 0.58, sheen: 0.35),
    ]
    static let accents: [(id: String, hex: Int)] = [
        ("orange", 0xFF6B1A), ("red", 0xFF4B4B), ("yellow", 0xF5B417), ("green", 0x2FB866), ("teal", 0x18B3AE), ("blue", 0x2F86FF), ("silver", 0x9A9DA6),
    ]

    static var current: Theme { all.first { $0.id == Prefs.text("theme") } ?? all[0] }
    static var accentHex: Int { accents.first { $0.id == Prefs.text("accent") }?.hex ?? accents[0].hex }

    var appearance: NSAppearance? { dark.map { NSAppearance(named: $0 ? .darkAqua : .aqua) } ?? nil }

    /// A csúszka jobbra átlátszóbb, balra tömörebb üveget ad.
    static func clear(_ alpha: Double, glass: Double) -> Double { min(0.97, max(0.2, alpha + (0.5 - glass) * 0.6)) }

    @MainActor var tint: NSColor {
        let g = Prefs.number("glass")
        return Look.dynamic(light: Look.rgb(light, Self.clear(lightAlpha, glass: g)), dark: Look.rgb(darkTint, Self.clear(darkAlpha, glass: g)))
    }
}

/// Elmosott üveglap a téma árnyalatával. Minden panel alapja.
final class GlassView: NSVisualEffectView {
    private let tint: FillView
    private let shine = NSView(frame: .zero)
    private let gradient = CAGradientLayer()

    init(_ frame: NSRect, radius: CGFloat) {
        tint = FillView(role: .tint, radius: radius)
        super.init(frame: frame)
        material = .popover
        blendingMode = .behindWindow
        state = .active
        if radius > 0 { maskImage = Look.mask(radius) }
        tint.frame = bounds
        tint.autoresizingMask = [.width, .height]
        addSubview(tint)
        shine.wantsLayer = true
        shine.frame = bounds
        shine.layer?.cornerRadius = radius
        shine.layer?.cornerCurve = .continuous
        shine.layer?.masksToBounds = true
        gradient.frame = bounds
        gradient.startPoint = CGPoint(x: 0.3, y: 1)
        gradient.endPoint = CGPoint(x: 0.5, y: 0.35)
        shine.layer?.addSublayer(gradient)
        addSubview(shine)
        refresh()
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: Prefs.changed, object: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shine.frame = bounds
        gradient.frame = bounds
        CATransaction.commit()
    }

    @objc private func refresh() {
        let s = Theme.current.sheen
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.colors = [NSColor(white: 1, alpha: s).cgColor, NSColor(white: 1, alpha: 0).cgColor]
        CATransaction.commit()
        shine.isHidden = s == 0
    }
}
