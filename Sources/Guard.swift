import AppKit

/// One action the AI wants to take, before it happens.
struct Step: Equatable {
    let id: String // of the question; empty if it is only to be noted
    let tool: String
    let input: [String: String]
    var timeout: Int? // of a command, in milliseconds
    var use = "" // what the AI calls it when it tells that it is over

    /// What it will really do, not the AI's own description of it.
    var detail: String { input["command"] ?? input["file_path"] ?? input["url"] ?? input["query"] ?? input["pattern"] ?? input["description"] ?? "" }
}

/// An action that waits until the user holds the key. A spoken "yes" is not enough: anyone, or a video, could say it.
final class Approval: Identifiable {
    let id = UUID()
    let job: Job
    let concern: String, detail: String
    let level: Level
    let grant: Grant? // what could be allowed for longer
    let isAboutNote: Bool // the AI doesn't wait for this one
    let showsAll: Bool // what leaves this Mac may not be cut in the middle
    /// A note that doesn't fit under the orb is only allowed in the command centre, where all of it can be read.
    var isLong: Bool { (isAboutNote || showsAll) && detail.unicodeScalars.reduce(0) { $0 + ($1.value > 0x2FF ? 2 : 1) } > 150 || showsAll && detail.contains("\n  ") }
    var wasAnnounced = false
    var isResting = false // nobody came, so it is off the screen until the user is back
    var shownAt: Date? // on screen, so that holding the key can mean it
    private var answer: ((Bool, Span?) -> Void)?

    init(job: Job, concern: String, detail: String, level: Level, grant: Grant?, isAboutNote: Bool = false, showsAll: Bool = false, answer: @escaping (Bool, Span?) -> Void) {
        self.level = level
        self.grant = grant
        self.isAboutNote = isAboutNote
        self.showsAll = showsAll
        self.job = job
        self.concern = concern
        self.detail = detail
        self.answer = answer
    }
    func reply(_ isAllowed: Bool, for span: Span? = nil) {
        let once = answer
        answer = nil
        once?(isAllowed, span)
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

    private static let replaces = "replace a file", changesAfterWeb = "change a file after reading web pages"
    private static let holdsKey = "hold down a key, which could answer this question"
    static let touchesDiary = "read or change your calendar or email"

    /// An address can carry away what was read in the calendar or email.
    /// `sites` are those the user allowed since, in the same conversation.
    static func verdict(_ step: Step, prompt: String = "", afterWeb: Bool = false, afterFiles: Bool = false, afterPrivate: Bool, sites: Set<String> = [], frontmost: String? = NSWorkspace.shared.frontmostApplication?.localizedName) -> Verdict {
        let verdict = verdict(step, prompt: prompt, afterWeb: afterWeb, frontmost: frontmost)
        guard afterPrivate else { return afterFiles && verdict == .free ? leak(step, prompt.lowercased(), sites) ?? verdict : verdict }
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
            if afterWeb { return .ask(changesAfterWeb) }
            return step.tool == "Write" && exists(path) ? .ask(replaces) : .free
        case "Read", "Grep", "Glob":
            // What Grep looks for is not a place. A place counts as written, and as where it really leads.
            let written = [step.input["file_path"], step.input["path"], step.input["glob"], step.tool == "Glob" ? step.input["pattern"] : nil].compactMap { $0 }
            let places = [step.input["file_path"], step.input["path"]].compactMap { $0.map(full) }
            if written.contains(where: holdsSecrets) || places.contains(where: isSecret) { return .ask("open saved passwords, keys, conversations or old notes") }
            return step.tool == "Grep" && places.contains(where: leadsToSecrets) ? .ask("search inside all your files, also private ones") : .free
        case "WebFetch": return carriesData(step.input["url"] ?? "") ? .ask("send data to a web page") : .free
        case "WebSearch", "Task", "Agent", "TodoWrite": return .free
        case Touch.tool: return .ask(step.input["concern"] ?? "touch a window")
        case Use.tool: return .ask(step.input["concern"] ?? "use a connection")
        default: return .ask("use “\(step.tool)”, which I don't know")
        }
    }

    // MARK: Levels

    /// What isn't known counts as serious.
    static func level(_ step: Step, _ verdict: Verdict) -> Level {
        if step.tool == Touch.tool {
            guard let kind = step.input["do"].flatMap(Touch.Kind.init) else { return .serious }
            return Touch.isSerious(kind, step.input["name"] ?? "", choice: step.input["choice"] ?? "", app: step.input["app"] ?? "") ? .serious : kind == .scroll ? .everyday : .personal
        }
        if step.tool == Use.tool { return step.input["level"] == "" ? .personal : .serious }
        if case .ask(let concern) = verdict {
            if [replaces, "change a file ", "change your files", "move or copy files"].contains(where: concern.hasPrefix) { return .files }
            return [touchesDiary, "open a web page after ", "open a page made after ", "control an app after ", "take a picture of your screen", "search inside all your files"].contains(where: concern.hasPrefix) ? .personal : .serious
        }
        switch step.tool {
        case "WebSearch", "WebFetch", "Task", "Agent", "TodoWrite": return .open
        case "Bash" where verdict == .free:
            let programs = Set((split(step.input["command"] ?? "") ?? [["osascript"]]).map { ($0[0] as NSString).lastPathComponent })
            if readsFiles(step) { return programs.contains("osascript") ? .personal : .files } // what an app shows
            return programs.isSubset(of: ["curl"]) ? .open : programs.isDisjoint(with: ["mkdir", "touch", "cp", "mv"]) ? .everyday : .files
        default: return .files
        }
    }

    /// What the user may allow for longer than once. Whatever is serious is asked each time.
    static func grant(_ step: Step, _ verdict: Verdict) -> Grant? {
        guard case .ask(let concern) = verdict, level(step, verdict) != .serious else { return nil }
        if step.tool == Touch.tool { // what stands on a page can have any name, so there nothing is allowed for longer
            guard let kind = step.input["do"].flatMap(Touch.Kind.init), step.input["apart"] == nil, Touch.isHarmless(kind, step.input["name"] ?? "", choice: step.input["choice"] ?? "") else { return nil }
            return step.input["page"] == nil ? step.input["app"].flatMap { staysPut($0) && !Touch.isApart($0) ? Grant(kind: .window, place: $0) : nil } : nil
        }
        if step.tool == Use.tool { return step.input["grant"].map { Grant(kind: .tool, place: $0) } }
        if concern == opensSite { return site(step).map { Grant(kind: .site, place: $0) } }
        if step.tool == "Bash" {
            let command = step.input["command"] ?? ""
            if controlsApp.contains(concern) { return app(command).map { Grant(kind: .app, place: $0) } }
            // Word for word, so it has to say all of what it does.
            return level(step, verdict) == .files && command.count <= 300 && !command.contains(#/[*?\[$`\n]/#) && Memory.shown(command) == command ? Grant(kind: .command, place: command) : nil
        }
        guard [replaces, changesAfterWeb].contains(concern), let file = file(step) else { return nil }
        let folder = (file as NSString).deletingLastPathComponent
        return folder.lowercased().hasPrefix(home.lowercased() + "/") ? Grant(kind: .folder, place: folder) : nil // the home folder itself would be nearly everything
    }
    private static let controlsApp = ["control an app after reading web pages", "control an app after reading your files"]
    /// The only app a script controls, if nothing else about it needs an OK. None that could send on what was read, such as a browser or a chat.
    private static func app(_ command: String) -> String? {
        guard verdict(Step(id: "1", tool: "Bash", input: ["command": command]), frontmost: "") == .free, !command.contains(#/https?:|\burl\b|javascript/#.ignoresCase()) else { return nil }
        let named = Set(command.matches(of: #/\b(?:app|application|process)\s+"([^"]+)"/#.ignoresCase()).map { String($0.1) })
        guard named.count == 1, let app = named.first, app.lowercased() != "system events", staysPut(app) else { return nil }
        return app
    }
    /// Not a browser, a chat or a terminal.
    private static func staysPut(_ app: String) -> Bool { !app.isEmpty && app.count <= 60 && reach(app.lowercased()) == nil && !app.contains(#/safari|chrome|firefox|brave|edge|opera|arc|browser|finder|mail|outlook/#.ignoresCase()) && !Elements.isBrowser(app) }

    /// The one that a step writes.
    static func file(_ step: Step) -> String? {
        guard ["Write", "Edit", "MultiEdit", "NotebookEdit"].contains(step.tool) else { return nil }
        return (step.input["file_path"] ?? step.input["notebook_path"]).map(full)
    }

    // MARK: Files that must not leak

    static let opensSite = "open a web page after reading your files"

    /// Whether what comes back may hold something of the user's. Eris's own folder doesn't count, unless a file there is older than the conversation:
    /// nobody knows what it was made from.
    static func readsFiles(_ step: Step, since: Date = .distantPast) -> Bool {
        func isClean(_ path: String) -> Bool { isAnswer(path) || isOwn(path) && !isOlder(path, than: since) }
        switch step.tool {
        case "Read", "Grep", "Glob":
            let places = [step.input["file_path"], step.input["path"], step.tool == "Glob" ? step.input["pattern"] : nil].compactMap { $0.map(full) }
            return !(places.isEmpty ? [full(workspace.path)] : places).allSatisfy(isClean)
        case "Bash":
            let command = step.input["command"] ?? ""
            if let script = hereScript(command) { return !isShortcut(script) }
            guard let parts = split(command) else { return true }
            return parts.contains { part in
                switch part[0] {
                case "open", "say", "afplay", "pbcopy", "brightness", "SwitchAudioSource", "caffeinate", "date", "true", "sleep", "uptime", "whoami", "which", "sw_vers", "pwd", "df", "mkdir", "rm", "pmset", "networksetup", "curl", "cliclick", "brew": return false
                case "osascript": return !isShortcut(script(in: part) ?? "?")
                case "ps", "system_profiler", "ioreg": return true
                case "cp", "mv", "cd", "touch", _ where readers.contains(part[0]):
                    // A pattern stands for any file of its folder.
                    let searchesAll = part[0].hasSuffix("grep") && part.contains { $0.contains(#/^-\w*[rRd]|^--(?:rec|deref|dir)/#) }
                    return searchesAll && !isClean(full(workspace.path)) || !part.dropFirst().allSatisfy { word in
                        if word.hasPrefix("-") { return !word.contains("/") }
                        let path = full(word)
                        return isClean(path.split(separator: "/", omittingEmptySubsequences: false).prefix { !hasPattern(String($0)) }.joined(separator: "/"))
                    }
                default: return true
                }
            }
        case "Write", "Edit", "MultiEdit", "NotebookEdit", "WebFetch", "WebSearch", "Task", "Agent", "TodoWrite": return false
        default: return true
        }
    }

    /// Of a folder, whether anything in it is.
    private static func isOlder(_ path: String, than date: Date) -> Bool {
        func isOld(_ path: String) -> Bool { ((try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date).map { $0 < date } ?? false }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue else { return isOld(path) }
        return FileManager.default.enumerator(atPath: path)?.contains {
            var isFolder: ObjCBool = false
            let file = path + "/" + ($0 as? String ?? "")
            return FileManager.default.fileExists(atPath: file, isDirectory: &isFolder) && !isFolder.boolValue && isOld(file)
        } ?? false
    }

    /// The site that a step opens, if it is a single one and nothing is hidden around its name.
    static func site(_ step: Step) -> String? {
        if step.tool == "WebFetch" { return site(step.input["url"] ?? "") }
        let addresses = (split(step.input["command"] ?? "") ?? []).filter { $0[0] == "open" }.flatMap { $0 }.filter { $0.lowercased().hasPrefix("http") }
        return addresses.count == 1 ? site(addresses[0]) : nil
    }
    private static func site(_ address: String) -> String? {
        guard let parts = URLComponents(string: address), ["http", "https"].contains(parts.scheme?.lowercased()), parts.user == nil, parts.port == nil, let host = parts.host?.lowercased(), !host.isEmpty else { return nil }
        return host
    }
    /// Home pages, searches, and sites that the user named or allowed.
    private static func isKnown(_ address: String, _ prompt: String, _ sites: Set<String>) -> Bool {
        // Nothing fits into the name of a site itself, but it does into what stands before it, as in my-secret.example.com.
        if address.wholeMatch(of: #/https?:\/\/(?:www\.)?[a-z0-9\-]+\.(?:(?:co|com|org|net|ac|gov|edu)\.(?:uk|au|nz|za|jp|kr|in|il|br|mx|ar|tr|sg|hk|tw|cn|my|pk|ng|eg|sa|ua|pl|ph|vn)|[a-z]{2,})\/?/#.ignoresCase()) != nil { return true }
        // Only the search engine sees what is searched for, as with a web search.
        if address.wholeMatch(of: #/https:\/\/(?:(?:www\.)?google\.com\/(?:search|maps\/search\/)|(?:www\.)?youtube\.com\/results|(?:www\.)?bing\.com\/search|maps\.apple\.com\/)\?[^#]*/#) != nil, address.removingPercentEncoding?.lowercased().contains("btni") == false { return true } // that one goes on to the first result
        guard let site = site(address) else { return false }
        if sites.contains(site) { return true }
        // "readme.md" in a request is a file, not a site in Moldova.
        let bare = site.hasPrefix("www.") ? String(site.dropFirst(4)) : site, isLikeFile = bare.contains(#/\.(?:md|sh|py|rs|pl|zip|mov|app|cc|ps|pub|ai|ml|so|tf)$/#)
        return prompt.range(of: (isLikeFile ? "(?:https?://|\\bwww\\.)" : "(?<![\\w.@-])(?:www\\.)?") + NSRegularExpression.escapedPattern(for: bare) + "(?![\\w-]|\\.\\w)", options: .regularExpression) != nil
    }

    /// Any file can be written to trick the AI into reading others and sending them out. An address carries whatever is put into it, and so does what is typed.
    private static func leak(_ step: Step, _ prompt: String, _ sites: Set<String>) -> Verdict? {
        if step.tool == "WebFetch" { return isKnown(step.input["url"] ?? "", prompt, sites) ? nil : .ask(opensSite) }
        guard step.tool == "Bash", let command = step.input["command"] else { return nil }
        let control = Verdict.ask("control an app after reading your files")
        if let script = hereScript(command) { return staysHere(script) ? nil : control }
        guard let parts = split(command) else { return control }
        for part in parts { // as the shell takes them, without the quotes that can cut a word in pieces
            switch (part[0] as NSString).lastPathComponent {
            case "curl": return .ask(opensSite)
            case "cliclick": return control // a click can be on "Paste"
            case "osascript": if script(in: part).map(staysHere) != true { return control }
            case "open":
                for (index, word) in part.enumerated().dropFirst() where !word.hasPrefix("-") && !["-a", "-b"].contains(part[index - 1]) {
                    if let scheme = word.firstMatch(of: #/^([a-zA-Z][\w+.\-]*):/#)?.1.lowercased() {
                        if !["mailto", "x-apple.systempreferences", "spotify", "music", "maps", "itms-apps"].contains(scheme), !isKnown(word, prompt, sites) { return .ask(opensSite) }
                    } else if loadsPages(full(word)) { return .ask("open a page made after reading your files") }
                }
            default: break
            }
        }
        return nil
    }
    /// Such a file can send out what it holds when it is opened. In its own folder, where Eris makes them, only the kinds known not to are fine.
    private static func loadsPages(_ path: String) -> Bool {
        let kind = (path as NSString).pathExtension.lowercased()
        var isFolder: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue { return false }
        return pageKinds.contains(kind) || isOwn(path) && !["txt", "md", "pdf", "csv", "tsv", "json", "log", "png", "jpg", "jpeg", "gif", "webp", "heic", "mp3", "m4a", "wav", "mp4"].contains(kind)
    }
    private static let pageKinds: Set<String> = ["html", "htm", "xhtml", "xht", "shtml", "mht", "mhtml", "svg", "xml", "webarchive", "eml", "emlx", "m3u", "m3u8", "pls", "rtf", "rtfd", "doc", "xls", "xspf"]

    private static func hereScript(_ command: String) -> String? {
        guard let match = command.wholeMatch(of: #/\s*osascript[ \t]*-?[ \t]*<<-?[ \t]*(["']?)(\w+)\1[ \t]*\n([\s\S]*)\n\2\s*/#) else { return nil }
        let body = String(match.3)
        // The first line with the marker ends the script, and what follows is a command. Without quotes around the marker, the shell also runs commands inside the script.
        guard !body.components(separatedBy: .newlines).contains(where: { $0.trimmingCharacters(in: .whitespaces) == String(match.2) }),
              !match.1.isEmpty || !body.contains(where: "$`\\".contains) else { return nil }
        return body
    }
    /// The lines after each "-e". Nil if there is anything else.
    private static func script(in part: [String]) -> String? {
        let words = part.dropFirst()
        guard !words.isEmpty, words.count % 2 == 0, stride(from: 1, to: part.count, by: 2).allSatisfy({ part[$0] == "-e" }) else { return nil }
        return stride(from: 2, to: part.count, by: 2).map { part[$0] }.joined(separator: "\n")
    }
    /// Media keys, volume, and shortcuts such as ⌘W. They type nothing. Not among them: ⌘V, the key to the menu bar, and those that open a file (⌘O, ⌘↓) or another app (⌘Tab).
    private static func isShortcut(_ script: String) -> Bool {
        script.lowercased().split(whereSeparator: \.isNewline).allSatisfy {
            $0.contains(#/^\s*(?:tell app(?:lication)? "[^"]*"(?: to)?\s*)?(?:tell appearance preferences(?: to)?\s*)?(?:end tell|activate|quit(?: app(?:lication)? "[^"]*")?|delay [\d.]+|play|pause|playpause|next track|previous track|(?:get )?(?:name|artist|album) of current track|(?:get )?player state|set volume [\w ()+\-]+|get volume settings|output volume of \(?get volume settings\)?|set dark mode to [\w ]+|close (?:the )?(?:current |active |front )?(?:tab|window)(?: of (?:the )?(?:front |first )?window(?: \d+)?)?|display notification "[^"]*"(?: with title "[^"]*")?|keystroke "[a-np-uw-z0-9+\-=,.]" using [\w {},]*(?:command|control) down[\w {},]*|key code (?:(?:36|49|51|53|11[569]|12[1346]|14[45])(?: using [\w {},]+)?|(?:48|125)(?: using (?![\w {},]*command)[\w {},]+)?))?\s*$/#)
        }
    }
    /// In lower case, without comments, and with single spaces, because AppleScript doesn't care how many there are. `bare` has nothing between its quotes.
    /// Nil if quotes could be hidden: in a comment over several lines, or in a |name|.
    private static func plain(_ script: String) -> (text: String, bare: String)? {
        var text = "", bare = ""
        var rest = script.lowercased().replacing(#/\r\n?|[\u{85}\u{2028}\u{2029}]/#, with: "\n")[...]
        while let next = rest.first {
            if let quoted = rest.prefixMatch(of: #/"(?:[^"\\]|\\[\s\S])*"/#) {
                (text, bare, rest) = (text + quoted.0, bare + "\"\"", rest[quoted.range.upperBound...])
            } else if let comment = rest.prefixMatch(of: #/(?:--|#)[^\n]*/#) {
                rest = rest[comment.range.upperBound...]
            } else if let space = rest.prefixMatch(of: #/(?:[^\S\n]|¬\s*)+/#) {
                (text, bare, rest) = (text + " ", bare + " ", rest[space.range.upperBound...])
            } else {
                if next == "\"" || next == "|" || rest.hasPrefix("(*") { return nil }
                text.append(next)
                bare.append(next)
                rest = rest.dropFirst()
            }
        }
        return (text, bare)
    }
    /// The app on the user's list that a step would look at or control. Opening and quitting it is fine.
    static func excluded(_ step: Step, front: (name: String, id: String?)?) -> String? {
        guard !Excluded.all.isEmpty, step.tool == "Bash", case let command = step.input["command"] ?? "" else { return nil }
        let parts = hereScript(command).map { [["osascript", "-e", $0]] } ?? split(command) ?? (command.contains(#/osascript|cliclick|screencapture/#) ? [["osascript", "-e", command]] : [])
        var inFront = front.flatMap { Excluded.name(ofApp: $0.name, id: $0.id) }
        for part in parts {
            switch (part[0] as NSString).lastPathComponent {
            case "open": inFront = Excluded.name(openedBy: Array(part.dropFirst()))
            case "osascript":
                // In any other form, such as another language or a script from a pipe, everything counts.
                let text = script(in: part) ?? ([command] + part.dropFirst() + part.dropFirst().compactMap { exists(full($0)) ? try? String(contentsOfFile: full($0), encoding: .utf8) : nil }).joined(separator: "\n")
                let app = Excluded.name(in: text)
                if plain(text)?.bare.split(whereSeparator: \.isNewline).allSatisfy({ $0.contains(#/^\s*(?:tell app(?:lication)? (?:id )?""(?: to)?)?\s*(?:activate|quit|end tell|quit app(?:lication)? "")?\s*$/#) }) == true {
                    if text.lowercased().contains("activate") { inFront = app }
                    continue
                }
                if let app { return app }
                guard text.lowercased().contains(#/system events|keystroke|key code/#) else { continue }
                if let inFront { return inFront }
                // Which one it is, only shows when it runs. The one in front is known.
                if text.lowercased().replacing(#/process(?:es)? whose frontmost (?:is|=) true/#, with: "").contains(#/\bprocess(?:es)?\b(?!\s*")/#) { return Excluded.all.values.sorted().joined(separator: " or ") }
            case "cliclick", "screencapture": if let inFront { return inFront }
            default: break
            }
        }
        return nil
    }
    /// A script that types nothing and leads nowhere: shortcuts, or apps that keep things on this Mac.
    private static func staysHere(_ script: String) -> Bool {
        if isShortcut(script) { return true }
        guard let (text, bare) = plain(script) else { return false }
        let apps = text.matches(of: #/\b(?:app|application|process)\s+(?:id\s+)?"([^"]+)"/#).map { String($0.1) }
        return !apps.isEmpty && apps.allSatisfy(["notes", "reminders", "finder", "music", "spotify", "photos", "preview", "textedit", "pages", "numbers", "keynote"].contains)
            && !bare.contains(#/&|keystroke|key code|click|\burl\b|location|javascript|\bmount\b|\bserver\b|\bmachine\b|\bvolume ""|\bopen\b|\bdownload\b|\bas (?:text|string)\b/#)
            && !text.contains(#/<\w[^>]*=|<style|@import/#) // a note can hold a picture from the web
            && !(bare.contains(#/\b(?:import|add)\b/#) && text.contains(#/:\/|\.(?:x?html?|xht|shtml|mht|svg|xml|webarchive|eml|m3u8?|pls|rtfd?|doc)\b/#))
    }

    // MARK: Commands

    /// Whether a sign could be missed here that the shell or AppleScript sees: Swift takes a quote with an accent on it for one character, and a line end of Windows too.
    /// AppleScript also takes U+FEFF for a space.
    private static func hidesSigns(_ text: String, isFile: Bool = false) -> Bool {
        text.unicodeScalars.contains("\u{FEFF}") || text.contains { sign in
            guard let first = sign.unicodeScalars.first, first.isASCII, !(isFile && sign == "\r\n") else { return false }
            return sign == "\r" && !isFile || sign.unicodeScalars.count > 1 && !first.properties.isAlphabetic && !("0"..."9").contains(first)
        }
    }
    private static func command(_ text: String, _ prompt: String, _ afterWeb: Bool, _ frontmost: String) -> Verdict {
        if hidesSigns(text) { return .ask("run a hidden command") }
        if let lines = hereScript(text) { return switchesApp(lines) ? .ask("press keys in another app") : script(lines, afterWeb, frontmost) }
        guard let parts = split(text) else { return .boxed }
        // An app that the same command opens will be in front by the time a key is pressed.
        let opens = parts.filter { ($0[0] as NSString).lastPathComponent == "open" }
        let opened = opens.flatMap { zip($0, $0.dropFirst()) }.first { ["-a", "-b"].contains($0.0) && reach($0.1) != nil }?.1
            ?? (opens.contains { $0.contains { $0.lowercased().hasPrefix("mailto:") } } ? "mail" : nil)
        // So will one that an earlier script brings up.
        let activated = parts.filter { ($0[0] as NSString).lastPathComponent == "osascript" }.map { $0.joined(separator: " ").lowercased() }.filter { $0.contains("activate") }
            .flatMap { $0.matches(of: #/\b(?:app|application)\s+(?:id\s+)?"([^"]+)"/#).map { String($0.1) } }.first { reach(($0 as NSString).lastPathComponent) != nil }
        let frontmost = opened?.lowercased() ?? activated ?? frontmost
        if switchesApp(parts.joined().joined(separator: "\n")) { return .ask("press keys in another app") }
        let verdicts = parts.map { verdict(program: $0[0], Array($0.dropFirst()), prompt, afterWeb, frontmost) }
        // The most serious of them is what the user has to know.
        let asks = verdicts.compactMap { $0 }.filter { if case .ask = $0 { true } else { false } }, step = Step(id: "", tool: "Bash", input: [:])
        if let most = asks.map({ level(step, $0).rawValue }).max() { return asks.first { level(step, $0).rawValue == most }! }
        guard !verdicts.contains(where: { $0 == nil }), verdicts.contains(.free) else { return .boxed }
        return holdsSecrets(text) ? .ask("open saved passwords, keys, conversations or old notes") : .free
    }

    /// ⌘Tab and then more keys: nobody can say which app gets those.
    private static func switchesApp(_ text: String) -> Bool {
        let text = text.lowercased().replacing(#/[^\S\n]+/#, with: " ")
        // Spotlight and the Dock open any app, and what is typed next goes there.
        if text.contains(#/(?:key code 49|keystroke (?:space|" "))[^\n]*command|key code (?:118|131|160|177)\b/#) || text.contains("\"dock\"") && text.contains(#/\bkey code\b|\bkeystroke\b/#) { return true }
        return text.contains(#/(?:key code 48|keystroke tab)\b[^\n]*command/#) && text.matches(of: #/\b(?:key code|keystroke)\b/#).count > 1
    }

    private static let readers: Set<String> = ["ls", "cat", "head", "tail", "wc", "grep", "egrep", "date", "echo", "printf", "pwd", "cd", "which", "file", "stat", "du", "df", "uptime", "whoami",
                                               "cut", "tr", "jq", "sleep", "true", "test", "[", "basename", "dirname", "mdls", "sw_vers", "ps", "system_profiler", "ioreg"]

    /// `boxed` means that it only reads, so it may also stand next to a loose command. Nil means unknown.
    private static func verdict(program: String, _ words: [String], _ prompt: String, _ afterWeb: Bool, _ frontmost: String) -> Verdict? {
        let first = words.first ?? "", paths = words.filter { !$0.hasPrefix("-") }.map(full), settings = "change system settings"
        func only(_ allowed: [String], or concern: String) -> Verdict { allowed.contains { first == $0 || $0.hasSuffix("*") && first.hasPrefix($0.dropLast()) } ? .free : .ask(concern) }
        // "./say" is not the Mac's own "say", but anything.
        guard !program.contains("/") || ["/bin", "/usr/bin", "/sbin", "/usr/sbin", "/usr/local/bin", "/opt/homebrew/bin"].contains((program as NSString).deletingLastPathComponent) else { return nil }
        switch (program as NSString).lastPathComponent {
        case "ps" where words.enumerated().allSatisfy({ index, word in // macOS lets it run in no box. Others of its options show what programs keep in their environment
            word.contains(#/^(?:-?(?:aux|ax|auxc|axc)|-(?:A|e|ef|r|m|c|p|o|Ao|eo|axo)|\d+)$/#) || index > 0 && words[index - 1].hasSuffix("o") && word.contains(#/^[a-z%]+=?(?:,[a-z%]+=?)*$/#) }): return .free
        case let name where readers.contains(name): return .boxed
        case "screencapture": return !afterWeb && ["screenshot", "screen shot", "capture", "picture of"].contains(where: prompt.contains) ? .free : .ask("take a picture of your screen")
        case "caffeinate": return words.allSatisfy { $0.contains(#/^(?:-[a-z]+|\d+)$/#) } ? .free : nil // it can run another program
        case "say" where words.contains { $0.contains(#/^-\w*o|^--(?:out|file|data|net)/#) }: return nil // it can write a file
        case "say", "afplay", "pbcopy", "pbpaste", "brightness", "nowplaying-cli", "SwitchAudioSource": return .free
        case "mdfind": return words.contains { $0.lowercased().contains(#/subject|author|recipient|email|emlx|com\.apple\.(?:mail|ical)|calendar/#) } ? .ask(touchesDiary) : .free
        case "open": return open(words, afterWeb)
        case "osascript":
            var lines: [String] = [], rest = words[...]
            while let word = rest.popFirst() {
                if word == "-e" { lines.append(rest.popFirst() ?? ""); continue }
                guard !word.hasPrefix("-") else { return .ask("run a script in other apps") } // another language
                if lines.isEmpty {
                    // The ending, or a first line with "#!", may make it another language.
                    guard ["", "applescript", "txt"].contains((word as NSString).pathExtension.lowercased()), (try? FileManager.default.attributesOfItem(atPath: full(word)))?[.type] as? FileAttributeType == .typeRegular, let text = try? String(contentsOfFile: full(word), encoding: .utf8), !text.hasPrefix("#!") else { return .ask("run a script in other apps") }
                    lines.append(text)
                }
                break
            }
            guard !lines.isEmpty else { return .ask("run a script in other apps") } // it comes from another command
            return script(lines.joined(separator: "\n"), afterWeb, frontmost)
        case "cliclick":
            if words.contains(where: { $0.hasPrefix("-f") }) { return .ask("click or type from a file") }
            if words.contains(where: { $0.lowercased().contains(#/^kd:.*alt/#) }) { return .ask(holdsKey) }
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
        case "security": return .ask("open saved passwords, keys, conversations or old notes")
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
            if paths.contains(where: hasPattern) { return .ask("change your files") }
            return afterWeb || paths.contains { isPrivate($0) || program.hasSuffix("touch") && exists($0) } ? .ask("change your files") : .free
        case "mv", "cp":
            if paths.allSatisfy(isOwn) { return nil }
            if paths.contains(where: { isPrivate($0) || holdsSecrets($0) }) { return .ask("move or copy settings or private files") }
            if afterWeb { return .ask("move or copy files after reading web pages") }
            // What is in its own folder, it may delete.
            if program.hasSuffix("mv"), let target = paths.last, isOwn(target) { return .ask("move your files into my own folder") }
            // A pattern may only stand for files in a named folder, or it could mean a private place.
            let isNamed = paths.last.map(hasPattern) == false && !paths.contains { hasPattern(($0 as NSString).deletingLastPathComponent) || hasPattern($0) && ($0 as NSString).deletingLastPathComponent == full("~") }
            if isNamed, words.contains(where: { $0.contains(#/^-\w*n\w*$/#) }) { return .free }
            guard isNamed, paths.count == 2, !hasPattern(paths[0]) else { return .ask("move or copy files, which could replace others") }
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
            case "-a", "-b":
                app = rest.popFirst() ?? ""
                if isUnusual(app: app, isID: word == "-b") { return .ask("open an app from an unusual place") }
            case "-g", "-n", "-R", "-F", "-j": break
            case _ where word.hasPrefix("-"): return .ask("open something in an unusual way")
            default: targets.append(word)
            }
        }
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
            if holdsSecrets(path) { return .ask("open saved passwords, keys, conversations or old notes") }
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
        guard !hidesSigns(text, isFile: true), let (text, bare) = plain(text) else { return .ask("run a hidden command") }
        func does(_ pattern: String) -> Bool { bare.range(of: pattern, options: .regularExpression) != nil }
        func says(_ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
        if does(#"\b(?:do shell script|do script|run script|load script|use framework|store script|write|open for access)\b|«"#) { return .ask("run a hidden command") }
        if does(#"\bkey (?:down|up)\b"#) { return .ask(holdsKey) }
        // Keys and buttons have to stand there as they are: what a script puts together, nobody can judge.
        let unclear = Verdict.ask("press keys or buttons I can't check")
        func all(_ start: String, _ form: String) -> Bool { bare.ranges(of: try! Regex("\\b(?:\(start))\\b")).allSatisfy { bare[$0.lowerBound...].prefixMatch(of: try! Regex(form)) != nil } }
        let using = #"(?: using (?:\{[a-z ,]+\}|[a-z]+ down))?[ ]*(?:\n|$)"#
        guard all("key code", #"key code \d+"# + using), all("keystroke", #"keystroke (?:""|return|enter|tab|space)"# + using) else { return unclear }
        guard all("click", #"click (?:at \{\d+, ?\d+\}|(?:the )?(?:[a-z]+ ){1,3}"")"#), all("perform action", #"perform action "" of (?:[a-z]+ ){1,3}""#) else { return unclear }
        if does(#"\bclick\b|\bperform action\b|\bset value\b"#), says(#""system (?:settings|preferences)""#) { return .ask("change system settings") }
        if says(#"(?:key code 12|keystroke "q") using [^\n]*shift"#) { return .ask("shut down or restart the Mac") } // logs out
        // Files that run when opened, places that run by themselves, apps with passwords, and questions for one.
        let names = text.matches(of: #/"([^"\n]*)"/#).map { String($0.1) }
        if names.contains(where: { launchable.contains(($0 as NSString).pathExtension) || $0.contains(#/launch(?:agents|daemons)|(?:^|[/:])\.\w/#) }) { return .ask("open something that can run commands") }
        if does(#"\bhidden answer\b"#) || says(#""(?:passwords|keychain access|1password[^"]*|bitwarden|keepassxc?|lastpass|dashlane)""#) { return .ask("open saved passwords, keys, conversations or old notes") }
        if does(#"\bsystem attribute\b"#) { return .ask("open saved passwords, keys, conversations or old notes") }
        if does(#"(?m)(?:^|\bto |\bthen )[ ]*empty\b"#) { return .ask("delete or discard something") }
        let kept = #"visible|position|size|bounds|minimized|miniaturized|collapsed"#
        if does("\\bset (?:the )?(?!(?:\(kept))\\b)(?:(?! to )[a-z ])+ of (?:every|files|folders|items|documents|notes|reminders|tracks|playlists|photos|albums)\\b")
            || does(#"\brepeat with\b"#) && does(#"\bset (?:the )?(?:body|name|plaintext|completed|rating|contents)\b"#) { return .ask("change many things at once") }
        // An address carries whatever is put into it, and some do more than show a page.
        let settings = bare.matches(of: #/\burl "|\bset (?:the )?url\b|\burl ?:/#).count
        if settings > 0 {
            let given = text.matches(of: #/(?m)(?:\bset (?:the )?url of [a-z0-9 "]+ to |\burl ?: ?)"(https?:[^"\\]*)"(?=\s*(?:[,}]|$))/#).map { String($0.1) }
            guard given.count == settings else { return .ask("open an address I can't check") }
            for address in given { if case .ask(let concern) = open([address], afterWeb) { return .ask(concern) } }
        }
        if bare.contains("&"), text.contains(#/<\w[^>]*=/#) { return .ask("make a page that could send data") }
        if does(#"\bdelete\b|\btrash\b|\berase\b|key code (?:51|117)\b.*\bcommand|saving no"#) { return .ask("delete or discard something") }
        if does(#"\bsend\b|\bforward\b|\breply\b"#) { return .ask("send a message") }
        if does(#"\b(?:restart|shut\s*down|log\s*out)\b"#) { return .ask("shut down or restart the Mac") }
        if does(#"\blogin items?\b"#) { return .ask("change what runs by itself") }
        // What the shell may not do unasked, other apps may not do for it.
        if does(#"\bexecute\b|\brun\b"#) { return .ask("run a script in other apps") }
        if does(#"\bproperty list\b|\bxml\b|\bsave\b[^\n]*\b(?:in|as|to)\b"#) { return .ask("write a file through another app") }
        if does(#"\b(?:move|duplicate)\b"#) { return .ask("move or copy files") }
        for opening in text.matches(of: #/\bopen\b(?! for access)[^\n]*/#).map({ String($0.0) }) {
            if opening.contains(#/^open (?:the )?(?:home|desktop|trash|folder "[^".]*"(?: of (?:home|desktop|folder "[^".]*"))*)\s*$/#) { continue }
            guard let target = opening.wholeMatch(of: #/open (?:location|posix file) "([^"\\]*)"\s*/#) else { return .ask("open something that can run commands") }
            if case .ask(let concern) = open([String(target.1)], afterWeb) { return .ask(concern) }
        }
        if says(#"\b(?:click|perform action|press|select)\b[^\n]*"[^"\n]*\b(?:send|post|publish|share|submit|reply|tweet|buy|pay|purchase|checkout|check out|order|subscribe|book|confirm|delete|remove|erase|discard|sign out|log out|shut down|restart|allow|install|donate|transfer|call|don.t save|turn off|accept|agree|approve|bid|empty|trash|bin|reset|format|grant|run|sell|withdraw|unsubscribe|leave|block)\b[^"\n]*""#) { return .ask("press a button that sends, buys or removes something") }
        if says("javascript"), says(#"click\(|submit\(|fetch\(|xmlhttp|sendbeacon|cookie|storage|\.value|eval|location|import\("#) { return .ask("run a script in a web page") }
        let mentions = text.matches(of: #/\b(?:app|application)\s+(id\s+)?"([^"]+)"/#)
        if mentions.contains(where: { isUnusual(app: String($0.2), isID: $0.1 != nil) }) { return .ask("open an app from an unusual place") }
        let named = text.matches(of: #/\b(?:app|application|process)\s+(?:id\s+)?"([^"]+)"/#).map { (String($0.1).replacing(#/(?:\.app)?\/?$/#, with: "") as NSString).lastPathComponent }
        let apps = named.filter { $0 != "system events" } + [frontmost]
        if does(#"key code (?:36|52|76)\b|keystroke\b[^\n]*\b(?:return|enter|linefeed)\b|character (?:id )?1[03]\b|(?:keystroke|key code) \S+ using [^\n]*shift"#) || says(#"keystroke "[^"]*(?:\\[nr]|\n)"#), let app = apps.lazy.compactMap(reach).first { return .ask("press Return in \(app)") }
        if does(#"\bkeystroke\b"#), let app = apps.lazy.compactMap(reach).first(where: \.isShell) { return .ask("type into \(app)") }
        let isSimple = bare.split(whereSeparator: \.isNewline).allSatisfy { $0.contains(#/^\s*(tell app(lication)? ""( to)?|end tell)?\s*(activate|play|pause|playpause|next track|previous track|set volume.*|get volume settings)?\s*$/#) }
        // Reading these is for the user to switch on, and goes through `Lookup`.
        // shortcut: the script of a window that is in front can still read what it shows, until System Events itself needs consent.
        let isHidden = does(#"\bapp(?:lication)?\s*(?:id\s*)?\(|\b(?:tell|to|from)\s+app(?:lication)?\s+(?:id\s+)?(?!"|id\b|process)\S"#) // which app it is only shows when it runs
        if !isSimple, isHidden || named.contains(where: ["mail", "calendar", "ical", "microsoft outlook", "com.apple.mail", "com.apple.ical", "com.microsoft.outlook"].contains) { return .ask(touchesDiary) }
        if !isSimple, afterWeb { return .ask("control an app after reading web pages") }
        // A list of what is risky is never complete, so every word also has to be known. Names the script makes up itself look like "theNote", "x" or "note_1".
        func isMade(_ name: String) -> Bool { // by the script, and never used like a command
            does("\\b(?:set|copy [^\\n]* to|repeat with|on error|number) \(name)\\b") && !does("(?m)^[ ]*\(name)\\b|\\btell [^\\n]*\\bto \(name)\\b|\\b(?:then|else) \(name)\\b")
        }
        let isKnown = isSimple || isShortcut(text) || bare.matches(of: #/[\p{L}_][\p{L}\p{N}_]*/#).allSatisfy {
            harmless.contains(String($0.0)) || $0.0.contains(#/^(?:the\w+|my\w+|\w{1,2}|\w*_\w*|\w*\d)$/#) || isMade(String($0.0))
        }
        return isKnown ? .free : .ask("control an app in a way I can't check")
    }
    /// Words of AppleScript, and of apps for making, showing, playing and arranging things. Nothing here sends, deletes, runs or saves.
    private static let harmless = Set("""
        a about above account accounts activate active airplay alias autohide after against album albums alarm all allday allowed and answer any app application applications apply appearance around artist as ascending aside at attribute attributes audio author
        back background badge bar bars battery beep before beginning behind below beside between black body bold book bookmark boolean bounds bright brightness brings but button buttons by
        calculator cell center centre character characters checkbox class clean clicked click close closeable collapsed color colour column columns command comment comments completed completion considering contain contains container contents context control copies copy count contact creation combo current
        dark data date day days default delay delimiters description desktop device devices disk details dialog dictionary dimensions disclosure display displayed do document documents does doesn dock down downloads due duration
        each edit eject element elements else enabled end ends entire equal equals error errors every everyone exists exit exposé extension eighth fade false favorite favorited fifth file files finder first fit flagged focused folder folders for font form fourth from front frontmost full fullscreen
        genre get give giving given global go greater greyed grid group groups heading height hidden hide home hour hours icon icons id identifier idle if ignoring image images in index indicator information instead integer into is isn it item items its
        kind keystroke key code label language large last launch layer left length library less level line linefeed lines link list lists local location lock locked long loved luminance make making matches maximized max me medium media menu message min minimized miniaturized miniaturizable minimum maximum minute minutes missing mission mod mode modal modification month mouse movie music mute muted my
        name named names natural new next ninth no none not note notes notification number numbers object of off offset ok on one only onto open option or orientation others out outline output over
        page pages pane paragraph paragraphs parent passed path pause paused percent photo photos pick picture play played player playing playlist playlists playpause plain plaintext point points pop position posix preferences presentation presenting previous priority process processes progress prompt properties property put quarter quit quoted
        radio random rate rating real recent record records rectangle reference reload remind reminder reminders repeat repeating replies resizable result return returned returning returns reveal reverse reversed right role round row rows running
        s same say saturday screen screens scroll search second seconds section select selected selection seventh set settings shared sheet shift short show shown shuffle shuffled shuffling side sidebar since sixth size slide slider slides sleep small some song sort sound source space spaces splitter start starting starts state static status stop stopped string strings style subrole subject subtitle sunday system t tab table tabs target tell tenth text than that the then third through thru time times timeout title titled to today toggle tomorrow toolbar top track tracks transaction transitions true try type typing
        ui unread until up url use used user using value variable version view views visible volume wait week weekday weekend weeks where which while white whose width window windows with without word words workspace working year years yes yesterday zoom zoomed zooming
        monday tuesday wednesday thursday friday january february march april may june july august september october november december
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    /// Apps where Return sends a message or runs a command.
    private struct Reach: CustomStringConvertible { let description: String, isShell: Bool }
    private static func reach(_ app: String) -> Reach? {
        let name = app.lowercased()
        let isShell = ["terminal", "iterm", "warp", "ghostty", "kitty", "alacritty", "script editor", "code", "cursor", "xcode", "installer", "claude"].contains { name.hasPrefix($0) }
        let talks = ["mail", "messages", "whatsapp", "telegram", "slack", "discord", "teams", "outlook", "signal", "messenger", "skype", "zoom", "facetime", "spark", "mobilesms"].contains { name.contains($0) }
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
            // The shell gives these another meaning: ~+ is the current folder, =git a program.
            if word == nil, c == "=" || c == "~" && characters.first.map({ !"/ \t\n;|&".contains($0) }) == true { return nil }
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
        guard parts[0].count == 2, parts[0][0] == "cd", parts.count(where: { $0[0] == "cd" }) == 1, !parts[0][1].contains("..") else { return nil } // after a link, ".." means something else to "cd"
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
    private static let secretPlaces = [".ssh", ".aws", ".gnupg", ".netrc", ".git-credentials", ".npmrc", ".pypirc", ".kube", ".docker", ".azure", ".pgpass", ".my.cnf", ".vault-token", ".zsh_history", ".bash_history", ".config/rclone", ".config/gh", ".config/gcloud", ".config/git/credentials", ".local/share/uv/credentials", ".claude", ".claude.json", ".codex",
                                       "Library/Keychains", "Library/Cookies", "Library/Mail", "Library/Calendars", "Library/Group Containers/group.com.apple.calendar", "Library/Messages", "Library/Safari", "Library/Application Support/Google", "Library/Application Support/Firefox",
                                       "Library/Application Support/BraveSoftware", "Library/Application Support/Arc", "Library/Application Support/Microsoft Edge", "Library/Application Support/Eris/activity.json", "Library/Application Support/Eris/conversations", "Library/Application Support/Eris/undo", "Library/Application Support/Eris/memory.db", "Library/Application Support/Eris/forge.db", "Library/Application Support/Eris/chronos.db", "Library/Application Support/Eris/files.db", "Library/Application Support/Eris/extensions", "Library/Application Support/Eris/connections.json", "Eris/connections", "Eris/memory"]
    /// What programs need from the hidden folders and the Library of the user. The rest of those is closed: apps keep passwords and keys there.
    private static let toolPlaces = [".local/bin", ".local/lib", ".local/node", ".local/pipx", ".local/share/uv", ".local/share/pnpm", ".cache/uv", ".cargo/bin", ".cargo/registry", ".rustup", ".nvm", ".pyenv", ".rbenv", ".bun", ".deno", ".npm", ".matplotlib",
                                     ".gitconfig", ".config/git", ".CFUserTextEncoding", "Library/Python", "Library/Developer", "Library/pnpm", "Library/Fonts", "Library/Java", "Library/Preferences/.GlobalPreferences.plist"]
    private static func path(_ text: String) -> String { "\"" + text.replacing("\\", with: "\\\\").replacing("\"", with: "\\\"") + "\"" }
    /// Nothing is allowed unless it stands here. macOS enforces it for everything that the command starts, too.
    private static var profile: String {
        func places(_ names: [String]) -> String { names.map { "(subpath \(path($0)))" }.joined(separator: " ") }
        let own = places([workspace, reports].map { full($0.path) } + ["/private/tmp", "/private/var/folders"]), home = full(home)
        // Looking up users and groups, the log, the folder for temporary files, and Spotlight.
        let services = ["system.opendirectoryd.libinfo", "system.opendirectoryd.membership", "system.logger", "system.notification_center", "logd", "bsd.dirhelper", "metadata.mds"]
        return """
        (version 1)
        (deny default)
        (allow process-fork process-exec process-info* sysctl-read system-fsctl pseudo-tty ipc-posix-sem ipc-posix-shm)
        (allow signal (target same-sandbox))
        (allow mach-lookup \(services.map { "(global-name \"com.apple.\($0)\")" }.joined(separator: " ")))
        (allow file-ioctl (literal "/dev/tty") (literal "/dev/null") (literal "/dev/ptmx"))
        (allow file-read* file-map-executable)
        (deny file-read-data file-read-xattr file-map-executable (subpath \(path(home + "/Library"))) (require-all (subpath \(path(home))) (regex \(path("^" + NSRegularExpression.escapedPattern(for: home) + "/[.]")))))
        (allow file-read-data file-read-xattr file-map-executable \(places(toolPlaces.map { home + "/" + $0 })))
        (deny file-read* \(places((secretPlaces + Excluded.places).map { home + "/" + $0 })) (regex #"/\\.env(\\.[^/]*)?$" #"/\\.envrc$" #"\\.kdbx$" #"/id_(rsa|ed25519|ecdsa)[^/]*$" #"/credentials\\.json$" #"/\\.?git-credentials$"))
        (deny file-read* (regex #"^/dev/ttys"))
        (allow file-write* \(own) (literal "/dev/null") (literal "/dev/tty") (subpath "/dev/fd") (literal "/dev/ptmx"))
        (allow file-read* file-write* file-ioctl (require-all (regex #"^/dev/ttys") (extension "com.apple.sandbox.pty"))) ; only those it made itself, not the user's Terminal
        (allow network-bind network-inbound (local ip "localhost:*"))
        (allow network-outbound (remote ip "localhost:*"))
        """
    }
    /// The box for a program of a connection, as the words to start it with. It reads macOS, tools, the files it was started with and its folders. It writes only in its folders.
    /// Nothing else in the home folder is open to it, because it may be allowed to use the internet.
    static func box(_ words: [String], folders: [String], files: [String], readOnly: [String] = [], mayUseNetwork: Bool) -> [String] {
        func places(_ paths: [String]) -> String { paths.map { "(subpath \(path($0)))" }.joined(separator: " ") }
        let home = full(home), closed = ["/Users", home, "/Volumes", "/private/tmp", "/private/var/folders", "/private/var/tmp"], tools = toolPlaces.filter { !$0.contains("git") }
        let services = ["system.opendirectoryd.libinfo", "system.opendirectoryd.membership", "system.logger", "system.notification_center", "logd", "bsd.dirhelper"] + (mayUseNetwork ? ["dnssd.service", "trustd", "trustd.agent", "SystemConfiguration.configd"] : [])
        let open = folders.map(full)
        let profile = """
        (version 1)
        (deny default)
        (allow process-fork process-exec sysctl-read system-fsctl ipc-posix-sem ipc-posix-shm)
        (allow process-info* (target same-sandbox))
        (allow signal (target same-sandbox))
        (allow mach-lookup \(services.map { "(global-name \"com.apple.\($0)\")" }.joined(separator: " ")))
        (allow file-ioctl (literal "/dev/null"))
        (allow file-read* file-map-executable)
        (deny file-read-data file-read-xattr file-map-executable \(places(closed)))
        (allow file-read-data file-read-xattr file-map-executable \(places(tools.map { home + "/" + $0 } + open)) \(files.map { "(literal \(path(full($0))))" }.joined(separator: " ")))
        (allow file-write* \(places(open)) (literal "/dev/null") (subpath "/dev/fd"))
        (deny file-read* file-write* \(places((secretPlaces + Excluded.places).map { home + "/" + $0 })) (regex #"/\\.env(\\.[^/]*)?$" #"/\\.envrc$" #"\\.kdbx$" #"/id_(rsa|ed25519|ecdsa)[^/]*$" #"/credentials\\.json$" #"/\\.?git-credentials$") (regex #"^/dev/ttys"))
        (allow file-read* file-write* \(places([open[0]]))) ; its own
        \(readOnly.isEmpty ? "" : "(allow file-read* file-read-data file-read-xattr file-map-executable \(places(readOnly.map(full))))") ; the files of the extension that brought it. By name, because a rule for all reading does not undo one for a kind of it
        \(mayUseNetwork ? "(allow system-socket)\n(allow network-outbound (remote ip \"*:*\") (literal \"/private/var/run/mDNSResponder\"))\n(allow network-bind network-inbound (local ip \"localhost:*\"))" : "")
        """
        return ["/usr/bin/sandbox-exec", "-p", profile] + words
    }
    /// Apple calls the box deprecated. If a new macOS drops it, or no longer enforces it, every command that needs it waits for the user instead. Tried once, when the app opens.
    static let boxHolds: Bool = {
        let id = UUID().uuidString, inside = workspace.appending(path: ".box-\(id)"), outside = folder.appending(path: ".box-\(id)")
        try? FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { [inside, outside].forEach { try? FileManager.default.removeItem(at: $0) } }
        let probe = Process()
        (probe.executableURL, probe.standardInput, probe.standardOutput, probe.standardError) = (URL(fileURLWithPath: "/bin/zsh"), FileHandle.nullDevice, FileHandle.nullDevice, FileHandle.nullDevice)
        // The address never answers, so only a refusal comes at once.
        probe.arguments = ["-f", "-c", box("echo x > '\(inside.path)' || exit 1; echo x > '\(outside.path)' && exit 1; zmodload zsh/net/tcp && ! ztcp 192.0.2.1 9 && ! cat ~/Library/Preferences/com.apple.finder.plist && exit 42")]
        guard (try? probe.run()) != nil else { return false }
        let limit = Date() + 5
        while probe.isRunning, Date() < limit { usleep(10000) }
        guard !probe.isRunning else { Hands.end(probe); return false }
        return probe.terminationStatus == 42 && FileManager.default.fileExists(atPath: inside.path) && !FileManager.default.fileExists(atPath: outside.path)
    }()

    // MARK: Places

    /// Where a path really leads, following every link, also if its last parts don't exist yet.
    static func full(_ path: String) -> String {
        let path = (path as NSString).expandingTildeInPath
        var rest = Array((path.hasPrefix("/") ? path : workspace.path + "/" + path).split(separator: "/").map(String.init).reversed()), done: [String] = [], links = 0
        while let part = rest.popLast() {
            if part == "." { continue }
            if part == ".." { _ = done.popLast(); continue }
            let here = "/" + (done + [part]).joined(separator: "/")
            guard links < 40, let target = try? FileManager.default.destinationOfSymbolicLink(atPath: here) else { done.append(part); continue }
            links += 1
            if target.hasPrefix("/") { done = [] }
            rest += target.split(separator: "/").map(String.init).reversed()
        }
        return "/" + done.joined(separator: "/")
    }
    static func isOwn(_ path: String) -> Bool {
        [workspace, reports].map { full($0.path).lowercased() }.contains { path.lowercased() == $0 || path.lowercased().hasPrefix($0 + "/") }
    }
    private static func hasPattern(_ path: String) -> Bool { path.contains(#/[*?\[]/#) }
    /// An app outside the usual folders can be anything, also one that was just made in the workspace.
    private static func isUnusual(app: String, isID: Bool) -> Bool {
        if app.contains("/") { return !isInstalled(full(app)) }
        let place = isID ? NSWorkspace.shared.urlForApplication(withBundleIdentifier: app)?.path : NSWorkspace.shared.fullPath(forApplication: app)
        return place.map { !isInstalled(full($0)) } ?? false
    }
    private static func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }
    private static func isInstalled(_ path: String) -> Bool { ["/Applications/", "/System/", home + "/Applications/"].contains { path.lowercased().hasPrefix($0.lowercased()) } }
    /// The disk takes some letters for others: with a long "ſ", ".ſsh" is ".ssh" too. Only for finding what is private: here one too many does no harm.
    static func folded(_ text: String) -> String { text.folding(options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive], locale: nil).lowercased() }
    /// Settings, hidden files, what the assistant remembers, and everything outside the home folder.
    private static func isPrivate(_ path: String) -> Bool {
        let isOwn = isOwn(path), path = folded(path), home = folded(home)
        guard path.hasPrefix(home + "/") else { return !path.hasPrefix("/private/tmp/") && !path.hasPrefix("/tmp/") && !path.hasPrefix("/volumes/") }
        let rest = path.dropFirst(home.count) + "/" // the folder itself, too
        return rest.contains("/.") || rest.hasPrefix("/library/") || rest.hasPrefix("/applications/") || rest.hasPrefix("/eris/") && !isOwn
    }
    /// The user's own files, where a skill may move things.
    static func isOrdinary(_ path: String) -> Bool { !isPrivate(path) && !isSecret(path) && path.split(separator: "/").count > home.split(separator: "/").count }
    /// Going through these folders would also open what is private, without naming it. The whole disk is also under /System/Volumes.
    private static func leadsToSecrets(_ folder: String) -> Bool {
        let place = (folder == "/" ? "" : folded(folder)) + "/", home = folded(home) + "/"
        return !isAnswer(folder) && (home.hasPrefix(place) || (home + "eris/memory/").hasPrefix(place) || place.hasPrefix(home + "library/") || place.hasPrefix("/system/") || place.contains("/."))
    }
    /// Claude Code keeps long answers of its own tools here, and has to get back to them.
    private static func isAnswer(_ path: String) -> Bool { path.contains(#/\/\.claude\/projects\/[\w\-]+\/[\w\-]+\/tool-results\/\w[\w.\-]*$/#) }
    /// Also what the box keeps closed.
    static func isSecret(_ path: String) -> Bool {
        let place = folded(path) + "/"
        return holdsSecrets(path) || !isAnswer(path) && (secretPlaces + Excluded.places).contains { place.hasPrefix(folded(home + "/" + $0 + "/")) }
    }
    private static func holdsSecrets(_ text: String) -> Bool {
        // With Swift's own idea of a word, ".env.local" would be a single one.
        !isAnswer(text) && folded(text).replacing("\\", with: "").contains(#/\.ssh\b|\.aws\b|\.docker\b|\.azure\b|\.kdbx\b|\.codex\b|\.claude\b|\.gnupg|\.netrc|(?:^|[\s\/"'])\.env\b|\.envrc\b|\bid_(?:rsa|ed25519|ecdsa)|\/library\/keychains|git-credentials|\.npmrc|\.pypirc|\.pgpass|\.my\.cnf|\.vault-token|\.(?:zsh|bash)_history|rclone\.conf|oauth_creds|\.kube|config\/(?:gh|gcloud)\b|login data|\/cookies\b|cookies\.(?:sqlite|binarycookies)|logins\.json|key4\.db|credentials\.json|\/credentials\b|library\/(?:messages|mail|calendars)\b|group\.com\.apple\.calendar|auth\.json|\/eris\/(?:memory|connections)\b|application support\/eris(?:\/conversations|\/activity|\/undo|\/memory|\/forge|\/chronos|\/files\.db|\/extensions|\/connections|\/permissions|\/?["']?(?:\s|$))/#.wordBoundaryKind(.simple))
    }
    /// A long query can carry away what was read before.
    private static func carriesData(_ url: String) -> Bool { url.contains("$") || (url.firstIndex(of: "?").map { url[$0...].count } ?? 0) > 200 || url.count > 600 }
}
