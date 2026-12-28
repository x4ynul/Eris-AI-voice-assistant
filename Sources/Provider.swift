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
    /// How a request is written to Claude.
    static func input(_ message: String, picture: Data? = nil) -> Data {
        guard let picture else { return line(["type": "user", "message": ["role": "user", "content": message]]) }
        let image: [String: Any] = ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": picture.base64EncodedString()]]
        return line(["type": "user", "message": ["role": "user", "content": [image, ["type": "text", "text": message]]] as [String: Any]])
    }

    /// Asks Claude to check with the app before every action.
    static let guardRequest = line(["type": "control_request", "request_id": "guard", "request": [
        "subtype": "initialize", "hooks": ["PreToolUse": [["matcher": NSNull(), "hookCallbackIds": ["guard"], "timeout": 900] as [String: Any]]]]])

    /// `isAllowed` is nil when the app has no objection, which leaves the decision to Claude's own safety check.
    /// `command` runs in place of the one it asked for.
    static func answer(to id: String, isAllowed: Bool?, command: String? = nil, timeout: Int? = nil, reason: String = refusal) -> Data {
        if let command {
            var input: [String: Any] = ["command": command]
            if let timeout { input["timeout"] = timeout }
            let output: [String: Any] = ["hookEventName": "PreToolUse", "updatedInput": input]
            return line(["type": "control_response", "response": ["subtype": "success", "request_id": id, "response": ["hookSpecificOutput": output]] as [String: Any]])
        }
        let decision: [String: Any]? = isAllowed.map {
            ["hookEventName": "PreToolUse", "permissionDecision": $0 ? "allow" : "deny",
             "permissionDecisionReason": $0 ? "The user allowed this." : reason] }
        return line(["type": "control_response", "response": ["subtype": "success", "request_id": id,
                                                              "response": decision.map { ["hookSpecificOutput": $0] } ?? [:]] as [String: Any]])
    }
    static let refusal = "The user did not allow this. Do not try it another way. Say briefly that you left it."
    private static func line(_ json: [String: Any]) -> Data { ((try? JSONSerialization.data(withJSONObject: json)) ?? Data()) + Data("\n".utf8) }

    /// Claude Code then keeps no copy of the conversation, and can't resume it either.
    static let unsaved = "--no-session-persistence"
    /// Goes after `arguments`. Codex always starts fresh; see `Codex`.
    func resuming(_ session: String?) -> [String] { self == .claude ? session.map { ["--resume", $0] } ?? [] : [] }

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
                "--tools", "Bash,Read,Write,Edit,Glob,Grep,WebSearch,WebFetch" + (deep && Settings.mode != .eco ? ",Task" : ""), // Task: helpers that work in parallel
                // Claude's safety check vets each action. Nobody is there to click a prompt, so those are denied.
                "--permission-mode", "auto", "--permission-prompts", "none", "--add-dir", Guard.reports.path,
                // Snapshot off, or a new name would be ignored until the next conversation.
                "--system-prompt", persona, "--system-prompt-snapshot", "off",
            ] + (Settings.keepsTalks ? [] : [Self.unsaved])
        case .chatgpt, .local:
            // Its own tools, and what the user added to Codex, are off: they would act without the app, and add tokens.
            let off = ["shell_tool", "unified_exec", "apps", "plugins", "hooks", "memories", "goals", "browser_use", "browser_use_external", "computer_use", "in_app_browser", "image_generation", "tool_suggest", "skill_search"]
                .flatMap { ["-c", "features.\($0)=false"] }
            return ["codex", "app-server"] + off + [
                "-c", "notify=[]", "-c", "project_doc_max_bytes=0", "-c", "skills.include_instructions=false", "-c", "include_permissions_instructions=false", "-c", "include_apps_instructions=false",
                "-c", "model_provider=\"\(self == .local ? "ollama" : "openai")\"", "-c", "web_search=\"live\"",
                "-c", "model_reasoning_effort=\"\(effort)\"", "-c", "developer_instructions=\(Self.quoted(persona))",
            ] + (model.isEmpty ? [] : ["-c", "model=\(Self.quoted(model))"])
        }
    }

    /// A JSON string is also a valid TOML string, as long as slashes are left alone.
    static func quoted(_ text: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return String(decoding: (try? encoder.encode(text)) ?? Data("\"\"".utf8), as: UTF8.self)
    }

    /// What a line from Claude means. `Codex` does this for the others.
    func parse(_ line: Data) -> [BrainEvent] {
        (try? JSONSerialization.jsonObject(with: line) as? [String: Any]).map(parseClaude) ?? []
    }

    func explain(_ reason: String) -> String { reason.contains("401") ? signInMessage : plain(reason) }

    /// Errors are read aloud, so no codes or JSON.
    private func plain(_ reason: String) -> String {
        if reason.contains("529") || reason.lowercased().contains("overloaded") { return "\(title) is overloaded right now. Try again in a minute." }
        if ["Connection", "ENOTFOUND", "ECONNREFUSED", "timed out"].contains(where: reason.contains) { return "I couldn't reach \(title). Check the internet connection." }
        if reason.contains("{") || reason.contains("API Error") || reason.count > 200 { return "\(title) had a problem and couldn't answer. Try again in a moment." }
        return reason
    }

    /// Also when it doesn't agree to ask for another reason: then nothing runs.
    var tooOld: String {
        self == .claude ? "Claude Code is too old to ask before it acts. Update it: run claude update in Terminal."
            : "Codex didn't agree to ask me before it acts, so I stopped. Update it: run codex update in Terminal."
    }
    private var signInMessage: String { "I need you to sign in to \(title) first. Open my settings and choose Set up." }

    private func parseClaude(_ json: [String: Any]) -> [BrainEvent] {
        switch json["type"] as? String {
        case "control_response":
            let response = json["response"] as? [String: Any]
            guard response?["request_id"] as? String == "guard" else { return [] }
            return response?["subtype"] as? String == "success" ? [.ready] : [.done(error: tooOld)]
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
    private static func used(_ json: [String: Any], _ keys: [String]) -> [BrainEvent] {
        guard let usage = json["usage"] as? [String: Any] else { return [] }
        return [.used(tokens: keys.compactMap { usage[$0] as? Int }.reduce(0, +))]
    }
}
