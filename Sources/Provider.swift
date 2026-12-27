import Foundation

enum BrainEvent: Equatable {
    case session(String)
    case delta(String) // a few more words of a reply
    case text(String) // a complete reply
    case tool(String)
    case ready // it has agreed to ask before every action
    case step(Step)
    case ask(UUID) // an action is waiting for the user
    case used(tokens: Int)
    case plan([PlanUse])
    case done(error: String?)
}

/// The AI behind the assistant. Each one is a command-line agent that brings its own login, tools and safety checks.
/// To add another: add a case, say how to run it, and turn its output into `BrainEvent`s.
enum Provider: String, CaseIterable {
    case claude, chatgpt, local

    var title: String {
        switch self {
        case .claude: "Claude"
        case .chatgpt: "ChatGPT"
        case .local: "Local"
        }
    }
    var detail: String {
        switch self {
        case .claude: "Uses your Claude account through Claude Code"
        case .chatgpt: "Uses your ChatGPT account through Codex"
        case .local: "Runs a model on this Mac with Ollama and Codex"
        }
    }
    var modelKey: String { rawValue + "Model" }
    var executable: String { self == .claude ? "claude" : "codex" }

    static let searchPath: String = {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    }()
    /// Apps opened from Finder do not get the shell's PATH.
    static var environment: [String: String] {
        ProcessInfo.processInfo.environment.merging(["PATH": searchPath]) { $1 }
    }
    static func isInstalled(_ command: String) -> Bool {
        searchPath.split(separator: ":").contains { FileManager.default.isExecutableFile(atPath: "\($0)/\(command)") }
    }

    /// What the user still has to run in Terminal, or nil when ready. Slow: call it off the main thread.
    func missingStep() -> String? {
        if !Self.isInstalled(executable) {
            return self == .claude ? "curl -fsSL https://claude.ai/install.sh | bash" : "curl -fsSL https://chatgpt.com/codex/install.sh | sh"
        }
        if self == .local {
            guard Self.isInstalled("ollama") else { return "open https://ollama.com/download" }
            guard let models = Self.run(["ollama", "list"]) else { return "open -a Ollama" }
            let model = Settings.model(for: self)
            let isPlain = !model.isEmpty && model.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._:/-".contains($0)) } // it goes into a shell command
            let hasModel = models.split(separator: "\n").contains { $0.hasPrefix(model + " ") || $0.hasPrefix(model + ":latest ") }
            return hasModel || !isPlain ? nil : "ollama pull \(model)"
        }
        return Self.run(self == .claude ? ["claude", "auth", "status"] : ["codex", "login", "status"]) == nil
            ? (self == .claude ? "claude auth login" : "codex login") : nil
    }

    /// What a command prints, or nil if it fails.
    static func version(of command: String) -> String? { run([command, "--version"])?.trimmingCharacters(in: .whitespacesAndNewlines) }

    private static func run(_ command: [String]) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = command
        p.environment = environment
        let output = Pipe()
        p.standardOutput = output
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        return p.terminationStatus == 0 ? text : nil
    }

    /// Whether one process answers many requests.
    var staysConnected: Bool { self == .claude }

    /// How a request is written to the process.
    func input(_ message: String, picture: Data? = nil) -> Data {
        guard self == .claude else { return Data(message.utf8) }
        guard let picture else { return Self.line(["type": "user", "message": ["role": "user", "content": message]]) }
        let image: [String: Any] = ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": picture.base64EncodedString()]]
        return Self.line(["type": "user", "message": ["role": "user", "content": [image, ["type": "text", "text": message]]] as [String: Any]])
    }

    /// Whether it lets the app decide about each action before it happens. Codex can't, so it only gets a rule in its instructions.
    var asksFirst: Bool { self == .claude }

    /// Asks Claude to check with the app before every action.
    static let guardRequest = line(["type": "control_request", "request_id": "guard", "request": [
        "subtype": "initialize", "hooks": ["PreToolUse": [["matcher": NSNull(), "hookCallbackIds": ["guard"], "timeout": 900] as [String: Any]]]]])

    /// `isAllowed` is nil when the app has no objection, which leaves the decision to Claude's own safety check.
    /// `command` runs in place of the one it asked for.
    static func answer(to id: String, isAllowed: Bool?, command: String? = nil, timeout: Int? = nil) -> Data {
        if let command {
            var input: [String: Any] = ["command": command]
            if let timeout { input["timeout"] = timeout }
            let output: [String: Any] = ["hookEventName": "PreToolUse", "updatedInput": input]
            return line(["type": "control_response", "response": ["subtype": "success", "request_id": id, "response": ["hookSpecificOutput": output]] as [String: Any]])
        }
        let decision: [String: Any]? = isAllowed.map {
            ["hookEventName": "PreToolUse", "permissionDecision": $0 ? "allow" : "deny",
             "permissionDecisionReason": $0 ? "The user allowed this." : "The user did not allow this. Do not try it another way. Say briefly that you left it."] }
        return line(["type": "control_response", "response": ["subtype": "success", "request_id": id,
                                                              "response": decision.map { ["hookSpecificOutput": $0] } ?? [:]] as [String: Any]])
    }
    private static func line(_ json: [String: Any]) -> Data { ((try? JSONSerialization.data(withJSONObject: json)) ?? Data()) + Data("\n".utf8) }

    /// Goes after `arguments`.
    func resuming(_ session: String?) -> [String] {
        self == .claude ? session.map { ["--resume", $0] } ?? [] : session.map { ["resume", $0, "-"] } ?? ["-"]
    }

    /// A deep dive uses the strongest model and the most thinking, whatever the settings say.
    func arguments(persona: String, deep: Bool) -> [String] {
        let model = self == .claude && deep ? "opus" : Settings.model(for: self)
        let effort = !deep ? Settings.effort : self == .claude ? "xhigh" : "high"
        switch self {
        case .claude:
            return [
                "claude", "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--include-partial-messages", "--verbose",
                "--model", model, "--effort", effort,
                // Skip plugins, hooks, skills and MCP servers: they would add tokens to every request.
                "--setting-sources", "", "--strict-mcp-config", "--disable-slash-commands",
                "--tools", "Bash,Read,Write,Edit,Glob,Grep,WebSearch,WebFetch" + (deep ? ",Task" : ""), // Task: helpers that work in parallel
                // Claude's safety check vets each action. Nobody is there to click a prompt, so those are denied.
                "--permission-mode", "auto", "--permission-prompts", "none", "--add-dir", Guard.reports.path,
                // Snapshot off, or a new name would be ignored until the next conversation.
                "--system-prompt", persona, "--system-prompt-snapshot", "off",
            ]
        case .chatgpt, .local:
            return [
                "codex", "exec", "--json", "--skip-git-repo-check", "--ignore-user-config", "--add-dir", Guard.reports.path,
                // Sandboxed to its own folder; anything beyond that goes to Codex's automatic reviewer.
                "--approve-for-me",
                "-c", "model_reasoning_effort=\(effort)", "-c", "web_search=\"live\"",
                "-c", "developer_instructions=\(Self.quoted(persona))",
            ] + (model.isEmpty ? [] : ["-m", model])
                + (self == .local ? ["--oss", "--local-provider", "ollama"] : [])
        }
    }

    /// A JSON string is also a valid TOML string, as long as slashes are left alone.
    static func quoted(_ text: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return String(decoding: (try? encoder.encode(text)) ?? Data("\"\"".utf8), as: UTF8.self)
    }

    func parse(_ line: Data) -> [BrainEvent] {
        guard let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return [] }
        return self == .claude ? parseClaude(json) : parseCodex(json)
    }

    /// Errors are read aloud, so no codes or JSON.
    private func plain(_ reason: String) -> String {
        if reason.contains("529") || reason.lowercased().contains("overloaded") { return "\(title) is overloaded right now. Try again in a minute." }
        if ["Connection", "ENOTFOUND", "ECONNREFUSED", "timed out"].contains(where: reason.contains) { return "I couldn't reach \(title). Check the internet connection." }
        if reason.contains("{") || reason.contains("API Error") || reason.count > 200 { return "\(title) had a problem and couldn't answer. Try again in a moment." }
        return reason
    }

    static let tooOld = "Claude Code is too old to ask before it acts. Update it: run claude update in Terminal."
    private var signInMessage: String { "I need you to sign in to \(title) first. Open my settings and choose Set up." }

    private func parseClaude(_ json: [String: Any]) -> [BrainEvent] {
        switch json["type"] as? String {
        case "control_response":
            let response = json["response"] as? [String: Any]
            guard response?["request_id"] as? String == "guard" else { return [] }
            return response?["subtype"] as? String == "success" ? [.ready] : [.done(error: Self.tooOld)]
        case "control_request":
            let request = json["request"] as? [String: Any], input = request?["input"] as? [String: Any]
            // Anything unexpected still gets an answer, or it would wait for ever; an unknown tool is held.
            let details = input?["tool_input"] as? [String: Any] ?? [:]
            return [.step(Step(id: json["request_id"] as? String ?? "", tool: input?["tool_name"] as? String ?? request?["subtype"] as? String ?? "something",
                               input: details.compactMapValues { $0 as? String }, timeout: details["timeout"] as? Int))]
        case "system" where json["subtype"] as? String == "init":
            return (json["session_id"] as? String).map { [.session($0)] } ?? []
        case "system" where json["subtype"] as? String == "api_retry": return [.tool("Trouble connecting. Trying again…")]
        case "stream_event":
            let delta = (json["event"] as? [String: Any])?["delta"] as? [String: Any]
            if json["parent_tool_use_id"] is String { return [] }
            return (delta?["text"] as? String).map { [.delta($0)] } ?? []
        case "assistant":
            // API errors also arrive as assistant text; the result line reports them. Skip subagents too.
            if json["error"] is String || json["parent_tool_use_id"] is String { return [] }
            let message = json["message"] as? [String: Any]
            return (message?["content"] as? [[String: Any]] ?? []).compactMap { block in
                switch block["type"] as? String {
                case "text": return (block["text"] as? String).map { .text($0) }
                case "tool_use":
                    let input = block["input"] as? [String: Any] ?? [:]
                    let detail = input["description"] ?? input["query"] ?? input["url"] ?? input["file_path"]
                    return .tool(detail as? String ?? "Working on it")
                default: return nil
                }
            }
        case "rate_limit_event": return [.plan(PlanUse.all(in: json["rate_limit_info"] as? [String: Any] ?? [:]))]
        case "result":
            let used = Self.used(json, ["input_tokens", "cache_creation_input_tokens", "output_tokens"])
            guard json["is_error"] as? Bool == true else { return used + [.done(error: nil)] }
            let reason = json["result"] as? String ?? "Something went wrong."
            return used + [.done(error: reason.contains("Not logged in") ? signInMessage : plain(reason))]
        default: return []
        }
    }

    /// New tokens only: what is read again from the cache hardly counts.
    private static func used(_ json: [String: Any], _ keys: [String], less cached: Int = 0) -> [BrainEvent] {
        guard let usage = json["usage"] as? [String: Any] else { return [] }
        return [.used(tokens: max(0, keys.compactMap { usage[$0] as? Int }.reduce(0, +) - cached))]
    }

    private func parseCodex(_ json: [String: Any]) -> [BrainEvent] {
        let item = json["item"] as? [String: Any]
        switch json["type"] as? String {
        case "thread.started": return (json["thread_id"] as? String).map { [.session($0)] } ?? []
        case "item.completed" where item?["type"] as? String == "agent_message":
            return (item?["text"] as? String).map { [.text($0)] } ?? []
        case "item.started":
            switch item?["type"] as? String {
            case "command_execution": return [.step(Step(id: "", tool: "Bash", input: ["command": item?["command"] as? String ?? ""])), .tool("Running a command")]
            case "web_search": return [.step(Step(id: "", tool: "WebSearch", input: ["query": item?["query"] as? String ?? ""])), .tool("Searching the web")]
            case "file_change":
                let paths = (item?["changes"] as? [[String: Any]] ?? []).compactMap { $0["path"] as? String }
                return [.step(Step(id: "", tool: "Edit", input: ["file_path": paths.joined(separator: ", ")])), .tool("Editing files")]
            default: return []
            }
        case "turn.completed":
            let cached = (json["usage"] as? [String: Any])?["cached_input_tokens"] as? Int ?? 0 // part of the input here
            return Self.used(json, ["input_tokens", "output_tokens"], less: cached) + [.done(error: nil)]
        case "error", "turn.failed":
            let reason = (json["error"] as? [String: Any])?["message"] as? String ?? json["message"] as? String ?? "Something went wrong."
            if reason.contains("401") { return [.done(error: signInMessage)] } // it would retry for 20 seconds
            return json["type"] as? String == "turn.failed" ? [.done(error: plain(reason))] : []
        default: return []
        }
    }
}
