import SwiftUI

/// How words are to sound: "say Nguyen as Win". Only for what is spoken; text stays as it is.
/// The same as in windows/pronunciation.py; both have to pass "voice" in tests/presence.json.
enum Pronunciation {
    enum Wish: Equatable { case say(String, as: String), forget(String) }
    static let most = 200
    static var all: [String: String] { Settings.store.dictionary(forKey: "pronunciations") as? [String: String] ?? [:] }

    // MARK: Speaking

    static func applied(to text: String, _ list: [String: String] = all) -> String {
        guard !list.isEmpty else { return text }
        func plain(_ text: String) -> String { text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        /// As written, without capitals, and without accents too.
        func forms(_ text: [Character]) -> [[String]] { [text.map { String($0) }, text.map { $0.lowercased() }, text.map { plain(String($0)) }] }
        let letters = Array(text), said = forms(letters.map { $0 == "’" ? "'" : $0 })
        var words: [(word: [String], form: Int, sound: String)] = []
        for (word, sound) in list {
            let own = forms(Array(word.replacing("’", with: "'")))
            // "US" is not "us", and "résumé" is not "resume". But "Nguyen" is also "Nguyễn".
            let isCapital = word.count > 1 && word == word.uppercased() && word != word.lowercased(), form = isCapital ? 0 : own[1] != own[2] ? 1 : 2
            words.append((own[form], form, sound))
        }
        words.sort { $0.word.count != $1.word.count ? $0.word.count > $1.word.count : $0.form != $1.form ? $0.form < $1.form : $0.word.lexicographicallyPrecedes($1.word) }
        func isPart(_ i: Int) -> Bool { letters.indices.contains(i) && (letters[i].isLetter || letters[i].isNumber) }
        var spoken = "", i = 0
        func fits(_ word: [String], _ form: Int) -> Bool {
            let end = i + word.count
            guard end <= letters.count, said[form][i..<end].elementsEqual(word) else { return false }
            return !(isPart(i - 1) && isPart(i)) && !(isPart(end - 1) && isPart(end))
        }
        while i < letters.count {
            if let one = words.first(where: { fits($0.word, $0.form) }) { (spoken, i) = (spoken + one.sound, i + one.word.count) } else { spoken.append(letters[i]); i += 1 }
        }
        return spoken
    }

    // MARK: Understanding

    private static let notWords: Set<String> = ["it", "that", "this", "these", "those", "them", "him", "her", "something", "anything", "everything", "nothing", "hello", "hi", "hey", "goodbye", "goodnight", "bye", "good", "merry", "happy",
        "thanks", "thank", "sorry", "yes", "no", "please", "welcome", "cheers", "congratulations", "what", "whatever", "how", "the", "a", "an", "each", "every", "all", "words", "names", "numbers", "my", "your", "his", "our", "their", "out"]
    private static let notSounds: Set<String> = ["a", "an", "the", "if", "it", "you", "your", "my", "his", "her", "our", "their", "they", "we", "he", "she", "i", "though", "well", "usual", "planned", "before", "always", "soon", "loud", "long",
        "much", "many", "fast", "slow", "quick", "clear", "often", "part", "requested", "possible", "this", "that", "in", "to", "at", "is", "british", "american", "english", "german", "french", "spanish", "italian"]

    static func wish(in text: String, _ list: [String: String] = all) -> Wish? {
        let raw = Teach.plain(text)
        func bare(_ words: Substring) -> String {
            let word = String(words).replacing(#/^(?:the )?(?:word|name) /#.ignoresCase(), with: "").trimmingCharacters(in: CharacterSet(charactersIn: " \"“”'‘’"))
            switch word.lowercased() { case "my name": return Settings.userName; case "your name": return Settings.assistantName; default: return word }
        }
        if let found = raw.wholeMatch(of: #/(?:forget|delete|remove) (?:how (?:to|you|i) (?:say|pronounce)|the pronunciation (?:of|for)) (.+)|(?:say|pronounce) (.+?) (?:normally|the normal way|your (?:own )?way)(?: again)?/#.ignoresCase()) {
            let word = bare(found.1 ?? found.2 ?? "").lowercased()
            return list.keys.first { $0.lowercased() == word }.map { .forget($0) } // else it is about something else
        }
        guard let found = raw.wholeMatch(of: #/(say|pronounce) ([^,;:\n]+?) (as|like) ([^,;:\n]+)/#.ignoresCase()) else { return nil }
        let word = bare(found.2), sound = bare(found.4), isSay = found.1.lowercased() == "say"
        let words = word.split(separator: " "), sounds = sound.lowercased().split(separator: " ").map(String.init)
        guard (1...(isSay ? 2 : 3)).contains(words.count), (1...4).contains(sounds.count), word.count <= 40, sound.count <= 60, word.lowercased() != sound.lowercased(),
              word.contains(where: \.isLetter) || word.contains(where: \.isNumber), sound.contains(where: \.isLetter),
              !notWords.contains(words[0].lowercased()), !notSounds.contains(sounds[0]), Set(sounds).isDisjoint(with: ["as", "if", "and", "or", "than", "in", "people"]) else { return nil }
        // "Say" means a lot else: "say cheese like Tom", "say grace as quickly as you can".
        if isSay {
            guard found.3.lowercased() == "as", !(sounds[0].hasSuffix("ly") && sound.first?.isLowercase == true) else { return nil }
            guard words.allSatisfy({ $0.contains(where: \.isUppercase) }) || words.count == 1 && sounds.count == 1 else { return nil }
            // "Say Luke as Darth Vader" is a role.
            guard sounds.count <= words.count || word.lowercased().first == sounds[0].first || !sound.split(separator: " ").allSatisfy({ $0.first?.isUppercase == true }) else { return nil }
        }
        return .say(word, as: sound)
    }

    /// Nil if it is about something else.
    static func reply(to text: String) -> String? {
        switch wish(in: text) {
        case .say(let word, let sound):
            if PrivateSession.isOn { return "In a private session I keep nothing, so not this either. You can add it yourself in the settings, under Voice." }
            return add(word, as: sound) ?? "\(word). I'll say it like that from now on. In text it stays as it is."
        case .forget(let word):
            remove(word)
            return "All right, I say \(word) my own way again."
        case nil: return nil
        }
    }

    // MARK: Changing

    static func problem(_ word: String, _ sound: String) -> String? {
        guard word.contains(where: { $0.isLetter || $0.isNumber }), word.count <= 40, sound.count <= 60 else { return "That is too long, or not a word." }
        return sound.contains(where: \.isLetter) && isSpeakable(sound) ? nil : "Write how it sounds in English letters. My voice knows no others."
    }
    /// What is wrong, or nil.
    static func add(_ word: String, as sound: String) -> String? {
        func clean(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        let word = clean(word), sound = clean(sound)
        if let problem = problem(word, sound) { return problem }
        var list = all
        if let old = list.keys.first(where: { $0.lowercased() == word.lowercased() }) { list[old] = nil }
        guard list.count < most else { return "I know \(most) words already. Remove one in the settings first, under Voice." }
        list[word] = sound
        Settings.store.set(list, forKey: "pronunciations")
        return nil
    }
    static func remove(_ word: String) {
        var list = all
        list[word] = nil
        Settings.store.set(list, forKey: "pronunciations")
    }
}

/// The list, and a way to add to it.
struct PronunciationList: View {
    let all: [String: String]
    @State private var word = ""
    @State private var sound = ""
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Pronunciation").accessibilityAddTraits(.isHeader)
            ForEach(all.keys.sorted(), id: \.self) { word in
                HStack {
                    Text("\(word): “\(all[word] ?? "")”").lineLimit(1)
                    Spacer(minLength: 8)
                    Chip(title: "Remove") { Pronunciation.remove(word) }.accessibilityLabel("Remove the pronunciation of \(word)")
                }
            }
            HStack(spacing: 6) {
                SoftField("Word", "Nguyen", $word)
                SoftField("Sounds like", "Win", $sound).onSubmit(add)
                Chip(title: "Add", action: add).disabled(word.isEmpty || sound.isEmpty)
            }
            Text(problem ?? "How a word sounds when it is spoken. Text stays as it is. Or say “say Nguyen as Win”.")
                .font(.system(size: 11)).foregroundStyle(problem == nil ? ink(0.6) : warning).fixedSize(horizontal: false, vertical: true)
        }
    }
    private func add() {
        problem = Pronunciation.add(word, as: sound)
        if problem == nil { (word, sound) = ("", "") }
    }
}

func voiceCheck(_ file: String) throws {
    guard let cases = (try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: file))) as? [String: Any])?["voice"] as? [String: Any] else { preconditionFailure("tests/presence.json") }
    let list = cases["list"] as! [String: String]
    for one in cases["spoken"] as! [[String]] {
        let spoken = Pronunciation.applied(to: one[0], list)
        precondition(spoken == one[1], "\(one[0]): \(spoken)")
    }
    for one in cases["wishes"] as! [[String]] {
        let wish = Pronunciation.wish(in: one[0], list)
        precondition(wish == (one.count == 3 ? .say(one[1], as: one[2]) : .forget(one[1])), "\(one[0]): \(String(describing: wish))")
    }
    for text in cases["others"] as! [String] { precondition(Pronunciation.wish(in: text, list) == nil, text) }
    print("voice passed")
}
