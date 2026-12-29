import Foundation

/// What the user wants to find again: workspaces, decisions and bookmarks. One SQLite file that only the app opens.
/// Nothing gets here by itself: each one was asked for.
enum Chronos {
    enum Kind: String, CaseIterable, Codable {
        case workspace, decision, bookmark
        var most: Int { self == .workspace ? 50 : 500 }
    }
    struct Item: Identifiable, Equatable, Codable {
        var id = UUID().uuidString
        var kind: Kind
        var name: String // what the user calls it, or what was decided
        var body = "" // as the kind needs it
        var project = "" // the name of a project in the memory
        var at = Date().timeIntervalSince1970
    }

    static var file = URL.applicationSupportDirectory.appending(path: "Eris/chronos.db") { didSet { database = nil } }
    static var onChange: () -> Void = {}
    static var onFailure: (String) -> Void = { _ in }
    static let largest = 100_000 // letters in one body
    private static var database: Database?

    private static func open() throws -> Database {
        if let database { return database }
        let new = try Database(file)
        try new.run("create table if not exists items (id text primary key, kind text not null, name text not null, body text not null, project text not null, at real not null)")
        database = new
        return new
    }

    /// The latest first.
    static func all(_ kind: Kind? = nil) -> [Item] {
        guard FileManager.default.fileExists(atPath: file.path), let rows = try? open().run("select id, kind, name, body, project, at from items order by at desc") else { return [] }
        return rows.compactMap { row in
            guard let id = row[0] as? String, let found = (row[1] as? String).flatMap(Kind.init), kind == nil || found == kind, let name = row[2] as? String else { return nil }
            return Item(id: id, kind: found, name: name, body: row[3] as? String ?? "", project: row[4] as? String ?? "", at: row[5] as? Double ?? 0)
        }
    }

    /// Nil if it worked, or why not. One with the same id is replaced. When it is full nothing old is thrown away: the user decides.
    static func keep(_ item: Item) -> String? {
        if PrivateSession.isOn { return "This is a private session, so I can't keep that." }
        if item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "It needs a name." }
        if item.body.count > largest { return "That is too much to keep." }
        let same = all(item.kind)
        if same.count >= item.kind.most, !same.contains(where: { $0.id == item.id }) { return "I already keep \(item.kind.most) \(item.kind.rawValue)s. Delete one first." }
        return write { try $0.run("insert or replace into items values (?, ?, ?, ?, ?, ?)", item.id, item.kind.rawValue, item.name, item.body, item.project, item.at) } ? nil : "I couldn't save it."
    }
    @discardableResult static func delete(_ ids: [String]) -> Bool { write { for id in ids { try $0.run("delete from items where id = ?", id) } } }

    private static func write(_ work: (Database) throws -> Void) -> Bool {
        do {
            let database = try open()
            try database.together { try work(database) }
            onChange()
            return true
        } catch {
            Log.add("something to find again was not saved", error)
            onFailure(notSaved("that", error))
            return false
        }
    }
}

/// Gives the checks an empty place of their own: nothing here may reach the user's.
func withEmptyChronos(_ work: (URL) throws -> Void) rethrows {
    let place = URL.temporaryDirectory.appending(path: "eris-check-\(UUID().uuidString)"), real = (Chronos.file, Chronos.onChange, Chronos.onFailure)
    try? FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
    (Chronos.file, Chronos.onChange, Chronos.onFailure) = (place.appending(path: "chronos.db"), {}, { _ in })
    defer {
        (Chronos.file, Chronos.onChange, Chronos.onFailure) = real
        try? FileManager.default.removeItem(at: place)
    }
    try work(place)
}

func chronosCheck() {
    for name in ["activity.json", "conversations", "undo", "memory.db", "forge.db", "chronos.db"] { precondition(Guard.isSecret(NSHomeDirectory() + "/Library/Application Support/Eris/" + name) && Guard.box("x").contains("Application Support/Eris/" + name), name) }
    withEmptyChronos { _ in
        precondition(Chronos.all().isEmpty && Chronos.keep(.init(kind: .decision, name: " ")) != nil && Chronos.keep(.init(kind: .bookmark, name: "a", body: String(repeating: "x", count: Chronos.largest + 1))) != nil)
        var one = Chronos.Item(kind: .workspace, name: "Podcast", body: "{}", project: "Podcast", at: 1)
        precondition(Chronos.keep(one) == nil && Chronos.keep(.init(kind: .decision, name: "Blue", at: 2)) == nil && Chronos.all().map(\.name) == ["Blue", "Podcast"])
        one.name = "Studio"
        precondition(Chronos.keep(one) == nil && Chronos.all(.workspace) == [one])
        for i in 1..<Chronos.Kind.workspace.most { precondition(Chronos.keep(.init(kind: .workspace, name: "\(i)")) == nil) }
        precondition(Chronos.keep(.init(kind: .workspace, name: "more")) != nil && Chronos.keep(one) == nil) // full, but nothing was thrown away
        precondition(Chronos.delete([one.id]) && !Chronos.all().contains(one) && Chronos.keep(.init(kind: .workspace, name: "more")) == nil)
    }
}
