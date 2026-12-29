import AppKit
import CoreAudio

/// What Eris says without being asked, and the one place that decides whether it may be said now. No AI is asked for any of it. The same as windows/moments.py.
enum Moments {
    enum Level: String, CaseIterable { case off, important, more }
    enum Kind: String {
        case timer, reminder, schedule, trouble // the user set it, or has to know
        case habit, meeting, briefing, routine // Eris's own idea
        var isIdea: Bool { switch self { case .habit, .meeting, .briefing, .routine: true; default: false } }
        var canStop: Bool { isIdea || self == .reminder }
        /// The habit and the reminders have switches of their own, which are older than the level.
        fileprivate var least: Level { switch self { case .meeting, .briefing: .important; case .routine: .more; default: .off } }
    }
    enum Verdict: String { case say, show, wait, no } // aloud; only on the screen; later; not at all
    struct Now { var isQuiet = false, isSilent = false, isPrivate = false, isInCall = false, isLocked = false, isRecent = false
        var isBlocked: Bool { isQuiet || isPrivate || isInCall || isLocked } // nothing is said aloud unasked
    }

    struct Remark: Identifiable {
        let id = UUID(), kind: Kind, text: String
        let aloud: String // without what is private
        let until: Date // then it is of no use any more
        let isPrivate: Bool // it holds something from the calendar, so it is never saved
        var entry: UUID? // in the conversation
        init(_ kind: Kind, _ text: String, aloud: String? = nil, until: Date = .distantFuture, isPrivate: Bool = false) { (self.kind, self.text, self.aloud, self.until, self.isPrivate) = (kind, text, aloud ?? text, until, isPrivate) }
    }

    // MARK: Deciding

    /// All of the rules. `isOff`: the user switched this kind off, or said "not now" today.
    static func verdict(_ kind: Kind, level: Level, isOff: Bool, _ now: Now) -> Verdict {
        let levels = Level.allCases
        if kind == .timer { return .say }
        if isOff && kind.canStop || levels.firstIndex(of: level)! < levels.firstIndex(of: kind.least)! { return .no }
        if now.isLocked || now.isPrivate && kind.isIdea { return .wait }
        let isBlocked = now.isQuiet || now.isInCall || now.isPrivate
        if kind.isIdea, isBlocked || now.isRecent { return kind == .meeting ? .show : .wait } // a meeting doesn't wait
        return isBlocked || now.isSilent ? .show : .say
    }
    static func verdict(_ kind: Kind, _ now: Now) -> Verdict { verdict(kind, level: Settings.proactive, isOff: isOff(kind), now) }

    static func isOff(_ kind: Kind, now: Date = Date()) -> Bool {
        if (Settings.store.dictionary(forKey: "notNow") as? [String: String])?[kind.rawValue] == day(now) { return true }
        return switch kind {
        case .reminder: !Settings.remindsDeadlines
        case .habit: !Settings.suggestsSkills
        case .briefing: !Settings.store.bool(forKey: "briefMorning")
        case .meeting, .routine: muted.contains(kind.rawValue)
        case .timer, .schedule, .trouble: false
        }
    }
    static func isMuted(_ kind: Kind) -> Bool { muted.contains(kind.rawValue) }
    private static var muted: [String] { Settings.store.stringArray(forKey: "mutedKinds") ?? [] }
    static func set(_ kind: Kind, isOn: Bool) {
        switch kind {
        case .reminder: Settings.store.set(isOn, forKey: "remindDeadlines")
        case .habit: Settings.store.set(isOn, forKey: "suggestSkills")
        case .briefing: Settings.store.set(isOn, forKey: "briefMorning")
        default: Settings.store.set(muted.filter { $0 != kind.rawValue } + (isOn ? [] : [kind.rawValue]), forKey: "mutedKinds")
        }
    }
    static func notNow(_ kind: Kind, now: Date = Date()) {
        let all = (Settings.store.dictionary(forKey: "notNow") as? [String: String] ?? [:]).filter { $0.value == day(now) }
        Settings.store.set(all.merging([kind.rawValue: day(now)]) { $1 }, forKey: "notNow")
    }
    /// It ends at four in the morning.
    static func day(_ now: Date) -> String { Usage.day(now - 4 * 3600) }

    static func why(_ kind: Kind) -> String {
        let reason = switch kind {
        case .timer: "Because you set that timer."
        case .schedule: "Because it belongs to a skill that starts by itself. You can switch it off under Skills."
        case .trouble: "Because something didn't work, and you should know."
        case .reminder: "Because “Remind me of dates” is on, and my memory has a date for this."
        case .habit: "Because you asked for the same thing three times, and “Suggest skills” is on."
        case .meeting: "Because it is in your calendar, and you let me speak up before an event."
        case .briefing: "Because you wanted a briefing when you first use me in a day."
        case .routine: "Because you started that skill at about the same time on three days, and you let me make suggestions."
        }
        return reason + (kind.canStop ? " Say “don't tell me that again” to switch it off, or “not now” for today." : "")
    }

    // MARK: What is going on

    static var last: (remark: Remark, entry: UUID?)?, saidAt: Date? // the last thing it said by itself, as long as nothing else was said; when it last had an idea of its own
    /// Checks put their own here, so that they never look at the real Mac.
    static var look: () -> Now = {
        let isLocked = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
        return Now(isQuiet: isQuiet(Date()), isSilent: Settings.silentMode, isPrivate: PrivateSession.isOn, isInCall: !recording().isEmpty, isLocked: isLocked, isRecent: saidAt.map { Date().timeIntervalSince($0) < 1800 } ?? false)
    }
    /// Other apps that use the microphone, such as a call. Siri waits for its name with it all the time.
    private static func recording() -> [AudioObjectID] {
        Quick.sounds { process, _, isRecording, pid in
            guard isRecording, pid != getpid() else { return false }
            var owner = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyBundleID, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var name: Unmanaged<CFString>?, size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard AudioObjectGetPropertyData(process, &owner, 0, nil, &size, &name) == noErr, let id = name?.takeRetainedValue() as String? else { return true }
            return !["com.apple.corespeech", "com.apple.siri", "com.apple.assistant"].contains { id.lowercased().hasPrefix($0) }
        }
    }
    private static var watched: [() -> Void] = []
    /// Calls back once when no other app uses the microphone any more. macOS reports that, so nothing asks again and again.
    static func whenCallEnds(_ done: @escaping () -> Void) {
        func leave() { watched.forEach { $0() }; watched = [] }
        leave()
        for (object, selector) in recording().map({ ($0, kAudioProcessPropertyIsRunningInput) }) + [(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList)] {
            var what = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            let heard: AudioObjectPropertyListenerBlock = { _, _ in if recording().isEmpty { leave(); done() } }
            if AudioObjectAddPropertyListenerBlock(object, &what, .main, heard) == noErr { watched.append { AudioObjectRemovePropertyListenerBlock(object, &what, .main, heard) } }
        }
    }

    static func minutes(_ time: String) -> Int? {
        guard let match = time.wholeMatch(of: #/([01]\d|2[0-3]):([0-5]\d)/#) else { return nil }
        return Int(match.1)! * 60 + Int(match.2)!
    }
    static func isQuiet(_ now: Date, from: String = Settings.quietFrom, to: String = Settings.quietTo) -> Bool {
        guard let from = minutes(from), let to = minutes(to) else { return false }
        let calendar = Skill.Schedule.calendar, at = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        return from <= to ? at >= from && at < to : at >= from || at < to
    }
    /// When to try again with what waits. An unlocked screen and the end of a call are reported.
    static func next(_ now: Date, held: [Remark]) -> Date? {
        guard !held.isEmpty else { return nil }
        let end = isQuiet(now) ? Skill.Schedule(time: Settings.quietTo).next(after: now, last: now) : nil
        return [end, saidAt.map { $0 + 1801 }].compactMap { $0 }.filter { $0 > now }.min()
    }
    /// Changes when the user chose something else that the next moment depends on.
    static var choices: String { "\(Settings.proactive) \(Settings.quietFrom) \(Settings.quietTo) \(wantsEvents)" }

    // MARK: Understanding

    /// "brief", "quiet" with two times, "quiet off", "quiet when" or "level" with one. After a remark also "why", "not now" and "stop", which mean nothing without one.
    static func wish(in text: String, isAfter: Bool = false) -> [String]? {
        let said = WakeWord.remainder(of: text).replacing(#/^((please|hey|ok|okay|and|so) )+|( please)+$/#, with: "").replacing(#/^(can|could|would|will) you (please )?/#, with: "")
        func fits(_ pattern: String) -> Bool { (try? Regex(pattern).wholeMatch(in: said)) != nil }
        if isAfter {
            if fits("why (?:do|did|are|were) you (?:tell|telling|say|saying|remind|reminding|show|showing)(?: me)?(?: of| about)? (?:this|that|it)|why (?:do|did|am) i (?:hear|hearing|see|seeing|get|getting) (?:this|that)") { return ["why"] }
            if fits("not now|not today|not right now|later|maybe later") { return ["not now"] }
            if fits("(?:don ?t|do not|never|stop) (?:tell|telling|remind|reminding|say|saying|show|showing)(?: me)?(?: of| about)? (?:this|that|it|these|those)(?: things)?(?: again| any ?more)?|no more of (?:this|that|these|those)") { return ["stop"] }
        }
        let brief = "(?:morning |daily )?briefing(?: for today| today)?"
        if fits("(?:good morning )?brief me(?: (?:on|about|for) (?:my day|the day|today))?|(?:give|read|tell|show) me (?:my|the|a|today) \(brief)|what(?: is)? (?:my|the|today) \(brief)|(?:my|today) \(brief)|(?:start|do|read) my \(brief)") { return ["brief"] }
        let mine = "(?:my |the |your )?quiet hours"
        if fits("(?:turn|switch) off \(mine)|(?:turn|switch) \(mine) off|(?:no more|stop|end|cancel|delete|remove) \(mine)") { return ["quiet off"] }
        if fits("when (?:are|do) (?:my|your) quiet hours(?: start| begin| end)?|what are (?:my|your) quiet hours|do (?:i|you) have quiet hours") { return ["quiet when"] }
        if fits("(?:turn|switch) on \(mine)|(?:turn|switch) \(mine) on") { return ["quiet", "22:00", "07:00"] }
        let time = "(?:(\\d{1,2})(?: (\\d\\d))?(?: ?(am|pm|a m|p m))?(?: o clock)?|(noon|midnight))", tail = "\(time) (?:to|until|till|and) \(time)(?: every (?:day|night))?"
        for pattern in ["(?:(?:set|change|make|start|use) )?\(mine) (?:are |to )?(?:from |between )?\(tail)", "be quiet (?:from|between) \(tail)"] {
            guard let found = (try? Regex(pattern).wholeMatch(in: said))?.output else { continue }
            let part = { (i: Int) in found[i].substring.map(String.init) }
            func clock(_ i: Int, isOther: Bool = false) -> String? {
                if let word = part(i + 3) { return word == "noon" ? "12:00" : "00:00" }
                guard var hour = part(i).flatMap({ Int($0) }), let minute = Int(part(i + 1) ?? "0"), hour < 24, minute < 60 else { return nil }
                if let half = part(i + 2)?.first {
                    guard (1...12).contains(hour) else { return nil }
                    hour = hour % 12 + (half == "p" ? 12 : 0)
                } else if isOther { hour = (hour + 12) % 24 }
                return String(format: "%02d:%02d", hour, minute)
            }
            // "From 10 to 7" is a night, "from 9 to 5 pm" a day.
            guard let start = clock(1).flatMap(minutes), let end = clock(5).flatMap(minutes) else { return nil }
            let isBare = part(3) == nil && part(4) == nil && part(1)?.hasPrefix("0") == false && part(7)?.first != "p" && part(8) != "noon", isTwelve = isBare && start / 60 == 12
            let isLunch = isTwelve && part(7) == nil && part(8) == nil && end < 300, isNight = isBare && (360..<720 ~= start && end <= start || isTwelve && !isLunch && end < 720)
            guard let from = clock(1, isOther: isNight), let to = clock(5, isOther: isLunch), from != to else { return nil }
            return ["quiet", from, to]
        }
        if fits("(?:don ?t|do not|never) (?:speak|talk|speak up|say anything|tell me anything) by yourself|only (?:speak|talk)(?: to me)? when (?:i ask|i ask you|asked)|(?:don ?t|do not) be proactive|stop being proactive") { return ["level", "off"] }
        if fits("be proactive") { return ["level", "important"] }
        return fits("be more proactive") ? ["level", "more"] : nil
    }

    /// Does what a wish says about a setting, and answers.
    static func reply(to wish: [String]) -> String? {
        switch wish[0] {
        case "quiet":
            Settings.store.set(wish[1], forKey: "quietFrom")
            Settings.store.set(wish[2], forKey: "quietTo")
            return "From \(wish[1]) to \(wish[2]) I won't speak by myself. Your timers still ring, and what can't wait comes as a line on the screen."
        case "quiet off":
            ["quietFrom", "quietTo"].forEach { Settings.store.set("", forKey: $0) }
            return "You have no quiet hours now."
        case "quiet when":
            return minutes(Settings.quietFrom) == nil || minutes(Settings.quietTo) == nil ? "You have no quiet hours. Say, for example: set quiet hours from 10 pm to 7 am." : "Your quiet hours are from \(Settings.quietFrom) to \(Settings.quietTo)."
        case "level":
            Settings.store.set(wish[1], forKey: "proactive")
            if wish[1] == "off" { return "All right. By myself I'll only tell you about timers, reminders and schedules that you set." }
            return (wish[1] == "more" ? "I'll tell you before an event, and suggest when a skill could start by itself." : "I'll tell you ten minutes before an event, and little else by myself.") + (Settings.readsCalendar ? "" : " For events, switch on “Read my calendar” in the settings, under AI.")
        default: return nil
        }
    }
}

/// Nothing here looks at the real calendar, microphone or screen.
func momentsCheck(_ file: String) throws {
    guard let all = (try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: file))) as? [String: Any])?["moments"] as? [String: Any], let wishes = all["wishes"] as? [[Any]], let after = all["after"] as? [[Any]],
          let none = all["none"] as? [String], let quiet = all["quiet"] as? [[String]], let verdicts = all["verdicts"] as? [[String]] else { preconditionFailure("tests/presence.json") }
    let form = DateFormatter(), real = (Moments.look, Moments.saidAt)
    form.dateFormat = "yyyy-MM-dd'T'HH:mm"
    defer { (Moments.look, Moments.saidAt) = real; UserDefaults.standard.removeVolatileDomain(forName: UserDefaults.argumentDomain) }
    Moments.look = { Moments.Now() }
    for one in wishes { precondition(Moments.wish(in: one[0] as! String) == one[1] as? [String], "\(one): \(String(describing: Moments.wish(in: one[0] as! String)))") }
    for one in after { precondition(Moments.wish(in: one[0] as! String, isAfter: true) == one[1] as? [String] && Moments.wish(in: one[0] as! String) == nil, "\(one)") }
    for text in none { precondition(Moments.wish(in: text, isAfter: true) == nil, "\(text): \(String(describing: Moments.wish(in: text, isAfter: true)))") }
    for one in quiet { precondition(Moments.isQuiet(form.date(from: one[2])!, from: one[0], to: one[1]) == (one[3] == "yes"), "\(one)") }
    for one in verdicts {
        let has = Set(one[2].split(separator: " ").map(String.init))
        let now = Moments.Now(isQuiet: has.contains("quiet"), isSilent: has.contains("silent"), isPrivate: has.contains("private"), isInCall: has.contains("call"), isLocked: has.contains("locked"), isRecent: has.contains("recent"))
        let verdict = Moments.verdict(.init(rawValue: one[0])!, level: .init(rawValue: one[1])!, isOff: has.contains("off"), now)
        precondition(verdict.rawValue == one[3], "\(one): \(verdict)")
    }
    let monday = form.date(from: "2027-01-04T23:00")!
    UserDefaults.standard.setVolatileDomain(["proactive": "important", "quietFrom": "22:00", "quietTo": "07:00", "remindDeadlines": true, "notNow": ["reminder": "2027-01-04"], "mutedKinds": ["meeting"]], forName: UserDefaults.argumentDomain)
    precondition(Moments.isOff(.reminder, now: monday) && Moments.isOff(.reminder, now: monday + 4 * 3600) && !Moments.isOff(.reminder, now: monday + 6 * 3600) && Moments.isOff(.meeting, now: monday)) // "not now" ends with the night
    precondition(Moments.next(monday, held: []) == nil && Moments.next(monday, held: [.init(.reminder, "x")]) == form.date(from: "2027-01-05T07:00"))
}
