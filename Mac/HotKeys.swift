import Carbon.HIToolbox

/// The teleprompter's keys, which work while another app has the keyboard. These are the system's
/// own hot keys, so they need no Accessibility permission. Control with Option is left alone:
/// dictation and push-to-talk tools often listen for that pair.
@MainActor
final class HotKeys {
    enum Key: UInt32, CaseIterable {
        case playPause = 1, slower, faster, top

        fileprivate var code: Int {
            switch self {
            case .playPause: kVK_ANSI_P
            case .slower: kVK_ANSI_LeftBracket
            case .faster: kVK_ANSI_RightBracket
            case .top: kVK_ANSI_T
            }
        }

        /// As a menu would write it.
        var label: String {
            switch self {
            case .playPause: "⌃⇧⌘P"
            case .slower: "⌃⇧⌘["
            case .faster: "⌃⇧⌘]"
            case .top: "⌃⇧⌘T"
            }
        }
    }

    var onPress: ((Key) -> Void)?
    private var registered: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?

    /// Returns the keys the system would not give.
    func register() -> [Key] {
        unregister()
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let installed = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, let context, let key = Key(rawValue: id.id) else { return OSStatus(eventNotHandledErr) }
            MainActor.assumeIsolated {
                Unmanaged<HotKeys>.fromOpaque(context).takeUnretainedValue().onPress?(key)
            }
            return noErr
        }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard installed == noErr else { return Key.allCases }
        return Key.allCases.filter { key in
            var reference: EventHotKeyRef?
            let status = RegisterEventHotKey(UInt32(key.code), UInt32(controlKey | shiftKey | cmdKey),
                                             EventHotKeyID(signature: 0x436C_7073, id: key.rawValue),      // "Clps"
                                             GetApplicationEventTarget(), 0, &reference)
            guard status == noErr, let reference else { return true }
            registered.append(reference)
            return false
        }
    }

    func unregister() {
        registered.forEach { UnregisterEventHotKey($0) }
        registered = []
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }
}
