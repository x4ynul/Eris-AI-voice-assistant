import Foundation

/// What Eris knows and how it should treat the user, as one file to take along. The same on the Mac and on Windows.
struct Portable: Codable {
    struct Identity: Codable { var assistantName: String?, userName: String?, silentPhrase: String?, pace: Double?, manner: String? }
    var format = "eris-memory"
    var version = 1
    var identity: Identity?
    var notes: [Note]

    struct Problem: Error { let text: String }
    /// One note that is damaged doesn't spoil the others.
    private struct Maybe: Decodable { let note: Note?; init(from decoder: Decoder) { note = try? Note(from: decoder) } }

    init(identity: Identity?, notes: [Note]) { (self.identity, self.notes) = (identity, notes) }
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        (format, version) = (try box.decode(String.self, forKey: .format), try box.decode(Int.self, forKey: .version))
        identity = try? box.decodeIfPresent(Identity.self, forKey: .identity)
        notes = ((try? box.decode([Maybe].self, forKey: .notes)) ?? []).compactMap(\.note)
    }

    /// Nothing in the file is encrypted, so private notes are only in it if the user wants that.
    static func pack(withPrivate: Bool) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let notes = Memory.all().filter { withPrivate || !$0.isPrivate }.map { note in var note = note; (note.key, note.past) = (nil, []); return note } // the past may hold what the user took out
        return try encoder.encode(Portable(identity: Identity(assistantName: Settings.assistantName, userName: Settings.userName, silentPhrase: Settings.store.string(forKey: "silentPhrase"), pace: Settings.pace, manner: Manner.now == .own ? nil : Manner.now.rawValue), notes: notes))
    }

    /// Anyone could have written the file, so everything in it is cut to size, and nothing counts as said by the user.
    static func unpack(_ data: Data) throws -> Portable {
        guard data.count < 20_000_000 else { throw Problem(text: "That file is too big.") }
        guard var found = try? JSONDecoder().decode(Portable.self, from: data), found.format == "eris-memory" else { throw Problem(text: "That isn't a memory file from Eris.") }
        guard found.version == 1 else { throw Problem(text: "That file is from a newer version of Eris. Update first.") }
        if found.notes.count > 5000 { throw Problem(text: "That file holds more than 5000 notes.") }
        found.notes = found.notes.compactMap { old in
            var note = old
            (note.key, note.name, note.project) = (nil, Memory.clean(Memory.shown(old.name)), Memory.clean(Memory.shown(old.project)))
            note.also = old.also.prefix(20).map { Memory.clean(Memory.shown($0)) }.filter { !$0.isEmpty }
            note.facts = String(Memory.shown(old.facts).prefix(20000)).trimmingCharacters(in: .whitespacesAndNewlines)
            if old.day == nil { note.date = nil }
            if let created = old.created, !(0...Date().timeIntervalSince1970).contains(created) { note.created = nil }
            note.sources = Source.allCases.filter { $0 == .imported || old.sources.contains($0) && $0.confidence == .unsure }
            note.past = [] // it begins here
            note.isPrivate = old.isPrivate || Tidy.isSensitive(([note.name, note.project] + note.also + [note.facts]).joined(separator: ". "))
            return note.name.isEmpty || note.facts.isEmpty ? nil : note
        }
        if let pace = found.identity?.pace, !(0.5...2).contains(pace) { found.identity?.pace = nil }
        return found
    }

    /// Adds the notes to what is known already. Returns how many could not be saved.
    func addNotes() -> Int { Memory.add(notes) }

    /// The identity as settings: what can be used of it.
    var settings: [String: Any] {
        var found: [String: Any] = [:]
        if let name = identity?.assistantName.map(Memory.shown).map(Memory.clean), !name.isEmpty { found["assistantName"] = name }
        if let name = identity?.userName.map(Memory.shown).map(Memory.clean), !name.isEmpty { found["userName"] = name }
        if let phrase = identity?.silentPhrase, Silent.allows(WakeWord.words(phrase)) { found["silentPhrase"] = phrase }
        if let pace = identity?.pace { found["pace"] = pace }
        if let manner = identity?.manner.flatMap(Manner.init), manner != .own { found["manner"] = manner.rawValue } // the user's own text stays out: anyone could have written the file
        return found
    }
    func applyIdentity() { for (key, value) in settings { Settings.store.set(value, forKey: key) } }
}
