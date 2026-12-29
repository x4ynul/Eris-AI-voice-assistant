import AppKit
import EventKit

/// "Brief me", put together by rules from what the user lets Eris read. No AI is asked. The same as windows/briefing.py.
extension Moments {
    struct Event: Equatable { var title: String, from: Date, to: Date, isAllDay = false, place = "" }

    static func wantsBriefing(_ now: Date = Date()) -> Bool {
        Settings.proactive != .off && !isOff(.briefing, now: now) && !PrivateSession.isOn && Settings.store.string(forKey: "briefedOn") != day(now)
    }

    // MARK: Looking

    /// Why the calendar stays closed, or nil if it may be read.
    static var closed: String? {
        !Settings.readsCalendar ? "I don't look in your calendar, because that is switched off."
            : Excluded.name(ofApp: "Calendar", id: "com.apple.iCal") != nil ? "I don't look in your calendar, because it is on your list of excluded apps."
            : !Lookup.mayReadCalendar ? "macOS doesn't let me look in your calendar yet. You can allow it in the settings, under AI." : nil
    }
    /// Slow: call it off the main thread, and only if nothing is closed. Without what was cancelled or turned down.
    static func events(_ from: Date, _ to: Date, in store: EKEventStore = EKEventStore()) -> [Event] {
        store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: nil))
            .filter { $0.status != .canceled && $0.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } != true }
            .map { Event(title: $0.title ?? "", from: $0.startDate, to: $0.endDate, isAllDay: $0.isAllDay, place: $0.location ?? "") }
    }
    /// By itself it never opens Mail.
    static func gather(_ now: Date, isAsked: Bool, then done: @escaping ([Event]?, String, Int?) -> Void) {
        let closed = closed, today = Calendar.current.startOfDay(for: now)
        let countsMail = Settings.store.bool(forKey: "briefMail") && Settings.readsMail && Excluded.name(ofApp: "Mail", id: "com.apple.mail") == nil
            && (isAsked || !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.mail").isEmpty)
        DispatchQueue.global(qos: .userInitiated).async {
            let events = closed == nil ? events(today, Calendar.current.date(byAdding: .day, value: 1, to: today)!) : nil, mail = countsMail ? Lookup.unread() : nil
            DispatchQueue.main.async { done(events, closed ?? "", mail) }
        }
    }
    /// The skills that start later today.
    static func planned(_ now: Date) -> [String] {
        let end = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now))!
        return Forge.all().compactMap { one -> (at: Date, text: String)? in
            guard one.isReady, let schedule = one.skill.schedule, schedule.every == 0, let at = schedule.next(after: now, last: now), at < end else { return nil }
            return (at, "“\(one.skill.name)” at \(clock(at))")
        }.sorted { ($0.at, $0.text) < ($1.at, $1.text) }.map(\.text)
    }

    // MARK: Saying

    static func clock(_ date: Date) -> String { spoken(date, "HH:mm") }
    private static func spoken(_ date: Date, _ pattern: String) -> String {
        let form = DateFormatter()
        (form.locale, form.dateFormat) = (Locale(identifier: "en_GB"), pattern)
        return form.string(from: date)
    }
    /// Other people write invitations, so it is one short line, and an address isn't read out.
    static func flat(_ text: String) -> String {
        let text = Memory.shown(text).split(whereSeparator: \.isWhitespace).joined(separator: " ").replacing(#/[“”]/#, with: "'")
        return text.contains("://") ? "online" : text.count > 80 ? text.prefix(78) + "…" : text
    }
    static func named(_ event: Event) -> String { "“\(flat(event.title).isEmpty ? "Untitled" : flat(event.title))”" }

    /// `text` is all of it. `aloud` only counts, for when nobody asked and others may listen.
    static func briefing(_ now: Date, name: String, events: [Event]?, closed: String, due: String, planned: [String], mail: Int?, open: String) -> (text: String, aloud: String) {
        let today = Calendar.current.startOfDay(for: now), end = Calendar.current.date(byAdding: .day, value: 1, to: today)!, hour = Calendar.current.component(.hour, from: now)
        let hello = "Good \((4..<12).contains(hour) ? "morning" : (12..<18).contains(hour) ? "afternoon" : "evening")\(name.isEmpty ? "" : ", " + name)."
        func isWhole(_ one: Event) -> Bool { one.isAllDay || one.from <= today && one.to >= end }
        let left = (events ?? []).filter { $0.to > now && $0.from < end }.sorted { (isWhole($0) ? 0 : 1, $0.from, $0.title) < (isWhole($1) ? 0 : 1, $1.from, $1.title) }
        var lines = left.prefix(8).map { one in
            (isWhole(one) ? "all day" : one.from <= now ? "until \(clock(one.to))" : clock(one.from)) + " " + named(one) + (flat(one.place).isEmpty ? "" : ", " + flat(one.place))
        }
        if left.count > 8 { lines.append("and \(left.count - 8) more") }
        let emails = mail.map { ($0 >= 30 ? "at least " : "") + ($0 == 0 ? "no" : "\($0)") + " unread email" + ($0 == 1 ? "" : "s") }
        let text = [hello, "It's \(spoken(now, "EEEE, d MMMM")).", events == nil ? closed : left.isEmpty ? "Nothing more is in your calendar today." : "In your calendar: \(lines.joined(separator: "; ")).",
                    due, planned.isEmpty ? "" : "Planned for today: \(planned.prefix(5).joined(separator: ", ")).", emails.map { "You have \($0)." } ?? "", open]
        let counts = [left.isEmpty ? nil : "\(left.count) event\(left.count == 1 ? "" : "s") today", due.isEmpty ? nil : "something that is due soon",
                      planned.isEmpty ? nil : "\(planned.count) skill\(planned.count == 1 ? " that starts" : "s that start") later", mail == 0 ? nil : emails].compactMap { $0 }
        let list = counts.count < 2 ? counts.first ?? "" : counts.dropLast().joined(separator: ", ") + " and " + counts.last!
        return (text.filter { !$0.isEmpty }.joined(separator: " "), counts.isEmpty ? "\(hello) I know of nothing that is planned today." : "\(hello) You have \(list). Say “brief me” to hear all of it.")
    }
}

extension Moments.Event {
    /// As the shared cases write them.
    init(_ parts: [String]) {
        self.init(title: parts[0], from: Moments.time(parts[1]), to: Moments.time(parts[2]), isAllDay: !parts[3].isEmpty, place: parts[4])
    }
}
extension Moments {
    static func time(_ text: String) -> Date {
        let form = DateFormatter()
        (form.locale, form.dateFormat) = (Locale(identifier: "en_US_POSIX"), "yyyy-MM-dd'T'HH:mm")
        return form.date(from: text)!
    }
}

/// Made-up events only: nothing here opens the real calendar or Mail.
func briefingCheck(_ file: String) throws {
    struct Case: Decodable { let now, name: String, events: [[String]]?, due: String, planned: [String], mail: Int?, open, text, aloud: String }
    struct File: Decodable { let briefings: [Case] }
    for one in try JSONDecoder().decode(File.self, from: Data(contentsOf: URL(fileURLWithPath: file))).briefings {
        let said = Moments.briefing(Moments.time(one.now), name: one.name, events: one.events?.map(Moments.Event.init), closed: "I don't look in your calendar, because that is switched off.", due: one.due, planned: one.planned, mail: one.mail, open: one.open)
        precondition(said.text == one.text && said.aloud == one.aloud, "\(said)")
    }
    let now = Moments.time("2027-01-04T08:00")
    UserDefaults.standard.setVolatileDomain(["proactive": "important", "briefMorning": true, "briefedOn": "2027-01-03", "notNow": [String: String]()], forName: UserDefaults.argumentDomain)
    defer { UserDefaults.standard.removeVolatileDomain(forName: UserDefaults.argumentDomain) }
    precondition(Moments.wantsBriefing(now) && !Moments.wantsBriefing(now - 5 * 3600)) // the night still belongs to the day before
    UserDefaults.standard.setVolatileDomain(["proactive": "off", "briefMorning": true, "briefedOn": ""], forName: UserDefaults.argumentDomain)
    precondition(!Moments.wantsBriefing(now))
}
