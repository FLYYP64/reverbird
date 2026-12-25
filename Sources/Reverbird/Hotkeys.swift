import Carbon.HIToolbox
import PlayerCore

/// Skróty działające także wtedy, gdy program jest w tle. Carbon nie wymaga uprawnień dostępności.
@MainActor
final class Hotkeys {
    static let list: [(title: String, keys: String, code: Int, action: @MainActor (PlayerModel) -> Void)] = [
        ("Odtwarzaj / pauza", "⌃⌥⌘P", kVK_ANSI_P, { $0.togglePlay() }),
        ("Stop", "⌃⌥⌘S", kVK_ANSI_S, { $0.stop() }),
        ("Następny", "⌃⌥⌘→", kVK_RightArrow, { $0.next() }),
        ("Poprzedni", "⌃⌥⌘←", kVK_LeftArrow, { $0.previous() }),
        ("Głośniej", "⌃⌥⌘↑", kVK_UpArrow, { $0.setVolume($0.library.volume + 0.05) }),
        ("Ciszej", "⌃⌥⌘↓", kVK_DownArrow, { $0.setVolume($0.library.volume - 0.05) }),
    ]

    private var registered: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    private let model: PlayerModel

    init(model: PlayerModel) { self.model = model }

    func set(enabled: Bool) {
        registered.forEach { UnregisterEventHotKey($0) }
        registered = []
        guard enabled else { return }
        if handler == nil {
            var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
                var id = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                  nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
                let index = Int(id.id)
                let owner = Unmanaged<Hotkeys>.fromOpaque(context!).takeUnretainedValue()
                DispatchQueue.main.async { Hotkeys.list[index].action(owner.model) }
                return noErr
            }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
        }
        for (index, key) in Self.list.enumerated() {
            var reference: EventHotKeyRef?
            RegisterEventHotKey(UInt32(key.code), UInt32(cmdKey | optionKey | controlKey),
                                EventHotKeyID(signature: OSType(0x4F445457), id: UInt32(index)),
                                GetApplicationEventTarget(), 0, &reference)
            if let reference { registered.append(reference) }
        }
    }
}
