import Carbon.HIToolbox

/// ⌃⌘⎋ stops everything, in whichever app the user is. macOS reports only this combination, so nothing else that is typed can be seen, and no permission is needed.
enum StopKey {
    private static var key: EventHotKeyRef?
    private static var onPress: () -> Void = {}
    static var isOn: Bool { key != nil }

    static func start(onPress: @escaping () -> Void) {
        guard key == nil else { return }
        self.onPress = onPress
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            StopKey.onPress()
            return noErr
        }, 1, &kind, nil, nil)
        let problem = RegisterEventHotKey(UInt32(kVK_Escape), UInt32(controlKey | cmdKey), EventHotKeyID(signature: 0x45524953, id: 1), GetApplicationEventTarget(), 0, &key)
        if problem != noErr { Log.add("the stop key is taken", nil, ["code": Double(problem)]) }
    }
}
