import Foundation

enum BrainEvent: Equatable {
    case session(String)
    case text(String)
    case tool(String)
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
            return Self.isInstalled("ollama") ? nil : "open https://ollama.com/download"
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = self == .claude ? ["claude", "auth", "status"] : ["codex", "login", "status"]
        p.environment = Self.environment
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        p.waitUntilExit()
        return p.terminationStatus == 0 ? nil : (self == .claude ? "claude auth login" : "codex login")
    }

    func arguments(persona: String, session: String?) -> [String] {
        let model = Settings.model(for: self)
        switch self {
        case .claude:
            return [
                "claude", "-p", "--output-format", "stream-json", "--verbose",
                "--model", model, "--effort", Settings.effort,
                // Skip plugins, hooks, skills and MCP servers: they would add tokens to every request.
                "--setting-sources", "", "--strict-mcp-config", "--disable-slash-commands",
                "--tools", "Bash,Read,Write,Edit,Glob,Grep,WebSearch,WebFetch",
                // Claude's safety check vets each action. Nobody is there to click a prompt, so those are denied.
                "--permission-mode", "auto", "--permission-prompts", "none",
                // Snapshot off, or a new name would be ignored until the next conversation.
                "--system-prompt", persona, "--system-prompt-snapshot", "off",
            ] + (session.map { ["--resume", $0] } ?? [])
        case .chatgpt, .local:
            return [
                "codex", "exec", "--json", "--skip-git-repo-check", "--ignore-user-config",
                // Sandboxed to the home folder; anything beyond that goes to Codex's automatic reviewer.
                "--approve-for-me",
                "-c", "model_reasoning_effort=\(Settings.effort)", "-c", "web_search=\"live\"",
                "-c", "developer_instructions=\(Self.quoted(persona))",
            ] + (model.isEmpty ? [] : ["-m", model])
                + (self == .local ? ["--oss", "--local-provider", "ollama"] : [])
                + (session.map { ["resume", $0, "-"] } ?? ["-"])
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

    private var signInMessage: String { "I need you to sign in to \(title) first. Open my settings and choose Set up." }

    private func parseClaude(_ json: [String: Any]) -> [BrainEvent] {
        switch json["type"] as? String {
        case "system" where json["subtype"] as? String == "init":
            return (json["session_id"] as? String).map { [.session($0)] } ?? []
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
        case "result":
            guard json["is_error"] as? Bool == true else { return [.done(error: nil)] }
            let reason = json["result"] as? String ?? "Something went wrong."
            return [.done(error: reason.contains("Not logged in") ? signInMessage : reason)]
        default: return []
        }
    }

    private func parseCodex(_ json: [String: Any]) -> [BrainEvent] {
        let item = json["item"] as? [String: Any]
        switch json["type"] as? String {
        case "thread.started": return (json["thread_id"] as? String).map { [.session($0)] } ?? []
        case "item.completed" where item?["type"] as? String == "agent_message":
            return (item?["text"] as? String).map { [.text($0)] } ?? []
        case "item.started":
            switch item?["type"] as? String {
            case "command_execution": return [.tool("Running a command")]
            case "web_search": return [.tool("Searching the web")]
            case "file_change": return [.tool("Editing files")]
            default: return []
            }
        case "turn.completed": return [.done(error: nil)]
        case "error", "turn.failed":
            let reason = (json["error"] as? [String: Any])?["message"] as? String ?? json["message"] as? String ?? "Something went wrong."
            if reason.contains("401") { return [.done(error: signInMessage)] } // it would retry for 20 seconds
            return json["type"] as? String == "turn.failed" ? [.done(error: reason)] : []
        default: return []
        }
    }
}
