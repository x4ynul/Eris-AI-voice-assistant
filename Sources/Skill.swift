import AppKit

/// Something Eris has learned to do: steps in a fixed form, kept as JSON. The same on the Mac and on Windows.
///
/// A skill can only ask for what Eris can do anyway. Nothing in it can give a permission: whether a step may happen is decided by `Guard`,
/// each time, and by what the user has seen and approved.
struct Skill: Equatable {
    struct Problem: Error { let text: String }

    enum Act: String, CaseIterable {
        case `do`, say, run, ai, ask, use, move, copy, wait
        var title: String {
            switch self {
            case .do: "Everyday command"
            case .say: "Say"
            case .run: "Command line"
            case .ai: "Ask the AI"
            case .ask: "Ask me first"
            case .use: "Another skill"
            case .move: "Move files"
            case .copy: "Copy files"
            case .wait: "Wait (seconds)"
            }
        }
    }

    /// One thing that is so or isn't. Nothing here can be a command.
    struct Condition: Equatable {
        enum Test: String, CaseIterable { case exists, runs, between, days, contains }
        var test: Test, first: String, second = "", isNot = false
    }

    struct Step: Equatable {
        var act: Act, text: String
        var to = "" // for files
        var with: [String: String] = [:] // for another skill
        var id = "", needs: [String]? // without it, a step waits for the one before
        var priority = 0
        var only: Condition? // "if"
        var each = ""
        var timeout: Int?, retries = 0
        var check: Condition? // whether it worked
        var otherwise = "stop" // or "go on", "undo"
        var undo: [Step] = []

        var placeholders: [String] { ([text, to] + with.values).flatMap(Skill.placeholders) }
    }

    struct Input: Equatable { var name: String, question = "", value: String? = nil }

    struct Schedule: Equatable {
        var time = "", days: [Int] = [], date = "" // 1 is Monday
        var every = 0 // minutes, instead of a time
    }
    struct Event: Equatable {
        enum Kind: String { case file, opens, quits }
        var kind: Kind, place: String, ending = ""
    }

    var id: String, name: String, about = ""
    var phrases: [String] = [], inputs: [Input] = []
    var schedule: Schedule?, event: Event?
    var steps: [Step]

    // MARK: Reading

    static let format = "eris-skill"
    static let mostSteps = 40, mostItems = 200, mostActions = 500, deepest = 5

    static func placeholders(in text: String) -> [String] { text.matches(of: #/\{\{\s*([\w\-]+)\s*\}\}/#).map { String($0.1) } }
    static func id(for name: String) -> String {
        let plain = name.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil).lowercased().replacing(#/[^\p{L}\p{N}]+/#, with: "-")
        return String(plain.prefix(60)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    init(id: String = "", name: String, about: String = "", phrases: [String] = [], steps: [Step]) {
        (self.id, self.name, self.about, self.phrases, self.steps) = (id.isEmpty ? Self.id(for: name) : id, name, about, phrases, steps)
    }

    /// `isKept` if it was checked before it was saved. An app may be gone since, which only stops the step that opens it.
    init(_ data: Data, isKept: Bool = false) throws {
        guard data.count < 200_000, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Problem(text: "That isn't a skill.") }
        try self.init(json, isKept: isKept)
    }

    /// Strict on purpose: a word that isn't known could be a condition with a typing mistake, and leaving it out would change what the skill does.
    init(_ json: [String: Any], isKept: Bool = false) throws {
        let box = Box(json, "the skill")
        try box.only(["format", "version", "id", "name", "description", "phrases", "inputs", "schedule", "event", "steps"])
        if let format = json["format"] as? String, format != Self.format { throw Problem(text: "That isn't a skill from Eris.") }
        if let version = json["version"], (version as? NSNumber)?.intValue != 1 { throw Problem(text: "That skill is from a newer version of Eris. Update first.") }
        name = try box.text("name", 60, needed: true)
        about = try box.text("description", 400)
        id = Self.id(for: try box.text("id", 60))
        if id.isEmpty { id = Self.id(for: name) }
        if id.isEmpty { throw Problem(text: "The skill needs a name.") }
        phrases = try box.texts("phrases", 10, 80)
        inputs = try box.boxes("inputs", 8).map { box in
            try box.only(["name", "question", "value"])
            let name = try box.text("name", 30, needed: true)
            guard name.wholeMatch(of: #/[A-Za-z]\w*/#) != nil, !Self.taken.contains(name) else { throw Problem(text: "“\(name)” can't be the name of something to fill in.") }
            return Input(name: name, question: try box.text("question", 200), value: box.has("value") ? try box.text("value", 400) : nil)
        }
        if let box = try box.box("schedule") {
            try box.only(["time", "days", "date", "every"])
            let one = Schedule(time: try box.text("time", 5), days: try box.numbers("days", 1...7), date: try box.text("date", 10), every: try box.number("every", 5...10080) ?? 0)
            guard one.every > 0 ? one.time.isEmpty && one.days.isEmpty && one.date.isEmpty : one.time.wholeMatch(of: #/([01]\d|2[0-3]):[0-5]\d/#) != nil else { throw Problem(text: "The schedule needs a time such as 08:00, or how many minutes to wait each time, at least 5.") }
            guard one.date.isEmpty || one.days.isEmpty && Note.day(one.date) != nil else { throw Problem(text: "The date of the schedule has to look like 2027-03-01.") }
            schedule = one
        }
        if let box = try box.box("event") {
            try box.only(["file", "ending", "opens", "quits"])
            let kinds = [Event.Kind.file, .opens, .quits].filter { box.has($0.rawValue) }
            guard kinds.count == 1 else { throw Problem(text: "An event is one of: a file, an app that opens, an app that quits.") }
            event = Event(kind: kinds[0], place: try box.text(kinds[0].rawValue, 300, needed: true), ending: try box.text("ending", 10).lowercased().replacing(".", with: ""))
        }
        steps = try box.boxes("steps", Self.mostSteps).map { try Self.step($0) }
        if !isKept, let problem { throw Problem(text: problem) }
    }

    static let taken: Set<String> = ["last", "item", "file", "files", "today", "time"]

    private static func step(_ box: Box, isUndo: Bool = false) throws -> Step {
        let acts = Act.allCases.filter { box.has($0.rawValue) }
        guard acts.count == 1 else { throw Problem(text: "\(box.name) has to do exactly one thing.") }
        let act = acts[0]
        try box.only([act.rawValue, "timeout"] + ([.move, .copy].contains(act) ? ["to"] : act == .use ? ["with"] : []) + (isUndo ? [] : ["id", "needs", "priority", "if", "each", "retries", "check", "otherwise", "undo"]))
        var step = Step(act: act, text: act == .wait ? String(try box.number("wait", 1...3600) ?? 1) : try box.text(act.rawValue, 4000, needed: true))
        step.to = try box.text("to", 400, needed: [.move, .copy].contains(act))
        step.timeout = try box.number("timeout", 1...3600)
        if let with = try box.box("with") { for key in with.json.keys { step.with[key] = try with.text(key, 400) } }
        if isUndo {
            guard [.do, .run, .move].contains(act), step.placeholders.allSatisfy({ $0 != "last" }) else { throw Problem(text: "\(box.name): undoing can be an everyday command, a command line or moving a file.") }
            return step
        }
        step.id = try box.text("id", 30)
        guard step.id.isEmpty || step.id.wholeMatch(of: #/[A-Za-z][\w\-]*/#) != nil, !taken.contains(step.id) else { throw Problem(text: "“\(step.id)” can't be the name of a step.") }
        if box.has("needs") { step.needs = try box.texts("needs", mostSteps, 30) }
        step.priority = try box.number("priority", 0...9) ?? 0
        step.each = try box.text("each", 1000)
        step.retries = try box.number("retries", 0...3) ?? 0
        step.only = try box.box("if").map(condition)
        step.check = try box.box("check").map(condition)
        if box.has("otherwise") { step.otherwise = try box.text("otherwise", 10) }
        guard ["stop", "go on", "undo"].contains(step.otherwise) else { throw Problem(text: "\(box.name): “otherwise” is “stop”, “go on” or “undo”.") }
        step.undo = try box.boxes("undo", 5).map { try Self.step($0, isUndo: true) }
        return step
    }

    private static func condition(_ box: Box) throws -> Condition {
        try box.only(Condition.Test.allCases.map(\.rawValue) + ["not"])
        let tests = Condition.Test.allCases.filter { box.has($0.rawValue) }
        guard tests.count == 1 else { throw Problem(text: "\(box.name) has to test exactly one thing.") }
        var one = Condition(test: tests[0], first: "", isNot: try box.flag("not"))
        switch tests[0] {
        case .exists, .runs: one.first = try box.text(tests[0].rawValue, 400, needed: true)
        case .between:
            let times = try box.texts("between", 2, 5)
            guard times.count == 2, times.allSatisfy({ $0.wholeMatch(of: #/([01]\d|2[0-3]):[0-5]\d/#) != nil }) else { throw Problem(text: "\(box.name): “between” takes two times such as 18:00.") }
            (one.first, one.second) = (times[0], times[1])
        case .days: one.first = try box.numbers("days", 1...7).map(String.init).joined(separator: ",")
        case .contains:
            let both = try box.texts("contains", 2, 400)
            guard both.count == 2 else { throw Problem(text: "\(box.name): “contains” takes a text and what to look for in it.") }
            (one.first, one.second) = (both[0], both[1])
        }
        if one.first.isEmpty { throw Problem(text: "\(box.name) has nothing to test.") }
        return one
    }

    /// What makes no sense as a whole.
    var problem: String? {
        if name.trimmingCharacters(in: .whitespaces).isEmpty || id.isEmpty { return "The skill needs a name." }
        if steps.isEmpty { return "The skill needs at least one step." }
        if steps.count > Self.mostSteps { return "A skill can have \(Self.mostSteps) steps at most." }
        let ids = steps.map(\.id).filter { !$0.isEmpty }, names = inputs.map(\.name)
        if Set(ids + names).count != ids.count + names.count { return "Two steps or things to fill in have the same name." }
        for (i, step) in steps.enumerated() {
            if step.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Step \(i + 1) is empty." }
            if step.act == .wait, !(1...3600).contains(Int(step.text) ?? 0) { return "Step \(i + 1) can wait for 1 to 3600 seconds." }
            if [.move, .copy].contains(step.act), step.to.isEmpty { return "Step \(i + 1) needs a folder to put the files in." }
            // Only steps further up, so it can never go round in circles.
            let before = Set(steps.prefix(i).map(\.id).filter { !$0.isEmpty })
            if let unknown = step.needs?.first(where: { !before.contains($0) }) { return "Step \(i + 1) needs “\(unknown)”, which isn't a step before it." }
            let known = before.union(names).union(["today", "time", "last"]).union(step.each.isEmpty ? [] : ["item"]).union(event?.kind == .file ? ["file", "files"] : [])
            let used = step.placeholders + [step.only, step.check].compactMap { $0 }.flatMap { Self.placeholders(in: $0.first + $0.second) } + Self.placeholders(in: step.each) + step.undo.flatMap(\.placeholders)
            if let unknown = used.first(where: { !known.contains($0) }) { return "Step \(i + 1) uses {{\(unknown)}}, which nothing fills in." }
            if step.act == .do, Self.placeholders(in: step.text).isEmpty, !Forge.knows(step.text) { return "Step \(i + 1): “\(step.text)” isn't an everyday command." }
            if let undo = step.undo.first(where: { $0.act == .do && Self.placeholders(in: $0.text).isEmpty && !Forge.knows($0.text) }) { return "Step \(i + 1): “\(undo.text)” isn't an everyday command." }
        }
        if let schedule, !schedule.date.isEmpty, schedule.next(after: Date(), last: Date()) == nil { return "The time of the schedule is over already." }
        for phrase in phrases {
            if let problem = Teach.problem(with: phrase) { return problem }
            if let unknown = Self.placeholders(in: phrase).first(where: { !names.contains($0) }) { return "The phrase uses {{\(unknown)}}, which nothing fills in." }
        }
        return nil
    }

    // MARK: Writing

    var json: [String: Any] {
        var all: [String: Any] = ["format": Self.format, "version": 1, "id": id, "name": name, "steps": steps.map(Self.json)]
        if !about.isEmpty { all["description"] = about }
        if !phrases.isEmpty { all["phrases"] = phrases }
        if !inputs.isEmpty { all["inputs"] = inputs.map { input in ["name": input.name].merging(input.question.isEmpty ? [:] : ["question": input.question]) { $1 }.merging(input.value.map { ["value": $0] } ?? [:]) { $1 } } }
        if let schedule {
            all["schedule"] = schedule.every > 0 ? ["every": schedule.every] as [String: Any]
                : (["time": schedule.time] as [String: Any]).merging(schedule.days.isEmpty ? [:] : ["days": schedule.days]) { $1 }.merging(schedule.date.isEmpty ? [:] : ["date": schedule.date]) { $1 }
        }
        if let event { all["event"] = [event.kind.rawValue: event.place].merging(event.ending.isEmpty ? [:] : ["ending": event.ending]) { $1 } }
        return all
    }
    private static func json(_ step: Step) -> [String: Any] {
        var all: [String: Any] = [step.act.rawValue: step.act == .wait ? Int(step.text).map { $0 as Any } ?? step.text : step.text]
        if !step.to.isEmpty { all["to"] = step.to }
        if !step.with.isEmpty { all["with"] = step.with }
        if !step.id.isEmpty { all["id"] = step.id }
        if let needs = step.needs { all["needs"] = needs }
        if step.priority > 0 { all["priority"] = step.priority }
        if let only = step.only { all["if"] = json(only) }
        if !step.each.isEmpty { all["each"] = step.each }
        if let timeout = step.timeout { all["timeout"] = timeout }
        if step.retries > 0 { all["retries"] = step.retries }
        if let check = step.check { all["check"] = json(check) }
        if step.otherwise != "stop" { all["otherwise"] = step.otherwise }
        if !step.undo.isEmpty { all["undo"] = step.undo.map(json) }
        return all
    }
    private static func json(_ one: Condition) -> [String: Any] {
        let value: Any = switch one.test {
        case .exists, .runs: one.first
        case .between, .contains: [one.first, one.second]
        case .days: one.first.split(separator: ",").compactMap { Int($0) }
        }
        return [one.test.rawValue: value].merging(one.isNot ? ["not": true] : [:]) { $1 }
    }
    /// Always the same text for the same skill, so that what was approved can be compared.
    var body: String { text([.sortedKeys, .withoutEscapingSlashes]) }
    var file: String { text([.sortedKeys, .withoutEscapingSlashes, .prettyPrinted]) }
    private func text(_ options: JSONSerialization.WritingOptions) -> String { (try? JSONSerialization.data(withJSONObject: json, options: options)).map { String(decoding: $0, as: UTF8.self) } ?? "" }

    /// Reads the parts of a skill or an extension, and says in plain words what is wrong with them.
    struct Box {
        let json: [String: Any], name: String
        init(_ json: [String: Any], _ name: String) { (self.json, self.name) = (json.filter { !($0.value is NSNull) }, name) } // an AI writes null for what it leaves out
        private func wrong(_ key: String) -> Problem { Problem(text: "“\(key)” in \(name) isn't right.") }

        func has(_ key: String) -> Bool { json[key] != nil }
        func only(_ keys: [String]) throws { if let other = json.keys.sorted().first(where: { !keys.contains($0) }) { throw Problem(text: "I don't know what “\(other.prefix(40))” means in \(name).") } }
        func text(_ key: String, _ most: Int, needed: Bool = false) throws -> String {
            guard let value = json[key] else { if needed { throw Problem(text: "“\(key)” is missing in \(name).") }; return "" }
            guard let text = value as? String, text.count <= most, !needed || text.contains(where: { !$0.isWhitespace }) else { throw wrong(key) }
            return try clean(text, key)
        }
        /// Signs nobody can see could hide what a step does from the one who approves it.
        private func clean(_ text: String, _ key: String) throws -> String {
            guard Memory.shown(text) == text, !text.unicodeScalars.contains(where: { $0.properties.generalCategory == .control && $0 != "\n" && $0 != "\t" }) else { throw Problem(text: "“\(key)” in \(name) holds hidden signs.") }
            return text
        }
        func texts(_ key: String, _ count: Int, _ most: Int) throws -> [String] {
            guard let value = json[key] else { return [] }
            guard let list = value as? [String] ?? (value as? String).map({ [$0] }), list.count <= count, list.allSatisfy({ $0.count <= most && !$0.isEmpty }) else { throw wrong(key) }
            return try list.map { try clean($0, key) }
        }
        private func whole(_ value: Any) -> Int? {
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue == number.doubleValue.rounded(), abs(number.doubleValue) < 1e6 else { return nil }
            return number.intValue
        }
        func number(_ key: String, _ range: ClosedRange<Int>) throws -> Int? {
            guard let value = json[key] else { return nil }
            guard let number = whole(value), range.contains(number) else { throw wrong(key) }
            return number
        }
        func numbers(_ key: String, _ range: ClosedRange<Int>) throws -> [Int] {
            guard let value = json[key] else { return [] }
            guard let list = value as? [Any], !list.isEmpty, case let numbers = list.compactMap(whole), numbers.count == list.count, numbers.allSatisfy(range.contains) else { throw wrong(key) }
            return Set(numbers).sorted()
        }
        func flag(_ key: String) throws -> Bool {
            guard let value = json[key] else { return false }
            guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { throw wrong(key) }
            return number.boolValue
        }
        func box(_ key: String) throws -> Box? {
            guard let value = json[key] else { return nil }
            guard let inner = value as? [String: Any] else { throw wrong(key) }
            return Box(inner, "“\(key)” of \(name)")
        }
        func boxes(_ key: String, _ count: Int) throws -> [Box] {
            guard let value = json[key] else { return [] }
            guard let list = value as? [[String: Any]], list.count <= count else { throw wrong(key) }
            return list.enumerated().map { Box($1, key == "steps" ? "step \($0 + 1)" : "“\(key)” of \(name)") }
        }
    }
}

// MARK: In plain words

extension Skill.Condition {
    var words: String {
        let text = switch test {
        case .exists: "“\(first)” exists"
        case .runs: "\(first) is open"
        case .between: "it's between \(first) and \(second)"
        case .days: "it's \(Skill.Schedule.words(first.split(separator: ",").compactMap { Int($0) }))"
        case .contains: "“\(first)” contains “\(second)”"
        }
        return (isNot ? "not: " : "") + text
    }

    /// `fill` puts the values in.
    func holds(_ now: Date = Date(), fill: (String) -> String) -> Bool {
        let is_: Bool
        switch test {
        case .exists: is_ = FileManager.default.fileExists(atPath: Guard.full(fill(first)))
        case .runs: is_ = NSWorkspace.shared.runningApplications.contains { $0.localizedName?.localizedCaseInsensitiveCompare(fill(first)) == .orderedSame }
        case .between:
            let parts = Skill.Schedule.calendar.dateComponents([.hour, .minute], from: now), time = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
            is_ = first <= second ? first <= time && time < second : time >= first || time < second // over midnight
        case .days: is_ = first.split(separator: ",").contains(Substring(String(Skill.Schedule.day(of: now))))
        case .contains: is_ = fill(first).localizedStandardContains(fill(second))
        }
        return is_ != isNot
    }
}

extension Skill.Schedule {
    /// The Mac itself may count years differently.
    static var calendar: Calendar { var calendar = Calendar(identifier: .gregorian); calendar.timeZone = .current; return calendar }
    static func day(of date: Date) -> Int { (calendar.component(.weekday, from: date) + 5) % 7 + 1 }
    static func words(_ days: [Int]) -> String {
        if days == [1, 2, 3, 4, 5] { return "a weekday" }
        if days == [6, 7] { return "the weekend" }
        return days.map { ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"][$0 - 1] }.joined(separator: ", ")
    }
    var words: String {
        if every > 0 { return "every " + Timers.spoken(every * 60) }
        if !date.isEmpty { return "on \(Note.day(date).map { $0.formatted(date: .long, time: .omitted) } ?? date) at \(time)" }
        let which = days.isEmpty || days.count == 7 ? "every day" : days == [1, 2, 3, 4, 5] ? "every weekday" : days == [6, 7] ? "at weekends" : "every " + Self.words(days)
        return "\(which) at \(time)"
    }

    /// The first time after `date`, or nil if there is none any more. `last` is when it ran last.
    func next(after date: Date, last: Date) -> Date? {
        if every > 0 {
            let wait = Double(every * 60), gone = max(0, date.timeIntervalSince(last))
            return last + (floor(gone / wait) + 1) * wait
        }
        let parts = time.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        let calendar = Self.calendar
        if !self.date.isEmpty {
            guard let day = Note.day(self.date), let at = calendar.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: day) else { return nil }
            return at > date ? at : nil
        }
        var at = date
        for _ in 0..<8 {
            guard let one = calendar.nextDate(after: at, matching: DateComponents(hour: parts[0], minute: parts[1], second: 0), matchingPolicy: .nextTime) else { return nil }
            if days.isEmpty || days.contains(Self.day(of: one)) { return one }
            at = one
        }
        return nil
    }
}

extension Skill.Step {
    var words: String {
        let what = switch act {
        case .do: text.capitalizedFirst
        case .say: "Say “\(text)”"
        case .run: "Run: \(text)"
        case .ai: "Ask the AI: \(text)"
        case .ask: "Ask you: \(text)"
        case .use: "Use the skill “\(text)”" + (with.isEmpty ? "" : " with " + with.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: ", "))
        case .move: "Move \(text) to \(to)"
        case .copy: "Copy \(text) to \(to)"
        case .wait: "Wait \(Timers.spoken(Int(text) ?? 1))"
        }
        var more: [String] = []
        if let only { more.append("only if \(only.words)") }
        if !each.isEmpty { more.append("for each of \(each)") }
        if let needs, !needs.isEmpty { more.append("after \(needs.joined(separator: ", "))") }
        if retries > 0 { more.append("tries \(retries + 1) times") }
        if let check { more.append("worked if \(check.words)") }
        if otherwise != "stop" { more.append(otherwise == "undo" ? "if it fails, the steps before are undone" : "if it fails, goes on") }
        if !undo.isEmpty { more.append("undone by: " + undo.map(\.words).joined(separator: "; ")) }
        return what + (more.isEmpty ? "" : " (\(more.joined(separator: "; ")))")
    }
}

extension Skill {
    var starts: [String] {
        phrases.map { "when you say “\($0)”" } + (schedule.map { [$0.words] } ?? []) + (event.map { [$0.words] } ?? [])
    }
    /// All of it, for the user to approve.
    var words: String {
        var lines = starts.isEmpty ? [] : ["Starts " + starts.joined(separator: ", or ") + "."]
        for one in inputs { lines.append(one.value.map { "Fills in {{\(one.name)}} with “\($0)”, unless you say something else." } ?? "Asks you for {{\(one.name)}}.") }
        for (i, step) in steps.enumerated() { lines.append("\(i + 1). \(step.words)" + (Forge.need(of: step, in: self).map { " [\($0)]" } ?? "")) }
        return lines.joined(separator: "\n")
    }
}
extension Skill.Event {
    var words: String {
        switch kind {
        case .file: "when a new \(ending.isEmpty ? "" : ending.uppercased() + " ")file lands in \(place)"
        case .opens: "when \(place) opens"
        case .quits: "when \(place) quits"
        }
    }
}
