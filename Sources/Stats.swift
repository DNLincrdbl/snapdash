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

/// Egy kis panel a kereső mellett: név, hőfok, nagy százalék, sáv.
final class StatCard: NSView {
    static let width: CGFloat = 148, gap: CGFloat = 10
    static let height = (Look.height - 2 * gap) / 3

    private let icon = NSImageView()
    private let name = Look.label(12, .semibold, .secondaryLabelColor)
    private let side = Look.label(12, .medium, .secondaryLabelColor)
    private let value = Look.label(32, .medium, .labelColor)
    private let track = FillView(Look.ink(0.1), radius: 2)
    private let bar = FillView(Look.ink(0.75), radius: 2)
    private let hotBar = FillView(Look.accent, radius: 2)

    init(_ title: String, symbol: String) {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: Self.height))
        let blur = Look.glass(bounds)
        icon.image = Look.symbol(symbol, 12, .medium)
        icon.contentTintColor = .secondaryLabelColor
        icon.imageScaling = .scaleNone
        name.stringValue = title
        side.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        side.alignment = .right
        value.font = NSFont.monospacedDigitSystemFont(ofSize: 32, weight: .medium)
        let tint = FillView(Look.tint, radius: Look.radius), edge = FillView(.clear, radius: Look.radius, border: Look.ink(0.22))
        tint.frame = bounds
        edge.frame = bounds
        blur.addSubview(tint)
        for v in [blur, icon, name, side, value, track, bar, hotBar, edge] as [NSView] { addSubview(v) }
        icon.frame = NSRect(x: 13, y: 13, width: 18, height: 18)
        Look.put(name, x: 34, midY: 22, width: 46)
        Look.put(side, x: Self.width - 14 - 66, midY: 22, width: 68)
        track.frame = NSRect(x: 16, y: Self.height - 22, width: Self.width - 32, height: 4)
        show(nil, side: "", hot: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func show(_ percent: Int?, side text: String, hot: Bool) {
        let v = percent.map { "\($0)%" } ?? "–"
        if value.stringValue != v { value.stringValue = v }
        if side.stringValue != text { side.stringValue = text }
        side.textColor = hot ? Look.accent : .secondaryLabelColor
        Look.put(value, x: 13, midY: Self.height - 50, width: Self.width - 24)
        let w = (Self.width - 32) * CGFloat(min(100, max(0, percent ?? 0))) / 100
        for b in [bar, hotBar] { b.frame = NSRect(x: 16, y: Self.height - 22, width: percent == nil ? 0 : max(4, w), height: 4) }
        bar.isHidden = hot
        hotBar.isHidden = !hot
    }
}

final class StatsColumn: NSView {
    private let cpu = StatCard("CPU", symbol: "cpu")
    private let ram = StatCard("RAM", symbol: "memorychip")
    private let gpu = StatCard("GPU", symbol: "square.stack.3d.up")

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
