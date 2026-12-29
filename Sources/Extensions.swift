import Foundation

/// The extensions that are installed, each in a folder of its own, and the ones that come along with Eris. What they bring lives where the user's own things do:
/// the skills in `Forge`, the connections in `Connections`, each marked with the extension it came from. The same as in windows/extensions.py.
enum Extensions {
    struct Kept: Identifiable { let id: String; var now: Extension?; var name: String { now?.name ?? id } } // nil if its files can't be read any more
    /// One that comes along with Eris and can be added without a download.
    struct Shelved: Identifiable { let id: String, name: String, version: String, author: String, about: String, system: String, reviewed: String }

    static var folder = URL.applicationSupportDirectory.appending(path: "Eris/extensions") { didSet { cache = nil } }
    static var shelf = Bundle.main.resourceURL?.appending(path: "extensions")
    static var onChange: () -> Void = {}
    private static var cache: [Kept]?
    private static var files: FileManager { .default }
    private static func answers(_ id: String) -> URL { folder.appending(path: id + ".json") }

    static var all: [Kept] {
        if let cache { return cache }
        let found = ((try? files.contentsOfDirectory(atPath: folder.path)) ?? []).sorted().filter { !$0.hasPrefix(".") && !$0.hasSuffix(".json") }.map { id in
            Kept(id: id, now: try? Extension(Extension.read(folder.appending(path: id)), answers: given(id), isKept: true))
        }
        cache = found
        return found
    }
    static func find(_ id: String) -> Kept? { all.first { $0.id == id } }
    /// What the user filled in last.
    static func given(_ id: String) -> [String: String] { (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: answers(id)))) ?? [:] }

    static func offered() -> [Shelved] {
        guard let shelf, let data = try? Data(contentsOf: shelf.appending(path: "index.json")), let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let list = json["extensions"] as? [[String: String]] else { return [] }
        return list.compactMap { one in
            guard let id = one["id"], let name = one["name"], let version = one["version"], let author = one["author"], let about = one["about"], let reviewed = one["reviewed"] else { return nil }
            return Shelved(id: id, name: name, version: version, author: author, about: about, system: one["system"] ?? "", reviewed: reviewed)
        }
    }

    // MARK: Adding

    /// Why it can't be added beside what is there, or nil.
    static func problem(_ new: Extension) -> String? {
        if PrivateSession.isOn { return "This is a private session, so I can't keep an extension." }
        if let missing = new.missing { return missing }
        let old = find(new.id)
        if let now = old?.now, Updates.isNewer(now.version, than: new.version) { return "You have version \(now.version), which is newer than this \(new.version). To go back, remove it first." }
        for skill in new.skills {
            // One that the user changed stays theirs.
            if old?.now?.skills.contains(where: { $0.id == skill.id }) != true, let mine = Forge.all().first(where: { $0.id == skill.id }), mine.origin != new.origin { return "You have a skill called “\(mine.skill.name)” already. Give it another name first." }
            if let clash = Teach.clash(skill) { return "“\(skill.name)” can't be added. \(clash)" }
        }
        for one in new.connections {
            if let mine = Connections.all.first(where: { $0.id == one.id ? $0.extension != new.id : $0.name.lowercased() == one.name.lowercased() }) { return "“\(one.name)” can't stand beside your connection “\(mine.name)”. Remove that one first." }
            if let wrong = Connections.problem(with: one) { return "The connection “\(one.name)” can't be added. \(wrong)" }
        }
        return nil
    }
    /// Skills of it that the user has changed since. They stay as they are.
    static func changed(_ id: String) -> [Skill] {
        (find(id)?.now?.skills ?? []).filter { skill in Forge.all().contains { $0.id == skill.id && $0.origin != Extension.origin(id) } }
    }

    /// Only for a hand on a button, after all of `words` was on the screen: this approves each skill and each connection, word for word. Nil if it worked.
    static func add(_ new: Extension) -> String? {
        if let problem = problem(new) { return problem }
        let old = find(new.id), kept = changed(new.id).map(\.id), place = Extension.home(of: new.id), draft = folder.appending(path: ".new-\(UUID().uuidString)"), aside = folder.appending(path: ".old-\(UUID().uuidString)")
        defer { [draft, aside].forEach { try? files.removeItem(at: $0) }; changed() }
        if old != nil { Connections.close() } // a program that runs would go on with its old files
        // The OK for the old files must never cover new ones, whatever goes wrong from here on.
        let approved = Connections.all.filter { $0.extension == new.id && Connections.isApproved($0) }
        guard approved.allSatisfy({ Connections.withdraw($0.id) }) else { return "I couldn't save the extension. Nothing was changed, but its connections may wait for your approval." }
        do {
            for (name, data) in new.files {
                let file = draft.appending(path: name)
                try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try data.write(to: file)
            }
            try JSONEncoder().encode(Dictionary(uniqueKeysWithValues: new.settings.map { ($0.name, $0.value) })).write(to: answers(new.id), options: .atomic)
            if old != nil { try files.moveItem(at: place, to: aside) }
            do { try files.moveItem(at: draft, to: place) } catch { if old != nil { try? files.moveItem(at: aside, to: place) }; throw error }
        } catch {
            Log.add("an extension was not saved", error)
            approved.forEach { _ = Connections.approve($0) }
            return notSaved("the extension", error)
        }
        for one in Forge.all() where one.origin == new.origin && !new.skills.contains(where: { $0.id == one.id }) { Forge.delete(one.id) }
        for one in Connections.all where one.extension == new.id && !new.connections.contains(where: { $0.id == one.id }) { Connections.remove(one.id) }
        var wrong: String?
        for skill in new.skills where !kept.contains(skill.id) {
            if let mine = Forge.all().first(where: { $0.id == skill.id }), mine.isApproved, mine.skill.body == skill.body { continue }
            if !Forge.save(skill, origin: new.origin, isApproved: true) { wrong = "The skill “\(skill.name)” could not be saved." }
        }
        for one in new.connections {
            var one = one
            if let mine = Connections.find(one.id) { (one.isOn, one.tools) = (mine.isOn, old?.now?.other == new.other ? mine.tools : []) } // another program may do something else under the same name
            if let why = Connections.save(one) { wrong = why } else if Connections.find(one.id).map({ Connections.words($0) == Connections.words(one) && Connections.approve($0) }) != true { // only what was on the screen
                wrong = "The connection “\(one.name)” still waits for your approval."
            }
        }
        guard let wrong else {
            Activity.add("Settings", old == nil ? "Added an extension" : "Updated an extension", "\(new.name) \(new.version)")
            return nil
        }
        if old == nil { _ = remove(new.id) }
        return wrong + (old == nil ? " So nothing was added." : " Add the extension again.")
    }

    /// With all it brought. Returns what to tell the user.
    static func remove(_ id: String) -> String {
        guard let one = find(id) else { return "" }
        let kept = changed(id)
        for one in Connections.all where one.extension == id { Connections.remove(one.id) }
        for one in Forge.all() where one.origin == Extension.origin(id) { Forge.delete(one.id) }
        defer { changed() }
        do { try files.removeItem(at: Extension.home(of: id)) } catch {
            Log.add("an extension was not removed", error)
            return "What “\(one.name)” brought is gone, but I couldn't delete its files: \(error.localizedDescription)"
        }
        try? files.removeItem(at: answers(id))
        Activity.add("Settings", "Removed an extension", one.name)
        return "“\(one.name)” is gone, with everything it brought." + (kept.isEmpty ? "" : " I kept \(kept.map { "“\($0.name)”" }.joined(separator: " and ")), because you changed it.")
    }
    private static func changed() { cache = nil; onChange() }
}
