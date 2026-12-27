import Foundation

/// Everything the user can change. Read when needed, so changes apply to the next request.
enum Settings {
    static let defaults: [String: Any] = [
        "onboarded": false, "assistantName": "Eris", "userName": "",
        "voice": "lily", "pace": 1.05,
        "provider": Provider.claude.rawValue, "claudeModel": "sonnet", "chatgptModel": "", "localModel": "gpt-oss:20b",
        "effort": "low", "keepListening": true, "endSilence": 6.0, "pause": 1.5, "hold": 2.0,
        "wakeWord": false, "interrupt": true, "heardAs": "", "heardFor": "",
        "orbSize": 0.75, "orbColor": "", "orbX": 0.5, "orbY": 0.3,
        "remember": true, "saveTalks": true, "readCalendar": false, "readMail": false, "findUpdates": true, "showChat": true, "showSettings": false,
        "silentMode": false, "silentPhrase": "", "silentX": 1.0, "silentY": 0.6,
    ]
    static let store: UserDefaults = {
        UserDefaults.standard.register(defaults: defaults)
        // A damaged setting goes back to its default.
        let ranges: [String: ClosedRange<Double>] = ["pace": 0.5...2, "endSilence": 1...60, "pause": 0.3...10, "hold": 0.3...10,
                                                     "orbSize": 0.2...2, "orbX": 0...1, "orbY": 0...1, "silentX": 0...1, "silentY": 0...1]
        for (key, range) in ranges where !range.contains(UserDefaults.standard.double(forKey: key)) { UserDefaults.standard.removeObject(forKey: key) }
        return .standard
    }()
    private static func string(_ key: String) -> String { store.string(forKey: key) ?? "" }

    static var onboarded: Bool { store.bool(forKey: "onboarded") }
    static var assistantName: String {
        let name = string("assistantName").trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "Eris" : name
    }
    static var userName: String { string("userName").trimmingCharacters(in: .whitespaces) }
    static var voice: String { string("voice") }
    static var pace: Double { store.double(forKey: "pace") }
    static var provider: Provider { Provider(rawValue: string("provider")) ?? .claude }
    static func model(for provider: Provider) -> String { string(provider.modelKey).trimmingCharacters(in: .whitespaces) }
    static var remembers: Bool { store.bool(forKey: "remember") }
    static var savesTalks: Bool { store.bool(forKey: "saveTalks") }
    static var readsCalendar: Bool { store.bool(forKey: "readCalendar") }
    static var readsMail: Bool { store.bool(forKey: "readMail") }
    static var effort: String { string("effort") }
    static var keepListening: Bool { store.bool(forKey: "keepListening") }
    /// Silence that ends the conversation, silence that ends a sentence, and how long to hold the key.
    static var endSilence: Double { store.double(forKey: "endSilence") }
    static var pause: Double { store.double(forKey: "pause") }
    static var hold: Double { store.double(forKey: "hold") }
    static var wakeWord: Bool { store.bool(forKey: "wakeWord") }
    /// Whether calling the name, or "stop", works while it is talking. Needs the wake word.
    static var interrupt: Bool { store.bool(forKey: "interrupt") }
    static var orbSize: Double { store.double(forKey: "orbSize") }
    /// Six hex digits, or empty for the original colours.
    static var orbColor: String { string("orbColor") }
    /// Where the pop-up sits, from the bottom left (0, 0) to the top right (1, 1) of the screen.
    static var orbPlace: CGPoint { CGPoint(x: store.double(forKey: "orbX"), y: store.double(forKey: "orbY")) }
    /// Answers are shown at the top of the screen instead of spoken, and a button to talk is always there.
    static var silentMode: Bool { store.bool(forKey: "silentMode") }
    /// What to say for it. A phrase that would get in the way is not used.
    static var silentPhrase: String {
        let phrase = WakeWord.words(string("silentPhrase"))
        return Silent.allows(phrase) ? phrase : "silent mode"
    }
    static var silentPlace: CGPoint { CGPoint(x: store.double(forKey: "silentX"), y: store.double(forKey: "silentY")) }
    /// Other spellings the recogniser gives for the name, learned from "Teach".
    /// They belong to the name that was taught, so a new name starts without them.
    static var heardAs: [String] {
        string("heardFor") == assistantName.lowercased() ? string("heardAs").split(separator: ",").map(String.init) : []
    }
    static func learn(_ spelling: String) {
        store.set((heardAs + [spelling]).joined(separator: ","), forKey: "heardAs")
        store.set(assistantName.lowercased(), forKey: "heardFor")
    }
}
