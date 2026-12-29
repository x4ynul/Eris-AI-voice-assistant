import Foundation

/// One thing that a connection can do. All of it but `isApproved` and `print` is what the server says about itself, cleaned: information, never an instruction.
struct Tool: Codable, Equatable, Identifiable {
    var name: String, title = "", about = "", form = "{}" // the input it takes, as JSON schema
    var readsOnly = false // the server's own claim. It may choose the wording of a question, never remove one
    var isApproved = false // off until the user has seen it, and again when it changes
    var print = "" // of all that the server said about it, so that a change is noticed
    var isGrave = false // something in the whole description sounds like more than looking up, also after what is kept of it
    var id: String { name }
}

/// A server that speaks MCP: a program on this Mac or an address. Kept without its key.
struct Connection: Codable, Equatable, Identifiable {
    enum Kind: Codable, Equatable {
        case program(command: String, arguments: [String], folder: String) // the folder it may read and write besides its own, or empty
        case address(url: String)
    }
    var id = UUID().uuidString.lowercased()
    var name: String
    var kind: Kind
    var isOn = true
    var mayUseNetwork = false // of a program
    var keyName = "" // the variable in which a program gets its key, or the header for an address, where empty means the usual one
    var `extension` = "" // the id of the extension that brought it, or empty
    var tools: [Tool] = []
    fileprivate(set) var approval = "" // what the user approved, word for word: see `Connections.approve`
}

/// The connections of the user, usable from every thread. `discover` and `call` wait for a server, so they never belong on the main one.
enum Connections {
    struct Outcome: Equatable { var text: String, isError = false } // the text comes from outside: data, never an instruction
    struct Problem: Error, Equatable { let words: String } // a whole sentence for the user

    static var onChange: () -> Void = {} // on the main thread
    static var file = URL.applicationSupportDirectory.appending(path: "Eris/connections.json") { didSet { lock.withLock { kept = nil } } }
    static var folder = Guard.folder.appending(path: "connections") // each program has one of its own in it
    static let most = 20
    static var quiet = 300.0 // seconds without use until a program ends
    private static let lock = NSRecursiveLock()
    private static var kept: [Connection]?
    private static var isDamaged = false // then the file is left alone

    static var all: [Connection] {
        lock.withLock {
            if let kept { return kept }
            let data = try? Data(contentsOf: file), found = data.flatMap { try? JSONDecoder().decode([Connection].self, from: $0) }
            isDamaged = found == nil && FileManager.default.fileExists(atPath: file.path)
            if isDamaged { Log.add("the connections could not be read") }
            let good = (found ?? []).filter { problem(with: $0) == nil }.prefix(most)
            kept = Array(good)
            return kept!
        }
    }
    /// By its id or its name.
    static func find(_ text: String) -> Connection? { all.first { $0.id == text } ?? all.first { $0.name.lowercased() == text.lowercased() } }

    /// Nil if it worked, or why not, for the user. One with the same id is replaced. What the user approved stays only for what is still the same.
    static func save(_ connection: Connection) -> String? {
        if PrivateSession.isOn { return "This is a private session, so I can't keep that." }
        var new = connection
        new.name = Elements.clean(String(String.UnicodeScalarView(new.name.unicodeScalars.filter { $0 == " " || !Use.isHidden($0) })).precomposedStringWithCompatibilityMapping, 60)
        if case .address(let typed) = new.kind, let url = Service.address(typed, asTyped: true) { new.kind = .address(url: url.absoluteString) }
        if let problem = problem(with: new) { return problem }
        return lock.withLock {
            let before = all, old = before.first { $0.id == new.id }
            if before.contains(where: { $0.id != new.id && $0.name.lowercased() == new.name.lowercased() }) { return "You already have a connection called \(new.name)." }
            if old == nil, before.count >= most { return "I already have \(most) connections. Remove one first." }
            let isSame = old.map { print($0) == print(new) } ?? false
            new.approval = old?.approval ?? ""
            new.tools = new.tools.prefix(Mcp.mostTools).map { tool in
                var tool = tool
                tool.isApproved = tool.isApproved && isSame && old!.tools.contains { $0.isApproved && $0.print == tool.print && $0.name == tool.name }
                return tool
            }
            if let problem = write(before.filter { $0.id != new.id } + [new]) { return problem }
            if let old, place(of: old) != place(of: new) { _ = keys.set(place(of: old), nil) } // it belongs to the place it was entered for
            if !isSame || !new.isOn { close(new.id) }
            return nil
        }
    }

    /// With its key and its own folder. Returns whether that worked.
    @discardableResult static func remove(_ id: String) -> Bool {
        lock.withLock {
            guard let old = all.first(where: { $0.id == id }), write(all.filter { $0.id != id }) == nil else { return false }
            close(id)
            state[id] = nil
            if case .program = old.kind { try? FileManager.default.removeItem(at: own(id)) }
            return keys.set(place(of: old), nil)
        }
    }

    private static func write(_ new: [Connection]) -> String? {
        if isDamaged { return "I can't read my list of connections, so I leave it as it is." }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(new).write(to: file, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch {
            Log.add("the connections were not saved", error)
            return notSaved("the connection", error)
        }
        kept = new
        DispatchQueue.main.async { onChange() }
        return nil
    }

    // MARK: What the user sees and approves

    /// Why it can't be used, for the user, or nil.
    static func problem(with one: Connection) -> String? {
        func isPlain(_ text: String) -> Bool { !text.unicodeScalars.contains(where: Use.isHidden) }
        if one.id.wholeMatch(of: #/[A-Za-z0-9\-]{1,64}/#) == nil { return "This connection has no proper id." }
        if one.name.trimmingCharacters(in: .whitespaces).isEmpty { return "It needs a name." }
        // "Nоtion" with a Russian "о" would look like another one.
        if one.name.contains(#/[A-Za-z]/#), one.name.unicodeScalars.contains(where: { $0.properties.isAlphabetic && (0x370...0x58F ~= $0.value || 0x13A0...0x13FF ~= $0.value || 0x1C80...0x1C8F ~= $0.value || 0xA640...0xA69F ~= $0.value) }) { return "The name mixes letters of two alphabets that look the same. Type it again." }
        switch one.kind {
        case .address(let url):
            if Service.address(url, asTyped: true)?.absoluteString != url { return "I need an address that starts with https://, without a password or a question mark in it. Only on this Mac it may be http://localhost." }
            // A header that says where the message goes or how long it is would change the request itself.
            if !one.keyName.isEmpty, one.keyName.wholeMatch(of: #/[A-Za-z][A-Za-z0-9\-]{0,59}/#) == nil || one.keyName.lowercased().contains(#/^(?:host|content-.*|transfer-encoding|connection|accept|cookie|mcp-.*|proxy-.*)$/#) { return "A key can't go into “\(Elements.clean(one.keyName, 40))”." }
        case .program(let command, let arguments, let folder):
            let words = [command] + arguments
            if command.isEmpty || command.contains("/") && !command.hasPrefix("/") || !(words + [folder]).allSatisfy(isPlain) || arguments.count > 50 || words.joined().count > 4000 { return "I need the name of a program or its whole path, and what it is started with, on one line and without hidden signs." }
            // Every program on the Mac can see what another one was started with.
            if Redact.hide(" " + words.joined(separator: " ")) != " " + words.joined(separator: " ") { return "There seems to be a key or a password in the command, where other programs could see it. Enter it as the key instead." }
            if !folder.isEmpty, !folder.hasPrefix("/") || !Guard.isOrdinary(Guard.full(folder)) { return "I can't open that folder to a program. Choose one of your own, such as one in Documents." }
            if !one.keyName.isEmpty, one.keyName.wholeMatch(of: #/[A-Z_][A-Z0-9_]{0,59}/#) == nil || one.keyName.contains(#/^(?:PATH|HOME|TMPDIR|USER|SHELL|LANG|DYLD_.*|LD_.*|NODE_OPTIONS|PYTHON.*)$/#) { return "A key can't go into “\(Elements.clean(one.keyName, 40))”. The name of a variable looks like NOTION_TOKEN." }
        }
        return nil
    }

    /// The files it was started with. Not those in a folder it may write in: it could put a link there that leads elsewhere.
    private static func files(of one: Connection) -> [String] {
        guard case .program(_, let arguments, let folder) = one.kind else { return [] }
        let open = ([own(one.id).path] + (folder.isEmpty ? [] : [folder]) + (one.extension.isEmpty ? [] : [Extension.home(of: one.extension).path])).map { Guard.full($0).lowercased() + "/" }
        return arguments.filter { file in
            guard file.hasPrefix("/"), !Guard.isSecret(Guard.full(file)) else { return false }
            var way = "" // each step of it, because one in the middle can be the link
            return !file.split(separator: "/").contains { step in
                way += "/" + step
                return open.contains(where: (Guard.full(way).lowercased() + "/").hasPrefix)
            }
        }
    }
    /// Word for word what will run, and what it may do. The user sees this before `approve`.
    static func words(_ connection: Connection) -> String {
        switch connection.kind {
        case .address(let url): return "Sends what you ask for, and your key if you enter one, to:\n\(url)"
        case .program(let command, let arguments, let folder):
            func quoted(_ word: String) -> String { word.wholeMatch(of: #/[A-Za-z0-9_@%+=:,.\/\-]+/#) != nil ? word : "'" + word.replacing("'", with: "'\\''") + "'" }
            return "Runs this on your Mac:\n\(([command] + arguments).map(quoted).joined(separator: " "))\nIt can read and change \(folder.isEmpty ? "only a folder of its own" : "a folder of its own, and:\n\(folder)")\(folder.isEmpty ? "." : "")\n"
                + (files(of: connection).isEmpty ? "" : "It can also read:\n\(files(of: connection).joined(separator: "\n"))\n")
                + (connection.mayUseNetwork ? "It may use the internet." : "It can't use the internet.")
        }
    }
    /// All of what was approved, as a number.
    private static func print(_ connection: Connection) -> String {
        let parts = switch connection.kind {
        case .address(let url): ["address", url]
        case .program(let command, let arguments, let folder): ["program", folder, command] + arguments
        }
        return Mcp.print(of: (["\(connection.mayUseNetwork)", connection.keyName] + parts).joined(separator: "\0"))
    }
    static func isApproved(_ connection: Connection) -> Bool { connection.approval == print(connection) }
    /// `shown` is what the user saw. False if it is not what is kept.
    static func approve(_ shown: Connection) -> Bool {
        change(shown.id) { now in
            guard print(now) == print(shown) else { return false }
            now.approval = print(shown)
            return true
        }
    }
    /// Until the user approves it again. Returns whether that worked.
    static func withdraw(_ id: String) -> Bool { change(id) { $0.approval = ""; return true } }
    /// Switches one tool on or off. `shown` is what the user saw: false if it has changed since.
    static func approve(_ id: String, _ shown: Tool, _ isApproved: Bool = true) -> Bool {
        change(id) { now in
            guard let i = now.tools.firstIndex(where: { $0.name == shown.name && ($0.print == shown.print || !isApproved) }) else { return false }
            now.tools[i].isApproved = isApproved
            return true
        }
    }
    private static func change(_ id: String, _ work: (inout Connection) -> Bool) -> Bool {
        lock.withLock {
            var new = all
            guard let i = new.firstIndex(where: { $0.id == id }), work(&new[i]) else { return false }
            return new[i] == all[i] || write(new) == nil
        }
    }

    // MARK: The key, which only the user enters. It is in the login keychain; see `Vault`.

    struct Keys { var get: (String) -> String?, set: (String, String?) -> Bool }
    static var keys = Keys(get: { place in
        guard let (status, text) = try? Vault.run(["find-generic-password", "-a", place, "-s", service, "-w"]), status == 0 else { return nil }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }, set: { place, key in
        if let key { // not as an argument, which other programs can see
            _ = try? Vault.run(["-i"], input: "add-generic-password -U -a \"\(place)\" -s \(service) -l \"Eris connection\" -w \"\(key)\"\n")
        } else { _ = try? Vault.run(["delete-generic-password", "-a", place, "-s", service]) }
        guard let (status, kept) = try? Vault.run(["find-generic-password", "-a", place, "-s", service, "-w"]) else { return false }
        return key.map { status == 0 && kept.trimmingCharacters(in: .whitespacesAndNewlines) == $0 } ?? (status == 44)
    })
    private static let service = "app.eris.connections"
    /// Another address or another command never gets it.
    private static func place(of connection: Connection) -> String {
        switch connection.kind {
        case .address(let url):
            let parts = URLComponents(string: url)
            return "\(connection.id) \(parts?.scheme ?? "")://\(parts?.host ?? ""):\(parts?.port ?? 0)"
        case .program(let command, let arguments, _): return "\(connection.id) \(Mcp.print(of: ([command] + arguments).joined(separator: "\0")))"
        }
    }
    static func hasKey(_ id: String) -> Bool { find(id).flatMap { keys.get(place(of: $0)) } != nil }
    /// Nil removes it. Returns whether that worked. Only what the user typed. A program needs a `keyName` for it.
    static func setKey(_ id: String, _ key: String?) -> Bool {
        guard let connection = all.first(where: { $0.id == id }), key.map(Service.isKey) ?? true else { return false }
        if case .program = connection.kind, connection.keyName.isEmpty, key != nil { return false }
        close(id) // it starts again with the new one
        return keys.set(place(of: connection), key)
    }

    // MARK: Using them

    /// What is there of a connection while Eris runs.
    private final class State {
        let turn = NSLock() // one request at a time
        var client: Mcp?, key: String?, uses = 0, stops = 0, health = ""
    }
    private static var state: [String: State] = [:]

    /// Asks the server what it can do, and keeps that. New and changed tools are off.
    static func discover(_ id: String) throws -> [Tool] {
        try use(id) { client, _ in
            try keep(client.tools(), for: id)
            return all.first { $0.id == id }?.tools ?? []
        }
    }

    /// `input` is JSON. It doesn't ask the user: whoever calls this has done that.
    static func call(_ id: String, _ tool: String, _ input: String) -> Outcome {
        guard let name = all.first(where: { $0.id == id })?.name else { return Outcome(text: "There is no such connection.", isError: true) }
        func isOn() -> Bool { all.first { $0.id == id }?.tools.contains { $0.name == tool && $0.isApproved } ?? false }
        guard isOn() else { return Outcome(text: "“\(Elements.clean(tool, 80))” of \(name) is switched off.", isError: true) }
        guard input.utf8.count <= 100_000, let input = try? JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any] else { return Outcome(text: "The input has to be a JSON object, and not too long.", isError: true) }
        do {
            return try use(id) { client, key in
                if case .address? = find(id)?.kind { try keep(client.tools(), for: id) } // it has no way to say so between two requests
                guard isOn() else { throw Problem(words: "\(name) has changed what “\(tool)” does, so I switched it off. Look at it under Connections, and switch it on again if you want it.") }
                var outcome = try client.call(tool, input)
                if let key { outcome.text = outcome.text.replacing(key, with: Redact.mark) }
                return outcome
            }
        } catch { return Outcome(text: (error as? Problem)?.words ?? "That didn't work.", isError: true) }
    }

    /// Starts what is needed, and says in words what went wrong.
    private static func use<T>(_ id: String, _ work: (Mcp, String?) throws -> T) throws -> T {
        if PrivateSession.isOn { throw Problem(words: "This is a private session, so I don't use connections.") }
        let (state, before) = lock.withLock { () -> (State, Int) in
            let one = self.state[id] ?? State()
            self.state[id] = one
            return (one, one.stops)
        }
        guard state.turn.lock(before: Date() + Mcp.patience) else { throw Problem(words: "It is still busy with something else.") }
        defer { state.turn.unlock() }
        guard let connection = all.first(where: { $0.id == id }) else { throw Problem(words: "There is no such connection.") }
        let name = connection.name
        guard connection.isOn else { throw Problem(words: "\(name) is switched off.") }
        guard isApproved(connection) else { throw Problem(words: "You haven't allowed \(name) yet. Look at it under Connections.") }
        if let problem = problem(with: connection) { throw Problem(words: problem) } // the folder may lead elsewhere by now
        for isLast in [false, true] {
            do {
                if lock.withLock({ state.stops }) != before { throw Mcp.Trouble.stopped }
                let client = try state.client.flatMap { $0.inbox.isClosed ? nil : $0 } ?? start(connection, state, before)
                client.inbox.goOn()
                if lock.withLock({ state.stops }) != before { throw Mcp.Trouble.stopped }
                if client.hasNewTools { try keep(client.tools(), for: id) }
                if lock.withLock({ state.stops }) != before { throw Mcp.Trouble.stopped }
                let result = try work(client, state.key)
                lock.withLock { state.health = "" }
                rest(id, state)
                return result
            } catch let trouble as Mcp.Trouble {
                if trouble == .expired, !isLast { // it did nothing yet
                    close(id)
                    continue
                }
                let key = keys.get(place(of: connection))
                var words = words(for: trouble, name, isProgram: { if case .program = connection.kind { true } else { false } }(), hasKey: key != nil)
                if let key { words = words.replacing(key, with: Redact.mark) }
                if case .said = trouble { rest(id, state) } else if trouble == .stopped { rest(id, state) } else { // broken, so the next request starts anew
                    Log.add("a connection did not work")
                    close(id)
                    lock.withLock { state.health = words }
                }
                throw Problem(words: words)
            } catch let problem as Problem {
                lock.withLock { state.health = problem.words }
                throw problem
            }
        }
        throw Problem(words: "\(name) doesn't answer.")
    }

    private static func start(_ connection: Connection, _ state: State, _ before: Int) throws -> Mcp {
        let key = keys.get(place(of: connection)), wire: Mcp.Wire
        switch connection.kind {
        case .address(let url):
            guard let url = URL(string: url) else { throw Mcp.Trouble.unreachable }
            wire = Mcp.AddressWire(url, header: key.map { connection.keyName.isEmpty ? ("Authorization", "Bearer \($0)") : (connection.keyName, $0) })
        case .program(let command, let arguments, let folder):
            guard Guard.boxHolds else { throw Problem(words: "I only run programs in a box, and that doesn't hold on this version of macOS.") }
            let own = own(connection.id), paths = Provider.searchPath
            guard let program = command.hasPrefix("/") ? command : paths.split(separator: ":").map({ "\($0)/\(command)" }).first(where: FileManager.default.isExecutableFile),
                  FileManager.default.isExecutableFile(atPath: program) else { throw Problem(words: "I can't find the program “\(command)” for \(connection.name). Is it installed?") }
            try? FileManager.default.createDirectory(at: own.appending(path: "tmp"), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            // Not the variables of the app, which can hold other keys.
            var given = ["HOME": own.path, "TMPDIR": own.path + "/tmp", "PATH": (program as NSString).deletingLastPathComponent + ":" + paths, "LANG": "en_US.UTF-8"]
            // shortcut: programs of the same user can read these variables while it runs, and no box of macOS keeps them from it. Servers know no other way to get a key.
            if let key, !connection.keyName.isEmpty { given[connection.keyName] = key }
            let words = Guard.box([program] + arguments, folders: [own.path] + (folder.isEmpty ? [] : [folder]), files: [program] + files(of: connection), readOnly: connection.extension.isEmpty ? [] : [Extension.home(of: connection.extension).path], mayUseNetwork: connection.mayUseNetwork)
            wire = try Mcp.ProgramWire(words, environment: given, folder: folder.isEmpty ? own : URL(fileURLWithPath: folder))
        }
        let client = Mcp(wire, key: key)
        let isWanted = lock.withLock { () -> Bool in // it may have been removed, changed or stopped in the meantime
            guard state.stops == before, let now = all.first(where: { $0.id == connection.id }), now.isOn, print(now) == print(connection) else { return false }
            (state.client, state.key) = (client, key)
            return true
        }
        guard isWanted else { client.close(); throw Mcp.Trouble.stopped }
        do {
            try client.open()
            try keep(client.tools(), for: connection.id)
        } catch {
            close(connection.id, state)
            throw error
        }
        return client
    }
    private static func own(_ id: String) -> URL { folder.appending(path: id) }

    /// What the server offers now. A tool stays on only if nothing about it is new.
    private static func keep(_ tools: [Tool], for id: String) throws {
        _ = change(id) { now in
            let old = now.tools
            now.tools = tools.map { tool in
                var tool = tool
                tool.isApproved = old.contains { $0.isApproved && $0.name == tool.name && $0.print == tool.print }
                return tool
            }
            return true
        }
        guard all.first(where: { $0.id == id })?.tools.map(\.print) == tools.map(\.print) else { throw Problem(words: "I couldn't save what it can do.") } // or a changed tool would still be on
    }

    /// Ends it when nobody has used it for a while.
    private static func rest(_ id: String, _ state: State) {
        let uses = lock.withLock { state.uses += 1; return state.uses }
        DispatchQueue.global().asyncAfter(deadline: .now() + quiet) {
            guard state.turn.try() else { return } // in use, and then it rests again
            defer { state.turn.unlock() }
            if lock.withLock({ state.uses == uses }) { close(id, state) }
        }
    }

    private static func words(for trouble: Mcp.Trouble, _ name: String, isProgram: Bool, hasKey: Bool) -> String {
        switch trouble {
        case .late: "\(name) doesn't answer."
        case .stopped: "Stopped."
        case .gone: isProgram ? "\(name) doesn't run: its program ended." : "\(name) broke off in the middle of its answer."
        case .unreachable: "I can't reach \(name)."
        case .flood: "\(name) sent more than I can take, so I ended it."
        case .nonsense, .expired: "\(name) doesn't answer the way a connection should."
        case .needsKey: hasKey ? "\(name) didn't accept the key. If it needs a sign-in, I can't do that yet." : "\(name) needs a key, or a sign-in, which I can't do yet."
        case .moved: "\(name) sends me on to another address, and I don't follow. Enter the new address instead."
        case .version: "\(name) speaks a version of MCP that I don't know."
        case .status(let number): "\(name) answered with error \(number)."
        case .said(let text): "\(name) reported a problem\(text.isEmpty ? "." : ": \(text)")"
        }
    }

    /// Ends what is waiting for an answer, of one connection or, for the stop key, of all.
    static func stop(_ id: String? = nil) {
        lock.withLock {
            for (key, one) in state where id == nil || key == id {
                one.stops += 1
                one.client?.inbox.end(.stopped)
            }
        }
    }
    /// Ends every program and every connection. They start again when needed.
    static func close() { lock.withLock { Array(state.keys) }.forEach(close) }
    private static func close(_ id: String) { lock.withLock { state[id] }.map { close(id, $0) } }
    private static func close(_ id: String, _ state: State) {
        lock.withLock { () -> Mcp? in
            defer { (state.client, state.key) = (nil, nil) }
            return state.client
        }?.close()
    }
    static func isRunning(_ id: String) -> Bool { lock.withLock { state[id]?.client != nil } }
    /// How it went last, for the user: "Notion doesn't answer." Empty if all is well or nothing was tried.
    static func health(_ id: String) -> String { lock.withLock { state[id]?.health ?? "" } }
}
