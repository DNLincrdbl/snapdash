import AppKit

/// Elkapja a ⌘Tabot, mielőtt a rendszer váltója megkapná. Hozzáférhetőségi (Accessibility) engedély kell hozzá.
/// Minden billentyűleütés átmegy rajta, de csak a ⌘Tabot és a nyitott váltó gombjait nézi; semmit nem ment és nem küld sehova.
/// Ha a Snapdash leáll, a rendszer a csapot is lebontja, és a gyári ⌘Tab azonnal visszatér.
final class KeyTap {
    enum Action { case next, previous, left, right, up, down, commit, cancel, quit }

    private let lock = NSLock()
    private var open = false
    private var port: CFMachPort?
    private let onAction: (Action) -> Void

    init(onAction: @escaping (Action) -> Void) { self.onAction = onAction }

    var running: Bool { port != nil }

    /// Külön szálon fut, hogy a gépelést soha ne lassíthassa, ha az app épp dolgozik.
    func start() -> Bool {
        guard port == nil else { return true }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue) | CGEventMask(1 << CGEventType.flagsChanged.rawValue)
        guard let p = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: mask, callback: { _, type, event, info in
            guard let info = info else { return Unmanaged.passUnretained(event) }
            let me = Unmanaged<KeyTap>.fromOpaque(info).takeUnretainedValue()
            return me.handle(type, event) ? nil : Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        port = p
        let t = Thread {
            let source = CFMachPortCreateRunLoopSource(nil, p, 0)
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            CGEvent.tapEnable(tap: p, enable: true)
            CFRunLoopRun()
        }
        t.name = "hu.noctra.snapdash.keys"
        t.qualityOfService = .userInteractive
        t.start()
        return true
    }

    func stop() {
        guard let p = port else { return }
        CGEvent.tapEnable(tap: p, enable: false)
        CFMachPortInvalidate(p)
        port = nil
        finish()
    }

    /// Az egérrel választottak: a ⌘ elengedése már ne váltson.
    func finish() { lock.lock(); open = false; lock.unlock() }

    private func send(_ a: Action) { DispatchQueue.main.async { self.onAction(a) } }

    /// Igaz, ha az eseményt lenyeltük.
    private func handle(_ type: CGEventType, _ e: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let p = port { CGEvent.tapEnable(tap: p, enable: true) }
            return false
        }
        lock.lock(); defer { lock.unlock() }
        let f = e.flags
        if type == .flagsChanged {
            if open && !f.contains(.maskCommand) { open = false; send(.commit) }
            return false
        }
        guard type == .keyDown else { return false }
        let key = e.getIntegerValueField(.keyboardEventKeycode)
        if key == 48, f.contains(.maskCommand), !f.contains(.maskControl), !f.contains(.maskAlternate) {
            open = true
            send(f.contains(.maskShift) ? .previous : .next)
            return true
        }
        guard open else { return false }
        switch key {
        case 123: send(.left)
        case 124: send(.right)
        case 125: send(.down)
        case 126: send(.up)
        case 53: open = false; send(.cancel)
        case 36, 76: open = false; send(.commit)
        case 12: send(.quit)
        default: break
        }
        return true
    }
}
