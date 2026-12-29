import AppKit

/// How much an action can do. The higher, the less a permission for it can cover.
enum Level: Int, Codable {
    case open, everyday, files, personal, serious

    var title: String {
        switch self {
        case .open: "public information"
        case .everyday: "everyday"
        case .files: "files"
        case .personal: "personal"
        case .serious: "serious"
        }
    }
}

/// Something the user allowed for longer than once: to change files in one folder, to open one site after reading files, to control one app after reading,
/// one command, word for word, to press and type in the windows of one app, or one tool of a connection that only looks something up. Nothing wider exists.
struct Grant: Codable, Equatable, Identifiable {
    enum Kind: String, Codable { case folder, site, app, command, window, tool }
    let kind: Kind
    let place: String // where the folder really is, the name of the site or app, the command, or what `Use.place` makes of a tool
    var since = Date()
    var until: Date? // nil if it stays until the user takes it back
    var isBrief = false // for this conversation. Never saved

    var id: String { "\(kind) \(place)" }
    var name: String { kind == .folder ? (place as NSString).lastPathComponent : kind == .tool ? Use.name(ofPlace: place) : place }
    var title: String {
        switch kind {
        case .site: "Open \(place) after reading your files"
        case .folder: "Change files in \((place as NSString).abbreviatingWithTildeInPath)"
        case .app: "Control \(place) after reading pages or files"
        case .command: "Run exactly: \(place)"
        case .window: "Press and type in \(place) when you ask for it"
        case .tool: Use.title(ofPlace: place)
        }
    }
    var end: String {
        if isBrief { return "until this conversation ends" }
        return until.map { "until \($0.formatted(.dateTime.weekday().hour().minute()))" } ?? "until you take it back"
    }
    /// shortcut: a clock set back to before it began ends it, one set back less makes it last longer. Use a clock that only runs forward if that ever matters.
    func isValid(_ now: Date = Date()) -> Bool { since <= now && until.map { now < $0 } ?? true }
}

enum Span: CaseIterable {
    case conversation, day, always
    var title: String { switch self { case .conversation: "This conversation"; case .day: "24 hours"; case .always: "Until I take it back" } }
}

enum Grants {
    static var file = URL.applicationSupportDirectory.appending(path: "Eris/permissions.json")
    static var onChange: () -> Void = {}
    private static var kept: [Grant] = load()
    static var all: [Grant] { kept.filter { $0.isValid() } }

    /// If the file is damaged, nothing is allowed.
    private static func load() -> [Grant] { (try? JSONDecoder().decode([Grant].self, from: Data(contentsOf: file)))?.filter { !$0.isBrief } ?? [] }
    static func reload() { kept = load() }

    /// `isForgotten` if the conversation that asks is over: what was allowed for the present one is not for it.
    private static func usable(_ kind: Grant.Kind, _ isForgotten: Bool) -> [Grant] { all.filter { $0.kind == kind && !($0.isBrief && isForgotten) } }
    static func sites(isForgotten: Bool = false) -> Set<String> { Set(usable(.site, isForgotten).map(\.place)) }
    static func allowsApp(_ name: String, isForgotten: Bool = false) -> Bool { usable(.app, isForgotten).contains { $0.place.lowercased() == name.lowercased() } }
    static func allowsWindow(_ app: String, isForgotten: Bool = false) -> Bool { usable(.window, isForgotten).contains { $0.place.lowercased() == app.lowercased() } }
    static func allowsCommand(_ command: String, isForgotten: Bool = false) -> Bool { usable(.command, isForgotten).contains { $0.place == command } }
    static func allowsTool(_ place: String, isForgotten: Bool = false) -> Bool { usable(.tool, isForgotten).contains { $0.place == place } }
    static func allowsFile(_ path: String, isForgotten: Bool = false) -> Bool {
        usable(.folder, isForgotten).contains { path.lowercased().hasPrefix($0.place.lowercased() + "/") }
    }

    static func add(_ grant: Grant, for span: Span) {
        let span = PrivateSession.isOn ? .conversation : span // the others are written down
        // A shorter one doesn't end a longer one.
        if let now = all.first(where: { $0.id == grant.id }), span == .conversation || span == .day && !now.isBrief && now.until == nil { return }
        var new = grant
        new.since = Date()
        (new.isBrief, new.until) = (span == .conversation, span == .day ? new.since.addingTimeInterval(24 * 3600) : nil)
        kept = all.filter { $0.id != new.id } + [new]
        save()
    }
    /// False if it is over for now, but could be back after a restart.
    @discardableResult
    static func takeBack(_ grant: Grant) -> Bool {
        kept = all.filter { $0.id != grant.id }
        return save()
    }
    static func endConversation() {
        guard kept.contains(where: \.isBrief) else { return }
        kept.removeAll(where: \.isBrief)
        onChange()
    }
    @discardableResult
    private static func save() -> Bool {
        defer { onChange() }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(kept.filter { !$0.isBrief }).write(to: file, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            return true
        } catch {
            Log.add("the permissions were not saved", error)
            // Better none after a restart than one that was taken back.
            return (try? FileManager.default.removeItem(at: file)) != nil || !FileManager.default.fileExists(atPath: file.path)
        }
    }

    /// Whether the user's own hand is behind the button that was just pressed. Apps and commands can press buttons too, and would allow themselves everything.
    /// Assistive apps are not told apart from those: for them there is the key.
    static var isByHand: Bool {
        guard let event = NSApp.currentEvent, [.leftMouseDown, .leftMouseUp, .keyDown].contains(event.type), ProcessInfo.processInfo.systemUptime - event.timestamp < 0.5 else { return false }
        return event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) == 0
    }
}
