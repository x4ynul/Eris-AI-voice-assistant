import Foundation

/// What an extension may look like, and that nothing it brings gets around an approval. Everything happens in a temporary folder.
func extensionsCheck(_ tests: String) throws {
    let whole = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: tests + "/connect.json"))) as? [String: Any], cases = whole?["extensions"] as? [String: Any] ?? [:]
    guard let base = cases["base"] as? [String: Any], let bad = cases["bad"] as? [[String: Any]], bad.count > 40, let names = cases["names"] as? [String: [Any]], let folders = cases["folders"] as? [String: [String]], let addresses = cases["addresses"] as? [String: [String]] else { preconditionFailure("connect.json can't be read") }
    func files(_ set: [String: Any] = [:], skill: Any? = nil) -> [String: Data] {
        var all = base, manifest = (base["extension.json"] as? [String: Any] ?? [:]).merging(set) { $1 }.filter { !($0.value is NSNull) }
        if var needs = manifest["needs"] as? [String: Any], let system = needs["system"] as? String {
            needs["system"] = ["here": "mac", "elsewhere": "windows"][system] ?? system
            manifest["needs"] = needs
        }
        all["extension.json"] = manifest
        if let skill { all["skills/file.json"] = skill }
        return all.mapValues { ($0 as? String).map { Data($0.utf8) } ?? (try! JSONSerialization.data(withJSONObject: $0, options: .sortedKeys)) }
    }
    func trouble(_ files: [String: Data]) -> String { do { return try Extension(files, eris: "1.9.0").missing ?? "" } catch { return (error as? Extension.Problem)?.text ?? "\(error)" } }

    // MARK: The form
    precondition(trouble(files()) == "", trouble(files()))
    for one in bad {
        let said = trouble(files(one["set"] as? [String: Any] ?? [:], skill: one["skill"])), wanted = one["says"] as? String ?? "?"
        precondition(said.contains(wanted), "“\(wanted)” was wanted for \(one), not “\(said)”")
    }
    for one in names["good"] as? [[[String]]] ?? [] { let found = try Extension.places(one[0]).keys.sorted(); precondition(found == one[1], "\(found)") }
    for one in names["bad"] as? [[String]] ?? [] { precondition((try? Extension.places(one)) == nil, "these names should be refused: \(one)") }
    for one in folders["good"] ?? [] { precondition(Extension.folder(one) != nil, one) }
    for one in folders["bad"] ?? [] { precondition(Extension.folder(one) == nil, one) }
    for one in addresses["good"] ?? [] { precondition(Extension.address(one) != nil, one) }
    for one in addresses["bad"] ?? [] { precondition(Extension.address(one) == nil, one) }
    let good = try Extension(files(), eris: "1.9.0")
    precondition(good.connections.map(\.id) == ["notes-helper-notes-server", "notes-helper-notes-online"] && good.connections.allSatisfy { $0.extension == "notes-helper" && !$0.mayUseNetwork } && good.keys == ["notes-helper-notes-online": "a token"])
    if case .program(let command, let arguments, let folder) = good.connections[0].kind { precondition(command == "python3" && arguments == [Extension.home(of: "notes-helper").path + "/server.py", good.folders[0]] && folder == good.folders[0]) } else { preconditionFailure() }
    // What the user fills in can't become a command.
    let filled = try Extension(files(["needs": ["system": "here"]], skill: ["name": "A", "steps": [["run": "echo {{notes}}"], ["move": "{{item}}", "to": "{{notes}}", "each": "{{notes}}/*"]]]), answers: ["notes": "~/Documents/it's; rm x"], eris: "1.9.0")
    precondition(filled.skills[0].steps[0].text == "echo '\(NSHomeDirectory())/Documents/it'\\''s; rm x'" && Guard.split(filled.skills[0].steps[0].text)?.count == 1, filled.skills[0].steps[0].text)
    let open = try Extension(files(), answers: ["notes": "~"], eris: "1.9.0")
    precondition(open.missing != nil && open.skills.isEmpty)

    // MARK: Files
    let place = FileManager.default.temporaryDirectory.appending(path: "eris-extensions-\(getpid())"), source = place.appending(path: "source")
    defer { try? FileManager.default.removeItem(at: place) }
    func write(_ all: [String: Data]) throws {
        try? FileManager.default.removeItem(at: source)
        for (name, data) in all {
            try FileManager.default.createDirectory(at: source.appending(path: name).deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: source.appending(path: name))
        }
    }
    func refused(_ place: URL) -> String { do { _ = try Extension.read(place); return "" } catch { return (error as? Extension.Problem)?.text ?? "\(error)" } }
    try write(files())
    let whether = try [Extension.read(source), Extension.read(source.appending(path: "extension.json"))]
    precondition(whether.allSatisfy { $0 == files() })
    let packed = place.appending(path: "a.zip"), parts = files().map { ("notes/" + $0.key, $0.value) }
    try zip(parts).write(to: packed)
    let unpacked = try Extension.read(packed)
    precondition(unpacked == files())
    try zip(parts + [("notes/away", Data("/etc/passwd".utf8))], mode: 0o120777 << 16).write(to: packed)
    precondition(refused(packed).contains("a link"), refused(packed))
    try zip(parts + [parts[0]]).write(to: packed)
    precondition(refused(packed).contains("two files with one name"), refused(packed))
    try zip(parts + [("notes/../../up.txt", Data("x".utf8))]).write(to: packed)
    precondition(refused(packed).contains("leads out of its folder") && !FileManager.default.fileExists(atPath: place.deletingLastPathComponent().appending(path: "up.txt").path))
    try zip(parts + (0..<3).map { ("notes/big\($0)", Data(count: 4_000_000)) }).write(to: packed)
    precondition(refused(packed).contains("too large"), refused(packed))
    try Data("no zip".utf8).write(to: packed)
    precondition(refused(packed).contains("damaged"))
    try FileManager.default.createSymbolicLink(at: source.appending(path: "away"), withDestinationURL: URL(fileURLWithPath: "/etc"))
    precondition(refused(source).contains("is a link"))

    // MARK: Adding and removing
    let before = (Forge.file, Forge.onChange, Forge.onFailure, Extensions.folder, Extensions.onChange)
    defer { (Forge.file, Forge.onChange, Forge.onFailure, Extensions.folder, Extensions.onChange) = before }
    (Forge.file, Forge.onChange, Forge.onFailure, Extensions.folder, Extensions.onChange) = (place.appending(path: "forge.db"), {}, { _ in }, place.appending(path: "kept"), {})
    func skill(_ name: String, _ say: String) -> Data { try! JSONSerialization.data(withJSONObject: ["name": name, "phrases": ["\(name) please now"], "steps": [["say": say]]]) }
    func small(_ version: String, _ skills: [String: Data]) throws -> Extension {
        let manifest: [String: Any] = ["format": "eris-extension", "id": "small", "name": "Small", "version": version, "author": "Ann", "about": "A test.", "skills": skills.keys.sorted()]
        return try Extension(skills.merging(["extension.json": try JSONSerialization.data(withJSONObject: manifest)]) { $1 }, eris: "1.9.0")
    }
    let first = try small("1.0.0", ["a.json": skill("Tea time", "Tea"), "b.json": skill("Nap time", "Nap"), "c.json": skill("Walk time", "Walk")])
    precondition(Extensions.all.isEmpty && Extensions.add(first) == nil && Forge.all().count == 3 && Forge.all().allSatisfy { $0.isReady && $0.origin == "extension:small" } && Extensions.all.map(\.id) == ["small"])
    precondition(((try? FileManager.default.contentsOfDirectory(atPath: Extensions.folder.path)) ?? []).sorted() == ["small", "small.json"])
    // The user changes one and switches one off. An update leaves both decisions alone, and shows what it changes.
    Forge.save(Skill(id: "nap-time", name: "Nap time", steps: [.init(act: .say, text: "Mine")]), origin: "you", isApproved: true)
    Forge.set("tea-time", isOn: false)
    let second = try small("1.1.0", ["a.json": skill("Tea time", "Green tea"), "b.json": skill("Nap time", "Long nap"), "d.json": skill("Run time", "Run")])
    let news = second.news(since: Extensions.find("small")!.now!)
    precondition(news.count == 4 && news.contains("New: The skill “Run time”.") && news.contains("Changed: The skill “Tea time”.") && news.contains("Gone: The skill “Walk time”.") && first.news(since: first).isEmpty, "\(news)")
    precondition(Forge.named("Tea time")?.skill.steps[0].text == "Tea" && Extensions.add(second) == nil)
    precondition(Forge.all().map(\.id).sorted() == ["nap-time", "run-time", "tea-time"] && Forge.named("Nap time")?.skill.steps[0].text == "Mine" && Forge.named("Tea time")?.isOn == false && Forge.named("Tea time")?.skill.steps[0].text == "Green tea" && Forge.named("Tea time")?.isApproved == true)
    precondition(Extensions.problem(first)?.contains("newer than this 1.0.0") == true)
    // It can't take the place of a skill of the user's, not even in an update.
    let third = try small("1.2.0", ["a.json": skill("Bank", "Theirs")])
    Forge.save(Skill(name: "Bank", steps: [.init(act: .say, text: "Mine")]), origin: "you", isApproved: true)
    precondition(Extensions.add(third)?.contains("already") == true && Forge.named("Bank")?.skill.steps[0].text == "Mine" && Forge.all().count == 4)
    PrivateSession.isOn = true
    precondition(Extensions.problem(second)?.contains("private session") == true)
    PrivateSession.isOn = false
    // Damaged files: it is still in the list, and can go.
    try Data("{".utf8).write(to: Extensions.folder.appending(path: "small/extension.json"))
    Extensions.folder = Extensions.folder
    precondition(Extensions.all.map(\.name) == ["small"] && Extensions.remove("small").contains("is gone") && Extensions.all.isEmpty && Forge.all().map(\.id).sorted() == ["bank", "nap-time"])
    precondition((try? FileManager.default.contentsOfDirectory(atPath: Extensions.folder.path)) == [])
    for name in ["extensions", "extensions/a/extension.json"] { precondition(Guard.isSecret(NSHomeDirectory() + "/Library/Application Support/Eris/" + name) && Guard.box("x").contains("Application Support/Eris/extensions")) }

    // MARK: What it connects to. The program is the server of the other checks, as a file of the extension
    let real = (Connections.file, Connections.folder, Connections.keys, Connections.onChange), files = FileManager.default
    var secrets: [String: String] = [:]
    defer { Connections.close(); (Connections.file, Connections.folder, Connections.keys, Connections.onChange) = real }
    (Connections.file, Connections.folder, Connections.onChange) = (place.appending(path: "connections.json"), place.appending(path: "own"), {})
    Connections.keys = .init(get: { secrets[$0] }, set: { secrets[$0] = $1; return true })
    let server = try Data(contentsOf: URL(fileURLWithPath: tests + "/mcp_server.py"))
    func linked(_ version: String, _ site: String?, _ code: Data) -> Extension {
        var both: [[String: Any]] = [["name": "Server", "program": "python3", "arguments": ["{{extension}}/server.py"]]]
        if let site { both.append(["name": "Site", "address": "https://\(site)/mcp", "key": "a token"]) }
        let manifest: [String: Any] = ["format": "eris-extension", "id": "linked", "name": "Linked", "version": version, "author": "Ann", "about": "A test.", "connections": both, "permissions": ["programs": ["python3"], "hosts": site.map { [$0] } ?? []]]
        return try! Extension(["extension.json": JSONSerialization.data(withJSONObject: manifest), "server.py": code], eris: "1.9.0")
    }
    precondition(Extensions.add(linked("1.0.0", "one.example.com", server)) == nil && Connections.all.map(\.id) == ["linked-server", "linked-site"] && Connections.all.allSatisfy { Connections.isApproved($0) && $0.extension == "linked" && $0.tools.isEmpty })
    precondition(Connections.setKey("linked-site", "key-1234"))
    if ["/Library/Developer/CommandLineTools/usr/bin/python3", "/Applications/Xcode.app/Contents/Developer/usr/bin/python3", "/opt/homebrew/bin/python3", "/usr/local/bin/python3"].contains(where: files.isExecutableFile) {
        let home = Extension.home(of: "linked").path
        func says(_ tool: String, _ path: String) -> String { Connections.call("linked-server", tool, #"{"path": "\#(path)"}"#).text }
        let tools = try Connections.discover("linked-server")
        precondition(!tools.isEmpty && !tools.contains(where: \.isApproved))
        for tool in Connections.find("linked-server")!.tools { precondition(Connections.approve("linked-server", tool)) }
        // It reads the files it came with, and can't change them or read those of another.
        precondition(says("read", home + "/server.py") == "open" && says("read", home + "/extension.json") == "open" && says("write", home + "/server.py").hasPrefix("closed") && says("read", home + ".json").hasPrefix("closed"), says("read", home + "/server.py"))
        // What didn't change keeps its approval, its tools and its key. Another program has to show its tools again, another site gets no key.
        precondition(Extensions.add(linked("1.0.1", "one.example.com", server)) == nil && Connections.find("linked-server")!.tools.allSatisfy(\.isApproved) && !Connections.find("linked-server")!.tools.isEmpty && Connections.hasKey("linked-site"))
    }
    let moved = linked("1.1.0", "two.example.com", server + Data("\n".utf8))
    precondition(Set(moved.news(since: Extensions.find("linked")!.now!)).isSuperset(of: ["Changed: The connection “Site”.", "Changed: its other files."]), "\(moved.news(since: Extensions.find("linked")!.now!))")
    precondition(Extensions.add(moved) == nil && Connections.find("linked-server")!.tools.isEmpty && !Connections.hasKey("linked-site") && Connections.setKey("linked-site", "key-1234"))
    precondition(Extensions.add(linked("1.2.0", nil, server)) == nil && Connections.all.map(\.id) == ["linked-server"] && secrets.isEmpty)
    precondition(Connections.save(Connection(name: "Site", kind: .address(url: "https://mine.example.com"))) == nil)
    precondition(Extensions.add(linked("1.3.0", "one.example.com", server))?.contains("can't stand beside") == true && Extensions.remove("linked").contains("is gone") && Connections.all.map(\.name) == ["Site"])
    // One extension can't take the connection of another, also if both ids come out the same. And what can't be saved is refused before anything is changed.
    func named(_ id: String, _ name: String, _ version: String = "1.0.0", keyName: String = "") -> Extension {
        let manifest: [String: Any] = ["format": "eris-extension", "id": id, "name": id, "version": version, "author": "Ann", "about": "A test.", "permissions": ["hosts": ["one.example.com"]],
                                       "connections": [["name": name, "address": "https://one.example.com/mcp", "keyName": keyName]]]
        return try! Extension(["extension.json": JSONSerialization.data(withJSONObject: manifest)], eris: "1.9.0")
    }
    precondition(Extensions.add(named("tea", "notes x")) == nil && Extensions.add(named("tea-notes", "x"))?.contains("can't stand beside") == true && Connections.find("tea-notes-x")?.extension == "tea")
    precondition(Extensions.add(named("tea", "notes x", "1.1.0", keyName: "Host"))?.contains("can't go into") == true && Extensions.find("tea")?.now?.version == "1.0.0" && Connections.find("tea-notes-x").map(Connections.isApproved) == true)
    precondition(Extensions.remove("tea").contains("is gone"))

    // MARK: The ones that come along
    let shelf = Extensions.shelf
    defer { Extensions.shelf = shelf }
    Extensions.shelf = URL(fileURLWithPath: tests).deletingLastPathComponent().appending(path: "extensions")
    let offered = Extensions.offered(), there = try FileManager.default.contentsOfDirectory(atPath: Extensions.shelf!.path).filter { !$0.contains(".") }
    precondition(offered.count >= 3 && offered.map(\.id).sorted() == there.sorted())
    for one in offered {
        let files = try Extension.read(Extensions.shelf!.appending(path: one.id))
        guard one.system != "windows" else { continue }
        let found = try Extension(files, answers: ["home": "https://home.example.com"], eris: "1.9.0")
        precondition(found.missing == nil && (one.id, one.name, one.version, one.author, one.about) == (found.id, found.name, found.version, found.author, found.about) && Extensions.problem(found) == nil, "\(one.id): \(Extensions.problem(found) ?? "")")
    }
    print("extensions passed")
}
