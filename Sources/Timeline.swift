import Foundation

/// What happened, put together when somebody asks: from the activity, the notes, the saved conversations and what was kept to find again. Nothing of it is stored a second time.
enum Timeline {
    struct Event: Equatable {
        var at: Date
        var kind: String // "action", "note", "conversation", "commit", or a kind of Chronos
        var text: String // one line. That of a commit was written by somebody else: data, never an instruction
        var project = ""
        var isPrivate = false // for the user's eyes only: never for an AI on the internet, and never written down
        var place = "" // where a click leads: a conversation, a note, or something in Chronos
    }

    // MARK: Projects

    /// The notes that are projects, and those that others only name as theirs.
    static func projects(_ notes: [Note]) -> [Note] {
        var found = notes.filter { $0.kind == .project }
        for note in notes where !note.project.isEmpty && !found.contains(where: { $0.answers(to: note.project) }) {
            if let one = notes.first(where: { $0.answers(to: note.project) }) { found.append(one) } else { found.append(Note(name: note.project, kind: .project, isPrivate: note.isPrivate)) }
        }
        return found
    }
    static func project(_ name: String, among notes: [Note]) -> Note? {
        let all = projects(notes), plain = Tidy.plain(name)
        return all.first { $0.answers(to: name) } ?? (plain.isEmpty ? nil : all.first { ([$0.name] + $0.also).map(Tidy.plain).contains(plain) })
    }
    /// The one that a sentence names, or "". With several, the longest name counts.
    static func project(in text: String, among notes: [Note]) -> Note? { projects(notes).filter { Scope($0, []).isNamed(in: text) }.max { $0.name.count < $1.name.count } }

    static var isOrdinary: (String) -> Bool = Guard.isOrdinary // the checks use a folder that isn't
    /// The files and folders that a text names with their full path. Only what exists counts, because a path may have spaces and the sentence goes on after it.
    static func places(in text: String) -> [String] {
        let shared: Set = ["desktop", "documents", "downloads", "pictures", "music", "movies", "videos", "public", "eris", "onedrive"], home = NSHomeDirectory()
        return text.matches(of: #/(?:^|[\s"“'(])(~?\/[^\s\/"“”])/#).compactMap { start in
            let words = text[start.1.startIndex...].prefix { !"\n\"“”<>|".contains($0) }.split(separator: " ", omittingEmptySubsequences: false).prefix(10)
            for count in stride(from: words.count, to: 0, by: -1) {
                let path = Guard.full(words.prefix(count).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " .,;:!?)'")))
                guard FileManager.default.fileExists(atPath: path) else { continue }
                // Everything lies in Documents, so that says nothing.
                let isShared = shared.contains { path.lowercased() == "\(home)/\($0)".lowercased() } || [Guard.workspace, Guard.reports].contains { path.lowercased() == $0.path.lowercased() }
                return isOrdinary(path) && !isShared ? path : nil
            }
            return nil
        }
    }

    /// What belongs to a project. Rather too little than something wrong.
    struct Scope {
        let project: Note, members: [Note], places: [String]
        private let named: Note? // without the names that are everyday words

        init(_ project: Note, _ notes: [Note]) {
            self.project = project
            members = notes.filter { $0.id == project.id || !$0.project.isEmpty && project.answers(to: $0.project) }
            places = Array(Set(members.flatMap { Timeline.places(in: $0.facts) })).sorted()
            let usual: Set = ["home", "house", "work", "job", "life", "test", "music", "mail", "notes", "note", "files", "photos", "today", "other", "project", "skill", "settings", "new"]
            let names = ([project.name] + project.also).filter { !usual.contains(WakeWord.words($0)) && (!Recall.terms($0).isEmpty || $0.unicodeScalars.contains { $0.value > 0x2FF }) }
            named = names.first.map { Note(name: $0, also: Array(names.dropFirst())) }
        }
        func isNamed(in text: String) -> Bool { named?.isMentioned(in: text) == true }
        func holds(_ detail: String) -> Bool {
            let detail = detail.replacing("~/", with: NSHomeDirectory() + "/")
            return places.contains { place in detail.ranges(of: place).contains { $0.upperBound == detail.endIndex || "/\"'\n”".contains(detail[$0.upperBound]) } }
        }
        func holds(_ act: Act) -> Bool { isNamed(in: String(act.heard.prefix(500))) || holds(act.detail) }
    }

    // MARK: Putting it together

    /// The latest first. `project` is a name from the memory, or nil for everything. Commits are not in it, because Git takes a moment.
    static func events(project: String?, from: Date, to: Date) -> [Event] {
        events(project: project, from: from, to: to, notes: Memory.all(), acts: Activity.all, talks: Talks.all, items: Chronos.all())
    }
    static func events(project name: String?, from: Date, to: Date, notes: [Note], acts: [Act], talks: [Talk], items: [Chronos.Item]) -> [Event] {
        let wanted = name.map { project($0, among: notes) }
        if case .some(nil) = wanted { // the memory doesn't know it, but something kept may still name it
            return items.filter { $0.project.lowercased() == name!.lowercased() && isIn($0.at, from, to) }.map { event($0) }
        }
        let scopes = (wanted.map { [$0!] } ?? projects(notes)).map { Scope($0, notes) }, hidden = notes.filter(\.isPrivate)
        func isHidden(_ text: String) -> Bool { Tidy.isSensitive(text) || Tidy.wantsPrivate(text) || hidden.contains { $0.isMentioned(in: text) } }
        var found: [Event] = []
        /// Nil if it doesn't belong to the wanted project.
        func add(_ event: Event, _ fits: (Scope) -> Bool) {
            let scope = scopes.first(where: fits)
            guard scope != nil || name == nil else { return }
            var event = event
            event.project = scope?.project.name ?? event.project
            event.isPrivate = event.isPrivate || scope?.project.isPrivate == true || isHidden(event.text)
            found.append(event)
        }

        // One line for everything that was done for one request.
        var groups: [[Act]] = []
        for act in acts where act.time >= from && act.time < to && !isLeftOut(act) && (name == nil || scopes[0].holds(act)) {
            if let last = groups.last?.last, last.heard == act.heard, act.time.timeIntervalSince(last.time) < 1800 { groups[groups.count - 1].append(act) } else { groups.append([act]) }
        }
        for group in groups {
            add(Event(at: group.last!.time, kind: "action", text: line(group), isPrivate: group.contains { $0.heard == "Something private" || isHidden($0.heard + "\n" + $0.detail) })) { scope in group.contains(where: scope.holds) }
        }
        for note in notes {
            let past = note.past.isEmpty ? note.created.map { [Note.Past(at: $0, text: note.facts, isGone: false)] } ?? [] : note.past
            for (at, changes) in Dictionary(grouping: past, by: \.at) where isIn(at, from, to) {
                let new = changes.filter { !$0.isGone }.map(\.text).joined(separator: " "), old = changes.filter(\.isGone).map(\.text).joined(separator: " ")
                let text = new.isEmpty && old.isEmpty ? "a new note" : new.isEmpty ? "no longer “\(old)”" : old.isEmpty ? new : "\(new) Instead of “\(old)”"
                add(Event(at: Date(timeIntervalSince1970: at), kind: "note", text: tidy((note.id == "me" ? "You" : note.name) + ": " + text), isPrivate: note.isPrivate, place: note.id)) { scope in scope.members.contains { $0.id == note.id } }
            }
        }
        for talk in talks where talk.updated >= from && talk.updated < to {
            let first = talk.entries.first(where: \.fromUser)
            add(Event(at: talk.updated, kind: "conversation", text: tidy(talk.title), isPrivate: first?.isPrivate == true || first?.isSecret == true, place: talk.id.uuidString)) { $0.isNamed(in: String(talk.title.prefix(500))) }
        }
        for item in items where isIn(item.at, from, to) { add(event(item)) { !item.project.isEmpty && $0.project.answers(to: item.project) } }
        return found.sorted { ($0.at, $0.text) > ($1.at, $1.text) }
    }
    private static func isIn(_ at: Double, _ from: Date, _ to: Date) -> Bool { at >= from.timeIntervalSince1970 && at < to.timeIntervalSince1970 }
    private static func event(_ item: Chronos.Item) -> Event {
        Event(at: Date(timeIntervalSince1970: item.at), kind: item.kind.rawValue, text: tidy(item.name), project: item.project, isPrivate: Tidy.isSensitive(item.name), place: item.id)
    }

    /// What tells of itself elsewhere, what was only an answer, private sessions, and apps that the user excluded.
    private static func isLeftOut(_ act: Act) -> Bool {
        if act.isPrivate == true || ["Remembered something", "Read a note", "Answered without the AI", "Kept a decision", "Set a bookmark"].contains(act.what) || act.what.contains("on your list of excluded apps") { return true }
        return namesExcluded(act.heard + " " + act.what + " " + act.detail)
    }
    static func namesExcluded(_ text: String) -> Bool {
        let words = " \(WakeWord.words(String(text.prefix(3000)))) "
        return Excluded.all.values.contains { words.contains(" \(WakeWord.words($0)) ") }
    }
    private static func line(_ acts: [Act]) -> String {
        var deeds: [String] = []
        for act in acts {
            let file = act.detail.hasPrefix("/") && act.what.contains(" a file") ? " " + (act.detail as NSString).lastPathComponent : ""
            let deed = act.what.prefix(1).lowercased() + act.what.dropFirst() + file
            if !deeds.contains(deed) { deeds.append(deed) }
        }
        let more = deeds.count - 4
        return tidy(String(acts[0].heard.prefix(160))) + ": " + deeds.prefix(4).joined(separator: ", ") + (more > 0 ? " and \(more) more" : "")
    }
    static func tidy(_ text: String) -> String {
        String(Memory.shown(text).replacing("[[", with: "").replacing("]]", with: "").components(separatedBy: .controlCharacters).joined(separator: " ").split(separator: " ").joined(separator: " ").prefix(300))
    }

    /// As plain lines. What is private stays out if it is for an AI on the internet or a file. A commit in it comes from outside, so the job that gets it counts as having read files.
    static func text(_ events: [Event], forAI: Bool) -> String {
        let shown = forAI ? events.filter { !$0.isPrivate } : events, form = DateFormatter()
        (form.locale, form.dateFormat) = (Locale(identifier: "en_US_POSIX"), "yyyy-MM-dd HH:mm")
        let lines = shown.prefix(200).map { "\(form.string(from: $0.at)) \($0.kind)\($0.project.isEmpty ? "" : " [\($0.project)]"): \($0.text)" }
        return (lines + (shown.count > 200 ? ["\(shown.count - 200) earlier ones are left out."] : [])).joined(separator: "\n")
    }

    /// What can't be known any more about a time, as a sentence, or nil.
    static func gap(from: Date, acts: [Act] = Activity.all, days: Int = Retention.days, now: Date = Date()) -> String? {
        let kept = acts.filter { $0.isPrivate != true }
        if days > 0, from < Retention.start(of: days, now: now) { return "I only keep activity and conversations for \(days) days." }
        guard kept.count >= Activity.limit, let first = kept.first, from < first.time else { return nil }
        return "I only keep my last \(Activity.limit) actions, so before \(first.time.formatted(.dateTime.day().month(.wide))) some are missing."
    }

    // MARK: Understanding

    /// A stretch of time. Weeks begin on Monday.
    struct Span: Equatable {
        var title = "" // empty for all of it
        var from = Date.distantPast, to = Date.distantFuture

        /// Takes the first one out of a sentence.
        static func take(from said: String, now: Date = Date()) -> (span: Span, rest: String) {
            let days = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"], numbers = ["two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
            let more = ["couple of": 2, "few": 3, "fourteen": 14, "twenty": 20, "thirty": 30, "sixty": 60, "ninety": 90]
            guard let found = said.firstMatch(of: #/\b(today|yesterday|(this|last) (week|month)|(?:(?:in|over|during|for) )?the (?:last|past) (?:(\w+|couple of) days|(week|month))|(?:on|last) (monday|tuesday|wednesday|thursday|friday|saturday|sunday))\b/#) else { return (Span(), said) }
            var calendar = Calendar(identifier: .iso8601)
            calendar.timeZone = .current
            let today = calendar.startOfDay(for: now)
            func day(_ away: Int) -> Date { calendar.date(byAdding: .day, value: away, to: today)! }
            var span = Span(title: String(found.1), from: today, to: day(1))
            if let unit = found.3 {
                let part = calendar.dateInterval(of: unit == "week" ? .weekOfYear : .month, for: now)!
                (span.from, span.to) = found.2 == "this" ? (part.start, part.end) : (calendar.date(byAdding: unit == "week" ? .weekOfYear : .month, value: -1, to: part.start)!, part.start)
            } else if let number = found.4 {
                guard let count = Int(number) ?? numbers.firstIndex(of: String(number)).map({ $0 + 2 }) ?? more[String(number)], (1...366).contains(count) else { return (Span(), said) }
                (span.title, span.from) = ("the last \(count) days", day(1 - count))
            } else if let unit = found.5 {
                let count = unit == "week" ? 7 : 30
                (span.title, span.from) = ("the last \(count) days", day(1 - count))
            } else if let name = found.6 {
                let back = (calendar.component(.weekday, from: now) + 5) % 7 - days.firstIndex(of: String(name))!
                (span.title, span.from, span.to) = ("last " + name.capitalized, day(-(back > 0 ? back : back + 7)), day(1 - (back > 0 ? back : back + 7)))
            } else if found.1 == "yesterday" { (span.from, span.to) = (day(-1), today) }
            let rest = (said[..<found.range.lowerBound] + " " + said[found.range.upperBound...]).split(separator: " ").joined(separator: " ")
            return (span, rest)
        }
    }

    /// What the user wants to know, as far as the app can answer it alone. The same kinds as in windows/timeline.py.
    struct Wish: Equatable {
        var kind: String
        var about = "" // the name of a project, or what the kind needs
        var span = Span()
    }

    static func wish(in text: String, notes: () -> [Note] = Memory.all, items: () -> [Chronos.Item] = { Chronos.all() }, find: (String) -> [String] = Versions.find, now: Date = Date()) -> Wish? {
        let said = WakeWord.remainder(of: text).replacing(#/^((please|hey|ok|okay|now|so) )+|( please)+$/#, with: "").replacing(#/^(can|could|would|will) you (please )?/#, with: "")
        guard said.count < 600 else { return nil }
        return kept(Teach.plain(text), said, notes, items, now) ?? Projects.wish(said, notes) ?? happened(said, notes, now) ?? Versions.wish(Teach.plain(text), notes, find)
    }

    private static func happened(_ said: String, _ notes: () -> [Note], _ now: Date) -> Wish? {
        let (span, rest) = Span.take(from: said.replacing(" so far", with: ""), now: now)
        let whose = "(?:the |my |our )?(.+?)(?: project)?"
        for pattern in ["what (?:has |have |all )?happened(?: (?:with|on|in|to|about) \(whose))?", "what (?:did|have) (?:i|we) (?:do|done|get done|work on|worked on|been doing|been working on|been up to)(?: (?:on|with|for|in|about) \(whose))?",
                        "(?:show|open|give)(?: me)? (?:the |my |our )?timeline(?: (?:of|for|from) \(whose))?", "(?:show|open|give)(?: me)? (?:the |my |our )?(.+) timeline"] {
            guard let found = (try? Regex(pattern).wholeMatch(in: rest))?.output else { continue }
            if let about = found[1].substring, !["everything", "all", "it all"].contains(String(about)) { return project(String(about), among: notes()).map { Wish(kind: "happened", about: $0.name, span: span) } }
            return span.title.isEmpty && !rest.hasSuffix("timeline") ? nil : Wish(kind: "happened", span: span) // "What did I do?" may mean anything
        }
        return nil
    }

    // MARK: Answering

    /// What the window shows: all of a time, or only a project or a kind.
    struct Look: Equatable {
        var project = "", kind = "", span = Span()
        var file = "" // the versions of a file or a folder in Git
        var isProject = false // the page of the project, or of all of them
    }
    struct Reply {
        var text: String
        var look: Look? // nil if there is nothing to see
        var isPrivate = false // it says what no AI on the internet may hear
        var go: Chronos.Item? // the bookmark to open
        var offer: Note? // to keep instead, if the user says yes
        var isOutside = false // a repository can come from anybody, so no AI hears of it
    }

    static func reply(to wish: Wish, heard: String) -> Reply {
        if wish.kind == "project" { return Projects.reply(to: wish) }
        if wish.kind != "happened" { return answer(wish, heard: heard) }
        let found = events(project: wish.about.isEmpty ? nil : wish.about, from: wish.span.from, to: wish.span.to)
        return Reply(text: wish.about.isEmpty && !wish.span.title.isEmpty ? Summary.text(found, wish.span.title, gap: gap(from: wish.span.from)) : summary(found, wish, gap: gap(from: wish.span.from)), look: found.isEmpty ? nil : Look(project: wish.about, span: wish.span), isPrivate: !wish.about.isEmpty && project(wish.about, among: Memory.all())?.isPrivate == true)
    }

    static func count(_ number: Int, _ kind: String) -> String {
        let names = ["action": ("request", "requests"), "note": ("change in my notes", "changes in my notes")][kind] ?? (kind, kind + "s")
        return "\(number) \(number == 1 ? names.0 : names.1)"
    }
    /// One sentence to say. It names nothing private, and nothing that others wrote.
    static func summary(_ events: [Event], _ wish: Wish, gap: String?) -> String {
        let when = wish.span.title.isEmpty ? "" : " from \(wish.span.title)", what = wish.about.isEmpty ? "" : " about \(wish.about)", end = gap.map { " " + $0 } ?? ""
        if events.isEmpty { return "I have nothing\(when)\(what).\(end)" }
        let kinds = ["conversation", "action", "note"] + Chronos.Kind.allCases.map(\.rawValue) + ["commit"]
        let parts = kinds.compactMap { kind in events.count { $0.kind == kind } == 0 ? nil : count(events.count { $0.kind == kind }, kind) }
        let last = events.first { !$0.isPrivate && $0.kind != "commit" }.map { " The latest: “\($0.text.count > 90 ? $0.text.prefix(88) + "…" : $0.text)”." } ?? ""
        return "All I have\(when)\(what): \(parts.count > 1 ? parts.dropLast().joined(separator: ", ") + " and " + parts.last! : parts[0]).\(last)\(end)"
    }
}

func timelineCheck(_ file: String) throws {
    struct Cases: Decodable { let said: [[String]], projects: [String], decisions: [[String]], bookmarks: [String], files: [String], other: [String] }
    struct File: Decodable { let timeline: Cases }
    let cases = try JSONDecoder().decode(File.self, from: Data(contentsOf: URL(fileURLWithPath: file))).timeline, known = cases.projects.map { Note(name: $0, kind: .project) }
    let find: (String) -> [String] = { name in cases.files.filter { $0.lowercased() == name.lowercased() } }
    let kept = cases.decisions.map { Chronos.Item(kind: .decision, name: $0[0], project: $0[1]) } + cases.bookmarks.map { Chronos.Item(kind: .bookmark, name: $0) }
    for one in cases.said {
        let wish = Timeline.wish(in: one[0], notes: { known }, items: { kept }, find: find)
        precondition([wish?.kind ?? "nothing", wish?.about ?? "", wish?.span.title ?? ""] == Array(one.dropFirst()), "\(one): \(String(describing: wish))")
    }
    for text in cases.other { precondition(Timeline.wish(in: text, notes: { known }, items: { kept }, find: find) == nil, text) }

    let now = Date(timeIntervalSince1970: 1_798_455_600) // 28 December 2026, a Monday
    func span(_ words: String) -> Timeline.Span { Timeline.Span.take(from: words, now: now).span }
    let week = span("this week"), last = span("last week"), yesterday = span("yesterday"), monday = span("on monday")
    precondition(last.to == week.from && monday.from == last.from && yesterday.to == Calendar.current.startOfDay(for: now) && span("the last three days").from < yesterday.from && span("the last umpteen days").title.isEmpty)

    let place = URL.temporaryDirectory.appending(path: "eris-check-\(UUID().uuidString)"), studio = Guard.full(place.appending(path: "My Studio").path), real = Timeline.isOrdinary
    try FileManager.default.createDirectory(atPath: studio, withIntermediateDirectories: true)
    Timeline.isOrdinary = { $0.hasPrefix(Guard.full(place.path)) }
    defer { Timeline.isOrdinary = real; try? FileManager.default.removeItem(at: place) }
    precondition(Timeline.places(in: "It is in \(studio) and nowhere else. Not \(studio)x") == [studio] && Timeline.places(in: "and/or, 1/2, https://a.b/c").isEmpty)

    let at = now.timeIntervalSince1970
    let notes = [Note(name: "Podcast", also: ["the show"], facts: "Everything is in \(studio).", key: "a", created: at, kind: .project),
                 Note(name: "Guests", facts: "Ada comes first.", key: "b", created: 1, project: "Podcast", past: [.init(at: at, text: "Bob comes first.", isGone: true), .init(at: at, text: "Ada comes first.", isGone: false)]),
                 Note(name: "Clinic", facts: "x", key: "c", created: at, project: "Podcast", isPrivate: true), Note(name: "Home", facts: "y", key: "d", created: 1, kind: .project)]
    func act(_ heard: String, _ what: String, _ detail: String, isPrivate: Bool? = nil) -> Act { Act(time: now, heard: heard, what: what, detail: detail, isPrivate: isPrivate) }
    let acts = [act("Make a cover", "Wrote a file", studio + "/cover.png"), act("Make a cover", "Ran a command", "ls"), act("Make another", "Wrote a file", studio + "x/cover.png"), act("Call the clinic for the podcast", "Ran a command", "x"),
                act("Play the podcast", "Answered without the AI", ""), act("Go home", "Ran a command", "x"), act("My podcast secret", "Ran a command", "x", isPrivate: true)]
    let talks = [Talk(updated: now, entries: [Entry(fromUser: true, text: "Ideas for the show")]), Talk(updated: now, entries: [Entry(fromUser: true, text: "How tall is Big Ben?")])]
    let items = [Chronos.Item(kind: .decision, name: "Use blue", project: "podcast", at: at)]
    func events(_ name: String?, _ from: Date = now, _ to: Date = now + 1) -> [Timeline.Event] { Timeline.events(project: name, from: from, to: to, notes: notes, acts: acts, talks: talks, items: items) }
    let mine = events("the podcast"), all = events(nil)
    precondition(Set(mine.map(\.text)) == ["Make a cover: wrote a file cover.png", "Call the clinic for the podcast: ran a command", "Podcast: Everything is in \(studio).", "Guests: Ada comes first. Instead of “Bob comes first.”", "Clinic: x", "Ideas for the show", "Use blue"], "\(mine)")
    precondition(mine.allSatisfy { $0.project == "Podcast" } && mine.count(where: \.isPrivate) == 2 && all.count == mine.count + 3 && all.first { $0.text.hasPrefix("Go home") }?.project == "" && events("nobody").isEmpty && events("Podcast", now + 1, now + 2).isEmpty)
    let text = Timeline.text(mine, forAI: true)
    precondition(!text.lowercased().contains("clinic") && text.contains("[Podcast]: Use blue") && Timeline.text(mine, forAI: false).contains("Clinic"))
    let words = Timeline.summary(mine, .init(kind: "happened", about: "Podcast", span: yesterday), gap: nil)
    precondition(words.hasPrefix("All I have from yesterday about Podcast: 1 conversation, 2 requests, 3 changes in my notes and 1 decision. The latest: “") && !words.contains("linic"), words)
    precondition(Timeline.gap(from: .distantPast, acts: acts, days: 0) == nil && Timeline.gap(from: .distantPast, acts: Array(repeating: acts[0], count: Activity.limit), days: 0) != nil && Timeline.gap(from: now - 9 * 86400, acts: [], days: 7, now: now) != nil)
}
