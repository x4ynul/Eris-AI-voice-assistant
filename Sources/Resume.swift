import Foundation

/// "Where were we?": what was going on last, what isn't finished, and an offer to go on. Nothing starts again by itself. The same as windows/resume.py.
enum Resume {
    /// What is known about a text of the user: how it may be named, and the project in it.
    typealias Topic = Timeline.Event

    static let yes: Set = ["yes", "yeah", "yep", "ok", "okay", "sure", "do it", "go ahead", "yes please", "yes do it", "yes go ahead", "of course", "please do", "yes please do", "open it", "yes open it"]

    static func isMeant(by text: String) -> Bool { isMatch("(?:remind me |tell me )?where (?:were we|was i|we were|i was|(?:did )?(?:we|i) (?:leave off|left off|stop|stopped)|we left it)(?: last time)?|(?:remind me |tell me )?what (?:(?:was|were) (?:i|we)|(?:i|we) (?:was|were)) (?:just )?(?:working on|doing|in the middle of|up to)(?: (?:last|before|last time|earlier))?", text) || isToContinue(text) }
    /// In the middle of a conversation, this one is for the AI.
    static func isToContinue(_ text: String) -> Bool { isMatch("(?:(?:let|let us|let s|i want to|i d like to) )?(?:continue|carry on|go on|keep going|pick up|pick it up|resume|start again)(?: from)? where (?:we|i) (?:left off|left it|stopped|were|was)", text) }
    private static func isMatch(_ pattern: String, _ text: String) -> Bool {
        (try? Regex(pattern).wholeMatch(in: plain(text))) != nil
    }
    /// Without the name and polite words.
    static func plain(_ text: String) -> String {
        WakeWord.remainder(of: text).replacing(#/^((please|hey|ok|okay|now|so) )+|( (please|now|again))+$/#, with: "").replacing(#/^(can|could|would|will|shall) (you|we) (please )?/#, with: "")
    }

    /// The last conversation that was about something, from where it began to be. Everyday commands are short, and to know them for sure takes a moment.
    static func last(_ talks: [Talk] = Talks.all) -> Talk? {
        var left = 40 // shortcut: after 40 everyday commands in a row it gives up, more if `isTaken` gets faster
        for var talk in talks.prefix(20) {
            talk.entries = talk.entries.filter(\.fromUser)
            while let first = talk.entries.first {
                let words = WakeWord.words(first.text)
                if words.split(separator: " ").count > 14 { return talk }
                if !yes.contains(WakeWord.remainder(of: first.text)) {
                    if left == 0 { return nil }
                    left -= 1
                    if !Teach.isTaken(words), Moments.wish(in: first.text) == nil { return talk }
                }
                talk.entries.removeFirst()
            }
        }
        return nil
    }
    static func topic(_ talk: Talk, _ notes: [Note] = Memory.all()) -> Topic? { Timeline.events(project: nil, from: .distantPast, to: .distantFuture, notes: notes, acts: [], talks: [talk], items: []).first { $0.kind == "conversation" } }

    /// The last project that something was done for, within a month.
    static func project(_ events: [Timeline.Event]) -> Timeline.Event? { events.filter { !$0.project.isEmpty && !$0.isPrivate }.max { $0.at < $1.at } }

    /// The workspace that belongs to it, if there is just one.
    static func workspace(for project: String, _ items: [Chronos.Item] = Workspaces.all(), _ notes: [Note] = Memory.all()) -> Chronos.Item? {
        let names = Timeline.project(project, among: notes).map { [$0.name] + $0.also } ?? [project]
        let found = items.filter { item in names.contains { [item.project.lowercased(), item.name.lowercased()].contains($0.lowercased()) } }
        return project.isEmpty || found.count != 1 ? nil : found[0]
    }

    /// Nothing private is named, because it is said aloud and an AI may read the conversation later.
    static func text(_ talk: Topic?, isHere: Bool, project: Timeline.Event?, tasks: [Topic], waiting: Int, now: Date = Date()) -> String {
        func name(_ topic: Topic) -> String { topic.isPrivate ? "something private" : "“\(topic.text.count > 80 ? topic.text.prefix(78) + "…" : topic.text)”" }
        var lines: [String] = [], about = ""
        if let talk {
            about = talk.isPrivate ? "" : talk.project
            let whose = about.isEmpty ? "" : ", for \(about)"
            lines.append(isHere ? "We're in the middle of \(name(talk))\(whose)." : "Last time, \(Deadlines.spoken(talk.at, now)), it was \(name(talk))\(whose).")
        }
        if about.isEmpty, let project { lines.append("The last project was \(project.project), \(Deadlines.spoken(project.at, now)).") }
        if !tasks.isEmpty {
            let open = tasks.filter { !$0.isPrivate }.prefix(3).map(name), rest = tasks.count - open.count
            lines.append("Not finished yet: \((open + (rest > 0 ? [open.isEmpty ? rest == 1 ? "something private" : "\(rest) things" : "\(rest) more"] : [])).formatted(.list(type: .and).locale(Locale(identifier: "en_GB")))).")
        }
        if waiting > 0 { lines.append(waiting == 1 ? "One question still waits for your OK." : "\(waiting) questions still wait for your OK.") }
        return lines.isEmpty ? "I don't know of anything we were in the middle of." : lines.joined(separator: " ")
    }
}

func resumeCheck(_ file: String) throws {
    struct Cases: Decodable { let yes: [String], go: [String], no: [String] }
    struct File: Decodable { let resume: Cases }
    let cases = try JSONDecoder().decode(File.self, from: Data(contentsOf: URL(fileURLWithPath: file))).resume
    for text in cases.yes { precondition(Resume.isMeant(by: text) && !Resume.isToContinue(text) && Teach.isTaken(WakeWord.words(text)), text) }
    for text in cases.go { precondition(Resume.isMeant(by: text) && Resume.isToContinue(text), text) }
    for text in cases.no { precondition(!Resume.isMeant(by: text), text) }

    let now = Date(timeIntervalSince1970: 1_798_455_600) // 28 December 2026, a Monday
    func talk(_ texts: String..., isSecret: Bool? = nil) -> Talk { Talk(updated: now - 3 * 86400, entries: texts.map { Entry(fromUser: true, text: $0, isSecret: isSecret) }) }
    precondition(Resume.last([talk("Where were we?", "yes"), talk("pause the music", "Plan the podcast episode")])?.title == "Plan the podcast episode" && Resume.last([talk("undo all of that")]) == nil)
    let many = talk("pause the music"), began = Date()
    precondition(Resume.last([Talk(updated: now, entries: (0..<300).flatMap { _ in many.entries })]) == nil && Date().timeIntervalSince(began) < 3)
    let notes = [Note(name: "Podcast", also: ["The show"], kind: .project), Note(name: "Clinic", kind: .project, isPrivate: true)]
    let open = Resume.topic(talk("Plan the podcast episode"), notes)!, hidden = Resume.topic(talk("Call the clinic"), notes)!, secret = Resume.topic(talk("Something", isSecret: true), notes)!
    precondition(open.project == "Podcast" && !open.isPrivate && hidden.isPrivate && secret.isPrivate)
    func said(_ talk: Resume.Topic?, isHere: Bool = false, _ project: Timeline.Event? = nil, _ tasks: [Resume.Topic] = [], _ waiting: Int = 0) -> String { Resume.text(talk, isHere: isHere, project: project, tasks: tasks, waiting: waiting, now: now) }
    precondition(said(open) == "Last time, on Friday, it was “Plan the podcast episode”, for Podcast.", said(open))
    precondition(said(hidden, isHere: true, open, [hidden, open], 2) == "We're in the middle of something private. The last project was Podcast, on Friday. Not finished yet: “Plan the podcast episode” and 1 more. 2 questions still wait for your OK.", said(hidden, isHere: true, open, [hidden, open], 2))
    precondition(said(nil, nil, [hidden], 1) == "Not finished yet: something private. One question still waits for your OK." && said(nil) == "I don't know of anything we were in the middle of.")
    precondition(Resume.project([hidden, open])?.project == "Podcast" && Resume.project([hidden]) == nil)
    let mine = Chronos.Item(kind: .workspace, name: "Studio", project: "Podcast"), named = Chronos.Item(kind: .workspace, name: "The show")
    precondition(Resume.workspace(for: "Podcast", [mine], notes) == mine && Resume.workspace(for: "Podcast", [named], notes) == named && Resume.workspace(for: "Podcast", [mine, named], notes) == nil && Resume.workspace(for: "", [Chronos.Item(kind: .workspace, name: "Other")], notes) == nil)
}
