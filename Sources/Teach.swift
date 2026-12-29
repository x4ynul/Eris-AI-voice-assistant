import Foundation

/// What the user says about skills. Simple ones are understood here, without the AI; for the rest the AI writes a draft in the fixed form.
/// Whoever wrote it, nothing is saved before the user has seen the steps and allowed them.
enum Teach {
    enum Wish: Equatable {
        case learn(Skill) // understood completely
        case remember(name: String) // what was just done
        case design, plan // for the AI
        case run(String, [String: String]) // the skill's id, and what the words fill in
        case show, delete(String), turn(String, isOn: Bool), rehearse(String)
    }

    // MARK: Phrases

    /// Why a phrase can't start a skill, or nil. It must never take the place of a command such as "stop".
    static func problem(with phrase: String) -> String? {
        let said = WakeWord.words(phrase.replacing(#/\{\{[^}]*\}\}/#, with: " ")), whole = WakeWord.words(phrase)
        if said.count < 4 { return "“\(phrase)” is too short to start a skill." }
        if said != whole, !said.contains(" ") { return "“\(phrase)” needs at least two words of its own, or it would catch too much." }
        if isTaken(whole)
            || ["yes please", "yes do it", "yes go ahead", "go ahead", "do it", "no thanks", "no thank you", "leave it", "not now", "deny", "allow", "allow it", "sure", "okay", "yeah", "nope", "of course", "thanks", "thank you", "hello"].contains(whole) { return "“\(phrase)” already means something else." }
        return nil
    }
    /// Whether it means something without any skill.
    static func isTaken(_ words: String) -> Bool { Halt(words) != nil || Silent.wanted(by: words) != nil || PrivateSession.wanted(by: words) != nil || Quick.all(in: words) != nil || Whole.isMeant(by: words) || Resume.isMeant(by: words) || Branch.topic(in: words) != nil || Timeline.wish(in: words) != nil || Workspaces.wish(in: words) != nil || Reading.wish(in: words) != nil || Pronunciation.wish(in: words) != nil || Liking.wish(in: words) != nil || WakeWord.isAll(of: words) }
    /// Another skill that listens to the same words.
    static func clash(_ skill: Skill, among all: [Forge.Kept] = Forge.all()) -> String? {
        let mine = Set(skill.phrases.map(WakeWord.words))
        return all.first { $0.id != skill.id && !mine.isDisjoint(with: $0.skill.phrases.map(WakeWord.words)) }.map { "The skill “\($0.skill.name)” already starts with these words." }
    }

    private static func values(_ said: String, for phrase: String, _ skill: Skill) -> [String: String]? {
        let names = Skill.placeholders(in: phrase)
        guard !names.isEmpty else { return said == WakeWord.words(phrase) ? [:] : nil }
        let pattern = phrase.split(separator: #/\{\{[^}]*\}\}/#, omittingEmptySubsequences: false).map { WakeWord.words(String($0)) }.joined(separator: " (.+) ").trimmingCharacters(in: .whitespaces)
        guard let match = try? Regex(pattern).wholeMatch(in: said), match.output.count == names.count + 1, !isTaken(said) else { return nil }
        return Dictionary(names.enumerated().map { ($1, String(match.output[$0 + 1].substring ?? "")) }) { $1 }
    }

    // MARK: Understanding

    static func wish(in text: String, among all: [Forge.Kept] = Forge.all()) -> Wish? {
        let said = WakeWord.remainder(of: text).replacing(#/^((please|hey|ok|okay|now) )+|( please)+$/#, with: "").replacing(#/^(can|could|would|will) you (please )?/#, with: "")
        // By its own words, or by its name.
        for one in all where one.isReady { for phrase in one.skill.phrases { if let values = values(said, for: phrase, one.skill) { return .run(one.id, values) } } }
        func named(_ words: Substring?) -> Forge.Kept? { words.flatMap { words in all.first { WakeWord.words($0.skill.name) == String(words) } } }
        let kind = "(?:skill|routine|workflow|automation)"
        func match(_ pattern: String) -> [Substring?]? { (try? Regex(pattern).wholeMatch(in: said))?.output.map(\.substring) }
        if let found = match("(?:run|start|do|activate|use|begin|execute) (?:the |my )?(.+?)(?: \(kind))?"), let one = named(found[1]) { return .run(one.id, [:]) }
        if let found = match("(?:the |my )?(.+?) \(kind)"), let one = named(found[1]) { return .run(one.id, [:]) }
        if let found = match("(?:delete|remove|forget) (?:the |my )?(.+?)(?: \(kind))?"), let one = named(found[1]) { return .delete(one.id) }
        if let found = match("(?:turn|switch) (on|off) (?:the |my )?(.+?) \(kind)"), let one = named(found[2]) { return .turn(one.id, isOn: found[1] == "on") }
        if let found = match("(?:try|test|rehearse) (?:the |my )?(.+?)(?: \(kind))?"), let one = named(found[1]) { return .rehearse(one.id) }
        if match("(?:show|list|open|what are)(?: me)? (?:all )?(?:the |my |your )?skills|(?:what|which) skills (?:do you (?:have|know)|have i (?:made|taught you))") != nil { return .show }
        let raw = plain(text)
        if let found = raw.wholeMatch(of: #/(?:please )?(?:remember|save|learn|keep) (?:how (?:you|to) (?:just )?(?:did|do) (?:that|this|it)|(?:that|this|it) as a (?:new )?(?:skill|routine))(?:,? (?:as|and call it|and name it|called|named)[,:]? ["“]?(.+?)["”]?)?/#.ignoresCase()) { return .remember(name: found.1.map(String.init) ?? "") }
        if let found = raw.wholeMatch(of: #/(?:please )?(?:turn|make) (?:that|this|it) (?:in ?to )?a (?:new )?(?:skill|routine)(?:,? (?:as|and call it|and name it|called|named)[,:]? ["“]?(.+?)["”]?)?/#.ignoresCase()) { return .remember(name: found.1.map(String.init) ?? "") }
        if let skill = taught(raw) ?? planned(raw, all) { return skill.problem == nil && clash(skill, among: all) == nil ? .learn(skill) : .design }
        if raw.contains(#/^(?:split|break) (?:it|this|that|the (?:work|task|job)) (?:up |down )?(?:in|into) (?:[\w\-]+ ){0,3}(?:parts|steps|pieces|tasks|chunks)\b|^do (?:it|this|that) in (?:several |smaller |separate )?(?:parts|pieces)\b|^(?:this is )?a (?:big|large|huge) (?:task|project|job)[:,.]/#.ignoresCase()) { return .plan }
        let isChange = all.contains { match("(?:change|edit|update|adjust|improve|rename) (?:.* )?\(NSRegularExpression.escapedPattern(for: WakeWord.words($0.skill.name)))(?: (?:skill|routine|workflow|automation|so|to|and|that|by|with|from)\\b.*)?") != nil }
        return isChange || isDesign(raw) ? .design : nil
    }

    /// Without the name at the start, and without the full stop.
    static func plain(_ text: String) -> String {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = text.firstMatch(of: #/^(?:(?:hey|ok|okay) )?([\w.]+)[,.!]? +/#.ignoresCase()), WakeWord.isAll(of: String(first.1)) { text = String(text[first.range.upperBound...]) }
        return text.replacing(#/^(?:please|can you|could you),? /#.ignoresCase(), with: "").trimmingCharacters(in: CharacterSet(charactersIn: " .!?"))
    }

    private static func isDesign(_ raw: String) -> Bool {
        if raw.contains(#/^(?:what|how|why|who|which|is|are|does|did)\b/#.ignoresCase()) { return false }
        if raw.contains(#/\b(?:what|how|why|who|which|where) (?:should|do|does|did|can|could|would|will|is|are) (?:i|we|you|they|he|she|it)\b/#.ignoresCase()) { return false } // "When I say hello to my mum, what should I bring?"
        return raw.contains(#/^(?:i want you to |i'd like you to |let's )?(?:learn|teach yourself|create|make|build|set up|add|write|design|change|edit|update|adjust|rename|fix) (?:me )?(?:(?:a|an|the|my|this|that|another) )?(?:[\w'-]+ ){0,4}(?:skill|automation)(?:$|[,:.]| (?:that|which|to(?! (?:my|the|your|his|her|our|their)\b)|for|called|named|so|from|and|with|where|when|whenever|every)\b)/#.ignoresCase())
            || raw.contains(#/^(?:when|whenever|every time|each time|always when) i say\b/#.ignoresCase())
            || raw.contains(#/^(?:when|whenever|every time|each time)\b.*\b(?:file|download|screenshot|picture|document|pdf|opens?|quits?|closes?|launch(?:es)?|starts?|lands?|arrives?)\b.*(?:,| then | do | move | open | tell )/#.ignoresCase()) && !(raw.contains(",") && !raw.contains("should") && isStatement(raw.split(separator: ",", maxSplits: 1).last!.trimmingCharacters(in: .whitespaces)))
            || raw.firstMatch(of: #/^(?:every|each) (?:day|morning|evening|night|weekday|weekend|hour|\d+ (?:minutes|hours)|monday|tuesday|wednesday|thursday|friday|saturday|sunday)\b(?: (?:at|by) (?:[\d:.]+(?: ?[ap]\.?m\b\.?| ?o.?clock)?|noon|midnight))?(?: in the \w+| at night)?,? */#.ignoresCase()).map { !isStatement(String(raw[$0.range.upperBound...])) } == true
    }

    /// "The bus is late": something is told, and nothing is to be done.
    private static func isStatement(_ text: String) -> Bool {
        !text.contains(#/^(?:i want|i'd like|i need) /#.ignoresCase()) && text.contains(#/^(?:the|a|an|my|our|your|his|her|their|there|i|i'm|we|he|she|they|it|it's|you|people|some|this|that|these|those)\b/#.ignoresCase())
    }

    /// "When I say movie time, dim the screen and turn on silent mode."
    private static func taught(_ raw: String) -> Skill? {
        guard let start = raw.prefixMatch(of: #/(?:(?:learn|teach yourself|create|make|add) (?:this|a|a new|the)? ?(?:skill|routine)?[:,]? ?)?(?:when|whenever|every time|each time) i say[,:]? /#.ignoresCase()) else { return nil }
        let rest = String(raw[start.range.upperBound...])
        var found: (String, [Skill.Step])?
        if let match = rest.wholeMatch(of: #/["“'‘](.+?)[,.]?["”'’][,:;]? *(.+)/#) ?? rest.wholeMatch(of: #/([^,:;]+)[,:;] *(.+)/#) { found = steps(String(match.2)).map { (String(match.1), $0) } } else {
            // Speech comes without commas: the first place after which everything is a command.
            let words = rest.split(separator: " ").map(String.init)
            for i in 1..<max(2, min(words.count, 7)) where i < words.count { if let steps = steps(words[i...].joined(separator: " ")) { found = (words[..<i].joined(separator: " "), steps); break } }
        }
        guard let (phrase, steps) = found else { return nil }
        return Skill(name: Memory.clean(phrase).capitalizedFirst, phrases: [Memory.clean(phrase)], steps: steps)
    }

    /// Nil if any part of it isn't known: a skill that leaves something out is worse than one that takes the AI a moment.
    static func steps(_ text: String) -> [Skill.Step]? {
        let text = text.replacing(#/^(?:i want you to|you should|you|please|then|just|to) /#.ignoresCase(), with: "").trimmingCharacters(in: CharacterSet(charactersIn: " .!,"))
        let parts = text.replacing(#/,? and then |,? then |, and /#.ignoresCase(), with: ", ").split(separator: ", ").map(String.init)
        var steps: [Skill.Step] = []
        func add(_ part: String) -> Bool {
            let part = part.trimmingCharacters(in: CharacterSet(charactersIn: " .!,"))
            if let wait = part.wholeMatch(of: #/wait (?:for )?(.+)/#.ignoresCase()), let seconds = Quick.seconds(in: WakeWord.words(String(wait.1))), seconds <= 3600 { steps.append(Skill.Step(act: .wait, text: String(seconds))); return true }
            if let say = part.wholeMatch(of: #/say ["“']?(.+?)["”']?/#.ignoresCase()) { steps.append(Skill.Step(act: .say, text: String(say.1))); return true }
            guard Forge.knows(part), !part.isEmpty else { return false }
            steps.append(Skill.Step(act: .do, text: part))
            return true
        }
        for part in parts where !add(part) {
            // "open Notes and dim the screen": as few words as possible may go on.
            guard part.contains(" and ") else { return nil }
            for one in part.components(separatedBy: " and ") where !add(one) { return nil }
        }
        return steps.isEmpty ? nil : steps
    }

    /// "Every weekday at 8, tell me the weather." What isn't an everyday command becomes a request to the AI at that time.
    private static func planned(_ raw: String, _ all: [Forge.Kept]) -> Skill? {
        if raw.contains(#/^(?:what|how|why|who|which|when|is|are|do|does|did|i|we|he|she|they|it|my)\b/#.ignoresCase()) { return nil }
        guard let (schedule, before, after) = schedule(in: raw) else { return nil }
        // "Add a meeting every Monday at 10 to my calendar" and "Write a poem about waking up every day at 6" are things to do now.
        if before.isEmpty ? isStatement(after.trimmingCharacters(in: CharacterSet(charactersIn: " ,"))) : !before.contains(#/^remind me\b/#.ignoresCase()) && (isStatement(before) || after.contains(#/\w/#) || before.contains(#/:|\b(?:i|we|he|she|they|it|people)\b|^(?:write|translate|explain|describe|compose|draft|add|create|make|book|plan)\b/#.ignoresCase())) { return nil }
        var what = [before, after].map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " ,.:")) }.filter { !$0.isEmpty }.joined(separator: " ")
        what = what.replacing(#/^(?:i want you to|you should|please|then) /#.ignoresCase(), with: "")
        guard what.split(separator: " ").count >= 2 || steps(what) != nil else { return nil }
        if let found = what.wholeMatch(of: #/(?:run|start|do|use) (?:the |my )?(.+?)(?: skill| routine)?/#.ignoresCase()), var skill = all.first(where: { WakeWord.words($0.skill.name) == WakeWord.words(String(found.1)) })?.skill {
            guard skill.event == nil else { return nil }
            skill.schedule = schedule
            return skill
        }
        let reminder = what.wholeMatch(of: #/remind me (?:to |about |that )?(.+)/#.ignoresCase()).map { [Skill.Step(act: .say, text: "Reminder: \($0.1).")] }
        let steps = reminder ?? steps(what) ?? [Skill.Step(act: .ai, text: what.capitalizedFirst + ".")]
        var skill = Skill(name: Memory.clean(what.split(separator: " ").prefix(6).joined(separator: " ")).capitalizedFirst, steps: steps)
        if all.contains(where: { $0.id == skill.id && $0.skill.steps != steps }) { return nil } // the AI finds another name
        skill.schedule = schedule
        return skill
    }

    /// The times in a sentence, and what is left before and after them.
    static func schedule(in raw: String) -> (Skill.Schedule, String, String)? {
        let day = "(?:mon|tues|wednes|thurs|fri|satur|sun)days?", time = #"(?:at |by )?(?:(\d{1,2})(?:[:. ](\d{2}))?(?: ?([ap])\.? ?m\b\.?| ?o.?clock)?|(noon|midnight))(?: in the (morning|afternoon|evening)| at (night))?"#
        guard let regex = try? Regex("\\b(?:every|each) (?:(\\d{1,3} )?(minutes?|hours?)|(day|morning|afternoon|evening|night|weekday|weekend|\(day)(?:(?:, and |, | and )\(day))*),? \(time))(?![\\w:])").ignoresCase(), let match = raw.firstMatch(of: regex) else { return nil }
        let part = { (i: Int) in match.output[i].substring.map { $0.lowercased() } }
        var schedule = Skill.Schedule()
        if let unit = part(2) {
            schedule.every = (part(1).flatMap { Int($0.trimmingCharacters(in: .whitespaces)) } ?? 1) * (unit.hasPrefix("hour") ? 60 : 1)
            guard (5...10080).contains(schedule.every) else { return nil }
        } else {
            guard let days = part(3) else { return nil }
            var hour = part(4).flatMap { Int($0) } ?? (part(7) == "noon" ? 12 : 0), minute = part(5).flatMap { Int($0) } ?? 0
            let half = part(6), when = part(8) ?? part(9) ?? days
            if half != nil, !(1...12).contains(hour) { return nil }
            if half == "p", hour < 12 || half == nil && ["afternoon", "evening", "night"].contains(when) && (1..<12).contains(hour) && part(7) == nil { hour += 12 }
            else if half == nil, part(7) == nil, ["afternoon", "evening", "night"].contains(when), (1..<12).contains(hour) { hour += 12 }
            else if half == "a", hour == 12 { hour = 0 }
            if part(7) != nil { minute = 0 }
            guard hour < 24, minute < 60 else { return nil }
            schedule.time = String(format: "%02d:%02d", hour, minute)
            let names = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]
            schedule.days = days == "weekday" ? [1, 2, 3, 4, 5] : days == "weekend" ? [6, 7] : names.indices.filter { days.contains(names[$0]) }.map { $0 + 1 }
        }
        return (schedule, String(raw[..<match.range.lowerBound]), String(raw[match.range.upperBound...]))
    }

    // MARK: With the AI

    /// Sent along only with a request about skills, so that the others don't pay for it.
    static func instructions(for wish: Wish, now: Skill? = nil, did: [String] = []) -> String {
        let start = switch wish {
        case .plan: """
            The user wants this done in parts, by the app. Don't do the work now. Split it into 2 to 8 parts and write them as a skill whose steps are “ai”, each a complete request of its own that names everything \
            it needs. Give each an “id”; “needs” lists the parts it waits for ([] if none), so that others can run at the same time; “priority” 0 to 9 for the most important first. Later parts take earlier answers as \
            {{id}}. The last one checks the results against the request and tells the user the outcome in two sentences. Write it as <skill once>{…}</skill>.
            """
        case .remember: """
            The user wants what you just did as a skill, to do the same again later. This is what was done: \(did.isEmpty ? "see the conversation" : did.joined(separator: " | ")). Keep only what mattered, in a form that also works next time. “•••” hides something secret: leave that step out and say so.
            """
        default: "The user talks about skills: things you do again in the same way, on a phrase, at a time or when something happens. If it is clear what it should do, write it now; if not, ask one short question."
        }
        return start + "\n" + """
            A skill is JSON in <skill>…</skill>, which the app takes out of your reply, checks, and shows to the user for approval. Say only one short sentence with it, never read it out, and never claim that it is saved.
            {"name": "Movie time", "description": "…", "phrases": ["movie time"], "steps": [{"do": "turn on silent mode"}, …]}
            Optional: "inputs": [{"name": "city", "question": "Which city?", "value": "a default"}], used as {{city}}, also in phrases; "schedule": {"time": "08:00", "days": [1,2,3,4,5]} (1 is Monday), {"time": …, "date": "2027-03-01"} \
            or {"every": 30} minutes; "event": {"file": "~/Downloads", "ending": "pdf"}, {"opens": "Zoom"} or {"quits": "Zoom"}.
            Each step does exactly one thing: "do": only one of the everyday commands the app knows by itself (volume, mute, play, pause, next song, brighter, dim the screen, open or quit an app that is installed, open one of the user's saved workspaces, set a timer, turn on or off silent mode); "say": text; \
            "wait": seconds; "move" or "copy": a path, with "to": a folder; "run": one plain shell command, such as open 'https://…'; "ai": a request to you at that time, only if it takes judgement, because it costs tokens; "ask": a question that waits for the user's OK; "use": \
            another skill's name, with "with": {"city": "…"}.
            A step may also have "if" and "check" (whether it worked): one of {"exists": path}, {"runs": app}, {"between": ["18:00", "23:00"]}, {"days": [6, 7]}, {"contains": [text, words]}, each with "not": true if wanted; "each": "~/Downloads/*.png" or \
            "{{files}}", then {{item}}; "retries": 0 to 3; "timeout": seconds; "otherwise": "stop", "go on" or "undo"; "undo": [simple steps], though moved files go back by themselves; "id" and "needs". {{last}} is the answer of the step before, {{file}} and {{files}} what landed, {{today}} the date. For what landed: {"each": "{{files}}", "move": "{{item}}", "to": "~/Documents/PDF"}.
            Prefer do, move and say over run, and run over ai. Lists stand in [ ], also with one thing in them. Leave out what isn't needed. No other words exist, and scripts of its own aren't possible.
            """ + (now.map { "\nThis is the skill as it is now. Write all of it again with the change, and keep its name unless asked:\n\($0.body)" } ?? "")
    }

    private static var tag: Regex<(Substring, Substring?, Substring)> { #/<skill(\s+once)?\s*>(.*?)</skill\s*>/#.dotMatchesNewlines().ignoresCase() }
    /// What a reply holds: the JSON, and whether it is meant for once.
    static func draft(in reply: String) -> (json: String, isOnce: Bool)? {
        reply.firstMatch(of: tag).map { (String($0.2).replacing(#/^\s*```(?:json)?|```\s*$/#, with: ""), $0.1 != nil) }
    }
    static func visible(_ reply: String) -> String {
        let text = reply.replacing(tag, with: "")
        return text.firstRange(of: #/<skill\b/#.ignoresCase()).map { String(text[..<$0.lowerBound]) } ?? text
    }

    /// The last thing that was done, from the list of activity: only what worked, and not what was only read.
    static func lately(_ acts: [Act] = Activity.all, now: Date = Date()) -> (heard: String, did: [String])? {
        func counts(_ act: Act) -> Bool { !act.isHeld && !act.heard.hasPrefix("Skill: ") && !["Settings", "Something private"].contains(act.heard) && now.timeIntervalSince(act.time) < 3600 }
        guard let last = acts.last(where: counts) else { return nil }
        let same = acts.filter { counts($0) && $0.heard == last.heard }.suffix(20)
        return (last.heard, same.map { "\($0.what): \($0.detail.prefix(400))" })
    }

    /// The most a skill from someone else can be: its own format, or the instructions of an Agent Skill (SKILL.md), as one request to the AI. Scripts that come with those are left out.
    static func unpack(_ data: Data) throws -> Skill {
        let text = String(decoding: data.prefix(200_001), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix("---") else { return try Skill(data) }
        guard let parts = text.wholeMatch(of: #/---\s*\n(.*?)\n---\s*\n(.+)/#.dotMatchesNewlines()) else { throw Skill.Problem(text: "That isn't a skill.") }
        func line(_ key: String) -> String {
            parts.1.split(separator: "\n").first { $0.hasPrefix(key + ":") }.map { $0.dropFirst(key.count + 1).trimmingCharacters(in: CharacterSet(charactersIn: " \"'\r")) } ?? ""
        }
        let what = parts.2.trimmingCharacters(in: .whitespacesAndNewlines)
        guard what.count <= 3900 else { throw Skill.Problem(text: "Its instructions are too long for me: 3900 characters at most.") }
        return try Skill(["name": String(line("name").replacing("-", with: " ").capitalizedFirst.prefix(60)), "description": String(line("description").prefix(400)), "steps": [["ai": "Follow these instructions:\n\(what.replacing("\r", with: ""))"]]])
    }
}
