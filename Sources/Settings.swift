import Foundation

/// Everything the user can change. Read when needed, so changes apply to the next request.
enum Settings {
    static let store: UserDefaults = {
        UserDefaults.standard.register(defaults: [
            "onboarded": false, "assistantName": "Eris", "userName": "",
            "voice": "lily", "pace": 1.05,
            "provider": Provider.claude.rawValue, "claudeModel": "sonnet", "chatgptModel": "", "localModel": "gpt-oss:20b",
            "effort": "low", "keepListening": true, "endSilence": 6.0, "pause": 1.5, "hold": 2.0,
            "wakeWord": false, "heardAs": "",
        ])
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
    static var effort: String { string("effort") }
    static var keepListening: Bool { store.bool(forKey: "keepListening") }
    /// Silence that ends the conversation, silence that ends a sentence, and how long to hold the key.
    static var endSilence: Double { store.double(forKey: "endSilence") }
    static var pause: Double { store.double(forKey: "pause") }
    static var hold: Double { store.double(forKey: "hold") }
    static var wakeWord: Bool { store.bool(forKey: "wakeWord") }
    /// Other spellings the recogniser gives for the name, learned from "Teach".
    static var heardAs: [String] { string("heardAs").split(separator: ",").map(String.init) }
}
