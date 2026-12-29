import Foundation

/// What Eris may say before an event, and the suggestion that a skill could start by itself. The same as windows/ahead.py.
extension Moments {
    static var wantsEvents: Bool { Settings.proactive != .off && !isMuted(.meeting) && closed == nil }

    private static let before = 600.0
    static func starting(_ events: [Event], _ now: Date) -> [Event] { events.filter { !$0.isAllDay && $0.from > now && $0.from <= now + before } }
    static func nextStart(_ events: [Event], _ now: Date) -> Date? { events.filter { !$0.isAllDay }.map { $0.from - before }.filter { $0 > now }.min() }
    /// Without "in ten minutes", because it may wait until the screen is unlocked.
    static func remark(_ event: Event) -> Remark {
        let place = flat(event.place)
        return Remark(.meeting, "\(named(event)) starts at \(clock(event.from)).\(place.isEmpty ? "" : place == "online" ? " It is online." : " \(place).")",
                      aloud: "Something in your calendar starts at \(clock(event.from)).", until: event.from, isPrivate: true)
    }

    /// From when a skill was started: at about the time of the last start, on three days within two weeks.
    static func routine(_ starts: [Date], _ now: Date) -> Skill.Schedule? {
        let calendar = Calendar.current
        func minute(_ date: Date) -> Int { calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date) }
        let near = starts.filter { $0 > now - 14 * 86400 && abs(minute($0) - minute(now)) <= 20 }
        guard Set(near.map(calendar.startOfDay)).count >= 3 else { return nil }
        let middle = min(Int((Double(near.map(minute).reduce(0, +)) / Double(near.count) / 5).rounded()) * 5, 1435)
        return Skill.Schedule(time: String(format: "%02d:%02d", middle / 60, middle % 60), days: near.contains { [1, 7].contains(calendar.component(.weekday, from: $0)) } ? [] : [1, 2, 3, 4, 5])
    }
    /// Nil if the sentence it suggests wouldn't work, for example because of the name.
    static func routine(_ skill: Skill, _ schedule: Skill.Schedule, among all: [Forge.Kept] = Forge.all()) -> String? {
        let sentence = "\(schedule.words), run \(skill.name)"
        guard case .learn(let new)? = Teach.wish(in: sentence, among: all), new.id == skill.id, new.schedule == schedule else { return nil }
        return "You've started “\(skill.name)” at about \(schedule.time) on three days. Say “\(sentence)”, and it starts by itself."
    }
}

func aheadCheck(_ file: String) throws {
    struct Meetings: Decodable { let events: [[String]], cases: [[String]] }
    struct File: Decodable { let meetings: Meetings }
    let data = try Data(contentsOf: URL(fileURLWithPath: file)), all = try JSONDecoder().decode(File.self, from: data).meetings, events = all.events.map(Moments.Event.init)
    for one in all.cases {
        let now = Moments.time(one[0]), said = Moments.starting(events, now).map { Moments.remark($0) }
        precondition(said.map(\.text) == (one[1].isEmpty ? [] : [one[1]]) && Moments.nextStart(events, now) == (one[2].isEmpty ? nil : Moments.time(one[2])), "\(one): \(said)")
        precondition(said.allSatisfy { $0.isPrivate && !$0.aloud.contains("Dentist") })
    }
    for one in (try JSONSerialization.jsonObject(with: data) as! [String: Any])["routines"] as! [[Any]] {
        let starts = (one[0] as! [String]).map(Moments.time), found = Moments.routine(starts, starts.last!)
        precondition((found.map { ($0.days.isEmpty ? "day " : "weekday ") + $0.time } ?? "") == one[1] as! String, "\(one): \(String(describing: found))")
    }
    let skill = Skill(id: "water", name: "Water the plants", steps: [.init(act: .say, text: "Water")])
    let kept = Forge.Kept(skill: skill, approved: skill.body, isOn: true, origin: "", changed: 0, fired: 0)
    precondition(Moments.routine(skill, .init(time: "08:00", days: [1, 2, 3, 4, 5]), among: [kept]) == "You've started “Water the plants” at about 08:00 on three days. Say “every weekday at 08:00, run Water the plants”, and it starts by itself.")
    precondition(Moments.routine(skill, .init(time: "08:00"), among: []) == nil)
}
