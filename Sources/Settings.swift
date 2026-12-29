import Foundation

/// How much Eris may do at the same time, and what it keeps ready. What needs the user's OK is the same in every mode.
enum Mode: String, CaseIterable {
    case eco, balanced, performance

    /// Requests at the same time, also those in the background.
    var requests: Int { switch self { case .eco: 1; case .balanced: 4; case .performance: 6 } }
    var refusal: String {
        switch self {
        case .eco: "I'm in Eco mode, so I do one thing at a time. Let me finish first, or say “stop”."
        case .balanced: "I've already got four things on the go. Let me finish one first."
        case .performance: "I've already got six things on the go. Let me finish one first."
        }
    }
    /// Seconds without use until the voice and the connected AI are closed.
    var voiceRest: Double { switch self { case .eco: 60; case .balanced: 600; case .performance: .infinity } }
    var aiRest: Double { self == .eco ? 120 : 15 * 60 }
    /// Tokens a conversation may hold. Then it goes on in a new one, which starts with the last things said: every request carries all of it.
    var longest: Int { switch self { case .eco: 40_000; case .balanced: 90_000; case .performance: 200_000 } }
    /// New tokens a request may use before the user is asked whether to go on. A deep dive may use four times as many.
    var budget: Int? { switch self { case .eco: 80_000; case .balanced: 300_000; case .performance: nil } }
    var note: String {
        switch self {
        case .eco: "Saves battery and memory. One request at a time, no helpers in deep dives, a calmer orb, and the voice leaves after a quiet minute."
        case .balanced: "Up to four requests at once. The voice loads when you talk and leaves after ten quiet minutes."
        case .performance: "Up to six requests at once. The voice stays loaded, so answers start sooner, but that takes about half a gigabyte of memory."
        }
    }
}

/// Everything the user can change. Read when needed, so changes apply to the next request.
enum Settings {
    /// The best one that fits into this Mac's memory next to everything else.
    static let localModel = ProcessInfo.processInfo.physicalMemory >= 16 << 30 ? "gpt-oss:20b" : "qwen3:4b"
    static let defaults: [String: Any] = [
        "onboarded": false, "tourOpen": false, "tourDone": [String](), "assistantName": "Eris", "userName": "",
        "voice": "lily", "voiceName": "", "pace": 1.05, "manner": Manner.butler.rawValue, "ownManner": "", "pronunciations": [String: String](), "liking": [String](),
        "mode": Mode.balanced.rawValue, "provider": Provider.claude.rawValue, "claudeModel": "sonnet", "chatgptModel": "", "localModel": localModel, "backup": "", "keepPrivate": true,
        "customModel": "", "serviceAddress": "", "servicePriceIn": "", "servicePriceOut": "", "coder": "", "researcher": "", "writer": "",
        "effort": "low", "keepListening": true, "endSilence": 6.0, "pause": 1.5, "hold": 2.0,
        "microphone": "", "microphoneName": "", "language": "", "wakeWord": false, "interrupt": true, "heardAs": "", "heardFor": "",
        "orbSize": 0.75, "orbColor": "", "appearance": "dark", "orbX": 0.5, "orbY": 0.3,
        "remember": true, "saveTalks": true, "keepDays": 0, "excludedApps": [String: String](), "indexedFolders": [String](), "readCalendar": false, "readMail": false, "findUpdates": true, "suggestSkills": true, "remindDeadlines": false,
        "proactive": Moments.Level.off.rawValue, "quietFrom": "", "quietTo": "", "mutedKinds": [String](), "notNow": [String: String](), "briefMorning": false, "briefMail": false, "briefedOn": "", "showChat": true, "showSettings": false,
        "reachKey": "", "notify": false, "silentMode": false, "silentPhrase": "", "silentX": 1.0, "silentY": 0.6,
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
    /// Up to 1.2.2 it was "voice", with names such as "lily". That stays, so that an older version still finds one it knows.
    static var voice: String { string("voiceName").isEmpty ? Voices.id(string("voice")) : string("voiceName") }
    static var pace: Double { store.double(forKey: "pace") }
    /// With what the chosen manner makes of it, within what the voice can do.
    static var speed: Double { min(2, max(0.5, pace * Manner.now.pace)) }
    static var mode: Mode { Mode(rawValue: string("mode")) ?? .balanced }
    static var provider: Provider { Provider(rawValue: string("provider")) ?? .claude }
    /// Who may answer when that one can't, the best first.
    static var backups: [Provider] {
        let chosen = string("backup")
        return Provider.allCases.filter { $0 != provider && $0.isSetUp && (chosen.isEmpty || chosen == $0.rawValue) }
    }
    static func model(for provider: Provider) -> String { string(provider.modelKey).trimmingCharacters(in: .whitespaces) }
    static var serviceAddress: String { string("serviceAddress") }
    /// In dollars per million tokens, read and written.
    static var servicePrices: (Double?, Double?) {
        func price(_ key: String) -> Double? { Double(string(key).replacing(",", with: ".").trimmingCharacters(in: CharacterSet(charactersIn: " $€£"))).flatMap { $0 >= 0 && $0 < 100_000 ? $0 : nil } }
        return (price("servicePriceIn"), price("servicePriceOut"))
    }
    /// Whether private things are answered on this Mac where that is possible.
    static var keepsPrivate: Bool { store.bool(forKey: "keepPrivate") }
    static var remembers: Bool { store.bool(forKey: "remember") }
    static var savesTalks: Bool { store.bool(forKey: "saveTalks") }
    /// Whether what is said now may be saved.
    static var keepsTalks: Bool { savesTalks && !PrivateSession.isOn }
    static var suggestsSkills: Bool { store.bool(forKey: "suggestSkills") }
    static var remindsDeadlines: Bool { store.bool(forKey: "remindDeadlines") }
    /// How much Eris may say without being asked, and when it may not speak then: "22:00", or empty.
    static var proactive: Moments.Level { Moments.Level(rawValue: string("proactive")) ?? .off }
    static var quietFrom: String { string("quietFrom") }
    static var quietTo: String { string("quietTo") }
    static var readsCalendar: Bool { store.bool(forKey: "readCalendar") }
    static var readsMail: Bool { store.bool(forKey: "readMail") }
    static var effort: String { string("effort") }
    static var keepListening: Bool { store.bool(forKey: "keepListening") }
    /// Silence that ends the conversation, silence that ends a sentence, and how long to hold the key.
    static var endSilence: Double { store.double(forKey: "endSilence") }
    static var pause: Double { store.double(forKey: "pause") }
    static var hold: Double { store.double(forKey: "hold") }
    /// The chosen one, or empty for the one macOS uses.
    static var microphone: String { string("microphone") }
    static var microphoneName: String { string("microphoneName") }
    /// The language that is listened for, such as "fr-FR", or empty for English.
    static var language: String { string("language") }
    static var wakeWord: Bool { store.bool(forKey: "wakeWord") }
    /// Whether calling the name, or "stop", works while it is talking. Needs the wake word.
    static var interrupt: Bool { store.bool(forKey: "interrupt") }
    static var orbSize: Double { store.double(forKey: "orbSize") }
    /// Six hex digits, or empty for the original colours.
    static var orbColor: String { string("orbColor") }
    static var appearance: Appearance { Appearance(rawValue: string("appearance")) ?? .dark }
    /// Where the pop-up sits, from the bottom left (0, 0) to the top right (1, 1) of the screen.
    static var orbPlace: CGPoint { CGPoint(x: store.double(forKey: "orbX"), y: store.double(forKey: "orbY")) }
    /// Answers are shown at the top of the screen instead of spoken, and a button to talk is always there.
    static var silentMode: Bool { store.bool(forKey: "silentMode") }
    /// What to say for it. A phrase that would get in the way is not used.
    static var silentPhrase: String { // read for every sound in the room, so it is checked only when something changed
        let from = [string("silentPhrase"), assistantName] + heardAs
        if checkedPhrase?.from != from {
            let phrase = WakeWord.words(from[0])
            checkedPhrase = (from, Silent.allows(phrase) ? phrase : "silent mode")
        }
        return checkedPhrase!.phrase
    }
    private static var checkedPhrase: (from: [String], phrase: String)?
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
