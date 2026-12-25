import AppKit
import IOKit

struct Snapshot: Equatable {
    var cpu: Int?            // százalék
    var cpuTemp: Int?        // °C
    var ram: Double = 0      // használt GB
    var ramShare: Int = 0    // százalék
    var gpu: Int?
    var gpuTemp: Int?
}

/// Gépállapot. Csak nyitott keresőnél mér, háttérsoron; bezárva nem fut semmi.
final class SystemStats {
    private let queue = DispatchQueue(label: "hu.noctra.snapdash.stats", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var last: (busy: UInt64, all: UInt64)?
    private var shown = Snapshot()
    private let host = mach_host_self()
    private let total = Double(ProcessInfo.processInfo.physicalMemory)
    private lazy var smc = SMC()
    private lazy var sensors = TemperatureSensors()
    private lazy var gpu = GPU()
    private let onUpdate: (Snapshot) -> Void

    init(onUpdate: @escaping (Snapshot) -> Void) { self.onUpdate = onUpdate }

    func start() {
        queue.async { [weak self] in
            guard let self = self, self.timer == nil else { return }
            self.last = self.cpuTicks()
            self.shown.cpu = nil
            let t = DispatchSource.makeTimerSource(queue: self.queue)
            // Az első mérés gyors, utána 2 másodpercenként; a leeway miatt a rendszer összevonhatja mással.
            t.schedule(deadline: .now() + 0.3, repeating: 2, leeway: .milliseconds(400))
            t.setEventHandler { [weak self] in self?.measure() }
            self.timer = t
            t.resume()
        }
    }

    func stop() {
        queue.async { [weak self] in
            self?.timer?.cancel()
            self?.timer = nil
        }
    }

    private func measure() {
        var s = Snapshot()
        if let now = cpuTicks() {
            if let old = last, now.all > old.all { s.cpu = Int((Double(now.busy - old.busy) / Double(now.all - old.all) * 100).rounded()) }
            last = now
        }
        let used = usedMemory()
        s.ram = (used / 1_073_741_824 * 10).rounded() / 10
        s.ramShare = Int((used / total * 100).rounded())
        s.cpuTemp = smc.hottest(smc.cpuKeys) ?? sensors.hottest()
        s.gpu = gpu.load()
        s.gpuTemp = smc.hottest(smc.gpuKeys)
        guard s != shown else { return }
        shown = s
        onUpdate(s)
    }

    private func cpuTicks() -> (busy: UInt64, all: UInt64)? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard ok == KERN_SUCCESS else { return nil }
        let t = info.cpu_ticks // user, system, idle, nice
        let busy = UInt64(t.0) + UInt64(t.1) + UInt64(t.3)
        return (busy, busy + UInt64(t.2))
    }

    /// Ugyanaz a számítás, mint az Activity Monitor „Használt memória” értéke.
    private func usedMemory() -> Double {
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) }
        }
        guard ok == KERN_SUCCESS else { return 0 }
        let app = Double(info.internal_page_count) - Double(info.purgeable_count)
        return (app + Double(info.wire_count) + Double(info.compressor_page_count)) * Double(getpagesize())
    }
}

/// A grafikus egység terhelése a rendszerleíróból (nyilvános IOKit).
final class GPU {
    private var service: io_registry_entry_t = 0

    init() {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &it) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(it) }
        while case let s = IOIteratorNext(it), s != 0 {
            if service == 0, Self.read(s) != nil { service = s } else { IOObjectRelease(s) }
        }
    }

    private static func read(_ s: io_registry_entry_t) -> Int? {
        let p = IORegistryEntryCreateCFProperty(s, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        return ((p as? NSDictionary)?["Device Utilization %"] as? NSNumber)?.intValue
    }

    func load() -> Int? { service == 0 ? nil : Self.read(service).map { min(100, max(0, $0)) } }
}

/// A gép vezérlőchipjének érzékelői, csak olvasásra. A kulcsok listáját egyszer, az első nyitáskor nézzük végig.
final class SMC {
    private var conn: io_connect_t = 0
    private(set) var cpuKeys: [UInt32] = []
    private(set) var gpuKeys: [UInt32] = []

    init() {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleSMC"), &it) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(it) }
        var count = 0
        while case let s = IOIteratorNext(it), s != 0 {
            defer { IOObjectRelease(s) }
            guard count == 0 else { continue }
            var c: io_connect_t = 0
            guard IOServiceOpen(s, mach_task_self_, 0, &c) == KERN_SUCCESS else { continue }
            conn = c
            if let b = bytes(Self.code("#KEY")), b.count >= 4 {
                count = b.prefix(4).reduce(0) { $0 << 8 | Int($1) }
            }
            if count == 0 { IOServiceClose(c); conn = 0 }
        }
        var extra: [(String, UInt32)] = []
        for i in 0..<min(count, 6000) {
            guard let k = key(at: i) else { continue }
            let n = Self.name(k)
            guard n.hasPrefix("T"), celsius(k) != nil else { continue }
            if n.hasPrefix("Tp") || n.hasPrefix("Te") { cpuKeys.append(k) }
            else if n.hasPrefix("Tg") { gpuKeys.append(k) }
            else if n.hasPrefix("Tf") { extra.append((n, k)) }
        }
        // Az M3 családnál a Tf kulcsok közt vannak: Tf1x és Tf2x a grafikus, Tf0x és Tf4x a processzormagoké.
        if gpuKeys.isEmpty { gpuKeys = extra.filter { $0.0.hasPrefix("Tf1") || $0.0.hasPrefix("Tf2") }.map { $0.1 } }
        if cpuKeys.isEmpty { cpuKeys = extra.filter { $0.0.hasPrefix("Tf0") || $0.0.hasPrefix("Tf4") }.map { $0.1 } }
    }

    func hottest(_ keys: [UInt32]) -> Int? { keys.compactMap(celsius).max().map { Int($0.rounded()) } }

    static func code(_ s: String) -> UInt32 { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
    static func name(_ k: UInt32) -> String {
        String(decoding: [UInt8(k >> 24 & 255), UInt8(k >> 16 & 255), UInt8(k >> 8 & 255), UInt8(k & 255)], as: UTF8.self)
    }

    // A vezérlő 80 bájtos csomagokat vár. Helyek: kulcs 0, méret 28, típus 32, eredmény 40, parancs 42, sorszám 44, adat 48.
    private func call(_ command: UInt8, key: UInt32 = 0, size: UInt32 = 0, index: UInt32 = 0) -> [UInt8]? {
        guard conn != 0 else { return nil }
        var input = [UInt8](repeating: 0, count: 80), output = input
        input.withUnsafeMutableBytes {
            $0.storeBytes(of: key, toByteOffset: 0, as: UInt32.self)
            $0.storeBytes(of: size, toByteOffset: 28, as: UInt32.self)
            $0.storeBytes(of: command, toByteOffset: 42, as: UInt8.self)
            $0.storeBytes(of: index, toByteOffset: 44, as: UInt32.self)
        }
        var outSize = 80
        guard IOConnectCallStructMethod(conn, 2, &input, 80, &output, &outSize) == KERN_SUCCESS, output[40] == 0 else { return nil }
        return output
    }

    private static func word(_ b: [UInt8], _ at: Int) -> UInt32 {
        b.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: UInt32.self) }
    }

    private func key(at i: Int) -> UInt32? { call(8, index: UInt32(i)).map { Self.word($0, 0) } }

    private var info: [UInt32: (size: UInt32, type: UInt32)] = [:]

    private func bytes(_ key: UInt32, float: Bool = false) -> [UInt8]? {
        if info[key] == nil {
            guard let r = call(9, key: key) else { return nil }
            info[key] = (Self.word(r, 28), Self.word(r, 32))
        }
        guard let i = info[key], i.size <= 32, !float || (i.type == Self.code("flt ") && i.size == 4),
              let r = call(5, key: key, size: i.size) else { return nil }
        return Array(r[48..<(48 + Int(i.size))])
    }

    private func celsius(_ key: UInt32) -> Float? {
        guard let b = bytes(key, float: true) else { return nil }
        let v = Float(bitPattern: Self.word(b, 0))
        return v > 5 && v < 125 ? v : nil // az alvó érzékelő 0-t vagy badarságot ad
    }
}

/// Az Apple nem ad hivatalos felületet a chip hőfokához. Ezek dokumentálatlan IOKit-hívások,
/// ezért futásidőben keressük meg őket: ha egy rendszerfrissítés elveszi, a hőfok eltűnik, az app nem omlik össze.
final class TemperatureSensors {
    private typealias Ptr = UnsafeMutableRawPointer
    private typealias Create = @convention(c) (Ptr?) -> Ptr?
    private typealias SetMatching = @convention(c) (Ptr, Ptr) -> Void
    private typealias CopyServices = @convention(c) (Ptr) -> Ptr?
    private typealias CopyProperty = @convention(c) (Ptr, Ptr) -> Ptr?
    private typealias CopyEvent = @convention(c) (Ptr, Int64, Int32, Int64) -> Ptr?
    private typealias FloatValue = @convention(c) (Ptr, Int32) -> Double

    private var client: Ptr?
    private var sensors: [AnyObject] = []
    private var copyEvent: CopyEvent?
    private var floatValue: FloatValue?

    init() {
        guard let lib = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY),
              let a = dlsym(lib, "IOHIDEventSystemClientCreate"), let b = dlsym(lib, "IOHIDEventSystemClientSetMatching"),
              let c = dlsym(lib, "IOHIDEventSystemClientCopyServices"), let d = dlsym(lib, "IOHIDServiceClientCopyProperty"),
              let e = dlsym(lib, "IOHIDServiceClientCopyEvent"), let f = dlsym(lib, "IOHIDEventGetFloatValue") else { return }
        let create = unsafeBitCast(a, to: Create.self), match = unsafeBitCast(b, to: SetMatching.self)
        let services = unsafeBitCast(c, to: CopyServices.self), property = unsafeBitCast(d, to: CopyProperty.self)
        guard let cl = create(nil) else { return }
        client = cl
        let filter: NSDictionary = ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5]
        match(cl, Unmanaged.passUnretained(filter).toOpaque())
        guard let list = services(cl) else { return }
        let all = Unmanaged<NSArray>.fromOpaque(list).takeRetainedValue()
        let key: NSString = "Product"
        var die: [AnyObject] = [], other: [AnyObject] = []
        for x in all {
            let s = x as AnyObject
            guard let p = property(Unmanaged.passUnretained(s).toOpaque(), Unmanaged.passUnretained(key).toOpaque()) else { continue }
            let name = "\(Unmanaged<NSString>.fromOpaque(p).takeRetainedValue())"
            if name.contains("tdie") { die.append(s) } else if name.contains("ACC") || name.contains("SOC") { other.append(s) }
        }
        sensors = die.isEmpty ? other : die
        copyEvent = unsafeBitCast(e, to: CopyEvent.self)
        floatValue = unsafeBitCast(f, to: FloatValue.self)
        withExtendedLifetime(filter) {}
    }

    func hottest() -> Int? {
        guard let copyEvent = copyEvent, let floatValue = floatValue else { return nil }
        var top = 0.0
        for s in sensors {
            guard let e = copyEvent(Unmanaged.passUnretained(s).toOpaque(), 15, 0, 0) else { continue } // 15: hőmérséklet
            let v = floatValue(e, 15 << 16)
            Unmanaged<AnyObject>.fromOpaque(e).release()
            if v > top && v < 130 { top = v }
        }
        return top > 5 ? Int(top.rounded()) : nil
    }
}

/// Rovátkás körműszer. A mutatott érték a grafikus chipen siklik az újra, a processzort nem terheli.
final class Dial: NSView {
    static let side: CGFloat = 122
    private static let ticks = 45.0
    private let base = CAShapeLayer(), glow = CALayer(), color = CAGradientLayer(), lit = CAShapeLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        let box = CGRect(x: 0, y: 0, width: Self.side, height: Self.side), radius: CGFloat = 52, ticks = CGFloat(Self.ticks)
        let path = CGMutablePath()
        path.addArc(center: CGPoint(x: box.midX, y: box.midY), radius: radius, startAngle: .pi * 1.25, endAngle: -.pi * 0.25, clockwise: true)
        let length = radius * .pi * 1.5, tick: CGFloat = 2.6
        let gap = (length - tick) / (ticks - 1) - tick
        for l in [base, lit] {
            l.frame = box
            l.path = path
            l.fillColor = nil
            l.lineWidth = 9
            l.lineDashPattern = [NSNumber(value: Double(tick)), NSNumber(value: Double(gap))]
        }
        lit.strokeColor = NSColor.black.cgColor // maszk, a színt az átmenet adja
        lit.strokeEnd = 0
        color.frame = box
        color.startPoint = CGPoint(x: 0, y: 0)
        color.endPoint = CGPoint(x: 1, y: 1)
        color.mask = lit
        glow.frame = box
        glow.shadowOffset = .zero
        glow.shadowRadius = 7
        glow.shadowOpacity = 0.55
        glow.addSublayer(color)
        layer?.addSublayer(base)
        layer?.addSublayer(glow)
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ value: Double, hot: Bool, animated: Bool) {
        let c = hot ? 0xFF453A : Theme.accentHex
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.7)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        // Egész rovátkákra kerekítve, hogy ne maradjon félbevágott.
        let n = (min(1, max(0, value)) * Self.ticks).rounded()
        lit.strokeEnd = n == 0 ? 0 : n >= Self.ticks ? 1 : CGFloat((n - 0.4) / (Self.ticks - 0.8))
        color.colors = [Look.rgb(c).cgColor, (Look.rgb(c).blended(withFraction: 0.45, of: .white) ?? Look.rgb(c)).cgColor]
        glow.shadowColor = Look.rgb(c).cgColor
        CATransaction.commit()
        ink()
    }

    private func ink() {
        effectiveAppearance.performAsCurrentDrawingAppearance { base.strokeColor = Look.ink(0.16).cgColor }
    }

    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); ink() }
}

/// Egy panel a kereső mellett: körműszer, közepén az érték, alul a hőfok vagy a memória mérete.
final class StatCard: NSView {
    static let width: CGFloat = 148, gap: CGFloat = 10
    static let height = (Look.height - 2 * gap) / 3

    private let dial = Dial(frame: NSRect(x: (StatCard.width - Dial.side) / 2, y: 12, width: Dial.side, height: Dial.side))
    private let name = Look.label(11.5, .semibold, .secondaryLabelColor)
    private let side = Look.label(12, .medium, .secondaryLabelColor)
    private let value = Look.label(30, .semibold, .labelColor)
    private var last: (Int?, Bool) = (nil, false)

    init(_ title: String) {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: Self.height))
        let blur = GlassView(bounds, radius: Look.radius), edge = FillView(.clear, radius: Look.radius, border: Look.ink(0.22))
        edge.frame = bounds
        name.stringValue = title
        side.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        for l in [name, side, value] { l.alignment = .center }
        for v in [blur, dial, value, name, side, edge] as [NSView] { addSubview(v) }
        Look.put(name, x: 34, midY: 93, width: Self.width - 68)
        Look.put(side, x: 30, midY: 127, width: Self.width - 60)
        show(nil, side: "", hot: false)
        NotificationCenter.default.addObserver(self, selector: #selector(restyle), name: Prefs.changed, object: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    @objc private func restyle() { dial.show(Double(last.0 ?? 0) / 100, hot: last.1, animated: false) }

    func show(_ percent: Int?, side text: String, hot: Bool) {
        // Nagy szám, mellette kicsi, halvány százalékjel.
        let s = NSMutableAttributedString(string: percent.map(String.init) ?? "–", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 30, weight: .semibold), .foregroundColor: NSColor.labelColor,
        ])
        if percent != nil {
            s.append(NSAttributedString(string: "%", attributes: [.font: Look.font(14, .semibold), .foregroundColor: NSColor.secondaryLabelColor]))
        }
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        s.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: s.length))
        value.attributedStringValue = s
        Look.put(value, x: 24, midY: 70, width: Self.width - 48)
        if side.stringValue != text { side.stringValue = text }
        side.textColor = hot ? Look.rgb(0xFF453A) : .secondaryLabelColor
        dial.show(Double(percent ?? 0) / 100, hot: hot, animated: last.0 != nil)
        last = (percent, hot)
    }
}

final class StatsColumn: NSView {
    private let cpu = StatCard("CPU")
    private let ram = StatCard("RAM")
    private let gpu = StatCard("GPU")

    override init(frame: NSRect) {
        super.init(frame: frame)
        for (i, c) in [cpu, ram, gpu].enumerated() {
            c.frame.origin = NSPoint(x: 0, y: CGFloat(i) * (StatCard.height + StatCard.gap))
            addSubview(c)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func show(_ s: Snapshot) {
        let degrees = { (t: Int?) in t.map { "\($0)°C" } ?? "" }
        cpu.show(s.cpu, side: degrees(s.cpuTemp), hot: (s.cpu ?? 0) >= 90 || (s.cpuTemp ?? 0) >= 95)
        ram.show(s.ramShare, side: String(format: "%.1f GB", s.ram), hot: s.ramShare >= 90)
        gpu.show(s.gpu, side: degrees(s.gpuTemp), hot: (s.gpu ?? 0) >= 90 || (s.gpuTemp ?? 0) >= 95)
    }
}
