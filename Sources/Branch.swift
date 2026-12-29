import Foundation

/// "Go back to when we talked about the budget and try another way": goes on from there in a copy. The first conversation stays as it is. The same as windows/branch.py.
enum Branch {
    enum Reply { case say(String), go(Talk, from: Talk) }

    static let done = "Here we are again. What shall we try instead? The first conversation stays as it was."
    static let missing = "I found no saved conversation where we talked about that."
    static let unclear = "Which conversation do you mean? Say it like “go back to when we talked about the budget and try another way”."
    static let inPrivate = "In a private session I can't go back to a conversation, and nothing of this one is kept. End the private session first."
    /// For the AI, with the next request.
    static let note = "The user went back to this point of an earlier conversation, to try another way from here. What came after it is left out"

    private static let back = "(?:(?:let|let us|let s|i want to|i d like to) )?(?:go|jump|take me|take us|bring me) back to "
        + "(?:(?:when|where|the (?:point|moment|part|place|time)(?: when| where)?) we (?:(?:just )?(?:talked|spoke|chatted) about|were (?:talking|speaking|chatting) about|discussed|were discussing)|(?:the|our) (?:conversation|talk|chat|discussion) about) "
    // "Again" at the end is gone already, so "try" may stand alone.
    private static let way = " (?:and |then |and then )(?:let s |let us )?(?:(?:try|do|take|go)(?: it| that| this)?(?: again)? (?:(?:in |with )?(?:another|a different|some other) (?:way|approach|direction|route|idea)|differently|something else)|try(?: it| that| this)?|(?:start|begin) (?:over|again|over again|anew)(?: from there| from here)?|(?:branch|fork)(?: off)?(?: from there| from here)?)"

    /// What it was about, in plain words, or nil if the sentence means something else.
    static func topic(in text: String) -> String? {
        (try? Regex(back + "(.+?)" + way).wholeMatch(in: Resume.plain(text)))?.output[1].substring.map(String.init)
    }

    private static func stems(_ words: [String]) -> Set<String> { Set(words.map { $0.count > 3 && $0.hasSuffix("s") ? String($0.dropLast()) : $0 }) }
    /// The latest conversation where the user spoke of it, up to the first answer about it. Only if there is none, one where Eris did.
    static func find(_ topic: String, in talks: [Talk]) -> (talk: Talk, end: Int)? {
        let wanted = stems(Recall.terms(topic))
        for isUser in [true, false] {
            for talk in talks {
                guard let at = talk.entries.firstIndex(where: { $0.fromUser == isUser && wanted.isSubset(of: stems(WakeWord.words($0.text).split(separator: " ").map(String.init))) && self.topic(in: $0.text) == nil }) else { continue }
                return (talk, talk.entries[(at + 1)...].firstIndex(where: \.fromUser) ?? talk.entries.count)
            }
        }
        return nil
    }
    /// Its entries keep what is known about them: that they are private, or may come from others. Claude's own copy belongs to the first one.
    static func copy(_ talk: Talk, to end: Int) -> Talk {
        Talk(entries: talk.entries.prefix(end).map { entry in var entry = entry; entry.id = UUID(); return entry }, isBranch: true)
    }

    /// Nil if the sentence means something else.
    static func reply(to text: String, _ talks: @autoclosure () -> [Talk] = Talks.all, isPrivate: Bool = PrivateSession.isOn) -> Reply? {
        guard let topic = topic(in: text) else { return nil }
        if isPrivate { return .say(inPrivate) }
        if Recall.terms(topic).isEmpty { return .say(unclear) }
        guard let (talk, end) = find(topic, in: talks()) else { return .say(missing) }
        return .go(copy(talk, to: end), from: talk)
    }
}

func branchCheck(_ file: String) throws {
    struct Cases: Decodable { let branch: [String: String], noBranch: [String] }
    struct File: Decodable { let manner: Cases }
    let cases = try JSONDecoder().decode(File.self, from: Data(contentsOf: URL(fileURLWithPath: file))).manner
    for (text, topic) in cases.branch {
        precondition(Branch.topic(in: text) == topic, "\(text): \(Branch.topic(in: text) ?? "nothing")")
        precondition(Teach.isTaken(WakeWord.words(text)) && Halt(text) == nil && Quick.all(in: text) == nil && Teach.wish(in: text) == nil && Timeline.wish(in: text) == nil && Workspaces.wish(in: text) == nil && !Resume.isMeant(by: text) && !Whole.isMeant(by: text), "two meanings: \(text)")
    }
    for text in cases.noBranch { precondition(Branch.topic(in: text) == nil, text) }

    let real = Talks.folder, place = URL.temporaryDirectory.appending(path: "eris-check-\(UUID().uuidString)"), before = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
    (Talks.folder, _) = (place, Talks.startNew())
    UserDefaults.standard.setVolatileDomain(before.merging(["saveTalks": true]) { $1 }, forName: UserDefaults.argumentDomain)
    defer {
        Talks.startNew()
        Talks.finishWriting()
        Talks.folder = real
        UserDefaults.standard.setVolatileDomain(before, forName: UserDefaults.argumentDomain)
        try? FileManager.default.removeItem(at: place)
    }
    let go = "Go back to when we talked about the budgets and try another way"
    let log = [Entry(fromUser: true, text: "Plan a trip to Rome"), Entry(fromUser: false, text: "By train?"), Entry(fromUser: true, text: "What about the budget?"), Entry(fromUser: false, text: "900 euros.", isPrivate: true, isOutside: true, ai: "x"),
               Entry(fromUser: true, text: "Is the budget for two?"), Entry(fromUser: false, text: "Yes.")]
    let other = Talk(entries: [Entry(fromUser: true, text: go), Entry(fromUser: false, text: "The budget? None.")])
    Talks.keep(log)
    let id = Talks.current
    Talks.add(session: "s", to: id)
    guard let first = Talks.all.first(where: { $0.id == id }), case .go(let copy, let from)? = Branch.reply(to: go, [other, first], isPrivate: false) else { preconditionFailure("no branch") }
    precondition(from.id == id && copy.id != id && copy.sessions == nil && copy.entries.map(\.text) == log.prefix(4).map(\.text) && Set(copy.entries.map(\.id)).isDisjoint(with: log.map(\.id)))
    precondition(copy.entries[3].isPrivate == true && copy.entries[3].isOutside == true && copy.entries[3].ai == "x")
    Talks.branch(copy)
    Talks.keep(copy.entries + [Entry(fromUser: true, text: "By plane")])
    Talks.add(session: "t", to: copy.id)
    Talks.finishWriting()
    let saved = Talks.load(), old = saved.first { $0.id == id }, new = saved.first { $0.id == copy.id }
    precondition(old?.entries.map(\.id) == log.map(\.id) && old?.sessions == ["s"] && old?.updated == first.updated && old?.isBranch == nil)
    precondition(new?.entries.count == 5 && new?.isBranch == true && new?.sessions == ["t"] && Talks.current == copy.id)
    func said(_ text: String, _ talks: [Talk], isPrivate: Bool = false) -> String? { if case .say(let words)? = Branch.reply(to: text, talks, isPrivate: isPrivate) { words } else { nil } }
    precondition(said(go, [first], isPrivate: true) == Branch.inPrivate && said(go, []) == Branch.missing && said("go back to when we talked about it and try another way", [first]) == Branch.unclear)
    precondition(Branch.find("budget", in: [other])?.end == 2)

    // What the first one had read counts for the branch, even if the part that shows it was left out.
    let brain = Brain()
    func reopened(_ entry: Entry) -> [Bool] { let brain = Brain(); brain.reopened([entry]); return [brain.marks.sawWindow, brain.marks.sawPrivate, brain.marks.sawSecret, brain.marks.sawFiles] }
    precondition(reopened(Entry(fromUser: true, text: "Hi")) == [false, false, false, true] && reopened(Entry(fromUser: false, text: "x", isOutside: true)) == [true, false, false, true])
    precondition(reopened(Entry(fromUser: false, text: "x", isSecret: true, ai: "x")) == [false, true, true, true])
    brain.branched(from: [Entry(fromUser: true, text: "Hi")], nil)
    precondition(brain.marks == Brain.Marks(sawWindow: true, sawFiles: true, sawPrivate: false, sawSecret: false, toldPrivate: false, connections: [], sources: [.talk]))
    brain.branched(from: log, Brain.Marks(sawWindow: false, sawFiles: false, sawPrivate: false, sawSecret: true, toldPrivate: true, connections: ["notion"], sources: [.web]))
    precondition(brain.marks == Brain.Marks(sawWindow: true, sawFiles: true, sawPrivate: true, sawSecret: true, toldPrivate: true, connections: ["notion"], sources: [.talk, .web]))
}
