import Foundation

enum BrainEvent: Equatable {
    case session(String)
    case delta(String) // a few more words of a reply
    case text(String) // a complete reply
    case tool(String)
    case ready // it has agreed to ask before every action
    case step(Step)
    case ask(UUID) // an action is waiting for the user
    case finished([String]) // these uses of tools are over, whether they worked or not
    case used(tokens: Int, cost: Double? = nil) // in dollars; Claude counts it up over the whole connection
    case size(new: Int, all: Int, id: String) // tokens of one answer of the AI, and everything it had to read for it. Some answers come in parts with the same id
    case plan([PlanUse])
    case trouble(Trouble) // why the end that follows is a failure
    case done(error: String?)
}

/// The AI behind the assistant. Each one is a command-line agent that brings its own login, tools and safety checks.
/// To add another: add a case, say how to run it, and turn its output into `BrainEvent`s.
enum Provider: String, CaseIterable {
    case claude, chatgpt, local, custom

    var title: String {
        switch self {
        case .claude: "Claude"
        case .chatgpt: "ChatGPT"
        case .local: "Local"
        case .custom: Service.title
        }
    }
    var detail: String {
        switch self {
        case .claude: "Uses your Claude account through Claude Code"
        case .chatgpt: "Uses your ChatGPT account through Codex"
        case .local: "Runs a model on this Mac with Ollama and Codex"
        case .custom: "Uses a service of your own through Codex, such as LM Studio"
        }
    }
    /// In a row of buttons.
    var label: String { self == .custom ? "Other" : title }
    /// Only the last one needs more than its program.
    var isSetUp: Bool { self != .custom || Service.url != nil }
    /// Who gets to read what it is told. Kept with what was said, so that a new address isn't taken for the old one.
    var company: String {
        switch self {
        case .claude, .chatgpt: rawValue
        case .local: staysHere ? rawValue : "Ollama cloud"
        case .custom: "custom \(Service.url?.host ?? "")" + (Service.isHere && !staysHere ? " cloud" : "")
        }
    }
    var modelKey: String { rawValue + "Model" }

    // What it can do. The rest of the app asks this, not which AI it is.
    /// Brings its own tools, which ask first. For the others the app acts; see `Codex`.
    var actsItself: Bool { self == .claude }
    /// Can go on with a conversation from an earlier connection. The others get it as text.
    var resumes: Bool { self == .claude }
    var seesPictures: Bool { self == .claude || self == .chatgpt }
    var readsDiary: Bool { self == .claude } // the calendar and email
    var hasHelpers: Bool { self == .claude } // that work side by side in a deep dive
    var reportsPlan: Bool { self == .claude }
    var needsInternet: Bool { !(self == .custom ? Service.isNear : staysHere) }
    /// Whether it runs on this Mac. Ollama also offers models that don't, and says so in their names.
    var staysHere: Bool { (self == .local || self == .custom && Service.isHere) && !Settings.model(for: self).lowercased().contains("cloud") }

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
    func missing() -> Missing? {
        if !Self.isInstalled(executable) {
            return Missing(trouble: .missing, command: actsItself ? "curl -fsSL https://claude.ai/install.sh | bash" : "curl -fsSL https://chatgpt.com/codex/install.sh | sh")
        }
        if self == .local {
            guard Self.isInstalled("ollama") else { return Missing(trouble: .missing, command: "open https://ollama.com/download") }
            guard let models = Self.run(["ollama", "list"]) else { return Missing(trouble: .unreachable, command: "open -a Ollama") }
            let model = Settings.model(for: self)
            let isPlain = !model.isEmpty && model.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._:/-".contains($0)) } // it goes into a shell command
            let hasModel = models.split(separator: "\n").contains { $0.hasPrefix(model + " ") || $0.hasPrefix(model + ":latest ") }
            return hasModel || !isPlain ? nil : Missing(trouble: .noModel, command: "ollama pull \(model)")
        }
        if self == .custom { return Service.missing() }
        return Self.run(actsItself ? ["claude", "auth", "status"] : ["codex", "login", "status"]) == nil
            ? Missing(trouble: .signedOut, command: actsItself ? "claude auth login" : "codex login") : nil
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
        DispatchQueue.global().asyncAfter(deadline: .now() + 20) { if p.isRunning { p.terminate() } } // a request may be waiting for this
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

    /// Another model for what follows, without a new connection.
    static func use(_ model: String) -> Data { line(["type": "control_request", "request_id": "model", "request": ["subtype": "set_model", "model": model]]) }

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
    func resuming(_ session: String?) -> [String] { resumes ? session.map { ["--resume", $0] } ?? [] : [] }

    /// A deep dive uses the strongest model and the most thinking, whatever the settings say.
    func arguments(persona: String, deep: Bool, model given: String? = nil, tools: Set<String>? = nil) -> [String] { // `tools` are all it gets
        let chosen = given ?? Settings.model(for: self), model = self == .claude && deep ? "opus" : self == .claude && chosen == "auto" ? Effort.normal.claude : chosen
        let effort = !deep ? Settings.effort : self == .claude ? "xhigh" : "high"
        switch self {
        case .claude:
            return [
                "claude", "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--include-partial-messages", "--verbose",
                "--model", model, "--effort", effort,
                // Skip plugins, hooks, skills and MCP servers: they would add tokens to every request.
                "--setting-sources", "", "--strict-mcp-config", "--disable-slash-commands",
                "--tools", tools?.sorted().joined(separator: ",") ?? "Bash,Read,Write,Edit,Glob,Grep,WebSearch,WebFetch" + (deep && Settings.mode != .eco ? ",Task" : ""), // Task: helpers that work in parallel
                // Claude's safety check vets each action. Nobody is there to click a prompt, so those are denied.
                "--permission-mode", "auto", "--permission-prompts", "none", "--add-dir", Guard.reports.path,
                // Snapshot off, or a new name would be ignored until the next conversation.
                "--system-prompt", persona, "--system-prompt-snapshot", "off",
            ] + (Settings.keepsTalks ? [] : [Self.unsaved])
        case .chatgpt, .local, .custom:
            // Its own tools, and what the user added to Codex, are off: they would act without the app, and add tokens.
            let off = ["shell_tool", "unified_exec", "apps", "plugins", "hooks", "memories", "goals", "browser_use", "browser_use_external", "computer_use", "in_app_browser", "image_generation", "tool_suggest", "skill_search", "multi_agent", "view_image"]
                .flatMap { ["-c", "features.\($0)=false"] }
            var service = [String]()
            if self == .custom { // without an address nothing may go anywhere else
                let place = Self.quoted(Service.url?.absoluteString ?? "http://127.0.0.1:1/v1"), key = Service.key == nil ? "" : ", env_key=\"\(Self.keyName)\""
                service = ["-c", "model_providers.eris={name=\"Eris\", base_url=\(place)\(key), wire_api=\"responses\", request_max_retries=1, stream_max_retries=2}"]
            }
            let from = switch self { case .local: "ollama"; case .custom: "eris"; default: "openai" }
            return ["codex", "app-server"] + off + service + [
                "-c", "notify=[]", "-c", "project_doc_max_bytes=0", "-c", "skills.include_instructions=false", "-c", "include_permissions_instructions=false", "-c", "include_apps_instructions=false",
                "-c", "model_provider=\"\(from)\"", "-c", "web_search=\"\(self == .custom || tools?.contains("WebSearch") == false ? "disabled" : "live")\"", // few other services know that tool
                "-c", "model_reasoning_effort=\"\(effort)\"", "-c", "developer_instructions=\(Self.quoted(persona))",
            ] + (model.isEmpty ? [] : ["-c", "model=\(Self.quoted(model))"])
        }
    }

    /// Codex gets the key by this name, and nothing else does. It changes with the key, which makes a new connection.
    static var keyName: String { "ERIS_AI_KEY_\(Service.changes)" }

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

    /// The end of a request that failed, with the cause if it is a known one. Errors are read aloud, so no codes or JSON.
    func failure(_ reason: String, code: String? = nil) -> [BrainEvent] {
        if let trouble = Trouble.sort(reason, code: code) { return failure(trouble) }
        let isUnclear = reason.contains("{") || reason.contains("API Error") || reason.count > 200
        return [.done(error: isUnclear ? "\(title) had a problem and couldn't answer. Try again in a moment." : reason)]
    }
    func failure(_ trouble: Trouble) -> [BrainEvent] {
        [.trouble(trouble), .done(error: trouble.words(for: self, until: trouble == .limit ? Health.limitEnds(self) : nil))]
    }

    /// Also when it doesn't agree to ask for another reason: then nothing runs.
    var tooOld: String {
        self == .claude ? "Claude Code is too old to ask before it acts. Update it: run claude update in Terminal."
            : "Codex didn't agree to ask me before it acts, so I stopped. Update it: run codex update in Terminal."
    }

    private func parseClaude(_ json: [String: Any]) -> [BrainEvent] {
        switch json["type"] as? String {
        case "control_response":
            let response = json["response"] as? [String: Any]
            guard response?["request_id"] as? String == "guard" else { return [] }
            return response?["subtype"] as? String == "success" ? [.ready] : failure(.outdated)
        case "control_request":
            let request = json["request"] as? [String: Any], input = request?["input"] as? [String: Any]
            // Anything unexpected still gets an answer, or it would wait for ever; an unknown tool is held.
            let details = input?["tool_input"] as? [String: Any] ?? [:]
            return [.step(Step(id: json["request_id"] as? String ?? "", tool: input?["tool_name"] as? String ?? request?["subtype"] as? String ?? "something",
                               input: details.compactMapValues { $0 as? String }, timeout: details["timeout"] as? Int, use: input?["tool_use_id"] as? String ?? ""))]
        case "user": // also from helpers
            let uses = ((json["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []).compactMap { $0["type"] as? String == "tool_result" ? $0["tool_use_id"] as? String : nil }
            return uses.isEmpty ? [] : [.finished(uses)]
        case "system" where json["subtype"] as? String == "init":
            return (json["session_id"] as? String).map { [.session($0)] } ?? []
        case "system" where json["subtype"] as? String == "api_retry": return [.tool("Trouble connecting. Trying again…")]
        case "stream_event":
            let delta = (json["event"] as? [String: Any])?["delta"] as? [String: Any]
            if json["parent_tool_use_id"] is String { return [] }
            return (delta?["text"] as? String).map { [.delta($0)] } ?? []
        case "assistant":
            // API errors also arrive as assistant text; the result line reports them. Skip subagents too.
            let message = json["message"] as? [String: Any], isHelper = json["parent_tool_use_id"] is String
            var size: [BrainEvent] = []
            if let usage = message?["usage"] as? [String: Any] {
                func count(_ key: String) -> Int { usage[key] as? Int ?? 0 }
                let new = count("input_tokens") + count("cache_creation_input_tokens")
                size = [.size(new: new + count("output_tokens"), all: isHelper ? 0 : new + count("cache_read_input_tokens"), id: message?["id"] as? String ?? "")]
            }
            if json["error"] is String || isHelper { return size }
            return size + (message?["content"] as? [[String: Any]] ?? []).compactMap { block in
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
            let used = Self.used(json, ["input_tokens", "cache_creation_input_tokens", "output_tokens"], cost: json["total_cost_usd"] as? Double)
            guard json["is_error"] as? Bool == true else { return used + [.done(error: nil)] }
            let reason = json["result"] as? String ?? "Something went wrong."
            return used + failure(reason)
        default: return []
        }
    }

    /// New tokens only: what is read again from the cache hardly counts.
    private static func used(_ json: [String: Any], _ keys: [String], cost: Double? = nil) -> [BrainEvent] {
        guard let usage = json["usage"] as? [String: Any] else { return [] }
        return [.used(tokens: keys.compactMap { usage[$0] as? Int }.reduce(0, +), cost: cost)]
    }
}
