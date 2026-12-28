import AppKit

/// Why an AI can't answer. Each program says it in its own words, which are sorted here once.
enum Trouble: String, CaseIterable {
    case noAddress // of the user's own service
    case missing, outdated, signedOut, limit, busy, unreachable, noModel, stopped, silent
    case unsafe // it tried to act without asking

    /// Nil if the words fit nothing known.
    static func sort(_ reason: String, code: String? = nil) -> Trouble? {
        switch code {
        case "unauthorized": return .signedOut
        case "usageLimitExceeded", "rateLimitExceeded", "sessionBudgetExceeded": return .limit
        case "serverOverloaded", "policyCapacityUnavailable", "internalServerError": return .busy
        case "modelNotFound": return .noModel
        default: break
        }
        let text = reason.lowercased()
        func has(_ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
        if has(#"not logged in|\b401\b|unauthorized|invalid api key|authentication_error|run /login"#) { return .signedOut }
        if has(#"(hit|reached) your .{0,40}(limit|budget)|usage limit|rate limit|rate_limit|\b429\b|quota|credit balance|out of credits"#) { return .limit }
        if has(#"\b529\b|overloaded|\b50[0234]\b"#) { return .busy }
        if has(#"model .{0,80}(not found|not exist|not supported|not available)|issue with the selected model|model_not_found"#) { return .noModel }
        if has(#"connection|connect error|enotfound|econnrefused|timed out|error sending request|network"#) { return .unreachable }
        return nil
    }

    /// Said aloud, so no codes.
    func words(for provider: Provider, until: Date? = nil) -> String {
        let name = provider.title
        switch self {
        case .noAddress: return "I don't know the address of your own AI service yet. Enter it in my settings."
        case .signedOut where provider == .custom: return "\(name) didn't accept the key. Enter it again in my settings."
        case .unreachable where provider == .custom: return "I couldn't reach \(name). Check that it's running, and its address in my settings."
        case .missing where provider == .custom: return "I need Codex to use \(name), and it isn't installed yet. Open my settings and choose Install."
        case .missing: return "\(name) isn't installed yet. Open my settings and choose Install."
        case .outdated: return provider.tooOld
        case .signedOut: return "I need you to sign in to \(name) first. Open my settings and choose Sign in."
        case .limit: return "You've reached your \(name) limit." + (until.map { " It starts afresh \(Self.time($0))." } ?? "")
        case .busy: return "\(name) is overloaded right now. Try again in a minute."
        case .unreachable: return provider.staysHere ? "I couldn't reach Ollama. Check that it's running." : "I couldn't reach \(name). Check the internet connection."
        case .noModel: return "\(name) doesn't have the model I'm set to use. Choose another one in my settings."
        case .stopped: return "\(name) stopped before it answered."
        case .silent: return "\(name) stopped responding, so I've given up on that."
        case .unsafe: return "\(name) tried to act without asking me, so I stopped it."
        }
    }

    /// For the window: short, next to the button that solves it.
    func title(for provider: Provider) -> String {
        switch self {
        case .noAddress: "No address yet"
        case .signedOut where provider == .custom: "\(provider.title) refused the key"
        case .unreachable where provider == .custom: "\(provider.title) can't be reached"
        case .missing where !provider.actsItself && provider != .local: "Codex isn't installed"
        case .missing: "\(provider.title) isn't installed"
        case .outdated: "\(provider.title) needs an update"
        case .signedOut: "\(provider.title) is signed out"
        case .limit: "\(provider.title) limit reached"
        case .busy: "\(provider.title) is overloaded"
        case .unreachable: provider.staysHere ? "Ollama isn't running" : "\(provider.title) can't be reached"
        case .noModel: "\(provider.title) model missing"
        case .stopped, .silent: "\(provider.title) doesn't answer"
        case .unsafe: "\(provider.title) was stopped"
        }
    }
    /// The button in the settings.
    var fix: String {
        switch self {
        case .missing: "Install…"
        case .signedOut: "Sign in…"
        case .noModel: "Get the model…"
        case .unreachable: "Start Ollama…"
        default: "Set up…"
        }
    }

    static func time(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? "at \(date.formatted(date: .omitted, time: .shortened))" : "on \(date.formatted(.dateTime.weekday(.wide).hour().minute()))"
    }
}

/// What still has to be done before an AI can answer, and the Terminal command that does it. Empty if the settings are the place for it.
struct Missing: Equatable { let trouble: Trouble, command: String }

/// Which AIs can't answer at the moment, as far as is known.
enum Health {
    struct Problem: Equatable {
        let trouble: Trouble
        var until: Date?, command: String?, seen = Date()
        /// After ten minutes it is worth another try, also because a limit can be raised.
        func isRecent(_ now: Date = Date()) -> Bool { command != nil || now < min(until ?? .distantFuture, seen + 600) }
    }
    private(set) static var problems: [Provider: Problem] = [:] { didSet { if problems != oldValue { onChange() } } }
    static var onChange: () -> Void = {}
    static func problem(_ provider: Provider, now: Date = Date()) -> Problem? { problems[provider].flatMap { $0.isRecent(now) ? $0 : nil } }

    static func worked(_ provider: Provider) { problems[provider] = nil }
    static func failed(_ provider: Provider, _ trouble: Trouble) {
        let problem = Problem(trouble: trouble, until: trouble == .limit ? limitEnds(provider) : nil)
        problems[provider] = problem
        DispatchQueue.main.asyncAfter(deadline: .now() + 601) { if problems[provider] == problem { problems[provider] = nil } }
        if [.missing, .signedOut, .noModel, .unreachable].contains(trouble) { check(provider) } // it may have a button
    }
    /// When a used-up plan starts afresh.
    static func limitEnds(_ provider: Provider, now: Date = Date()) -> Date? {
        provider.reportsPlan ? Usage.now.plan.filter { $0.share >= 0.99 && $0.resets > now }.map(\.resets).max() : nil
    }

    private(set) static var ready = Set<Provider>() // at the last check
    private static var asking = Set<Provider>(), waiting = Set<Provider>()
    /// A program may have been started since, such as Ollama after the login.
    static func recheck() { problems.filter { $0.value.command != nil }.keys.forEach(check) }
    /// Asks the program itself, without a request to the AI.
    static func check(_ provider: Provider) {
        guard asking.insert(provider).inserted else { return }
        DispatchQueue.global(qos: .utility).async {
            let missing = provider.missing()
            DispatchQueue.main.async {
                asking.remove(provider)
                ready.remove(provider)
                if missing == nil { ready.insert(provider) }
                if let missing { problems[provider] = Problem(trouble: missing.trouble, command: missing.command) }
                else if problems[provider]?.command != nil { problems[provider] = nil }
                // The user may be solving it in Terminal.
                if missing != nil, waiting.insert(provider).inserted { DispatchQueue.main.asyncAfter(deadline: .now() + (provider == .custom ? 30 : 8)) { waiting.remove(provider); if NSApp.activationPolicy() == .regular { check(provider) } } }
            }
        }
    }

    /// What the window shows about the AI in use, before a request runs into it.
    static func notice(_ provider: Provider, now: Date = Date()) -> (title: String, command: String?)? {
        if let problem = problem(provider, now: now) { return (problem.trouble.title(for: provider), problem.command) }
        guard provider.reportsPlan, let use = Usage.now.recentPlan.filter({ $0.share >= 0.9 && $0.resets > now }).max(by: { $0.share < $1.share }) else { return nil }
        return ("\(provider.title): \(Int((use.share * 100).rounded()))% of “\(use.name)” used", nil)
    }
}
