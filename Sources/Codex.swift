import AppKit

/// The conversation with Codex, which runs ChatGPT and local models.
///
/// Codex starts without a place to work, so its own tools for commands and files fail. It gets the three in `tools` instead,
/// and those are carried out by the app, after `Guard` has decided. So there is no way around the app, only through it.
final class Codex {
    private let provider: Provider, model: String
    private var thread: String?

    init(_ provider: Provider, model: String) {
        self.provider = provider
        self.model = model.isEmpty && provider == .local ? Settings.localModel : model
    }

    /// Codex reads settings from the folder it starts in, and those can start programs. So not the workspace, where the AI may write.
    static let place = Guard.folder

    static let hello = line(["id": "hello", "method": "initialize", "params": ["clientInfo": ["name": "eris", "version": "1"], "capabilities": ["experimentalApi": true]] as [String: Any]])

    private static let tools: [[String: Any]] = [
        tool("Bash", "Runs a command with zsh, in ~/Eris/workspace, and returns its output. The timeout is in milliseconds: 120000 unless you set it, 600000 at most.",
             ["command": "string", "description": "string", "timeout": "integer"], needs: ["command"]),
        tool("Write", "Creates a file, or replaces one.", ["file_path": "string", "content": "string"], needs: ["file_path", "content"]),
        tool("Edit", "Replaces text that occurs exactly once in a file.", ["file_path": "string", "old_string": "string", "new_string": "string"], needs: ["file_path", "old_string", "new_string"]),
    ]
    private static func tool(_ name: String, _ description: String, _ inputs: [String: String], needs: [String]) -> [String: Any] {
        ["type": "function", "name": name, "description": description,
         "inputSchema": ["type": "object", "properties": inputs.mapValues { ["type": $0] }, "required": needs] as [String: Any]]
    }

    func request(_ message: String, picture: Data? = nil) -> Data {
        let image = picture.map { [["type": "image", "url": "data:image/jpeg;base64," + $0.base64EncodedString()]] } ?? []
        // An empty list of places here too, or this turn could get one back.
        return Self.line(["id": "turn", "method": "turn/start", "params": ["threadId": thread ?? "", "environments": [Any](), "input": image + [["type": "text", "text": message]]] as [String: Any]])
    }

    static func result(of id: String, _ text: String, worked: Bool) -> Data {
        line(["id": Int(id) ?? id, "result": ["success": worked, "contentItems": [["type": "inputText", "text": text]]] as [String: Any]])
    }
    private static func line(_ json: [String: Any]) -> Data { ((try? JSONSerialization.data(withJSONObject: json)) ?? Data()) + Data("\n".utf8) }

    /// What a line means, and what to write back.
    func receive(_ line: Data) -> (events: [BrainEvent], reply: Data?) {
        guard let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return ([], nil) }
        let details = json["params"] as? [String: Any] ?? [:]
        guard let method = json["method"] as? String else { return prepare(json) }
        if let id = json["id"] {
            // Codex's own questions, such as whether it may run a command itself, all get a no.
            guard method == "item/tool/call", let tool = details["tool"] as? String else {
                return ([], Self.line(["id": id, "error": ["code": -32601, "message": "The app does not allow this."] as [String: Any]]))
            }
            let input = details["arguments"] as? [String: Any] ?? [:]
            if tool == "Bash", (input["command"] as? String ?? "").isEmpty { return ([], Self.result(of: "\(id)", "Not run: give the command as text.", worked: false)) }
            return ([.tool(input["description"] as? String ?? (tool == "Bash" ? "Running a command" : "Editing files")),
                     .step(Step(id: "\(id)", tool: tool, input: input.compactMapValues { $0 as? String }, timeout: input["timeout"] as? Int, use: "\(id)"))], nil)
        }
        return (events(method, details), nil)
    }

    /// Reads which of the user's own tools Codex would load and which model is the usual one, then starts a conversation without those tools.
    private func prepare(_ json: [String: Any]) -> ([BrainEvent], Data?) {
        let id = json["id"] as? String
        guard let result = json["result"] as? [String: Any] else {
            let reason = (json["error"] as? [String: Any])?["message"] as? String ?? ""
            Diagnostics.add("Codex refused", "Codex: \(reason)")
            return (id == "turn" ? provider.failure(reason) : provider.failure(.outdated), nil)
        }
        switch id {
        case "hello": return ([], Self.line(["method": "initialized"]) + Self.line(["id": "config", "method": "config/read", "params": ["includeLayers": false, "cwd": Self.place.path] as [String: Any]]))
        case "config":
            guard let config = result["config"] as? [String: Any] else { return (provider.failure(.outdated), nil) }
            servers = Array((config["mcp_servers"] as? [String: Any] ?? [:]).keys)
            if model.isEmpty, provider == .custom { return (provider.failure(.noModel), nil) }
            return ([], model.isEmpty ? Self.line(["id": "models", "method": "model/list", "params": [String: Any]()]) : start(model))
        case "models":
            let usual = (result["data"] as? [[String: Any]])?.first { $0["isDefault"] as? Bool == true }?["model"] as? String
            return usual.map { ([], start($0)) } ?? (provider.failure(.outdated), nil)
        case "thread":
            // Only an answer that names no place to work proves that Codex has no hands of its own.
            guard let started = result["thread"] as? [String: Any], let id = started["id"] as? String, (started["environments"] as? [Any])?.isEmpty == true else { return (provider.failure(.outdated), nil) }
            thread = id
            return ([.ready], nil)
        default: return ([], nil)
        }
    }
    /// Some kinds come with details, as the only key of an object.
    private static func code(_ error: Any?) -> String? {
        let info = (error as? [String: Any])?["codexErrorInfo"]
        return info as? String ?? (info as? [String: Any])?.keys.first
    }
    private var servers: [String] = []
    private var retries = 0

    private func start(_ model: String) -> Data {
        let off = Dictionary(uniqueKeysWithValues: servers.map { ($0, ["enabled": false]) })
        // Not saved and never resumed: a resumed conversation gets a place to work back.
        return Self.line(["id": "thread", "method": "thread/start", "params": [
            "model": model, "cwd": Self.place.path, "ephemeral": true, "environments": [Any](), "dynamicTools": Self.tools,
            // In place of four pages about being a coding agent, sent with every request.
            "baseInstructions": "You are a voice assistant. Follow the developer's instructions.",
            "approvalPolicy": "untrusted", "sandbox": "read-only", "config": ["mcp_servers": off]] as [String: Any]])
    }

    private func events(_ method: String, _ details: [String: Any]) -> [BrainEvent] {
        let item = details["item"] as? [String: Any], isOwn = details["threadId"] as? String == thread // and not of a helper
        switch method {
        case "turn/started":
            retries = 0
            return isOwn ? thread.map { [.session($0)] } ?? [] : []
        case "item/agentMessage/delta": return isOwn ? (details["delta"] as? String).map { [.delta($0)] } ?? [] : []
        case "item/completed" where item?["type"] as? String == "agentMessage": return isOwn ? (item?["text"] as? String).map { [.text($0)] } ?? [] : []
        case "item/started":
            switch item?["type"] as? String {
            case "webSearch": return [.step(Step(id: "", tool: "WebSearch", input: ["query": item?["query"] as? String ?? ""])), .tool("Searching the web")]
            // It should have no way to do these. If it does, the lock has failed.
            case "commandExecution", "fileChange": return provider.failure(.unsafe)
            case "mcpToolCall" where item?["server"] as? String != "codex": return provider.failure(.unsafe)
            default: return []
            }
        case "thread/tokenUsage/updated":
            // New tokens only: what is read again from the cache hardly counts.
            let last = (details["tokenUsage"] as? [String: Any])?["last"] as? [String: Any]
            func count(_ key: String) -> Int { last?[key] as? Int ?? 0 }
            let new = max(0, count("inputTokens") - count("cachedInputTokens") + count("outputTokens"))
            return [.used(tokens: new, cost: provider == .custom ? Service.cost(read: count("inputTokens"), written: count("outputTokens")) : nil), .size(new: new, all: isOwn ? count("inputTokens") : 0, id: "")]
        case "error" where isOwn:
            let reason = (details["error"] as? [String: Any])?["message"] as? String ?? ""
            if let trouble = Trouble.sort(reason, code: Self.code(details["error"])), [.signedOut, .limit, .noModel].contains(trouble) { return provider.failure(trouble) } // it would retry for 20 seconds
            if Trouble.sort(reason, code: Self.code(details["error"])) == .unreachable { // it would wait for the network for ever
                retries += 1
                if retries > (provider.needsInternet ? 2 : 0) { return provider.failure(.unreachable) }
            }
            return details["willRetry"] as? Bool == true ? [.tool("Trouble connecting. Trying again…")] : []
        case "turn/completed" where isOwn:
            let turn = details["turn"] as? [String: Any], error = turn?["error"] as? [String: Any]
            if turn?["status"] as? String == "completed" { return [.done(error: nil)] }
            return provider.failure(error?["message"] as? String ?? "Something went wrong.", code: Self.code(error))
        default: return []
        }
    }
}

/// Carries out what the app has agreed to, for an AI that has no hands of its own.
enum Hands {
    private static let most = 30_000 // of output, in bytes

    /// Returns the running command, so that it can be stopped. `done` is called once, on any thread.
    static func act(_ step: Step, command: String?, done: @escaping (String, Bool) -> Void) -> Process? {
        if step.tool == "Bash" { return run(command ?? step.input["command"] ?? "", for: step.timeout, done: done) }
        DispatchQueue.global(qos: .userInitiated).async {
            do { done(try change(step), true) } catch { done(error.localizedDescription, false) }
        }
        return nil
    }

    private struct Problem: LocalizedError { let errorDescription: String? }

    static func change(_ step: Step) throws -> String {
        guard let path = step.input["file_path"], !path.isEmpty else { throw Problem(errorDescription: "Give a file_path.") }
        let file = URL(fileURLWithPath: Guard.full(path))
        switch step.tool {
        case "Write":
            guard let content = step.input["content"] else { throw Problem(errorDescription: "Give the content.") }
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(content.utf8).write(to: file, options: .atomic)
            return "Written."
        case "Edit":
            guard let old = step.input["old_string"], !old.isEmpty, let new = step.input["new_string"] else { throw Problem(errorDescription: "Give old_string and new_string.") }
            let text = try String(contentsOf: file, encoding: .utf8), count = text.ranges(of: old).count
            guard count == 1 else { throw Problem(errorDescription: "Nothing changed: old_string occurs \(count) times, not once.") }
            try Data(text.replacing(old, with: new).utf8).write(to: file, options: .atomic)
            return "Changed."
        default: throw Problem(errorDescription: "There is no tool called \(step.tool).")
        }
    }

    static func run(_ command: String, for timeout: Int?, done: @escaping (String, Bool) -> Void) -> Process? {
        let process = Process(), output = Pipe(), queue = DispatchQueue(label: "command")
        let limit = min(max(timeout ?? 120_000, 1000), 600_000)
        var head = Data(), tail = Data(), dropped = 0, isLate = false, isDone = false, hadMore = false
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-c", command]
        process.currentDirectoryURL = Guard.workspace
        process.environment = Provider.environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = output
        func finish() { // on the queue
            guard !isDone else { return }
            isDone = true
            let leftSome = hadMore || kill(-process.processIdentifier, SIGKILL) == 0
            var text = String(decoding: head, as: UTF8.self) + (dropped > 0 ? "\n[… \(dropped) bytes left out …]\n" : "") + String(decoding: tail, as: UTF8.self)
            if isLate { text += "\nStopped after \(limit / 1000) seconds." } else if process.terminationStatus != 0 { text += "\nExit code \(process.terminationStatus)" }
            if leftSome { text += "\nWhat it left running in the background was ended." }
            done(text.isEmpty ? "(No output)" : text, process.terminationStatus == 0 && !isLate)
        }
        process.terminationHandler = { process in
            queue.async { if kill(-process.processIdentifier, SIGKILL) == 0 { hadMore = true } } // what it left running; macOS gives each command a group of its own
            queue.asyncAfter(deadline: .now() + 2, execute: finish) // something that left the group can hold the output open
        }
        do { try process.run() } catch {
            done("The command could not start.", false)
            return nil
        }
        DispatchQueue.global(qos: .userInitiated).async {
            while case let chunk = output.fileHandleForReading.availableData, !chunk.isEmpty {
                queue.sync {
                    let room = max(0, most / 2 - head.count)
                    head += chunk.prefix(room)
                    tail += chunk.dropFirst(room)
                    let extra = max(0, tail.count - most / 2)
                    tail = Data(tail.dropFirst(extra))
                    dropped += extra
                }
            }
            process.waitUntilExit()
            queue.async(execute: finish)
        }
        queue.asyncAfter(deadline: .now() + .milliseconds(limit)) {
            guard !isDone, process.isRunning else { return }
            isLate = true
            end(process)
        }
        return process
    }

    /// Stops a program and everything it started, at once.
    static func end(_ process: Process) {
        guard process.isRunning else { return }
        var found = [process.processIdentifier], next = 0
        while next < found.count {
            var children = [pid_t](repeating: 0, count: 500)
            let count = Int(proc_listchildpids(found[next], &children, Int32(children.count * MemoryLayout<pid_t>.size)))
            found += children.prefix(max(0, count)).filter { $0 > 0 && !found.contains($0) }
            next += 1
        }
        // A command that was sent to the background may have lost its parent, but is still in the same group.
        let id = process.processIdentifier, leads = getpgid(id) == id
        Set(found.map { getpgid($0) }).subtracting([getpgrp(), getpgid(id), -1, 0]).forEach { kill(-$0, SIGKILL) }
        found.dropFirst().forEach { kill($0, SIGKILL) }
        process.terminate()
        let finish = DispatchWorkItem {
            if process.isRunning { kill(id, SIGKILL) }
            if leads { kill(-id, SIGKILL) }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.8) {
            finish.perform()
            DispatchQueue.main.async { ending.removeAll { $0.finish === finish } }
        }
        if Thread.isMainThread { ending.append((process, finish)) } // the others ran too long, and come from elsewhere
    }
    private static var ending: [(process: Process, finish: DispatchWorkItem)] = []
    /// Before the app quits: what doesn't stop by itself is ended now.
    static func finishEnding() {
        let limit = Date() + 0.8
        while Date() < limit, ending.contains(where: \.process.isRunning) { usleep(20000) }
        ending.forEach { $0.finish.perform() }
    }

    /// Ends commands that got away from the program that started them. macOS still knows that they came from this app.
    static func endStrays() {
        typealias Owner = @convention(c) (pid_t) -> pid_t
        // shortcut: not in Apple's documentation. Without it, a command that detached itself goes on.
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return }
        let owner = unsafeBitCast(symbol, to: Owner.self), me = getpid()
        guard owner(me) == me else { return } // started from a terminal, where everything belongs to that
        var ids = [pid_t](repeating: 0, count: 20000), parents: [pid_t: pid_t] = [:]
        let count = Int(proc_listallpids(&ids, Int32(ids.count * MemoryLayout<pid_t>.size)))
        for id in ids.prefix(max(0, count)) where id > 1 && id != me && owner(id) == me {
            var about = proc_bsdinfo()
            if proc_pidinfo(id, PROC_PIDTBSDINFO, 0, &about, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0, about.pbi_uid == getuid() { parents[id] = pid_t(about.pbi_ppid) }
        }
        func isOurs(_ id: pid_t) -> Bool { // the voice, for example, or an AI that is ready for the next request
            var id = id, steps = 0
            while let parent = parents[id], steps < 100 { (id, steps) = (parent, steps + 1) }
            return id == me
        }
        for id in parents.keys where !isOurs(id) && NSRunningApplication(processIdentifier: id)?.activationPolicy != .regular { kill(id, SIGKILL) } // an app may hold unsaved work
    }
}
