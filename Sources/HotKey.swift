import AppKit
import Carbon

struct Shortcut {
    let id: String, label: String, key: UInt32, mods: UInt32
    static let all = [
        Shortcut(id: "cmdshift", label: "⌘ ⇧ Space", key: UInt32(kVK_Space), mods: UInt32(cmdKey | shiftKey)),
        Shortcut(id: "cmd", label: "⌘ Space", key: UInt32(kVK_Space), mods: UInt32(cmdKey)),
        Shortcut(id: "opt", label: "⌥ Space", key: UInt32(kVK_Space), mods: UInt32(optionKey)),
    ]
}

/// Rendszerszintű gyorsbillentyű. Ehhez nem kell semmilyen külön engedély.
final class HotKey {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void

    init(action: @escaping () -> Void) {
        self.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, data in
            if let data = data { Unmanaged<HotKey>.fromOpaque(data).takeUnretainedValue().action() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    @discardableResult
    func set(_ s: Shortcut) -> Bool {
        if let r = ref { UnregisterEventHotKey(r); ref = nil }
        let id = EventHotKeyID(signature: OSType(0x534E4150), id: 1)
        return RegisterEventHotKey(s.key, s.mods, id, GetApplicationEventTarget(), 0, &ref) == noErr
    }
}
