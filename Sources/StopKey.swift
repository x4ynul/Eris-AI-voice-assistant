import Carbon.HIToolbox

/// Shortcuts that work in every app. macOS reports only these combinations, so nothing else that is typed can be seen, and no permission is needed.
enum HotKeys {
    private static var presses: [UInt32: () -> Void] = [:]
    private static let handler: Void = {
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var pressed = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &pressed) == noErr, let press = HotKeys.presses[pressed.id] else { return OSStatus(eventNotHandledErr) }
            press()
            return noErr
        }, 1, &kind, nil, nil)
    }()

    static func hold(_ id: UInt32, _ code: Int, _ flags: Int, isAlone: Bool = false, onPress: @escaping () -> Void) -> EventHotKeyRef? {
        _ = handler
        var key: EventHotKeyRef?
        let problem = RegisterEventHotKey(UInt32(code), UInt32(flags), EventHotKeyID(signature: 0x45524953, id: id), GetApplicationEventTarget(), isAlone ? OptionBits(kEventHotKeyExclusive) : 0, &key)
        if problem != noErr { Log.add("a shortcut is taken", nil, ["code": Double(problem), "shortcut": Double(id)]) } else { presses[id] = onPress }
        return key
    }
}

/// ⌃⌘⎋ stops everything, in whichever app the user is.
enum StopKey {
    private static var key: EventHotKeyRef?
    static var isOn: Bool { key != nil }

    static func start(onPress: @escaping () -> Void) {
        guard key == nil else { return }
        key = HotKeys.hold(1, kVK_Escape, controlKey | cmdKey, onPress: onPress)
    }
}
