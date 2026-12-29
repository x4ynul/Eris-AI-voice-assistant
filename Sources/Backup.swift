import AppKit
import CommonCrypto
import CryptoKit
import UniformTypeIdentifiers

/// Everything that makes this Eris, in one encrypted file: what `Portable` holds, with the private notes, and skills, workspaces, decisions, pronunciations and settings.
/// Not in it: keys, permissions, approvals, conversations and the activity. The same file as in windows/backup.py; both have to open tests/everything.erisbackup.
enum Backup {
    typealias Problem = Portable.Problem
    static let ending = "erisbackup", rounds = 600_000, shortest = 10
    private static let mark = Data("eris-backup 1".utf8)
    private struct Sealed: Codable { var format = "eris-backup", version = 1, rounds = Backup.rounds; var salt, sealed: Data }

    // MARK: The lock

    /// The same letters can be typed as different characters, depending on the computer.
    private static func plain(_ password: String) -> String { password.precomposedStringWithCanonicalMapping }
    static func problem(_ password: String, _ again: String) -> String? {
        plain(password).unicodeScalars.count < shortest ? "Use at least \(shortest) characters." : plain(password) != plain(again) ? "The two passwords aren't the same." : nil
    }
    private static func key(_ password: String, _ salt: Data, _ rounds: Int) throws -> SymmetricKey {
        var out = [UInt8](repeating: 0, count: 32)
        let text = plain(password)
        guard CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), text, text.utf8.count, [UInt8](salt), salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(rounds), &out, 32) == kCCSuccess else { throw Problem(text: "I couldn't make a key from the password.") }
        return SymmetricKey(data: out)
    }
    static func seal(_ data: Data, _ password: String) throws -> Data {
        let salt = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
        guard let sealed = try AES.GCM.seal(data, using: key(password, salt, rounds), authenticating: mark).combined else { throw Problem(text: "I couldn't encrypt it.") }
        return try JSONEncoder().encode(Sealed(salt: salt, sealed: sealed))
    }
    static func open(_ data: Data, _ password: String) throws -> Data {
        guard data.count < 30_000_000 else { throw Problem(text: "That file is too big.") }
        guard let found = try? JSONDecoder().decode(Sealed.self, from: data), found.format == "eris-backup" else { throw Problem(text: "That isn't a backup from Eris, or it is damaged. Nothing was changed.") }
        guard found.version == 1 else { throw Problem(text: "That file is from a newer version of Eris. Update first.") }
        guard (rounds...5_000_000).contains(found.rounds), found.salt.count == 16, let box = try? AES.GCM.SealedBox(combined: found.sealed),
              let inside = try? AES.GCM.open(box, using: key(password, found.salt, found.rounds), authenticating: mark) else { throw Problem(text: "That password doesn't open this file, or the file is damaged. Nothing was changed.") }
        return inside
    }

    // MARK: What is in it

    /// The settings that aren't bound to this computer, an account or a permission, and what they are called.
    static let settings = ["assistantName": "my name", "userName": "your name", "silentPhrase": "phrase for silent mode", "pace": "pace", "manner": "manner", "voiceName": "voice",
                           "keepListening": "keep talking", "endSilence": "end after silence", "pause": "wait after you speak", "hold": "how long to hold the key", "orbSize": "size of the orb", "orbColor": "colour of the orb",
                           "appearance": "appearance", "quietFrom": "start of quiet hours", "quietTo": "end of quiet hours", "remindDeadlines": "reminders of deadlines", "suggestSkills": "suggesting skills", "showChat": "chat", "liking": "how you like answers"]

    /// Nil if it can't be used. Those of the identity are looked at in `Portable`.
    static func good(_ key: String, _ value: Any) -> Any? {
        let isFlag = CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID(), text = value as? String
        switch key {
        case "keepListening", "remindDeadlines", "suggestSkills", "showChat": return isFlag ? value : nil
        case "endSilence", "pause", "hold", "orbSize":
            let range = key == "endSilence" ? 1.0...60 : key == "orbSize" ? 0.2...2 : 0.3...10
            return isFlag ? nil : (value as? Double).flatMap { range.contains($0) ? $0 : nil }
        case "liking": return (value as? [String]).map(Liking.known).flatMap { $0.isEmpty ? nil : $0 }
        case "orbColor": return text?.wholeMatch(of: #/([0-9A-Fa-f]{6})?/#) != nil ? text : nil
        case "appearance": return text.flatMap(Appearance.init) != nil ? text : nil
        case "quietFrom", "quietTo": return text.map { $0.isEmpty || Moments.minutes($0) != nil } == true ? text : nil
        case "voiceName": return text.map { (Voices.included + Voices.added()).contains($0) } == true ? text : nil
        default: return nil
        }
    }
    private static func current(_ key: String) -> Any? { key == "voiceName" ? Settings.voice : Settings.store.object(forKey: key) }

    static func pack() throws -> Data {
        guard var all = try JSONSerialization.jsonObject(with: Portable.pack(withPrivate: true)) as? [String: Any], !Memory.isFailing else { throw Problem(text: "I couldn't read your notes, so I made no backup.") }
        all["settings"] = settings.keys.reduce(into: [String: Any]()) { found, key in if let value = current(key).flatMap({ good(key, $0) }) { found[key] = value } }
        all["pronunciations"] = Pronunciation.all
        all["skills"] = Forge.all().map(\.skill.json)
        let home = FileManager.default.homeDirectoryForCurrentUser.path + "/"
        all["workspaces"] = Workspaces.all().compactMap { item -> [String: Any]? in
            guard let content = Workspaces.content(item) else { return nil }
            return ["name": item.name, "project": item.project, "at": item.at, "apps": content.apps.map { ["id": $0.id, "name": $0.name] },
                    "folders": (content.folders ?? []).map { $0.hasPrefix(home) ? "~/" + $0.dropFirst(home.count) : $0 }] // where windows were belongs to these screens
        }
        all["decisions"] = Chronos.all(.decision).map { ["name": $0.name, "project": $0.project, "at": $0.at] }
        let data = try JSONSerialization.data(withJSONObject: all, options: [.sortedKeys, .withoutEscapingSlashes])
        _ = try read(data) // better no backup than one that can't be restored
        return data
    }

    struct Found {
        var notes: Portable
        var skills: [Skill] = [], items: [Chronos.Item] = [], sounds: [String: String] = [:], settings: [String: Any] = [:]
        var left = 0 // what can't be used, or is here already
        var joined = 0 // of the notes: those that go into one that is there
        var isEmpty: Bool { notes.notes.isEmpty && skills.isEmpty && items.isEmpty && sounds.isEmpty }
        var words: String { Backup.words([notes.notes.count - joined, joined, skills.count, items.count { $0.kind == .workspace }, items.count { $0.kind == .decision }, sounds.count, left]) }
    }

    /// Only who knows the password could have written the file, but that may be someone else: everything in it is cut to size, like an import.
    static func read(_ data: Data) throws -> Found {
        var found = Found(notes: try Portable.unpack(data))
        guard let all = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Problem(text: "That file is damaged. Nothing was changed.") }
        func list(_ key: String, _ most: Int) throws -> [[String: Any]] {
            let list = all[key] as? [Any] ?? []
            if list.count > most { throw Problem(text: "That file holds more than \(most) \(key).") }
            let good = list.compactMap { $0 as? [String: Any] }
            found.left += list.count - good.count
            return good
        }
        func line(_ value: Any?, _ most: Int = 60) -> String { String(Memory.clean(Memory.shown(value as? String ?? "")).prefix(most)).trimmingCharacters(in: .whitespaces) }
        for one in try list("skills", 1000) { if let skill = try? Skill(one) { found.skills.append(skill) } else { found.left += 1 } }
        let now = Date().timeIntervalSince1970
        func item(_ kind: Chronos.Kind, _ one: [String: Any], _ most: Int) -> Chronos.Item {
            let at = one["at"] as? Double ?? now
            return Chronos.Item(kind: kind, name: line(one["name"], most), project: line(one["project"]), at: (0...now).contains(at) ? at : now)
        }
        for one in try list("workspaces", Chronos.Kind.workspace.most) {
            var new = item(.workspace, one, 60)
            let apps = (one["apps"] as? [[String: Any]] ?? []).prefix(100).map { Workspaces.App(id: line($0["id"], 200), name: line($0["name"])) }.filter { !$0.id.isEmpty && !$0.name.isEmpty }
            let folders = (one["folders"] as? [String] ?? []).prefix(100).filter { ($0.hasPrefix("/") || $0.hasPrefix("~/")) && $0.count < 1000 }.map(Guard.full).filter(Guard.isOrdinary)
            guard !new.name.isEmpty, !apps.isEmpty || !folders.isEmpty, let body = try? JSONEncoder().encode(Workspaces.Content(apps: apps, folders: folders.isEmpty ? nil : folders)) else { found.left += 1; continue }
            new.body = String(decoding: body, as: UTF8.self)
            found.items.append(new)
        }
        for one in try list("decisions", Chronos.Kind.decision.most) {
            let new = item(.decision, one, 1000)
            if new.name.isEmpty { found.left += 1 } else { found.items.append(new) }
        }
        for (word, sound) in all["pronunciations"] as? [String: Any] ?? [:] {
            let word = line(word, 41), sound = line(sound, 61)
            if Pronunciation.problem(word, sound) == nil, found.sounds.count < Pronunciation.most { found.sounds[word] = sound } else { found.left += 1 }
        }
        found.settings = (all["settings"] as? [String: Any] ?? [:]).reduce(into: found.notes.settings) { kept, one in if let value = good(one.key, one.value) { kept[one.key] = value } }
        return found
    }

    /// What of it isn't here yet. Nothing that is here gets replaced; settings are only those that differ, for the user to decide.
    static func news(_ found: Found) -> Found {
        var new = found, names = Set<String>()
        let there = Memory.finder(), skills = Set(Forge.all().map(\.id)), decided = Set(Chronos.all(.decision).map { WakeWord.words($0.name) })
        new.notes.notes = found.notes.notes.filter { note in
            guard let old = there(note.name) else { return true }
            if old.facts.contains(note.facts) { return false }
            new.joined += 1
            return true
        }
        new.skills = found.skills.filter { !skills.contains($0.id) && names.insert($0.id).inserted }
        names = []
        new.items = found.items.filter { item in
            (item.kind == .workspace ? Workspaces.problem(with: item.name) == nil : !decided.contains(WakeWord.words(item.name))) && names.insert("\(item.kind) \(WakeWord.words(item.name))").inserted
        }
        let known = Set(Pronunciation.all.keys.map { $0.lowercased() })
        new.sounds = found.sounds.filter { !known.contains($0.key.lowercased()) }
        new.left += found.notes.notes.count - new.notes.notes.count + found.skills.count - new.skills.count + found.items.count - new.items.count + found.sounds.count - new.sounds.count
        new.settings = found.settings.filter { key, value in (current(key) as? NSObject)?.isEqual(value) != true }
        return new
    }

    /// Notes, notes that go into others, skills, workspaces, decisions, pronunciations, and what is left out.
    static func words(_ counts: [Int]) -> String {
        let kinds = [("new note", "new notes"), ("note with more about something I know", "notes with more about something I know"), ("skill, not approved yet", "skills, not approved yet"), ("workspace", "workspaces"), ("decision", "decisions"), ("pronunciation", "pronunciations")]
        let lines = zip(counts, kinds).filter { $0.0 > 0 }.map { "• \($0.0) \($0.0 == 1 ? $0.1.0 : $0.1.1)" }, left = counts[6]
        return (lines.isEmpty ? "There is nothing new in it." : "This would be added:\n" + lines.joined(separator: "\n"))
            + (left > 0 ? "\n\nLeft out, because you have \(left == 1 ? "it" : "them") already or I can't use \(left == 1 ? "it" : "them") here: \(left)." : "")
    }

    /// Adds what `news` found. Returns how many could not be saved.
    static func add(_ new: Found, from file: String) -> Int {
        var lost = 0, changes: [Timeline.Change] = []
        Memory.change(for: "Restore \(file)", isPrivate: false) { lost = new.notes.addNotes() }
        for var skill in new.skills {
            if Teach.clash(skill) != nil { skill.phrases = [] }
            if !Forge.save(skill, origin: "imported", isApproved: false) { lost += 1 }
        }
        for item in new.items { if Chronos.keep(item) == nil { changes.append(.init(id: item.id, old: nil, now: item)) } else { lost += 1 } }
        if !changes.isEmpty {
            Activity.add("Restore \(file)", "Restored workspaces and decisions", "\(changes.count)", level: .files, undo: Undo(files: [], items: changes))
            NotificationCenter.default.post(name: Workspaces.changed, object: nil)
        }
        for (word, sound) in new.sounds where Pronunciation.add(word, as: sound) != nil { lost += 1 }
        if !new.skills.isEmpty { Activity.add("Restore \(file)", "Restored skills, not approved yet", new.skills.map(\.name).joined(separator: ", ")) }
        return lost
    }

    // MARK: Asking

    private static func tell(_ title: String, _ text: String) {
        let alert = NSAlert()
        (alert.messageText, alert.informativeText) = (title, text)
        alert.runModal()
    }
    private static func why(_ error: Error) -> String { (error as? Problem)?.text ?? error.localizedDescription }

    /// Nil if the user cancels. Typed twice for a new one.
    private static func password(_ title: String, _ text: String, _ action: String, isNew: Bool) -> String? {
        let fields = (isNew ? ["Password", "The same again"] : ["Password"]).map { name in
            let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
            field.placeholderString = name
            field.setAccessibilityLabel(name)
            return field
        }
        let room = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 32 * fields.count - 8))
        for (i, field) in fields.enumerated() { field.setFrameOrigin(NSPoint(x: 0, y: 32 * (fields.count - 1 - i))); room.addSubview(field) }
        if isNew { fields[0].nextKeyView = fields[1] }
        var wrong = ""
        while true {
            let alert = NSAlert()
            (alert.messageText, alert.informativeText, alert.accessoryView) = (title, wrong.isEmpty ? text : "\(wrong)\n\n\(text)", room)
            alert.addButton(withTitle: action)
            alert.addButton(withTitle: "Cancel")
            alert.window.initialFirstResponder = fields[0]
            guard alert.runModal() == .alertFirstButtonReturn else { return nil }
            guard isNew, let problem = problem(fields[0].stringValue, fields[1].stringValue) else { return fields[0].stringValue }
            wrong = problem
        }
    }

    static func save() {
        guard let password = password("Back up everything", "Choose a password of at least \(shortest) characters for the file. I don't keep it, and without it nobody can open the backup, not even you.", "Continue", isNew: true) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Eris \(Date().formatted(.iso8601.year().month().day())).\(ending)"
        panel.allowedContentTypes = [UTType(filenameExtension: ending) ?? .data]
        guard panel.runModal() == .OK, let file = panel.url else { return }
        do {
            try seal(pack(), password).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch { tell("I couldn't make the backup", why(error)) }
    }

    static func restore(then: () -> Void) {
        if PrivateSession.isOn { return tell("This is a private session", "I can't keep anything now. End it first, then restore.") }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: ending) ?? .data]
        guard panel.runModal() == .OK, let file = panel.url, let password = password("Restore a backup", "The password of “\(file.lastPathComponent)”. You see what is in it before anything changes.", "Open", isNew: false) else { return }
        do {
            let new = news(try read(open(Data(contentsOf: file), password)))
            let names = new.settings.keys.compactMap { settings[$0] }.sorted().joined(separator: ", ")
            if new.isEmpty, names.isEmpty { return tell("Everything in it is here already", "Nothing was changed.") }
            let alert = NSAlert(), box = NSButton(checkboxWithTitle: "Also replace settings that differ", target: nil, action: nil)
            alert.messageText = "Restore this backup?"
            alert.informativeText = new.words + (names.isEmpty ? "" : "\n\nSettings that differ: \(names).") + "\n\nNothing you have is replaced. Only do this with a backup of your own. Notes, workspaces and decisions can be undone under Activity; skills wait for your approval."
            alert.addButton(withTitle: "Restore")
            alert.addButton(withTitle: "Cancel")
            box.sizeToFit()
            if !names.isEmpty { alert.accessoryView = box }
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            let lost = add(new, from: file.lastPathComponent)
            if box.state == .on { for (key, value) in new.settings { Settings.store.set(value, forKey: key) } }
            then()
            if lost > 0 { tell("Not everything was restored", "I couldn't save \(lost) of the things in it.") }
        } catch { tell("I couldn't restore that", why(error)) }
    }
}

func backupCheck() {
    withEmptyMemory { _ in withEmptyForge { _ in withEmptyChronos { place in
        Memory.save(Note(name: "Party", facts: "Zebedee.", sources: [.user], kind: .event, date: "2027-03-01", isPrivate: true), replacing: false)
        Forge.save(Skill(name: "Movie time", phrases: ["movie time"], steps: [.init(act: .say, text: "Enjoy")]), origin: "ai", isApproved: true)
        precondition(Workspaces.keep(.init(kind: .workspace, name: "Podcast"), .init(apps: [.init(id: "com.apple.Notes", name: "Notes")], folders: [NSHomeDirectory() + "/Podcast"])) == nil)
        precondition(Chronos.keep(.init(kind: .decision, name: "Use blue")) == nil)
        let data = try! Backup.pack(), sealed = try! Backup.seal(data, "correct horse é")
        precondition(!String(decoding: data, as: UTF8.self).contains(NSHomeDirectory() + "/") && sealed.range(of: Data("Zebedee".utf8)) == nil && sealed != (try! Backup.seal(data, "correct horse é")))
        precondition(try! Backup.open(sealed, "correct horse e\u{301}") == data && (try? Backup.open(sealed, "correct horse e")) == nil)
        precondition(Backup.news(try! Backup.read(data)).isEmpty) // all of it is here
        let skill = Forge.all()[0], items = Chronos.all()
        Memory.forgetEverything(); Forge.delete(skill.id); Chronos.delete(items.map(\.id))
        var new = Backup.news(try! Backup.read(data))
        (new.sounds, new.settings) = ([:], [:]) // these would go into the user's own settings
        precondition(new.words == Backup.words([1, 0, 1, 1, 1, 0, new.left]) && Backup.add(new, from: "a") == 0)
        precondition(Memory.all().first?.isPrivate == true && Memory.all().first?.date == "2027-03-01" && Memory.all().first?.sources.contains(.user) == false)
        Memory.save(Note(name: "Gym", facts: "Mondays.", kind: .event, project: "Health", date: "2027-05-01"), replacing: false)
        precondition(Memory.add([Note(name: "Gym", facts: "Has a sauna.", kind: .project, project: "Old", date: "2020-01-01")]) == 0)
        let gym = Memory.all().first { $0.name == "Gym" } // a restore only adds
        precondition(gym?.date == "2027-05-01" && gym?.project == "Health" && gym?.kind == .event && gym?.facts.contains("sauna") == true)
        precondition(Forge.all().map(\.isApproved) == [false] && Workspaces.all().first.flatMap(Workspaces.content)?.folders == [NSHomeDirectory() + "/Podcast"])
        precondition(Timeline.takeBack(Chronos.all().map { .init(id: $0.id, old: nil, now: $0) }) == nil && Chronos.all().isEmpty)
    } } }
}

/// What both systems have to treat alike.
func backupCheck(_ folder: String) throws {
    struct Cases: Decodable { struct One: Decodable { let password: String, notes: [String], skills: [String], items: [String], sounds: [String], left: Int; }; struct Words: Decodable { let counts: [Int], text: String; init(from d: Decoder) throws { var list = try d.unkeyedContainer(); (counts, text) = (try list.decode([Int].self), try list.decode(String.self)) } }; struct All: Decodable { let one: One, passwords: [[String]], words: [Words] }; let backup: All }
    let url = URL(fileURLWithPath: folder), data = try Data(contentsOf: url.appending(path: "evolution.json")), cases = try JSONDecoder().decode(Cases.self, from: data).backup
    let file = try Data(contentsOf: url.appending(path: "everything.erisbackup")), one = cases.one, found = try Backup.read(Backup.open(file, one.password))
    precondition(found.notes.notes.map(\.name) == one.notes && found.skills.map(\.name) == one.skills && found.items.map(\.name) == one.items && found.sounds.keys.sorted() == one.sounds && found.left == one.left, "\(found)")
    for (i, byte) in file.enumerated() where i % 397 == 5 { var bad = file; bad[i] = byte ^ 1; precondition((try? Backup.open(bad, one.password)) == nil, "\(i)") }
    precondition((try? Backup.open(file.dropLast(9), one.password)) == nil && (try? Backup.open(Data("[]".utf8), one.password)) == nil)
    for one in cases.passwords { precondition((Backup.problem(one[0], one[1]) ?? "") == one[2], one[0]) }
    for one in cases.words { precondition(Backup.words(one.counts) == one.text, Backup.words(one.counts)) }
    let settings = ((try JSONSerialization.jsonObject(with: data) as! [String: Any])["backup"] as! [String: Any])["settings"] as! [[Any]]
    for one in settings { precondition((Backup.good(one[0] as! String, one[1]) != nil) == (one[2] as! Bool), "\(one)") }
}
