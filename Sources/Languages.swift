import NaturalLanguage
import Speech
import SwiftUI

/// Listening in another language than English, only with what this Mac recognises by itself. Commands that need no AI stay English; the rest goes to the AI.
/// Windows has no such choice: its speech recognition knows only English.
enum Languages {
    /// Those the voice can speak too: the first letter of the voices, and what the voice calls the language.
    private static let voices: [String: (first: String, name: String)] = ["es": ("e", "es"), "fr": ("f", "fr-fr"), "hi": ("h", "hi"), "it": ("i", "it"), "pt": ("p", "pt-br")]
    /// Stopping has to work in the language that is listened for.
    private static let stops: [String: [String]] = [
        "ar": ["توقف", "قف"], "da": ["stop", "stop nu", "hold op"], "de": ["stopp", "stop", "halt", "hör auf", "aufhören", "sei still", "ruhe"], "es": ["para", "detente", "alto", "basta", "cállate"], "fi": ["seis", "lopeta"],
        "fr": ["arrête", "arrêtez", "arrête toi", "stop", "stoppe", "tais toi"], "hi": ["रुको", "बस"], "it": ["fermati", "ferma", "basta", "smettila", "zitto", "zitta"], "ja": ["止めて", "やめて", "ストップ"], "ko": ["멈춰", "그만"],
        "nb": ["stopp", "slutt"], "nl": ["stop", "hou op", "stil"], "no": ["stopp", "slutt"], "pl": ["stop", "przestań"], "pt": ["para", "pare", "chega", "parar"], "ru": ["стоп", "хватит", "остановись"], "sv": ["stopp", "stanna", "sluta"],
        "tr": ["dur", "yeter"], "yue": ["停", "停止"], "zh": ["停", "停止", "停下"]]

    /// "fr" for "fr-FR", and nil for English, which is the setting left empty.
    static func code(_ id: String) -> String? {
        let code = id.split(whereSeparator: { "-_".contains($0) }).first.map { $0.lowercased() }
        return code == "en" ? nil : code
    }
    static func title(_ id: String) -> String { Locale(identifier: "en_GB").localizedString(forIdentifier: id) ?? id }
    static func name(_ id: String) -> String { code(id).flatMap { Locale(identifier: "en_GB").localizedString(forLanguageCode: $0) } ?? "English" }
    static func stops(in id: String = Settings.language) -> [String] { code(id).flatMap { stops[$0] }?.map(WakeWord.words) ?? [] }

    /// Whether a text is in the chosen language rather than English. A word or two can be both, and then it counts as English.
    static func isChosen(_ text: String, _ id: String = Settings.language) -> Bool {
        guard let code = code(id) else { return false }
        let finder = NLLanguageRecognizer(), other = NLLanguage(code == "zh" ? "zh-Hans" : code == "yue" ? "zh-Hant" : code == "no" ? "nb" : code)
        finder.languageConstraints = [.english, other]
        finder.processString(text)
        return finder.languageHypotheses(withMaximum: 2)[other, default: 0] > 0.7
    }

    /// The voice for a sentence in the chosen language, or nil: then it is spoken as English, or left on the screen.
    static func voice(for text: String, _ id: String = Settings.language, chosen: String = Settings.voice, among all: [String] = Voices.included) -> (voice: String, language: String)? {
        guard let speech = code(id).flatMap({ voices[$0] }), isChosen(text, id) else { return nil }
        let own = "\(speech.first)f_", other = "\(speech.first)m_"
        guard let voice = chosen.hasPrefix(own) || chosen.hasPrefix(other) ? chosen : all.first(where: { $0.hasPrefix(own) || $0.hasPrefix(other) }) else { return nil }
        return (voice, speech.name)
    }
    static func canSpeak(_ id: String, among all: [String] = Voices.included) -> Bool {
        code(id).flatMap { voices[$0] }.map { speech in all.contains { $0.hasPrefix("\(speech.first)f_") || $0.hasPrefix("\(speech.first)m_") } } == true
    }

    /// For the AI, with a request in that language.
    static func note(for prompt: String, _ id: String = Settings.language, isRead: Bool = Settings.silentMode, among all: [String] = Voices.included) -> String? {
        guard isChosen(prompt, id) else { return nil }
        let name = name(id)
        return isRead || canSpeak(id, among: all) ? "The user speaks \(name) now. Answer in \(name)"
            : "The user speaks \(name) now, but your voice speaks only English. Answer in English, unless they ask for something written in \(name)"
    }

    /// It is there only while this Mac can do it without sending what is said to Apple.
    static func recognizer(for id: String) -> SFSpeechRecognizer? {
        guard code(id) != nil, let one = SFSpeechRecognizer(locale: Locale(identifier: id)), one.supportsOnDeviceRecognition else { return nil }
        return one
    }
    static func available() -> [String] {
        SFSpeechRecognizer.supportedLocales().map { $0.identifier(.bcp47) }.filter { recognizer(for: $0) != nil }.sorted { title($0) < title($1) }
    }
}

struct LanguagePicker: View {
    @AppStorage("language") private var id = ""
    @State private var all: [String]?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Listens for").accessibilityHidden(true)
                Spacer(minLength: 8)
                Picker("Language", selection: $id) {
                    Text("English").tag("")
                    ForEach(all ?? [], id: \.self) { Text(Languages.title($0)).tag($0) }
                    if !id.isEmpty, all?.contains(id) != true { Text(Languages.title(id)).tag(id) }
                }
                .pickerStyle(.menu).labelsHidden().frame(maxWidth: 190, alignment: .trailing)
            }
            if id.isEmpty {
                note("Languages that this Mac recognises by itself are in the list. macOS adds one when you choose it under Keyboard, Dictation in the System Settings.")
            } else if let all, !all.contains(id) {
                note("This Mac can't recognise \(Languages.name(id)) by itself right now, so I listen for English.", color: warning)
            } else {
                let name = Languages.name(id)
                note(Languages.canSpeak(id) ? "I answer in \(name) too." : "My voice can't speak \(name), so I answer in English. In silent mode I write \(name).")
                note("What I do without an AI, such as timers, music and skills, I understand only in English, and English less well now. Everything else goes to your AI. \(Languages.stops(in: id).isEmpty ? "To stop me, use ⌃⌘⎋." : "You can stop me in \(name), or with ⌃⌘⎋.")")
                note("I notice by English words that something is private, such as your health. In \(name) I may miss it, and send it to your AI.", color: warning)
            }
        }
        .task { all = await Task.detached { Languages.available() }.value }
    }
    private func note(_ text: String, color: Color = .white.opacity(0.6)) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
    }
}

/// Which languages this Mac has is not asked here.
func languageCheck() {
    let all = ["af_bella", "bf_lily", "ef_dora", "ff_siwis", "im_nicola"]
    precondition(Languages.code("fr-FR") == "fr" && Languages.code("pt_BR") == "pt" && Languages.code("en-IN") == nil && Languages.code("") == nil && Languages.name("de-DE") == "German")
    for (text, id) in [("Quelle heure est-il à Tokyo ?", "fr-FR"), ("Il fait beau aujourd'hui, avec quinze degrés.", "fr-FR"), ("Wie wird das Wetter morgen in Berlin?", "de-DE"), ("¿Qué tiempo hace mañana en Madrid?", "es-ES"), ("आज मौसम कैसा है?", "hi-IN"), ("明日の天気はどうですか", "ja-JP"), ("今天天气怎么样", "zh-CN")] {
        precondition(Languages.isChosen(text, id), text)
        precondition(!Languages.isChosen(text, ""), text)
    }
    for text in ["What time is it in Tokyo?", "I need your okay to change files.", "Still working on it.", "Turn off the lights, please.", "Done"] {
        for id in ["fr-FR", "de-DE", "es-ES", "it-IT", "pt-BR", "ja-JP"] { precondition(!Languages.isChosen(text, id), "\(id): \(text)") }
    }
    func voice(_ text: String, _ id: String, _ chosen: String = "bf_lily") -> String? { Languages.voice(for: text, id, chosen: chosen, among: all).map { "\($0.voice) \($0.language)" } }
    precondition(voice("Il fait beau aujourd'hui.", "fr-FR") == "ff_siwis fr-fr" && voice("Hoy hace muy buen tiempo.", "es-MX", "em_alex") == "em_alex es" && voice("It is sunny today.", "fr-FR") == nil)
    precondition(voice("Heute ist das Wetter schön.", "de-DE") == nil && voice("आज मौसम अच्छा है।", "hi-IN") == nil, "no voice for it")
    func note(_ text: String, _ id: String, _ isRead: Bool = false) -> String? { Languages.note(for: text, id, isRead: isRead, among: all) }
    precondition(note("Quelle heure est-il ?", "fr-FR")!.hasSuffix("Answer in French") && note("Wie spät ist es jetzt?", "de-DE")!.contains("Answer in English") && note("Wie spät ist es jetzt?", "de-DE", true)!.hasSuffix("Answer in German"))
    precondition(note("What time is it?", "fr-FR") == nil && note("Quelle heure est-il ?", "") == nil)
    for (text, id) in [("Eris, arrête !", "fr-FR"), ("Stopp!", "de-DE"), ("Hör auf.", "de-AT"), ("¡Para!", "es-ES"), ("Przestań", "pl-PL"), ("止めて", "ja-JP")] {
        precondition(Halt(text, name: "Eris", learned: [], stops: Languages.stops(in: id)) == .everything, text)
    }
    let german = Languages.stops(in: "de-DE")
    precondition(Halt("Halt den Termin fest", name: "Eris", learned: [], stops: german) == nil && Halt("para", name: "Eris", learned: [], stops: []) == nil && Languages.stops(in: "").isEmpty)
    precondition(Interruption.start(in: "stopp", while: "It is sunny today", name: "Eris", learned: [], stops: german) == 0 && Interruption.start(in: "stopp", while: "Say stopp to end it", name: "Eris", learned: [], stops: german) == nil)
    print("languages passed")
}
