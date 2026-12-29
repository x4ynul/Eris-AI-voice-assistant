import Foundation

/// Decisions and bookmarks: said by the user, kept in Chronos, and found again without the AI.
extension Timeline {
    /// One change of what is kept, so that it can be taken back.
    struct Change: Codable, Equatable { let id: String; let old, now: Chronos.Item? }
    /// Where a bookmark leads: a saved conversation, and the last thing said in it at that time.
    struct Place: Codable, Equatable { let talk, entry: String }
    static func place(of item: Chronos.Item) -> Place? { item.kind == .bookmark ? try? JSONDecoder().decode(Place.self, from: Data(item.body.utf8)) : nil }
    static func talk(of item: Chronos.Item) -> Talk? { place(of: item).flatMap { place in Talks.all.first { $0.id.uuidString == place.talk } } }

    // MARK: Understanding

    static func kept(_ raw: String, _ said: String, _ notes: () -> [Note], _ items: () -> [Chronos.Item], _ now: Date) -> Wish? {
        if raw.contains("?") == false, let found = decision(in: raw) { return Wish(kind: "decide", about: found) }
        if let found = raw.wholeMatch(of: #/bookmark (?:this|it|that|here)(?: (?:conversation|place|spot|chat|point|moment|part))?(?: here)?(?:,? (?:as|and call it|and name it|called|named)[,:]? ["“]?(.+?)["”]?)?/#.ignoresCase())
            ?? raw.wholeMatch(of: #/(?:set|add|make|put|create|save) (?:a|this as a|it as a)(?: new)? bookmark(?: here)?(?:,? (?:and call it|and name it|called|named)[,:]? ["“]?(.+?)["”]?)?/#.ignoresCase()) {
            return Wish(kind: "bookmark", about: found.1.map { Memory.clean($0) } ?? "")
        }
        if said.contains("bookmark") {
            let opens = "(?:open|show|go(?: back)? to|jump(?: back)? to|take me(?: back)? to|return to)(?: me)?", drops = "(?:delete|remove|forget)"
            if said.wholeMatch(of: #/(?:show|list|open|what are)(?: me)? (?:all )?(?:the |my |our )?bookmarks|what bookmarks do (?:i|we) have/#) != nil { return items().contains { $0.kind == .bookmark } ? Wish(kind: "bookmarks") : nil }
            for (verb, kind) in [(opens, "go"), (drops, "drop bookmark")] {
                for pattern in ["\(verb) (?:the |my )?bookmark(?: called| named| for| about)? (.+)", "\(verb) (?:the |my )?(.+) bookmark"] {
                    guard let name = (try? Regex(pattern).wholeMatch(in: said))?.output[1].substring.map(String.init) else { continue }
                    if let one = bookmark(name, items()) { return Wish(kind: kind, about: one.name) }
                    // Those of a browser are for the AI.
                    return name.contains(#/\b(?:bars?|manager|menu|folders?|tabs?|pages?|sites?|safari|chrome|edge|firefox|brave|browser|in)\b/#) ? nil : Wish(kind: kind, about: name)
                }
            }
        }
        guard said.contains(#/\b(?:decided?|agreed?|decisions?)\b/#) else { return nil }
        let whose = "(?: (?:on|about|for|with|regarding) (?:the |my |our )?(.+?)(?: project)?)?"
        if let found = try? Regex("(?:delete|remove|forget) (?:the |our |my )?decision(?: (?:on|about|for|to|that) (?:the |my |our )?(.+?))").wholeMatch(in: said) {
            let about = found.output[1].substring.map(String.init) ?? ""
            return decisions(about, notes(), items()).isEmpty ? nil : Wish(kind: "drop decision", about: about)
        }
        let (span, rest) = Span.take(from: said, now: now)
        for pattern in ["what (?:did|have) (?:we|i) (?:decided?|agreed?)\(whose)", "(?:remind me |tell me )what (?:we|i)(?: have| ve)? (?:decided|agreed)\(whose)", "(?:what (?:are|were|was|is)|show|list|open)(?: me)? (?:all )?(?:the |my |our )?decisions?\(whose)"] {
            guard let found = try? Regex(pattern).wholeMatch(in: rest) else { continue }
            let about = found.output[1].substring.map(String.init) ?? ""
            let name = about.isEmpty ? "" : project(about, among: notes())?.name ?? about
            return decisions(name, notes(), items(), span).isEmpty ? nil : Wish(kind: "decided", about: name, span: span) // the notes may know, so the AI gets it
        }
        return nil
    }

    /// What was decided, from "Remember that we decided to use blue" or "We decided to use blue, note that".
    private static func decision(in raw: String) -> String? {
        let start = #/(?:remember|(?:make a )?note|keep in mind|write down|note down|save|record)(?: that)?,? (?:(?:we|i)(?:['’]ve| have)?(?: now| just| finally)? decided|we(?:['’]ve| have)?(?: now| just| finally)? agreed)(?: on| that)?,? (.+)/#.ignoresCase()
        let end = #/(?:we|i)(?:['’]ve| have)?(?: now| just| finally)? (?:decided|agreed)(?: on| that)?,? (.+?)(?:[,.;:]+ ?(?:(?:and|so|please) )*(?:please )?(?:note|remember|keep|save|record|write)(?: that| this| it)(?: down)?|(?: and)?(?: please)? note (?:that|this|it)(?: down)?)(?:,? please)?/#.ignoresCase()
        let named = #/(?:note|save|keep|record|remember|write down|add) (?:the|this|a|our)(?: new)? decision(?: down)?(?:[:,]| that) (.+)/#.ignoresCase()
        guard let found = raw.wholeMatch(of: start)?.1 ?? raw.wholeMatch(of: end)?.1 ?? raw.wholeMatch(of: named)?.1 else { return nil }
        let text = tidy(String(found).replacing(#/^to /#.ignoresCase(), with: "")).trimmingCharacters(in: CharacterSet(charactersIn: " .,;:!"))
        return WakeWord.words(text).count > 2 ? text.capitalizedFirst : nil
    }

    static func bookmark(_ name: String, _ items: [Chronos.Item]) -> Chronos.Item? { items.first { $0.kind == .bookmark && WakeWord.words($0.name) == WakeWord.words(name) } }
    /// Those of a project, or that hold all the words. The latest first.
    static func decisions(_ about: String, _ notes: [Note], _ items: [Chronos.Item], _ span: Span = Span()) -> [Chronos.Item] {
        let mine = items.filter { $0.kind == .decision && $0.at >= span.from.timeIntervalSince1970 && $0.at < span.to.timeIntervalSince1970 }
        if about.isEmpty { return mine }
        let one = project(about, among: notes), words = Set(Tidy.words(Recall.terms(about).joined(separator: " ")))
        return mine.filter { one?.answers(to: $0.project) == true || !words.isEmpty && words.isSubset(of: Tidy.words($0.name)) }
    }

    // MARK: Doing it

    /// Changes one thing and puts it in the list of activity with a way back. Nil, or why it didn't work.
    static func change(_ old: Chronos.Item?, to new: Chronos.Item?, heard: String, _ what: String) -> String? {
        if let new { if let problem = Chronos.keep(new) { return problem } } else if let old, !Chronos.delete([old.id]) { return "I couldn't delete it." }
        guard let one = new ?? old else { return nil }
        Activity.add(heard, what, one.name, level: .files, undo: Undo(files: [], items: [Change(id: one.id, old: old, now: new)]))
        return nil
    }
    static func remove(_ item: Chronos.Item, heard: String) -> String? { change(item, to: nil, heard: heard, "Deleted a \(item.kind.rawValue)") }

    /// Why it could not be done, or nil.
    static func takeBack(_ changes: [Change]) -> String? {
        let all = Chronos.all()
        guard changes.allSatisfy({ change in change.now == all.first { $0.id == change.id } }) else { return "Couldn't undo it, because it has changed since" }
        guard changes.allSatisfy({ $0.old?.kind != .bookmark || $0.old.flatMap(talk) != nil }) else { return "Couldn't undo it, because its conversation is gone" }
        for change in changes {
            if let old = change.old { if let problem = Chronos.keep(old) { return problem } } else if !Chronos.delete([change.id]) { return "Couldn't undo it" }
        }
        return nil
    }
    /// A deleted conversation takes its bookmarks along.
    static func forget(talks ids: [String]) {
        let gone = Chronos.all(.bookmark).filter { item in place(of: item).map { ids.contains($0.talk) } == true }
        if !gone.isEmpty { Chronos.delete(gone.map(\.id)) }
    }

    private static func isPrivate(_ text: String, _ heard: String, _ notes: [Note]) -> Bool {
        Tidy.isSensitive(text) || Tidy.wantsPrivate(heard) || notes.contains { $0.isPrivate && $0.isMentioned(in: text) }
    }
    static func day(_ at: Double) -> String {
        let date = Date(timeIntervalSince1970: at)
        return Calendar.current.isDateInToday(date) ? "today" : Calendar.current.isDateInYesterday(date) ? "yesterday" : date.formatted(.dateTime.day().month(.wide).year())
    }

    static func answer(_ wish: Wish, heard: String) -> Reply {
        let notes = Memory.all(), items = Chronos.all()
        switch wish.kind {
        case "decide":
            let mine = project(in: wish.about, among: notes)
            if PrivateSession.isOn { return Reply(text: "This is a private session, so I can't keep that.") }
            if isPrivate(wish.about, heard, notes) || mine?.isPrivate == true {
                guard Settings.remembers else { return Reply(text: "That sounds private, and I keep decisions as plain text, so I didn't keep it.", isPrivate: true) }
                let note = Note(name: Memory.clean("Decision: " + wish.about.split(separator: " ").prefix(5).joined(separator: " ")), facts: "We decided: \(wish.about).", sources: [.user], project: mine?.name ?? "", isPrivate: true)
                return Reply(text: "That sounds private, and I keep decisions as plain text. Shall I make it a private note instead?", isPrivate: true, offer: note)
            }
            let new = Chronos.Item(kind: .decision, name: wish.about, project: mine?.name ?? "")
            return Reply(text: change(nil, to: new, heard: heard, "Kept a decision") ?? "Noted\(mine.map { " for \($0.name)" } ?? ""): \(wish.about).")
        case "decided":
            let found = decisions(wish.about, notes, items, wish.span)
            guard let last = found.first else { return Reply(text: "I have no decision about that.") }
            let look = Look(project: project(wish.about, among: notes)?.name ?? "", kind: "decision", span: wish.span), hides = found.contains { isPrivate($0.name, "", notes) }
            if found.count == 1 { return Reply(text: "Decided \(day(last.at)): \(last.name).", isPrivate: hides) }
            return Reply(text: "\(found.count) decisions\(wish.about.isEmpty ? "" : " about \(wish.about)"). The latest, \(day(last.at)): \(last.name).", look: look, isPrivate: hides)
        case "drop decision":
            let found = decisions(wish.about, notes, items)
            guard found.count == 1 else { return Reply(text: "I have \(found.count) decisions like that. Delete the right one in the list.", look: Look(project: project(wish.about, among: notes)?.name ?? "", kind: "decision")) }
            return Reply(text: remove(found[0], heard: heard) ?? "Deleted the decision: \(found[0].name). You can undo that under Activity.")
        case "bookmark": return mark(wish.about, heard, notes, items)
        case "bookmarks": return Reply(text: "You have \(count(items.count { $0.kind == .bookmark }, "bookmark")).", look: Look(kind: "bookmark"))
        default: // "go", "drop bookmark"
            guard let one = bookmark(wish.about, items) else { return Reply(text: "I have no bookmark called “\(wish.about)”. If its conversation was deleted, the bookmark went with it.") }
            if wish.kind != "go" { return Reply(text: remove(one, heard: heard) ?? "Deleted the bookmark “\(one.name)”. You can undo that under Activity.") }
            return talk(of: one) == nil ? Reply(text: "The conversation of that bookmark is gone.") : Reply(text: "", go: one)
        }
    }

    private static func mark(_ name: String, _ heard: String, _ notes: [Note], _ items: [Chronos.Item]) -> Reply {
        if PrivateSession.isOn { return Reply(text: "This is a private session. Nothing of it is kept, so there is nothing to come back to.") }
        guard Settings.savesTalks else { return Reply(text: "Saving conversations is switched off in the settings, under Privacy, so a bookmark would lead nowhere.") }
        guard let talk = Talks.all.first(where: { $0.id == Talks.current }), let last = talk.entries.last else { return Reply(text: "There is nothing saved in this conversation yet that I could bookmark.") }
        let subject = talk.entries.last(where: \.fromUser) ?? last, wanted = name.isEmpty ? Memory.clean(tidy(subject.text)) : name
        let hides = isPrivate(wanted, "", notes) || name.isEmpty && (subject.isSecret == true || subject.isPrivate == true || Tidy.wantsPrivate(subject.text)) // the name is plain text
        let title = hides || wanted.isEmpty ? "Conversation of " + Date().formatted(.dateTime.day().month(.wide).hour().minute()) : wanted
        let old = bookmark(title, items), body = (try? JSONEncoder().encode(Place(talk: talk.id.uuidString, entry: last.id.uuidString))).map { String(decoding: $0, as: UTF8.self) } ?? ""
        let mine = hides ? nil : project(in: title, among: notes) ?? project(in: String(talk.title.prefix(300)), among: notes)
        let new = Chronos.Item(id: old?.id ?? UUID().uuidString, kind: .bookmark, name: title, body: body, project: mine?.isPrivate == true ? "" : mine?.name ?? "")
        return Reply(text: change(old, to: new, heard: hides ? "Something private" : heard, "Set a bookmark") ?? "Bookmarked as “\(title)”\(old == nil ? "" : ", instead of the old one")\(hides && !name.isEmpty ? ", because the name sounds private" : "").")
    }
}

func keptCheck() throws {
    let real = Talks.folder, place = URL.temporaryDirectory.appending(path: "eris-check-\(UUID().uuidString)"), wasChecking = Activity.isChecking
    (Talks.folder, Activity.isChecking) = (place, true)
    defer {
        Talks.startNew()
        Talks.finishWriting()
        Talks.folder = real
        Activity.isChecking = wasChecking
        try? FileManager.default.removeItem(at: place)
    }
    withEmptyChronos { _ in
        func change(_ old: Chronos.Item?, to new: Chronos.Item?, heard: String, _ what: String) -> String? { Timeline.change(old, to: new, heard: heard, what) }
        precondition(change(nil, to: .init(kind: .decision, name: " "), heard: "x", "Kept a decision") != nil)
        let blue = Chronos.Item(kind: .decision, name: "Use blue for the podcast", project: "Podcast", at: 5)
        precondition(change(nil, to: blue, heard: "x", "Kept a decision") == nil && Timeline.decisions("podcast", [], Chronos.all()) == [blue] && Timeline.decisions("blue", [], [blue]) == [blue] && Timeline.decisions("green", [], [blue]).isEmpty)
        let act = Activity.all.last!
        precondition(act.what == "Kept a decision" && Activity.canUndo(act) && Timeline.remove(blue, heard: "x") == nil && Chronos.all().isEmpty)
        precondition(Timeline.takeBack([.init(id: blue.id, old: nil, now: blue)]) != nil && Timeline.takeBack([.init(id: blue.id, old: blue, now: nil)]) == nil && Chronos.all() == [blue]) // changed since; and back again
        // A bookmark goes with its conversation, and doesn't come back without it.
        Talks.startNew()
        let said = Entry(fromUser: true, text: "How tall is Big Ben?")
        if Settings.keepsTalks {
            precondition(Timeline.answer(.init(kind: "bookmark"), heard: "Bookmark this").text.hasPrefix("There is nothing"))
            Talks.keep([said])
            let reply = Timeline.answer(.init(kind: "bookmark"), heard: "Bookmark this")
            let mark = Timeline.bookmark("how tall is big ben", Chronos.all())
            precondition(reply.text == "Bookmarked as “How tall is Big Ben?”." && mark.flatMap(Timeline.place(of:))?.entry == said.id.uuidString && mark.flatMap(Timeline.talk(of:))?.id == Talks.current, reply.text)
            precondition(Timeline.answer(.init(kind: "bookmark", about: "My salary"), heard: "x").text.contains("sounds private") && !Chronos.all().contains { $0.name.contains("salary") })
            let id = Talks.current.uuidString
            Talks.delete(Talks.all.filter { $0.id == Talks.current })
            Timeline.forget(talks: [id])
            precondition(Chronos.all(.bookmark).isEmpty && Timeline.takeBack([.init(id: mark!.id, old: mark, now: nil)]) != nil && Timeline.answer(.init(kind: "go", about: "x"), heard: "").text.contains("no bookmark"))
        }
        PrivateSession.isOn = true
        precondition(Timeline.answer(.init(kind: "decide", about: "Use red"), heard: "x").text.contains("private session") && Chronos.all(.decision) == [blue])
        PrivateSession.isOn = false
    }
}
