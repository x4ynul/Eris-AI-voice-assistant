import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// How much thinking a request needs, judged by its words, so that this costs nothing.
enum Effort: Int, Comparable {
    case easy, normal, hard
    static func < (a: Effort, b: Effort) -> Bool { a.rawValue < b.rawValue }

    init(_ request: String) {
        let text = WakeWord.words(WakeWord.remainder(of: request)), count = text.split(separator: " ").count
        func has(_ pattern: String) -> Bool { text.range(of: #"\b(?:"# + pattern + #")\b"#, options: .regularExpression) != nil }
        if count > 80 || has(#"(?:write|build|make|create|develop|design|program|debug|fix|refactor) (?:\w+ ){0,4}(?:app|script|website|web page|program|code|function|game|bug|essay|report|presentation|business plan)|analy[sz]e|research|in depth|in detail|step by step|prove|business plan|strategy|pros and cons|compare"#) { self = .hard }
        // What is remembered has to be exact, and a small model likes to add to it.
        else if count <= 14, !has("remember|forget|note|why|explain|difference|plan|email|mail|calendar|summar\\w+|translate|write|rewrite|draft|should|best|recommend|find|look up|latest|news"),
                has("open|close|quit|play|pause|skip|mute|unmute|volume|brightness|scroll|click|press|type|switch|go back|hide|minimi[sz]e|thanks|thank you|hello|hi|hey|good morning|good night|(?:what|who|where|when|how (?:much|many|old|tall|far|long|big)) (?:is|was|are|were|s|did|does|do)|what \\w+") { self = .easy }
        else { self = .normal }
    }
    /// For Claude on "Auto". Aliases always mean the newest of their kind.
    var claude: String { switch self { case .easy: "haiku"; case .normal: "sonnet"; case .hard: "opus" } }
}

/// Answers questions about private notes with the small model that macOS brings along, so that nothing leaves this Mac.
/// It repeats facts well but can't tell when it should not answer. So the app decides what it is asked, and checks that its answer is in the notes.
enum OnDevice {
    static var isReady: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26, *) { return SystemLanguageModel.default.isAvailable }
        #endif
        return false
    }

    /// Whether the user only wants to hear something again.
    static func isLookup(_ request: String) -> Bool {
        let text = WakeWord.words(WakeWord.remainder(of: request))
        return text.split(separator: " ").count <= 16
            && text.contains(#/^(?:(?:please|and|so|okay|ok|hey|can you|could you) )*(?:what|when|where|who|whose|which|how (?:much|many|old|long|big|tall)|remind me|tell me|do you (?:know|remember)|am i|do i have)\b/#)
            && !text.contains(#/\b(?:should|could i|can i|may i|might|best|better|buy|write|draft|send|call|book|open|find|search|make|create|add|change|remember (?:that|this)|forget|delete|weather|why|explain|compare|effects?|mean|fair|enough|advice|recommend|ideas?|news|latest|affect|safe|cause|happens?|would|cost to|look like)\b/#)
    }

    /// The private note that a question is about. None if a public one fits better.
    static func notes(for request: String) -> [Note] {
        guard isReady, isLookup(request) else { return [] }
        return Array(Memory.privateNotes(for: request).prefix(1)) // with two, it could mix them up and no word would show it
    }

    /// Nil if the notes don't say. Called on the main thread.
    static func answer(_ request: String, from notes: [Note], then: @escaping (String?) -> Void) {
        #if canImport(FoundationModels)
        guard #available(macOS 26, *) else { return then(nil) }
        let facts = notes.map { "\($0.name): \($0.facts.suffix(3000))" }.joined(separator: "\n")
        var isDone = false
        let finish = { (answer: String?) in
            if !isDone { isDone = true; then(answer) }
        }
        Task { @MainActor in
            let session = LanguageModelSession(instructions: """
                You are \(Settings.assistantName), a warm voice assistant. You know these facts about the user:
                \(facts)
                Reply in one short spoken sentence, addressing the user as "you". If the facts don't contain the answer, say you don't know. Never write brackets.
                """)
            let said = try? await session.respond(to: request, options: GenerationOptions(sampling: .greedy)).content
            finish(said.flatMap { isGrounded($0, in: facts, asked: request) ? $0.trimmingCharacters(in: .whitespacesAndNewlines) : nil })
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { finish(nil) }
        #else
        then(nil)
        #endif
    }

    /// Whether an answer says only what the facts say: every number and name, nearly every other word, and "not" only where they do.
    static func isGrounded(_ answer: String, in facts: String, asked: String) -> Bool {
        func words(_ text: String) -> [String] { Tidy.words(text.replacing(#/(\d),(\d{3})/#) { "\($0.1)\($0.2)" }) }
        let said = words(answer), known = Set(words(facts)), heard = Set(words(asked))
        guard said.count <= 45, !answer.contains(#/[\[\]*#{}]|don['’]t know|not sure|no information|not mentioned|sorry/#.ignoresCase()) else { return false }
        if said.contains(where: Tidy.not.contains) != Tidy.sentences(facts).contains(where: { line in
            let line = words(line)
            return line.contains(where: Tidy.not.contains) && !Set(line).intersection(said).subtracting(heard).filter { $0.count > 3 }.isEmpty
        }) { return false }
        let names = Set(answer.matches(of: #/[\w,;] ([A-Z]\w+)/#).flatMap { words(String($0.1)) }) // not at the start of a sentence
        func fits(_ word: String) -> Bool { known.contains(word) || heard.contains(word) || known.contains { $0.count > 3 && word.count > 3 && $0.commonPrefix(with: word).count >= max(4, min($0.count, word.count) - 2) } }
        let strange = said.filter { !fits($0) }
        if strange.contains(where: { $0.contains(where: \.isNumber) || names.contains($0) }) { return false }
        let small: Set = ["your", "you", "you're", "is", "are", "it", "the", "at", "on", "in", "for", "and", "a", "an", "of", "to", "have", "has", "that", "only", "will", "be", "about", "every", "by", "with", "from", "per", "re", "ll", "ve", "s", "there", "they", "he", "she", "was", "were"]
        return strange.filter { !small.contains($0) }.count <= 1 && said.contains { known.contains($0) && !heard.contains($0) && !small.contains($0) }
    }

    static func check() {
        for easy in ["Turn the volume up a bit", "Eris, open Safari", "What's the capital of Australia?", "Thanks"] { precondition(Effort(easy) == .easy, easy) }
        for normal in ["Remember that my sister is vegetarian", "Why is the sky blue?", "What's in my calendar today?", "Move the files from Downloads into a folder by month"] { precondition(Effort(normal) == .normal, normal) }
        for hard in ["Build me a website for my bakery", "Research the best e-bikes and compare them", "Write a script that renames my photos"] { precondition(Effort(hard) == .hard, hard) }

        for ask in ["When does the surprise party start?", "Eris, who's in on the party", "remind me what my locker number is", "What do I earn a month?", "am I allergic to anything"] { precondition(isLookup(ask), ask) }
        for ask in ["What present should I buy Ana?", "Can I take ibuprofen with my tablets?", "Write an invitation for the party", "What's the weather on Saturday?", "Is my rent fair for Leeds?", "What are the side effects of lisinopril?", "Find me a cheaper flat",
                    "Do I earn enough for a mortgage?", "Call Priya about the party", "Tell me why my rent went up"] { precondition(!isLookup(ask), ask) }
        let facts = "Party: Starts at 7 pm on Saturday in the barn. Only Tom and Priya know. Rent: 900 pounds a month, due on the first. Salary: 42000 pounds a year. Health: Allergic to penicillin, not to nuts."
        for (ask, said) in [("When does the party start?", "The party starts at 7 pm on Saturday."), ("Who knows about the party?", "Only Tom and Priya know about the party."), ("How much is my rent?", "Your rent is 900 pounds a month."),
                            ("When is my rent due?", "Your rent is due on the first of every month."), ("What do I earn?", "You earn 42,000 pounds a year."), ("What am I allergic to?", "You're allergic to penicillin, but not to nuts.")] { precondition(isGrounded(said, in: facts, asked: ask), said) }
        for (ask, said) in [("What is my dog called?", "I don't know."), ("How much is my rent a year?", "Your rent is 10,800 pounds a year."), ("Who knows about the party?", "Only Tom and Zoe know."), ("How tall is Big Ben?", "Big Ben is 96 metres tall."),
                            ("What am I allergic to?", "You are allergic to penicillin and nuts."), ("When does the party start?", "The party does not start on Saturday."), ("Where is the party?", "The party is wonderful, with music and dancing planned."), ("Where is the party?", "The party is the party.")] { precondition(!isGrounded(said, in: facts, asked: ask), said) }
    }
}

/// Work that some AIs do better than others. The user can give each kind to one of them.
enum Role: String, CaseIterable {
    case coder, researcher, writer

    init?(_ request: String) {
        let text = WakeWord.words(WakeWord.remainder(of: request)).replacing(#/ (?:called|named) .*/#, with: "") // a folder called Code
        func has(_ pattern: String) -> Bool { text.range(of: #"\b(?:"# + pattern + #")\b"#, options: .regularExpression) != nil }
        if has(#"(?:write|build|make|create|develop|program|code|fix|debug|refactor|test|review) (?:\w+ ){0,4}(?:app|website|web page|script|code|function|program|bug|unit tests?|game)|debug|refactor"#) { self = .coder }
        else if has(#"research|look into|latest (?:studies|research)|compare (?:\w+ ){0,5}(?:prices|models|products|options|reviews)"#) { self = .researcher }
        else if has(#"(?:write|draft|rewrite|edit|proofread|shorten|polish) (?:\w+ ){0,4}(?:email|letter|essay|article|blog|post|speech|cv|story|poem|text|paragraph|message|toast)"#) { self = .writer }
        else { return nil }
    }

    var title: String { switch self { case .coder: "Coding"; case .researcher: "Research"; case .writer: "Writing" } }
    /// Empty, or no longer set up: the usual one.
    var provider: Provider? { Provider(rawValue: Settings.store.string(forKey: rawValue) ?? "").flatMap { $0.isSetUp ? $0 : nil } }
    var advice: String {
        switch self {
        case .coder: "This is work for a careful programmer: read what is there first, make the smallest change that fully works, run it to check, and say what you could not check"
        case .researcher: "This is work for a careful researcher: use several independent and recent sources, check them against each other, name them, and say what stays uncertain"
        case .writer: "This is work for a good editor: plain words, the user's own voice, no filler. Show the text itself, but don't add talk around it"
        }
    }

    static func check() {
        for (request, role) in [("Build me a website for my bakery", Role.coder), ("Eris, fix the bug in my script", .coder), ("Research the best e-bikes", .researcher), ("Compare the prices of these phones", .researcher), ("Draft an email to my landlord", .writer), ("Shorten this paragraph", .writer)] {
            precondition(Role(request) == role, request)
        }
        for request in ["Open the app", "What's the weather?", "Read my email", "Make a folder called Code", "Play the game trailer", "Send a message to Ana"] { precondition(Role(request) == nil, request) }
        precondition(Provider.asked(in: "Ask ChatGPT what it thinks of that") == .chatgpt && Provider.asked(in: "what would Claude say?") == .claude && Provider.asked(in: "Eris, ask the local model for a joke") == .local)
        for request in ["Ask Tom about ChatGPT", "What is ChatGPT?", "Open Claude", "Does Claude cost money?"] { precondition(Provider.asked(in: request) == nil, request) }
    }
}

extension Provider {
    /// The one the user wants to hear about this, by name: "ask ChatGPT what it thinks".
    static func asked(in request: String) -> Provider? {
        let text = WakeWord.words(WakeWord.remainder(of: request))
        guard let name = text.firstMatch(of: #/^(?:(?:please|and|now|so|can you|could you) )*(?:ask|check with|(?:what|how) (?:does|would)) (claude|chat ?gpt|(?:the|my) (?:local (?:model|ai|server)|own ai))\b/#)?.1 else { return nil }
        let found: Provider = name == "claude" ? .claude : name.hasPrefix("chat") ? .chatgpt : name.hasSuffix("server") || name.hasSuffix("own ai") ? .custom : .local
        return found.isSetUp ? found : nil
    }
}
