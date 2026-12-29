import Foundation

/// Skills and connections that somebody made for others: a folder or a zip file with an extension.json. See docs/EXTENSIONS.md.
///
/// It can only ask. What it uses has to stand in its permissions, or it is refused; and whether something may happen is still decided by `Guard`,
/// by the approval of each skill and connection, and each time a tool is used. The same as in windows/extension.py.
struct Extension {
    typealias Problem = Skill.Problem
    /// Something only the user knows, such as where a folder is.
    struct Setting: Equatable { var name: String, question: String, isFolder: Bool, value: String }

    static let format = "eris-extension", manifest = "extension.json"
    static let mostFiles = 200, largest = 10_000_000 // bytes, packed and unpacked
    static let system = "mac"

    let files: [String: Data]
    let id: String, name: String, version: String, author: String, about: String
    private(set) var settings: [Setting] = []
    private(set) var missing: String? // what the user has to fill in first. Until then the rest is empty
    private(set) var programs: [String] = [], hosts: [String] = [], folders: [String] = []
    private(set) var other: [String: Data] = [:] // the files that no skill shows
    private(set) var skills: [Skill] = [], connections: [Connection] = [], keys: [String: String] = [:] // what kind of key a connection needs

    /// Where the files of an extension are kept. A program finds them there by {{extension}}.
    static func home(of id: String) -> URL { Extensions.folder.appending(path: id) }
    var origin: String { Self.origin(id) }
    static func origin(_ id: String) -> String { "extension:" + id } // of its skills, in `Forge`

    // MARK: The files

    /// A folder, its extension.json or a zip file, read into memory. Nothing is unpacked before all of it has been checked.
    static func read(_ place: URL) throws -> [String: Data] {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: place.path, isDirectory: &isFolder) else { throw Problem(text: "It isn't there.") }
        var room = largest
        if isFolder.boolValue || place.lastPathComponent == manifest {
            let root = (isFolder.boolValue ? place : place.deletingLastPathComponent()).path
            return try Self.places(names(in: root)).mapValues { name in
                let data = try content(of: root + "/" + name, room)
                room -= data.count
                return data
            }
        }
        do {
            let zip = try Reader.Zip(content(of: place.path, largest))
            if zip.isOdd { throw Problem(text: "It holds a link, or two files with one name.") }
            return try Self.places(zip.names).mapValues { name in
                let data = try zip.part(name)
                room -= data.count
                if room < 0 { throw isTooLarge }
                return data
            }
        } catch let trouble as Reader.Trouble { throw Problem(text: "I can't open it: \(trouble.text).") }
    }
    private static let isTooLarge = Problem(text: "It is too large: an extension can have \(mostFiles) files and \(largest / 1_000_000) MB."), leaves = "leads out of its folder"

    private static func names(in root: String, _ folder: String = "", _ depth: Int = 0) throws -> [String] {
        guard let all = try? FileManager.default.contentsOfDirectory(atPath: root + "/" + folder) else { throw Problem(text: "I'm not allowed to open its folder.") }
        var found: [String] = []
        for name in all.sorted() where !name.hasPrefix(".") {
            let kind = (try? FileManager.default.attributesOfItem(atPath: root + "/" + folder + name))?[.type] as? FileAttributeType
            guard kind == .typeDirectory || kind == .typeRegular else { throw Problem(text: "“\(folder + name)” is a link or something else that isn't a file.") }
            if kind == .typeDirectory { if depth < 8 { found += try names(in: root, folder + name + "/", depth + 1) } else { throw isTooLarge } } else { found.append(folder + name) }
            if found.count > mostFiles { throw isTooLarge }
        }
        return found
    }
    private static func content(of path: String, _ most: Int) throws -> Data {
        let handle = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK) // it may have become a link by now
        guard handle >= 0 else { throw Problem(text: "I'm not allowed to open “\((path as NSString).lastPathComponent)”.") }
        let file = FileHandle(fileDescriptor: handle, closeOnDealloc: true)
        var about = stat()
        guard fstat(handle, &about) == 0, about.st_mode & S_IFMT == S_IFREG, let data = try? file.read(upToCount: most + 1) ?? Data() else { throw Problem(text: "“\((path as NSString).lastPathComponent)” can't be read.") }
        if data.count > most { throw isTooLarge }
        return data
    }

    /// Which files count, by what they will be called. Whatever could land outside its folder, or on top of another file, is refused.
    static func places(_ names: [String]) throws -> [String: String] {
        var kept: [[String]] = []
        for name in names {
            var parts = name.components(separatedBy: "/")
            if parts.count > 1, parts.last == "" { parts.removeLast() }
            if name.contains(#/[\\:]/#) || parts.contains(where: { ["", ".", ".."].contains($0) }) { throw Problem(text: "“\(Memory.clean(name))” \(leaves).") }
            if name.hasSuffix("/") || parts[0] == "__MACOSX" || parts.contains(where: { $0.hasPrefix(".") }) { continue } // a folder, or what a Mac adds to a zip file
            guard parts.count <= 8, parts.allSatisfy(isName) else { throw Problem(text: "“\(Memory.clean(name))” isn't a good name for a file. Use letters without accents, digits, spaces and . _ -") }
            kept.append(parts)
        }
        if kept.count > mostFiles { throw isTooLarge }
        // A zip file often holds one folder with everything in it.
        var around = ""
        if !kept.contains([manifest]), let first = kept.first?[0], kept.allSatisfy({ $0[0] == first && $0.count > 1 }) { (around, kept) = (first + "/", kept.map { Array($0.dropFirst()) }) }
        guard kept.contains([manifest]) else { throw Problem(text: "There is no \(manifest) in it.") }
        var seen: [String: (name: String, isFile: Bool)] = [:], found: [String: String] = [:]
        for parts in kept {
            for end in 1...parts.count {
                let name = parts.prefix(end).joined(separator: "/"), isFile = end == parts.count
                if let other = seen[name.lowercased()], isFile || other.isFile || other.name != name { throw Problem(text: "“\(name)” and “\(other.name)” would be the same file on some computers.") }
                seen[name.lowercased()] = (name, isFile)
            }
            found[parts.joined(separator: "/")] = around + parts.joined(separator: "/")
        }
        return found
    }
    /// Good on every system. Windows has names of its own that mean devices.
    private static func isName(_ name: String) -> Bool {
        name.wholeMatch(of: #/[A-Za-z0-9_][A-Za-z0-9 _.+()\-]{0,79}/#) != nil && !name.hasSuffix(".") && !name.hasSuffix(" ") && name.wholeMatch(of: #/(?:con|prn|aux|nul|com\d|lpt\d) *(?:\..*)?/#.ignoresCase()) == nil
    }

    // MARK: Reading

    /// Strict, as with a skill: a word that isn't known could be a permission with a typing mistake.
    init(_ files: [String: Data], answers: [String: String] = [:], eris: String = Updates.version, isKept: Bool = false) throws {
        self.files = files
        guard let data = files[Self.manifest], data.count < 200_000, let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw Problem(text: "Its \(Self.manifest) can't be read.") }
        let whole = Skill.Box(json, "the extension")
        guard json["format"] as? String == Self.format else { throw Problem(text: "That isn't an extension for Eris.") }
        // First, because a newer Eris may know words that this one doesn't.
        let needs = try whole.box("needs"), least = try needs?.text("eris", 20) ?? "", only = try needs?.text("system", 10) ?? ""
        guard least.isEmpty || Self.isVersion(least) else { throw Problem(text: "“eris” in its needs has to look like 1.9.0.") }
        if !isKept {
            if eris != "0", Updates.isNewer(least, than: eris) { throw Problem(text: "It needs Eris \(least), and this is \(eris). Update Eris first.") }
            guard ["", "mac", "windows"].contains(only) else { throw Problem(text: "“system” in its needs is “mac” or “windows”. For both, leave it out.") }
            if !only.isEmpty, only != Self.system { throw Problem(text: only == "mac" ? "It is for the Mac, not for Windows." : "It is for Windows, not for the Mac.") }
        }
        try needs?.only(["eris", "system"])
        other = files.filter { $0.key != "extension.json" }
        try whole.only(["format", "id", "name", "version", "author", "about", "needs", "settings", "permissions", "skills", "connections"])
        func line(_ box: Skill.Box, _ key: String, _ most: Int, needed: Bool = false) throws -> String {
            let text = try box.text(key, most, needed: needed)
            if text.contains(where: \.isNewline) { throw Problem(text: "“\(key)” in \(box.name) has to be one line.") }
            return text
        }
        (id, name, version, author) = (try line(whole, "id", 40, needed: true), try line(whole, "name", 60, needed: true), try line(whole, "version", 20, needed: true), try line(whole, "author", 80, needed: true))
        about = try line(whole, "about", 400, needed: true)
        guard id.wholeMatch(of: #/[a-z0-9]+(?:-[a-z0-9]+)*/#) != nil, Self.isName(id) else { throw Problem(text: "Its id can have small letters, digits and single hyphens.") }
        guard Self.isVersion(version) else { throw Problem(text: "Its version has to look like 1.0.0.") }

        // What only the user knows.
        settings = try whole.boxes("settings", 5).map { box in
            try box.only(["name", "question", "kind", "value"])
            let name = try box.text("name", 30, needed: true), kind = try box.text("kind", 10, needed: true)
            guard name.wholeMatch(of: #/[A-Za-z]\w*/#) != nil, name.allSatisfy(\.isASCII), name != "extension", !Skill.taken.contains(name) else { throw Problem(text: "“\(name)” can't be the name of a setting.") }
            guard ["folder", "address"].contains(kind) else { throw Problem(text: "The kind of a setting is “folder” or “address”.") }
            return Setting(name: name, question: try line(box, "question", 200, needed: true), isFolder: kind == "folder", value: try answers[name] ?? line(box, "value", 400))
        }
        if Set(settings.map(\.name)).count != settings.count { throw Problem(text: "Two settings have the same name.") }
        var values: [String: String] = [:]
        for one in settings {
            guard let value = one.isFolder ? Self.folder(one.value) : Self.address(one.value)?.absoluteString else {
                missing = one.isFolder ? "Choose the folder first. It can't be your whole home folder or one with settings in it." : "Fill in the address first. It has to start with https://, unless it is on this Mac."
                return
            }
            values[one.name] = value
        }
        func fill(_ any: Any, isCommand: Bool = false, _ values: [String: String]) -> Any {
            if let text = any as? String { return text.replacing(#/\{\{\s*([\w\-]+)\s*\}\}/#) { hole in values[String(hole.1)] == nil ? String(hole.0) : Forge.fill(String(hole.0), isCommand: isCommand) { values[$0] } } }
            if let list = any as? [Any] { return list.map { fill($0, values) } }
            if let box = any as? [String: Any] { return Dictionary(uniqueKeysWithValues: box.map { ($0, fill($1, isCommand: $0 == "run", values)) }) }
            return any
        }

        // What it asks for.
        let box = Skill.Box(fill(json, values.merging(["extension": Self.home(of: id).path]) { $1 }) as? [String: Any] ?? [:], "the extension"), asked = try box.box("permissions")
        try asked?.only(["programs", "hosts", "folders"])
        programs = try asked?.texts("programs", 10, 1000) ?? []
        if let wrong = programs.first(where: { $0.wholeMatch(of: #/[A-Za-z0-9][A-Za-z0-9._+\-]{0,59}/#) == nil }) { throw Problem(text: "“\(wrong.prefix(100))” in its permissions isn't the name of a program. Programs that come along can't be started by themselves.") }
        hosts = try (asked?.texts("hosts", 10, 400) ?? []).map { one in
            let host = (one.contains("://") ? URL(string: one)?.host : one)?.lowercased() ?? ""
            guard host.wholeMatch(of: #/localhost|[a-z0-9\-]+(?:\.[a-z0-9\-]+)+/#) != nil else { throw Problem(text: "“\(one)” in its permissions isn't one site. Name each site in full, such as api.example.com.") }
            return host
        }
        folders = try (asked?.texts("folders", 10, 400) ?? []).map { one in
            guard let place = Self.folder(one) else { throw Problem(text: "“\(one)” in its permissions is too much, or private. Name the folder it needs, such as ~/Documents/Notes.") }
            return place
        }

        // What it brings, and whether that is all in there.
        var used = Set<String>()
        func use(_ what: String, _ of: [String], _ kind: String, _ who: String) throws {
            guard of.contains(what) else { throw Problem(text: "\(who) uses the \(kind) “\(what.prefix(100))”, which isn't in its permissions.") }
            used.insert(kind + what)
        }
        for path in try box.texts("skills", 20, 200) {
            other[path] = nil
            guard let data = files[path], data.count < 200_000, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Problem(text: "The skill “\(path)” isn't there, or can't be read.") }
            let skill: Skill
            do { skill = try Skill(fill(json, values) as? [String: Any] ?? [:], isKept: isKept) } catch let problem as Problem { throw Problem(text: "\(path): \(problem.text)") }
            if skill.name.contains(where: \.isNewline) { throw Problem(text: "\(path): the name has to be one line.") }
            if skills.contains(where: { $0.id == skill.id || !Set($0.phrases.map(WakeWord.words)).isDisjoint(with: skill.phrases.map(WakeWord.words)) }) { throw Problem(text: "Two of its skills have the same name or start with the same words.") }
            skills.append(skill)
        }
        for skill in skills {
            func inside(_ path: String) throws {
                if path.wholeMatch(of: #/\{\{\s*(?:item|file|files)\s*\}\}/#) != nil { return }
                let full = Guard.full(path), who = "The skill “\(skill.name)”"
                guard !path.contains(".."), Skill.placeholders(in: path).isEmpty, let folder = folders.first(where: { (full + "/").lowercased().hasPrefix($0.lowercased() + "/") }) else { throw Problem(text: "\(who) uses “\(path.prefix(100))”, which isn't in the folders of its permissions.") }
                used.insert("folder" + folder)
            }
            if let event = skill.event, event.kind == .file { try inside(event.place) }
            for step in skill.steps + skill.steps.flatMap(\.undo) {
                let who = "The skill “\(skill.name)”"
                switch step.act {
                case .run:
                    if only.isEmpty { throw Problem(text: "\(who) has a command line, which can't be the same on the Mac and on Windows. Name the “system” in its needs.") }
                    guard let parts = Guard.split(Forge.fill(step.text, isCommand: true) { _ in "x" }) else { throw Problem(text: "\(who) has a command line in which I can't tell what it starts. Keep it simple.") }
                    for part in parts { try use(part[0], programs, "program", who) }
                case .move, .copy: try inside(step.text); try inside(step.to)
                case .use: if !skills.contains(where: { WakeWord.words($0.name) == WakeWord.words(step.text) }) { throw Problem(text: "\(who) uses the skill “\(step.text)”, which doesn't come with it.") }
                default: break
                }
                if step.each.hasPrefix("~") || step.each.hasPrefix("/") { try inside(step.each) }
                for site in (step.text + " " + step.each).matches(of: #/https?:\/\/([^\/\s'"?#\\]*)/#.ignoresCase()) { try use(site.1.lowercased().replacing(#/:\d+$/#, with: ""), hosts, "site", who) }
                for folder in folders where step.text.contains(folder) { used.insert("folder" + folder) }
            }
        }
        for one in try box.boxes("connections", 5) {
            let name = try line(one, "name", 40, needed: true), who = "The connection “\(name)”", isProgram = one.has("program")
            guard isProgram != one.has("address") else { throw Problem(text: "\(who) needs a “program” or an “address”.") }
            try one.only(["name", "keyName", "key"] + (isProgram ? ["program", "arguments", "folder", "network"] : ["address"]))
            let id = String("\(id)-\(Skill.id(for: name))".prefix(64))
            guard id.wholeMatch(of: #/[a-z0-9\-]+/#) != nil else { throw Problem(text: "\(who) needs a name with plain letters and digits.") }
            var connection: Connection
            if isProgram {
                let program = try line(one, "program", 60, needed: true), arguments = try one.texts("arguments", 30, 1000), folder = try line(one, "folder", 400)
                try use(program, programs, "program", who)
                if arguments.contains(where: { $0.contains(where: \.isNewline) }) { throw Problem(text: "“arguments” in \(one.name) have to be one line each.") }
                let place = folder.isEmpty ? "" : Self.folder(folder) ?? folder
                if !place.isEmpty { try use(place, folders, "folder", who) }
                for path in arguments where path.hasPrefix("/") {
                    let full = Guard.full(path) + "/", home = Guard.full(Self.home(of: self.id).path) + "/"
                    if full.hasPrefix(home) { continue }
                    guard !path.contains(".."), let inside = folders.first(where: { full.lowercased().hasPrefix($0.lowercased() + "/") }) else { throw Problem(text: "\(who) uses “\(path.prefix(100))”, which isn't in the folders of its permissions.") }
                    used.insert("folder" + inside)
                }
                connection = Connection(id: id, name: name, kind: .program(command: program, arguments: arguments, folder: place))
                connection.mayUseNetwork = try one.flag("network")
            } else {
                let typed = try line(one, "address", 400, needed: true)
                guard let address = Self.address(typed) else { throw Problem(text: "\(who): “\(typed)” won't do. An address has to start with https://, unless it is on this computer.") }
                try use(address.host?.lowercased() ?? "", hosts, "site", who)
                connection = Connection(id: id, name: name, kind: .address(url: address.absoluteString))
            }
            connection.keyName = try line(one, "keyName", 60)
            guard connection.keyName.isEmpty || connection.keyName.wholeMatch(of: #/[A-Za-z][A-Za-z0-9_\-]*/#) != nil else { throw Problem(text: "“keyName” in \(one.name) isn't right.") }
            connection.extension = self.id
            let key = try line(one, "key", 200)
            if !key.isEmpty { keys[id] = key }
            if isProgram, !key.isEmpty, connection.keyName.isEmpty { throw Problem(text: "\(who) needs a “keyName”: the variable in which the program gets its key.") }
            if connections.contains(where: { $0.id == id }) { throw Problem(text: "Two of its connections have the same name.") }
            connections.append(connection)
        }
        if skills.isEmpty, connections.isEmpty { throw Problem(text: "It brings no skill and no connection.") }
        let asks = programs.map { ("program", $0) } + hosts.map { ("site", $0) } + folders.map { ("folder", $0) }
        if let (kind, what) = asks.first(where: { !used.contains($0 + $1) }) { throw Problem(text: "It asks for the \(kind) “\(what)”, but nothing in it uses that.") }
    }

    private static func isVersion(_ text: String) -> Bool { text.wholeMatch(of: #/[0-9]{1,5}(?:\.[0-9]{1,5}){1,2}/#) != nil }
    /// One of the user's own folders, as it is really called. Not one that holds nearly everything.
    static func folder(_ typed: String) -> String? {
        let typed = typed.trimmingCharacters(in: .whitespaces)
        guard typed.hasPrefix("~/") || typed.hasPrefix("/"), !typed.contains(".."), !typed.contains("{{") else { return nil }
        let place = Guard.full(typed)
        return Guard.isOrdinary(place) ? place : nil
    }
    /// Encrypted, unless it stays on this computer. No password in it, and nothing after a question mark.
    static func address(_ typed: String) -> URL? {
        var typed = typed.trimmingCharacters(in: .whitespaces)
        while typed.hasSuffix("/") { typed.removeLast() }
        guard typed.count <= 400, typed.wholeMatch(of: #/https?:\/\/[A-Za-z0-9.\-]+(?::[0-9]{1,5})?(?:\/[A-Za-z0-9._~\/\-]*)?/#) != nil, let url = URL(string: typed), let host = url.host?.lowercased() else { return nil }
        return url.scheme == "https" || Service.isHere(host) ? url : nil
    }

    // MARK: In plain words

    /// Everything it is and wants, piece by piece, so that an update can show what is new.
    var pieces: [(title: String, text: String)] {
        skills.map { skill in ("The skill “\(skill.name)”", skill.words.replacing(" [that skill isn't approved yet]", with: "")) }
            + connections.map { one in ("The connection “\(one.name)”", Connections.words(one) + (keys[one.id].map { "\nIt needs a key, which you enter yourself under its name: \($0)" } ?? "")) }
            + programs.map { ("It starts the program “\($0)”", "") } + hosts.map { ("It goes to the site \($0)", "") } + folders.map { ("It works in the folder \(($0 as NSString).abbreviatingWithTildeInPath)", "") }
    }
    /// All of it, for the user to approve.
    var words: String {
        pieces.map { $0.text.isEmpty ? $0.title + "." : $0.title + "\n" + $0.text + "\n" }.joined(separator: "\n")
            + (connections.isEmpty ? "" : "\nEvery tool of a connection stays off until you have seen it.")
    }
    /// What an update changes.
    func news(since old: Extension) -> [String] {
        let before = Dictionary(old.pieces.map { ($0.title, $0.text) }) { $1 }, now = Set(pieces.map(\.title))
        return pieces.compactMap { before[$0.title] == nil ? "New: \($0.title)." : before[$0.title] != $0.text ? "Changed: \($0.title)." : nil }
            + old.pieces.filter { !now.contains($0.title) }.map { "Gone: \($0.title)." }
            + (other == old.other ? [] : ["Changed: its other files."])
            + (author == old.author ? [] : ["It names another author: \(author) instead of \(old.author)."])
    }

    /// `Eris --check-extension <folder>`, for whoever makes one. Returns the exit code.
    static func check(_ path: String) -> Int32 {
        do {
            let files = try read(URL(fileURLWithPath: (path as NSString).standardizingPath)), first = try Extension(files)
            // For settings without a value of their own.
            let samples = Dictionary(uniqueKeysWithValues: first.settings.map { ($0.name, $0.isFolder ? folder($0.value) ?? "~/Documents/Example" : address($0.value)?.absoluteString ?? "https://example.com") })
            let one = try Extension(files, answers: samples)
            if let missing = one.missing { throw Problem(text: missing) }
            for connection in one.connections { if let wrong = Connections.problem(with: connection) { throw Problem(text: "The connection “\(connection.name)”: \(wrong)") } }
            print("\(one.name) \(one.version) by \(one.author)\n\(one.about)\n\n\(one.words)\n\nThis extension is fine: \(files.count) file\(files.count == 1 ? "" : "s").")
            return 0
        } catch {
            print("This extension won't do. \((error as? Problem)?.text ?? error.localizedDescription)")
            return 1
        }
    }
}
