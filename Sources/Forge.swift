import AppKit
import CryptoKit

/// The skills, what they are doing right now, and the timers: one SQLite file that only the app opens.
/// A skill runs only as the user approved it: any other text, whoever wrote it, waits for a new approval.
enum Forge {
    struct Kept: Identifiable, Equatable {
        var skill: Skill
        var approved: String? // the text the user has said yes to
        var isOn = true
        var origin = "you" // or "ai", "imported"
        var changed = 0.0, fired = 0.0 // when it was started by itself last
        var id: String { skill.id }
        var isApproved: Bool { approved == skill.body }
        var isReady: Bool { isApproved && isOn }
    }

    static var file = URL.applicationSupportDirectory.appending(path: "Eris/forge.db") { didSet { (database, cache) = (nil, nil) } }
    static var onChange: () -> Void = {}
    static var onFailure: (String) -> Void = { _ in }
    private static var database: Database?
    private static var cache: [Kept]?

    static func open() throws -> Database {
        if let database { return database }
        let new = try Database(file)
        try new.together {
            try new.run("create table if not exists skills (id text primary key, body text not null, approved text, isOn real not null, origin text not null, changed real not null, fired real not null)")
            try new.run("create table if not exists versions (id text not null, at real not null, body text not null)")
            try new.run("create table if not exists runs (id text primary key, body text not null)")
            try new.run("create table if not exists timers (id text primary key, ends real not null, seconds real not null, name text not null)")
            try new.run("create table if not exists landed (id text not null, file text not null)")
            try new.run("create table if not exists wishes (key text not null, at real not null)")
        }
        database = new
        return new
    }

    /// Whether it worked. If not, the user hears why.
    @discardableResult static func write(_ what: String, _ work: (Database) throws -> Void) -> Bool {
        do {
            let database = try open()
            try database.together { try work(database) }
            return true
        } catch {
            Log.add("the skills were not saved", error)
            onFailure(notSaved(what, error))
            return false
        }
    }

    // MARK: Skills

    static func all() -> [Kept] {
        if let cache { return cache }
        guard FileManager.default.fileExists(atPath: file.path), let rows = try? open().run("select body, approved, isOn, origin, changed, fired from skills order by changed desc") else { return [] }
        let found = rows.compactMap { row -> Kept? in
            guard let body = row[0] as? String, let skill = try? Skill(Data(body.utf8), isKept: true) else { return nil }
            return Kept(skill: skill, approved: row[1] as? String, isOn: row[2] as? Double != 0, origin: row[3] as? String ?? "imported", changed: row[4] as? Double ?? 0, fired: row[5] as? Double ?? 0)
        }
        cache = found
        return found
    }
    static func named(_ name: String) -> Kept? {
        let id = Skill.id(for: name), said = WakeWord.words(name)
        return all().first { $0.id == id } ?? all().first { WakeWord.words($0.skill.name) == said }
    }

    /// Keeps the old version. `isApproved` only if the user has just seen all of it and said yes with their own hand.
    @discardableResult static func save(_ skill: Skill, origin: String, isApproved: Bool, replacing old: String? = nil) -> Bool {
        let now = Date().timeIntervalSince1970, before = all().first { $0.id == skill.id }, gone = old != skill.id ? all().first { $0.id == old } : nil
        let works = write("the skill") { database in
            for one in [before, gone].compactMap({ $0 }) where one.skill.body != skill.body {
                try database.run("insert into versions values (?, ?, ?)", skill.id, now, one.skill.body)
            }
            if let gone { // renamed: its history comes along
                try database.run("update versions set id = ? where id = ?", skill.id, gone.id)
                try database.run("delete from skills where id = ?", gone.id)
            }
            try database.run("delete from versions where id = ? and at not in (select at from versions where id = ? order by at desc limit 20)", skill.id, skill.id)
            try database.run("insert or replace into skills values (?, ?, ?, ?, ?, ?, ?)", skill.id, skill.body, isApproved ? skill.body : before?.approved, (before ?? gone)?.isOn == false ? 0.0 : 1.0, origin, now, now)
        }
        changed()
        return works
    }
    static func set(_ id: String, isOn: Bool) {
        write("the skill") { try $0.run("update skills set isOn = ?, fired = ? where id = ?", isOn ? 1.0 : 0.0, Date().timeIntervalSince1970, id) }
        changed()
    }
    /// Only for a hand on a button or the key.
    static func approve(_ id: String) {
        write("the skill") { try $0.run("update skills set approved = body, fired = ? where id = ?", Date().timeIntervalSince1970, id) }
        changed()
    }
    static func delete(_ id: String) {
        write("that the skill is gone") {
            try $0.run("delete from skills where id = ?", id)
            try $0.run("delete from versions where id = ?", id)
        }
        changed()
    }
    static func versions(of id: String) -> [(at: Date, skill: Skill)] {
        ((try? open().run("select at, body from versions where id = ? order by at desc", id)) ?? []).compactMap { row in
            guard let at = row[0] as? Double, let body = row[1] as? String, let skill = try? Skill(Data(body.utf8), isKept: true) else { return nil }
            return (Date(timeIntervalSince1970: at), skill)
        }
    }
    /// Noted before it starts, so that it can't start twice for the same time.
    static func fired(_ id: String, at: Date) -> Bool {
        let works = write("when the skill ran") { try $0.run("update skills set fired = ? where id = ?", at.timeIntervalSince1970, id) }
        cache = nil
        return works
    }
    private static func changed() { cache = nil; onChange() }

    // MARK: What a step may do

    static func knows(_ command: String) -> Bool { Silent.wanted(by: command) != nil || Quick.all(in: command) != nil }

    /// What the rules say about a command line. What was filled in could come from a page or a file, so then they are as strict as after reading one.
    static func verdict(_ command: String, isFilled: Bool) -> Guard.Verdict {
        Guard.verdict(Step(id: "1", tool: "Bash", input: ["command": command]), afterWeb: isFilled, afterFiles: isFilled, afterPrivate: false)
    }
    /// The approval of a skill covers what only changes ordinary files, and only word for word. The rest is asked each time, also what replaces a file: what it holds by then nobody has seen.
    static func covers(_ command: String, _ verdict: Guard.Verdict, isFilled: Bool) -> Bool {
        if case .ask(let concern) = verdict, concern.contains("replace") { return false }
        return !isFilled && Guard.level(Step(id: "1", tool: "Bash", input: ["command": command]), verdict).rawValue <= Level.files.rawValue
    }
    /// Where files go has to be known, and what is moved has to come from a folder the user has seen in the skill.
    static func coversFiles(_ step: Skill.Step, in skill: Skill) -> Bool {
        let from = Skill.placeholders(in: step.text), isListed = Skill.placeholders(in: step.each).allSatisfy { ["file", "files"].contains($0) } && (step.each.hasPrefix("~") || step.each.hasPrefix("/") || step.each.contains("{{"))
        return Skill.placeholders(in: step.to).isEmpty && from.allSatisfy { ["file", "files"].contains($0) || $0 == "item" && isListed }
    }

    /// In a few words, for the one who approves it.
    static func need(of step: Skill.Step, in skill: Skill) -> String? {
        switch step.act {
        case .run:
            let isFilled = !step.placeholders.isEmpty, command = fill(step.text, isCommand: true) { _ in "x" }, verdict = verdict(command, isFilled: isFilled)
            switch verdict {
            case .free: return nil
            case .boxed: return "in the box: no internet, writes only in Eris's own folder"
            case .ask(let concern): return covers(command, verdict, isFilled: isFilled) ? "allowed by approving this: \(concern)" : "asks you each time: \(concern)"
            }
        case .move, .copy: return coversFiles(step, in: skill) ? "allowed by approving this: \(step.act.rawValue) files, without replacing any" : "asks you each time: \(step.act.rawValue) files"
        case .ai: return "uses your AI; what it does is checked as always"
        case .use: return named(step.text)?.isReady == true ? nil : "that skill isn't approved yet"
        case .do, .say, .ask, .wait: return nil
        }
    }

    /// Puts the values in. In a command line each one is quoted, so it can't become a command.
    static func fill(_ text: String, isCommand: Bool = false, _ value: (String) -> String?) -> String {
        text.replacing(#/\{\{\s*([\w\-]+)\s*\}\}/#) { match in
            let value = value(String(match.1)) ?? ""
            return isCommand ? "'" + value.replacing("'", with: "'\\''") + "'" : value
        }
    }

    // MARK: Work in progress

    static func runs() -> [String] { FileManager.default.fileExists(atPath: file.path) ? ((try? open().run("select body from runs order by rowid")) ?? []).compactMap { $0[0] as? String } : [] }
    static func keep(run id: String, _ body: String) -> Bool { write("how far the skill got") { try $0.run("insert into runs values (?, ?) on conflict (id) do update set body = excluded.body", id, body) } }
    static func drop(run id: String) { write("that the skill is done") { try $0.run("delete from runs where id = ?", id) } }

    /// Files that a skill has yet to see.
    static func landed() -> [(id: String, file: String)] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return ((try? open().run("select id, file from landed order by rowid")) ?? []).compactMap { row in
            guard let id = row[0] as? String, let file = row[1] as? String else { return nil }
            return (id, file)
        }
    }
    static func keep(landed: [String: [String]]) -> Bool {
        write("which files are still to do") { database in
            try database.run("delete from landed")
            for (id, files) in landed { for file in files { try database.run("insert into landed values (?, ?)", id, file) } }
        }
    }

    // MARK: Asking for the same again

    /// Once, when the user started a skill at about the same time on three days within two weeks: when it could start by itself.
    static func routine(_ id: String, now: Date = Date()) -> Skill.Schedule? {
        let key = SHA256.hash(data: Data("routine \(id)".utf8)).map { String(format: "%02x", $0) }.joined(), time = now.timeIntervalSince1970
        guard !PrivateSession.isOn, let database = try? open() else { return nil }
        do {
            if try !database.run("select 1 from wishes where key = ? and at < 0", key).isEmpty { return nil } // offered before
            try database.run("insert into wishes values (?, ?)", key, time)
            let starts = try database.run("select at from wishes where key = ? and at > ?", key, time - 14 * 86400).compactMap { $0[0] as? Double }.map(Date.init(timeIntervalSince1970:))
            guard let found = Moments.routine(starts, now) else { return nil }
            try database.run("delete from wishes where key = ?", key)
            try database.run("insert into wishes values (?, -1)", key)
            return found
        } catch { return nil } // only an offer less
    }

    /// True once, when the same words came for the third time in two weeks. Only a fingerprint of them is kept.
    static func isHabit(_ request: String, now: Date = Date()) -> Bool {
        let said = WakeWord.remainder(of: request)
        guard Settings.suggestsSkills, !PrivateSession.isOn, said.split(separator: " ").count >= 3, !Tidy.isSensitive(request), !Tidy.wantsPrivate(request) else { return false }
        let key = SHA256.hash(data: Data(said.utf8)).map { String(format: "%02x", $0) }.joined(), time = now.timeIntervalSince1970
        guard let database = try? open() else { return false }
        do {
            try database.run("delete from wishes where at < ? and at > 0", time - 14 * 86400)
            if try !database.run("select 1 from wishes where key = ? and at < 0", key).isEmpty { return false } // offered before
            try database.run("insert into wishes values (?, ?)", key, time)
            guard let count = try database.run("select count(*) from wishes where key = ?", key).first?[0] as? Double, count >= 3 else { return false }
            try database.run("delete from wishes where key = ?", key)
            try database.run("insert into wishes values (?, -1)", key)
            return true
        } catch { return false } // only an offer less
    }
}
