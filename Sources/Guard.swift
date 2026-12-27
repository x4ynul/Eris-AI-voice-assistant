import AppKit

/// One action the AI wants to take, before it happens.
struct Step: Equatable {
    let id: String // of the question; empty if this AI doesn't ask first
    let tool: String
    let input: [String: String]
    var timeout: Int? // of a command, in milliseconds

    /// What it will really do, not the AI's own description of it.
    var detail: String { input["command"] ?? input["file_path"] ?? input["url"] ?? input["query"] ?? input["pattern"] ?? input["description"] ?? "" }
}

/// An action that waits until the user holds the key. A spoken "yes" is not enough: anyone, or a video, could say it.
final class Approval: Identifiable {
    let id = UUID()
    let job: Job
    let concern: String, detail: String
    var wasAnnounced = false
    var shownAt: Date? // on screen, so that holding the key can mean it
    private var answer: ((Bool) -> Void)?

    init(job: Job, concern: String, detail: String, answer: @escaping (Bool) -> Void) {
        self.job = job
        self.concern = concern
        self.detail = detail
        self.answer = answer
    }
    func reply(_ isAllowed: Bool) {
        answer?(isAllowed)
        answer = nil
    }
}

/// Decides in the app, not in the AI, what may happen without the user.
///
/// A command is only let loose if every part of it is known to be harmless. One that is known to be risky waits for the user.
/// Everything else runs in a box that macOS enforces: it can read, and work in Eris's own folder, but nothing else.
enum Guard {
    enum Verdict: Equatable { case free, boxed, ask(String) } // the text follows "OK to"

    static let folder = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Eris")
    static let workspace = folder.appending(path: "workspace"), reports = folder.appending(path: "reports")
    private static let home = FileManager.default.homeDirectoryForCurrentUser.path

    static let touchesDiary = "read or change your calendar or email"

    /// An address can carry away what was read in the calendar or email.
    static func verdict(_ step: Step, prompt: String = "", afterWeb: Bool = false, afterPrivate: Bool, frontmost: String? = NSWorkspace.shared.frontmostApplication?.localizedName) -> Verdict {
        let verdict = verdict(step, prompt: prompt, afterWeb: afterWeb, frontmost: frontmost)
        guard afterPrivate else { return verdict }
        if case .ask(let concern) = verdict { return .ask(concern.replacing("after reading web pages", with: "after reading your calendar or email")) }
        let command = step.input["command"] ?? ""
        let opensAddress = (split(command) ?? []).contains { $0[0].hasSuffix("open") && $0.dropFirst().contains { $0.contains(#/^(?!mailto:|x-apple\.systempreferences:)[a-zA-Z][\w+.\-]*:/#) } }
        guard verdict == .free, step.tool == "WebFetch" || opensAddress || command.contains(#/:\/\/|www\.|\bcurl\b/#) else { return verdict }
        return .ask("open a web page after reading your calendar or email")
    }

    static func verdict(_ step: Step, prompt: String = "", afterWeb: Bool = false, frontmost: String? = NSWorkspace.shared.frontmostApplication?.localizedName) -> Verdict {
        switch step.tool {
        case "Bash": return command(step.input["command"] ?? "", prompt.lowercased(), afterWeb, frontmost?.lowercased() ?? "")
        case "Write", "Edit", "MultiEdit", "NotebookEdit":
            let path = full(step.input["file_path"] ?? step.input["notebook_path"] ?? "")
            if isOwn(path) { return .free }
            if isPrivate(path) { return .ask("change settings or something that runs by itself") }
            if afterWeb { return .ask("change a file after reading web pages") }
            return step.tool == "Write" && exists(path) ? .ask("replace a file") : .free
        case "Read", "Grep", "Glob":
            return holdsSecrets([step.input["file_path"], step.input["path"], step.input["pattern"], step.input["glob"]].compactMap { $0 }.joined(separator: " ")) ? .ask("open saved passwords, keys or conversations") : .free
        case "WebFetch": return carriesData(step.input["url"] ?? "") ? .ask("send data to a web page") : .free
        case "WebSearch", "Task", "Agent", "TodoWrite": return .free
        default: return .ask("use “\(step.tool)”, which I don't know")
        }
    }

    // MARK: Commands

    private static func command(_ text: String, _ prompt: String, _ afterWeb: Bool, _ frontmost: String) -> Verdict {
        if let match = text.wholeMatch(of: #/\s*osascript\s*-?\s*<<-?\s*(["']?)(\w+)\1\s*\n([\s\S]*)\n\2\s*/#) { return script(String(match.3), afterWeb, frontmost) }
        guard let parts = split(text) else { return .boxed }
        // An app that the same command opens will be in front by the time a key is pressed.
        let opened = parts.filter { $0[0] == "open" }.flatMap { zip($0, $0.dropFirst()) }.first { $0.0 == "-a" && reach($0.1) != nil }?.1
        let frontmost = opened?.lowercased() ?? frontmost
        let verdicts = parts.map { verdict(program: $0[0], Array($0.dropFirst()), prompt, afterWeb, frontmost) }
        for case .ask(let concern)? in verdicts { return .ask(concern) }
        guard !verdicts.contains(where: { $0 == nil }), verdicts.contains(.free) else { return .boxed }
        return holdsSecrets(text) ? .ask("open saved passwords, keys or conversations") : .free
    }

    private static let readers: Set<String> = ["ls", "cat", "head", "tail", "wc", "grep", "egrep", "date", "echo", "printf", "pwd", "cd", "which", "file", "stat", "du", "df", "uptime", "whoami",
                                               "cut", "tr", "jq", "sleep", "true", "test", "[", "basename", "dirname", "mdls", "sw_vers", "ps", "system_profiler", "ioreg"]

    /// `boxed` means that it only reads, so it may also stand next to a loose command. Nil means unknown.
    private static func verdict(program: String, _ words: [String], _ prompt: String, _ afterWeb: Bool, _ frontmost: String) -> Verdict? {
        let first = words.first ?? "", paths = words.filter { !$0.hasPrefix("-") }.map(full), settings = "change system settings"
        func only(_ allowed: [String], or concern: String) -> Verdict { allowed.contains { first == $0 || $0.hasSuffix("*") && first.hasPrefix($0.dropLast()) } ? .free : .ask(concern) }
        switch (program as NSString).lastPathComponent {
        case let name where readers.contains(name): return .boxed
        case "screencapture": return !afterWeb && ["screenshot", "screen shot", "capture", "picture of"].contains(where: prompt.contains) ? .free : .ask("take a picture of your screen")
        case "say", "afplay", "caffeinate", "pbcopy", "pbpaste", "brightness", "nowplaying-cli", "SwitchAudioSource": return .free
        case "mdfind": return words.contains { $0.lowercased().contains(#/subject|author|recipient|email|emlx|com\.apple\.(?:mail|ical)|calendar/#) } ? .ask(touchesDiary) : .free
        case "open": return open(words, afterWeb)
        case "osascript":
            var lines: [String] = [], rest = words[...]
            while let word = rest.popFirst() {
                if word == "-e" { lines.append(rest.popFirst() ?? ""); continue }
                guard !word.hasPrefix("-") else { return .ask("run a script in other apps") } // another language
                if lines.isEmpty {
                    guard let text = try? String(contentsOfFile: full(word), encoding: .utf8) else { return .ask("run a script in other apps") }
                    lines.append(text)
                }
                break
            }
            return script(lines.joined(separator: "\n"), afterWeb, frontmost)
        case "cliclick":
            if words.contains(where: { $0.contains(#/^kp:(return|enter)$/#) }), let app = reach(frontmost) { return .ask("press Return in \(app)") }
            return afterWeb ? .ask("click or type after reading web pages") : .free
        case "shortcuts": return first == "list" || prompt.contains("shortcut") && !afterWeb ? .free : .ask("run a shortcut")
        case "pmset": return only(["-g", "displaysleepnow", "sleepnow"], or: settings)
        case "networksetup": return only(["-get*", "-list*", "-setairportpower"], or: settings)
        case "scutil": return only(["--get", "--dns", "--nwi"], or: settings)
        case "launchctl": return only(["list", "print"], or: "change what runs by itself")
        case "defaults": return only(["read*", "domains", "find"], or: settings)
        case "diskutil": return only(["list", "info"], or: "change or erase a disk")
        case "tmutil": return only(["status", "latestbackup", "listbackups", "destinationinfo"], or: "change your backups")
        case "sudo", "su", "doas", "csrutil", "spctl", "tccutil", "systemsetup", "nvram", "profiles", "dscl", "sysadminctl", "crontab", "at", "chown", "chflags", "fdesetup", "passwd": return .ask(settings)
        case "shutdown", "reboot", "halt": return .ask("shut down or restart the Mac")
        case "kill", "killall", "pkill": return .ask("force something to quit")
        case "security": return .ask("open saved passwords, keys or conversations")
        case "brew": return only(["list", "info", "search", "--version", "outdated"], or: "install or remove software")
        case "npm", "pnpm", "yarn", "pip", "pip3", "pipx", "gem", "cargo", "uv":
            return words.contains { ["install", "i", "add", "uninstall", "remove", "update", "publish"].contains($0) } ? .ask("install or remove software") : nil
        case "npx", "uvx", "installer", "softwareupdate", "hdiutil", "mas": return .ask("install or run downloaded software")
        case "ssh", "scp", "sftp", "ftp", "rsync", "mail", "mailx", "sendmail", "nc", "ncat", "telnet", "wget": return .ask("send or fetch data over the internet")
        case "gh": return words.count > 1 && first != "auth" && ["list", "view", "status", "checks", "diff"].contains(words[1]) ? .free : .ask("change or publish something on GitHub")
        case "git":
            var rest = words[...]
            while let word = rest.first, word.hasPrefix("-") { rest = rest.dropFirst(["-C", "-c"].contains(word) ? 2 : 1) }
            return rest.first == "push" ? .ask("publish your changes with git") : nil
        case "curl": return curl(words, afterWeb)
        case "rm", "rmdir", "unlink", "trash": return !paths.isEmpty && paths.allSatisfy { isOwn($0) && !$0.contains("*") } ? nil : .ask("delete something")
        case "mkdir", "touch":
            if paths.allSatisfy(isOwn) { return nil }
            return afterWeb || paths.contains { isPrivate($0) || program.hasSuffix("touch") && exists($0) } ? .ask("change your files") : .free
        case "mv", "cp":
            if paths.allSatisfy(isOwn) { return nil }
            if afterWeb { return .ask("move or copy files after reading web pages") }
            if paths.contains(where: { isPrivate($0) || holdsSecrets($0) }) { return .ask("move or copy settings or private files") }
            if words.contains(where: { $0.contains(#/^-\w*n\w*$/#) }) { return .free }
            guard paths.count == 2, !paths[0].contains(#/[*?\[]/#) else { return .ask("move or copy files, which could replace others") }
            var isFolder: ObjCBool = false
            let isInto = FileManager.default.fileExists(atPath: paths[1], isDirectory: &isFolder) && isFolder.boolValue
            return exists(isInto ? paths[1] + "/" + (paths[0] as NSString).lastPathComponent : paths[1]) ? .ask("replace a file") : .free
        default: return nil
        }
    }

    private static let launchable: Set<String> = ["command", "sh", "zsh", "bash", "tool", "terminal", "scpt", "scptd", "applescript", "workflow", "action", "shortcut", "pkg", "mpkg", "dmg", "iso", "jar", "webloc", "inetloc", "url", "fileloc", "mobileconfig", "prefpane", "py", "rb", "pl"]

    private static func open(_ words: [String], _ afterWeb: Bool) -> Verdict {
        var app = "", targets: [String] = [], rest = words[...]
        while let word = rest.popFirst() {
            switch word {
            case "-a", "-b": app = rest.popFirst() ?? ""
            case "-g", "-n", "-R", "-F", "-j": break
            case _ where word.hasPrefix("-"): return .ask("open something in an unusual way")
            default: targets.append(word)
            }
        }
        if app.contains("/"), !isInstalled(full(app)) { return .ask("open an app from an unusual place") }
        if !targets.isEmpty, let shell = reach(app), shell.isShell { return .ask("run something in \(shell)") }
        for target in targets {
            if let scheme = target.firstMatch(of: #/^([a-zA-Z][\w+.\-]*):/#)?.1.lowercased() {
                if ["tel", "facetime", "facetime-audio", "sms", "imessage"].contains(scheme) { return .ask("call or message someone") }
                if ["file", "ssh", "javascript", "data", "applescript", "shortcuts", "vnc", "smb", "afp", "ftp"].contains(scheme) { return .ask("open something in an unusual way") }
                if carriesData(target) { return .ask("send data to a web page") }
                continue
            }
            let path = full(target), kind = (path as NSString).pathExtension.lowercased()
            if kind == "app" {
                if isInstalled(path) { continue }
                return .ask("open an app from an unusual place")
            }
            var isFolder: ObjCBool = false
            let isFile = FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && !isFolder.boolValue
            if path.contains(#/[*?\[$]/#) || launchable.contains(kind) || isFile && FileManager.default.isExecutableFile(atPath: path) { return .ask("open something that can run commands") }
            if afterWeb, ["html", "htm", "xhtml", "svg"].contains(kind) { return .ask("open a page made after reading web pages") } // it could send out what it holds
            if holdsSecrets(path) { return .ask("open saved passwords, keys or conversations") }
        }
        return .free
    }

    /// Only fetching a page is free.
    private static func curl(_ words: [String], _ afterWeb: Bool) -> Verdict {
        let send = Verdict.ask("send or fetch data over the internet")
        var rest = words[...]
        while let word = rest.popFirst() {
            if word.contains(#/^-[sSLfkIi]+$/#) || ["--silent", "--location", "--fail", "--compressed", "--show-error", "--head"].contains(word) { continue }
            if word.contains(#/^-[sSLfkIi]*m$/#) || ["--max-time", "--connect-timeout", "-A", "--user-agent"].contains(word) { rest = rest.dropFirst(); continue }
            if word == "-o" || word == "--output" {
                guard let file = rest.popFirst(), file == "/dev/null" || isOwn(full(file)) else { return send }
                continue
            }
            if word.hasPrefix("-") || word.hasPrefix("@") || word.lowercased().hasPrefix("file:") || carriesData(word) { return send }
        }
        return afterWeb ? send : .free
    }

    /// AppleScript can press any button in any app. What it does stands outside the quotes, so a reminder to "buy milk" is no purchase.
    private static func script(_ text: String, _ afterWeb: Bool, _ frontmost: String) -> Verdict {
        let text = text.lowercased().replacing(#/¬\s*/#, with: " "), bare = text.replacing(#/"(?:[^"\\]|\\.)*"/#, with: "\"\"")
        func does(_ pattern: String) -> Bool { bare.range(of: pattern, options: .regularExpression) != nil }
        func says(_ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
        if does(#"\b(?:do shell script|do script|run script|load script|use framework|store script|write|open for access)\b|«"#) { return .ask("run a hidden command") }
        if does(#"\bdelete\b|\btrash\b|\berase\b|key code (?:51|117)\b.*\bcommand|saving no"#) { return .ask("delete or discard something") }
        if does(#"\bsend\b|\bforward\b|\breply\b"#) { return .ask("send a message") }
        if does(#"\b(?:restart|shut\s*down|log\s*out)\b"#) { return .ask("shut down or restart the Mac") }
        if does(#"\blogin items?\b"#) { return .ask("change what runs by itself") }
        if says(#"\b(?:click|perform action|press|select)\b[^\n]*"[^"\n]*\b(?:send|post|publish|share|submit|reply|tweet|buy|pay|purchase|checkout|check out|order|subscribe|book|confirm|delete|remove|erase|discard|sign out|allow|install)\b[^"\n]*""#) { return .ask("press a button that sends, buys or removes something") }
        if says("javascript"), says(#"click\(|submit\(|fetch\(|xmlhttp|sendbeacon|cookie|storage|\.value|eval|location|import\("#) { return .ask("run a script in a web page") }
        let named = text.matches(of: #/\b(?:app|application|process)\s+(?:id\s+)?"([^"]+)"/#).map { (String($0.1).replacing(#/(?:\.app)?\/?$/#, with: "") as NSString).lastPathComponent }
        let apps = named.filter { $0 != "system events" } + [frontmost]
        if does(#"key code (?:36|76)\b|keystroke\b[^\n]*\b(?:return|enter|linefeed)\b|character (?:id )?1[03]\b|keystroke \S+ using [^\n]*shift"#), let app = apps.lazy.compactMap(reach).first { return .ask("press Return in \(app)") }
        if does(#"\bkeystroke\b"#), let app = apps.lazy.compactMap(reach).first(where: \.isShell) { return .ask("type into \(app)") }
        let isSimple = bare.split(whereSeparator: \.isNewline).allSatisfy { $0.contains(#/^\s*(tell app(lication)? ""( to)?|end tell)?\s*(activate|play|pause|playpause|next track|previous track|set volume.*|get volume settings)?\s*$/#) }
        // Reading these is for the user to switch on, and goes through `Lookup`.
        // shortcut: the script of a window that is in front can still read what it shows, until System Events itself needs consent.
        let isHidden = does(#"\bapp(?:lication)?\s*(?:id\s*)?\(|\b(?:tell|to|from)\s+app(?:lication)?\s+(?:id\s+)?(?!"|id\b|process)\S"#) // which app it is only shows when it runs
        if !isSimple, isHidden || named.contains(where: ["mail", "calendar", "ical", "microsoft outlook", "com.apple.mail", "com.apple.ical", "com.microsoft.outlook"].contains) { return .ask(touchesDiary) }
        return afterWeb && !isSimple ? .ask("control an app after reading web pages") : .free
    }

    /// Apps where Return sends a message or runs a command.
    private struct Reach: CustomStringConvertible { let description: String, isShell: Bool }
    private static func reach(_ app: String) -> Reach? {
        let name = app.lowercased()
        let isShell = ["terminal", "iterm", "warp", "ghostty", "kitty", "alacritty", "script editor", "code", "cursor", "xcode", "installer", "claude"].contains { name.hasPrefix($0) }
        let talks = ["mail", "messages", "whatsapp", "telegram", "slack", "discord", "teams", "outlook", "signal", "messenger", "skype", "zoom", "facetime", "spark"].contains { name.contains($0) }
        return isShell || talks ? Reach(description: app.capitalized, isShell: isShell) : nil
    }

    /// The simple commands of a line, each as words without their quotes. Nil if it takes a real shell to understand it.
    static func split(_ text: String) -> [[String]]? {
        var parts: [[String]] = [[]], word: String?, quote: Character?
        var characters = Array(text.replacing("\\\n", with: " ").replacing(#/\s*(?:[12]?>\s*\/dev\/null|2>&1)(?=\s|$|[;|&])/#, with: ""))[...]
        func endWord() { if let done = word { parts[parts.count - 1].append(done); word = nil } }
        func endPart() { endWord(); if parts.last?.isEmpty == false { parts.append([]) } }
        while let c = characters.popFirst() {
            if quote == "'" { if c == "'" { quote = nil } else { word = (word ?? "") + String(c) }; continue }
            if c == "`" || c == "$" {
                guard c == "$", characters.starts(with: "HOME") else { return nil }
                characters = characters.dropFirst(4)
                word = (word ?? "") + home
                continue
            }
            if c == "\\" {
                let next = characters.popFirst().map(String.init) ?? ""
                word = (word ?? "") + (quote == "\"" && !["\"", "\\", "$", "`"].contains(next) ? "\\" : "") + next
                continue
            }
            if quote == "\"" { if c == "\"" { quote = nil } else { word = (word ?? "") + String(c) }; continue }
            switch c {
            case "'", "\"": quote = c; word = word ?? ""
            case " ", "\t": endWord()
            case "\n", ";": endPart()
            case "|": if characters.first == "|" { characters.removeFirst() }; endPart()
            case "&":
                guard characters.first == "&" else { return nil }
                characters.removeFirst()
                endPart()
            case "<", ">", "(", ")", "{", "}": return nil
            case "#" where word == nil: return nil
            default: word = (word ?? "") + String(c)
            }
        }
        endPart()
        parts.removeAll(where: \.isEmpty)
        guard quote == nil, !parts.isEmpty else { return nil }
        // After "cd", a relative path means a file in the new folder.
        guard parts.contains(where: { $0[0] == "cd" }) else { return parts }
        guard parts[0].count == 2, parts[0][0] == "cd", parts.count(where: { $0[0] == "cd" }) == 1 else { return nil }
        let folder = full(parts[0][1])
        return parts.enumerated().map { index, part in
            guard index > 0, !readers.contains(part[0]) else { return part }
            return [part[0]] + part.dropFirst().map { $0.contains(#/^[\-\/~]|:|^$/#) || part[0] == "osascript" && $0.contains(" ") ? $0 : folder + "/" + $0 }
        }
    }

    // MARK: The box

    /// Runs a command so that macOS itself keeps it from changing, sending or controlling anything.
    static func box(_ command: String) -> String {
        func quoted(_ text: String) -> String { "'" + text.replacing("'", with: "'\\''") + "'" }
        return "/usr/bin/sandbox-exec -p \(quoted(profile)) /bin/zsh -c \(quoted(command))"
    }
    private static let secretPlaces = [".ssh", ".aws", ".gnupg", ".netrc", ".git-credentials", ".npmrc", ".pypirc", ".kube", ".docker", ".config/gh", ".config/gcloud", ".claude", ".claude.json", ".codex",
                                       "Library/Keychains", "Library/Cookies", "Library/Mail", "Library/Calendars", "Library/Group Containers/group.com.apple.calendar", "Library/Messages", "Library/Safari", "Library/Application Support/Google", "Library/Application Support/Firefox",
                                       "Library/Application Support/BraveSoftware", "Library/Application Support/Arc", "Library/Application Support/Microsoft Edge", "Library/Application Support/Eris/activity.json", "Library/Application Support/Eris/conversations"]
    private static let profile: String = {
        func path(_ text: String) -> String { "\"" + text.replacing("\\", with: "\\\\").replacing("\"", with: "\\\"") + "\"" }
        let own = [workspace, reports].map { $0.resolvingSymlinksInPath().path } + ["/private/tmp", "/private/var/folders"]
        let doors = ["/usr/bin/open", "/usr/bin/osascript", "/bin/launchctl", "/usr/bin/crontab", "/usr/bin/at", "/usr/bin/security", "/usr/bin/shortcuts", "/usr/bin/automator", "/usr/sbin/screencapture"]
        return """
        (version 1)
        (allow default)
        (deny file-write*)
        (allow file-write* \(own.map { "(subpath \(path($0)))" }.joined(separator: " ")) (literal "/dev/null") (literal "/dev/tty") (subpath "/dev/fd"))
        (deny file-read* \(secretPlaces.map { "(subpath \(path(home + "/" + $0)))" }.joined(separator: " ")))
        (deny network*)
        (allow network-bind network-inbound (local ip "localhost:*"))
        (allow network-outbound (remote ip "localhost:*"))
        (deny mach-lookup (global-name-regex #"^com\\.apple\\.(calaccessd|CalendarAgent)"))
        (deny appleevent-send)
        (deny lsopen)
        (deny job-creation)
        (deny signal (target others))
        (deny process-exec \(doors.map { "(literal \"\($0)\")" }.joined(separator: " ")))
        """
    }()

    // MARK: Places

    static func full(_ path: String) -> String {
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath, relativeTo: workspace).standardizedFileURL.resolvingSymlinksInPath().path
    }
    static func isOwn(_ path: String) -> Bool {
        [workspace, reports].map { $0.resolvingSymlinksInPath().path.lowercased() }.contains { path.lowercased() == $0 || path.lowercased().hasPrefix($0 + "/") }
    }
    private static func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }
    private static func isInstalled(_ path: String) -> Bool { ["/Applications/", "/System/", home + "/Applications/"].contains { path.hasPrefix($0) } }
    /// Settings, hidden files, what the assistant remembers, and everything outside the home folder.
    private static func isPrivate(_ path: String) -> Bool {
        let path = path.lowercased(), home = home.lowercased()
        guard path.hasPrefix(home + "/") else { return !path.hasPrefix("/private/tmp/") && !path.hasPrefix("/tmp/") && !path.hasPrefix("/volumes/") }
        let rest = path.dropFirst(home.count)
        return rest.contains("/.") || rest.hasPrefix("/library/") || rest.hasPrefix("/applications/") || rest.hasPrefix("/eris/memory")
    }
    private static func holdsSecrets(_ text: String) -> Bool {
        text.lowercased().replacing("\\", with: "").contains(#/\.ssh\b|\.aws\b|\.gnupg|\.netrc|(?:^|[\s\/"'])\.env\b|\bid_(?:rsa|ed25519)|keychain|git-credentials|\.npmrc|\.kube|config\/gh\b|login data|\/cookies\b|cookies\.(?:sqlite|binarycookies)|credentials\.json|\.claude\.json|library\/(?:messages|mail|calendars)\b|group\.com\.apple\.calendar|auth\.json|application support\/eris(?:\/conversations|\/activity|\/?["']?(?:\s|$))/#)
    }
    /// A long query can carry away what was read before.
    private static func carriesData(_ url: String) -> Bool { url.contains("$") || (url.firstIndex(of: "?").map { url[$0...].count } ?? 0) > 200 || url.count > 600 }
}
