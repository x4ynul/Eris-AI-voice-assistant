import SwiftUI

/// A conversation that leaves nothing behind. Never saved itself, so it also ends when the app quits.
enum PrivateSession {
    static var isOn = false

    /// "Eris, start a private session" is true, "end the private session" is false, and anything else is nil.
    static func wanted(by text: String, name: String = Settings.assistantName, learned: [String] = Settings.heardAs) -> Bool? {
        let said = WakeWord.remainder(of: text, name: name, learned: learned)
            .replacing(#/^((please|hey|ok|okay|now|just|can you|could you|will you|let|lets|i want to|i d like to) )+|( (please|now|right now|again|thanks|thank you|for me))+$/#, with: "")
        // Whole sentences only: "open a private window" and "what is a private session" are for the AI.
        let session = "(the |this |my |our |a |an )?(new )?(private|incognito) (session|mode|conversation|chat)"
        func matches(_ pattern: String) -> Bool { (try? Regex(pattern).wholeMatch(in: said)) != nil }
        if matches("(end|stop|exit|leave|quit|close|finish|disable|deactivate|(turn|switch) (off|of)|(get|come|switch|go) (back )?out of) \(session)|(turn|switch) \(session) (off|of)|\(session) (off|over)") { return false }
        return matches("((start|begin|open|enter|enable|activate|use|have|(turn|switch) on|(go|switch|change)( in)?( to)?) )?\(session)( on)?|(turn|switch) \(session) on|go (private|incognito)") ? true : nil
    }
}

/// Takes passwords, keys and card numbers out of a text before it is kept or shared.
/// shortcut: it goes by how they look or what is written before them, so a password alone in a sentence stays. Ask the user for words to hide if that is not enough.
enum Redact {
    static let mark = "•••"
    private static let value = #"("[^"]*"|'[^']*'|[^\s&;|,"']+)"#
    // The same as in windows/privacy.py. Both have to pass "hides" in tests/phrases.json.
    private static let patterns = [
        #"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(?:-----END [A-Z ]*PRIVATE KEY-----|$)"#,
        #"\b[spr]k[-_](?=[\w-]{0,60}\d)[\w-]{16,}|\bgh[pousr]_\w{20,}|\bgithub_pat_\w{20,}|\bglpat-[\w-]{16,}|\bxox[a-z]-[\w-]{10,}|\b(?:AKIA|ASIA)[A-Z0-9]{16}\b|\bAIza[\w-]{30,}|\bhf_\w{20,}|\bnpm_\w{20,}|\beyJ[\w-]{8,}\.[\w-]{8,}(?:\.[\w-]*)?"#,
        #"(://[^\s/:@"']*:)[^\s/@"']+(?=@)"#,
        #"(?i)(authorization["']?\s*[:=]\s*["']?(?:\w+\s+)?)[^\s"']+"#,
        #"(?i)(\b(?:bearer|basic|token)\s+)(?=[\w.~+/=-]*\d)[\w.~+/=-]{8,}"#,
        #"(?i)((?:^|[^a-z])(?:(?:passwort|kennwort|mot de passe|contrase[nñ]a|senha|wachtwoord|l[oö]senord|has[lł]o|пароль|密码|密碼|パスワード|password|passwd|passphrase|passcode|pwd|secret|api[_-]?key|access[_-]?key|private[_-]?key|(?:access|refresh|auth|session|client|api|bot)[_-]?(?:token|secret)|token(?!s)|credential)[\w-]{0,40}|[a-z0-9_]{0,40}_key|pass|pin)["']?\s*[=:]\s*)"# + value,
        #"(?i)(\s--?(?:password|passwd|pass|pwd|token|secret|api-?key)\s+)"# + value,
        #"(\s(?:-u[\s=]*|--user[\s=]+)["']?(?!\d+:\d+(?:\s|$))[^\s:"']+:)[^\s"']+"#,
        #"(?i)(\b(?:password|passcode|passphrase|pin(?: code| number)?|security code|cvv)(?: (?:for|to|of|on) [\w' ]{1,30}?)?(?: (?:is|was)|['’]s):?\s+)"# + value,
        #"(\bsshpass\s+-p\s*)"# + value,
        #"(\b(?:mysql|mysqldump|mariadb)\b[^\n|;]{0,200}?\s-p)[^\s"']+"#,
        #"(?i)(\b(?:password|passcode|pin)\s+)(?=\S*\d)\S{4,}"#,
    ]

    static func hide(_ text: String) -> String {
        // The first two are secrets as a whole. The others keep the words before one.
        var text = patterns.enumerated().reduce(text) { $0.replacingOccurrences(of: $1.element, with: $1.offset < 2 ? mark : "$1" + mark, options: .regularExpression) }
        for number in text.ranges(of: #/\b\d(?:[ \-]?\d){12,18}\b/#).reversed() where isCard(text[number]) { text.replaceSubrange(number, with: mark) }
        return text
    }
    private static let word = #"(?:(?<![^\W_])(?:passwords?|passwort|passwörter|kennwort|passwd|pwd|pw|passcode|passphrase|mot de passe|contrase[nñ]a|senha|wachtwoord|l[oö]senord|has[lł]o|пароль|pin|(?:seed|recovery) phrase|wiederherstellungsphrase)(?![^\W\d_])|密码|密碼|パスワード)"#
    /// "Passwort ist zebra77", "PIN 4711".
    private static let said = #"(?i)(?:WORD[ ]?\d?[ ]*(?:[:=][ ]*|[ ](?:lautet|ist|is|es|est|was|war)[ ]*:?[ ]+|[ ]+)["\'„“]?(?=\S*\d)(?=\S*[^\W\d_])\S{5,}|WORD[ ]+lautet[ ]+\S|WORD[ ]*：[ ]*\S|(?<!\w)pin\W{1,3}\d{4,8}(?!\w)|(?<!\w)(?:zugangsdaten|anmeldedaten|credentials)[ ]*[:：][ ]*\S)"#.replacingOccurrences(of: "WORD", with: word)
    private static let alone = #"(?i)^(?:(?!(?:a|an|the|and|or|with|by|to|of|no|ein|das)[ ])[\w-]+[ ]){0,3}WORD[ ]*[:：]?$"#.replacingOccurrences(of: "WORD", with: word)
    /// For a whole file. Also a table with a column or a row for passwords, or a line with only that word before one: what stands there can be one.
    static func isKept(inFile text: String) -> Bool {
        func has(_ text: String, _ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
        if hide(text) != text || has(text, said) { return true }
        guard has(text, "(?i)" + word) else { return false }
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \r")) }.filter { !$0.isEmpty }
        return lines.indices.contains { i in
            let line = lines[i], beside = [i - 1, i + 1].filter(lines.indices.contains).map { lines[$0] }
            guard has(line, "(?i)" + word) else { return false }
            for sign in "\t,;|" { // a sentence has commas, too, but not as many as the line beside it
                let cells = line.split(separator: sign, omittingEmptySubsequences: false)
                guard cells.count > 1, sign == "\t" || beside.contains(where: { $0.count { $0 == sign } >= cells.count - 1 }) else { continue }
                if cells.contains(where: { $0.count <= 40 && $0.split(separator: " ").count <= 4 && has(String($0), "(?i)" + word) && !has(String($0), "(?i)^ *(?:a|an|the|and|or|your|my|no) ") }) { return true }
            }
            guard i + 1 < lines.count, has(line, alone) else { return false }
            return [":", "："].contains(line.last) || !lines[i + 1].contains(" ")
        }
    }
    /// The check digit that every card number has.
    private static func isCard(_ number: Substring) -> Bool {
        number.compactMap(\.wholeNumberValue).reversed().enumerated().reduce(0) { sum, digit in
            let value = digit.offset % 2 == 0 ? digit.element : digit.element * 2
            return sum + (value > 9 ? value - 9 : value)
        } % 10 == 0
    }
}

/// Apps that the user doesn't want looked at, read or controlled. Opening and quitting them is fine.
enum Excluded {
    /// The name by the identifier.
    static var all: [String: String] { Settings.store.dictionary(forKey: "excludedApps") as? [String: String] ?? [:] }
    static func set(_ apps: [String: String]) { Settings.store.set(apps, forKey: "excludedApps") }

    /// An app goes by several names: "Visual Studio Code" is "Code" in the menu bar and "Electron" for scripts, and "Notes" is "Notizen" in German.
    private static func names(_ id: String, _ name: String) -> Set<String> {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id), info = url.flatMap(Bundle.init(url:))?.infoDictionary ?? [:]
        return Set([name, url?.deletingPathExtension().lastPathComponent].compactMap { $0 } + ["CFBundleName", "CFBundleDisplayName", "CFBundleExecutable"].compactMap { info[$0] as? String }.filter { !$0.isEmpty })
    }

    /// Also a helper of the app, such as "com.example.app.helper".
    static func name(ofApp name: String, id: String?) -> String? {
        let (name, id) = (Guard.folded(name), Guard.folded(id ?? ""))
        return all.first { id == Guard.folded($0.key) || id.hasPrefix(Guard.folded($0.key) + ".") || names($0.key, $0.value).contains { name == Guard.folded($0) } }?.value
    }
    /// The app that a script names. Only between quotes and on its own, because "Mail the parcel" is not about Mail.
    static func name(in text: String) -> String? {
        let text = Guard.folded(text)
        return all.first { id, name in
            let any = names(id, name).map { NSRegularExpression.escapedPattern(for: Guard.folded($0)) }.joined(separator: "|")
            return text.contains(Guard.folded(id)) || text.range(of: #"["'“](?:(?:\#(any))(?:\.app)?|[^"'”\n]*[/:](?:\#(any))\.app[/:]?)\\?["'”]"#, options: .regularExpression) != nil
        }?.value
    }
    /// The app that comes to the front with "open".
    static func name(openedBy words: [String]) -> String? {
        if let at = words.firstIndex(where: { ["-a", "-b"].contains($0) }), at + 1 < words.count { return name(ofApp: ((words[at + 1] as NSString).lastPathComponent as NSString).deletingPathExtension, id: words[at + 1]) }
        guard let target = words.last(where: { !$0.hasPrefix("-") }) else { return nil }
        if target.hasSuffix(".app") || target.hasSuffix(".app/") { return name(ofApp: ((target as NSString).lastPathComponent as NSString).deletingPathExtension, id: nil) }
        let scheme = target.prefixMatch(of: #/([a-zA-Z][\w+.\-]*):/#).map { String($0.1) }
        let url = scheme == nil ? URL(fileURLWithPath: Guard.full(target)) : URL(string: target), app = url.flatMap(NSWorkspace.shared.urlForApplication(toOpen:))
        return name(ofApp: app?.deletingPathExtension().lastPathComponent ?? scheme ?? "", id: app.flatMap(Bundle.init(url:))?.bundleIdentifier) ?? scheme.flatMap { name(ofApp: $0, id: nil) }
    }
    /// Where they keep what they know, below the home folder.
    /// shortcut: not the folders that several apps of one maker share, because their names can't be told from the app's. List them by hand if an app matters.
    static var places: [String] {
        all.flatMap { id, name in
            ["Containers/\(id)", "Group Containers/group.\(id)", "Application Support/\(id)", "Caches/\(id)", "HTTPStorages/\(id)", "WebKit/\(id)",
             "Preferences/\(id).plist", "Saved Application State/\(id).savedState"] + names(id, name).map { "Application Support/" + $0 }
        }.map { "Library/" + $0 }
    }
}

/// Claude Code keeps a copy of every conversation of its own, in a file named after the session.
enum ClaudeFiles {
    static var folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"] ?? NSHomeDirectory() + "/.claude").appending(path: "projects")
    /// Those of deleted conversations. Claude may still write to one until its process ends, and it goes again then.
    private(set) static var unwanted = Set<String>()

    static func delete(_ sessions: [String]) {
        let ids = sessions.filter { UUID(uuidString: $0) != nil } // it becomes part of a path
        unwanted.formUnion(ids)
        guard !ids.isEmpty else { return }
        for project in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            for id in ids {
                for file in [project.appending(path: id + ".jsonl"), project.appending(path: id)] where FileManager.default.fileExists(atPath: file.path) {
                    do { try FileManager.default.removeItem(at: file) } catch { Log.add("a copy of Claude was not deleted", error) }
                }
            }
        }
    }
}

/// How long conversations and the activity list are kept.
enum Retention {
    static let choices: [(String, Int)] = [("Week", 7), ("Month", 30), ("3 months", 90), ("No limit", 0)]
    static var days: Int { max(0, Settings.store.integer(forKey: "keepDays")) }
    static func start(of days: Int, now: Date = Date()) -> Date { days == 0 ? .distantPast : now.addingTimeInterval(-Double(days) * 86400) }

    static func old(after days: Int, now: Date = Date()) -> (talks: [Talk], acts: Int) {
        let start = start(of: days, now: now)
        return (Talks.all.filter { $0.updated < start && $0.id != Talks.current }, Activity.all.count { $0.time < start })
    }
    static func apply(now: Date = Date()) {
        guard days > 0 else { return }
        let old = old(after: days, now: now)
        if !old.talks.isEmpty { Talks.delete(old.talks) }
        if old.acts > 0 { Activity.forget(before: start(of: days, now: now)) }
    }
    /// The date to go by when nobody has confirmed anything: the one of the last time, six hours or a start ago. So one start with a wrong clock deletes nothing.
    static func confirmedDate(_ now: Date = Date()) -> Date {
        let last = Settings.store.object(forKey: "seenAt") as? Date ?? .distantPast
        Settings.store.set(now, forKey: "seenAt")
        return min(now, last)
    }
}

/// The settings page for all of this.
struct PrivacyPage: View {
    @ObservedObject var state: OrbState
    let setPrivate: (Bool) -> Void
    @AppStorage("saveTalks") private var savesTalks = Settings.savesTalks
    @AppStorage("keepDays") private var keepDays = Retention.days
    @State private var wanted: Int?

    var body: some View {
        card {
            row("Private session") { Toggle("Private session", isOn: Binding { state.isPrivate } set: { setPrivate($0) }) }
            note("A new conversation that leaves nothing on this Mac: not in the saved conversations, the notes, the activity or the usage, and not in Claude's own files. It ends when you switch it off or quit, and so do its timers and the work it still has running. Files you ask for stay. Your AI's service still gets what you say.")
        }
        card {
            row("Save conversations") { Toggle("Save conversations", isOn: $savesTalks) }
            note("Keeps the last 200 on this Mac. When you go on with one, only its last few messages are sent to your AI. After two quiet hours, your next request starts a new one. Switching this off keeps what is already saved.")
            Text("Keep conversations and activity").accessibilityHidden(true)
            Segments(title: "Keep conversations and activity", options: Retention.choices, selection: Binding { keepDays } set: { choice in
                let old = Retention.old(after: choice)
                if choice == 0 || old.talks.isEmpty && old.acts == 0 { keepDays = choice } else { wanted = choice }
            })
            note("Deleting a conversation also deletes the copy that Claude Code keeps. For conversations from before version 1.2.3 Eris doesn't know which one that is; Claude Code removes those itself, normally after 30 days.")
        }
        .confirmationDialog(question, isPresented: Binding { wanted != nil } set: { if !$0 { wanted = nil } }) {
            Button("Delete", role: .destructive) {
                keepDays = wanted ?? keepDays
                Retention.apply()
            }
        } message: { Text("This can't be undone.") }
        card {
            Text("Excluded apps").accessibilityAddTraits(.isHeader).id("Excluded apps")
            ForEach(Excluded.all.sorted { $0.value.localizedCompare($1.value) == .orderedAscending }, id: \.key) { id, name in
                row(name) { Chip(title: "Remove") { Excluded.set(Excluded.all.filter { $0.key != id }) }.accessibilityLabel("Remove \(name)") }
            }
            note("\(Settings.assistantName) doesn't look at these apps, read them or press anything in them, even if you ask. Opening and quitting them still works. Password managers are never looked at.")
            Chip(title: "Add…", action: add)
        }
        card { IndexList() }
        card { GrantList(state: state) }
        card {
            row("Back up everything") { Chip(title: "Back up…", action: Backup.save) }
            row("Restore a backup") { Chip(title: "Restore…") { Backup.restore { state.notes = Memory.all() } } }
            note("One encrypted file with your notes, also the private ones, and your skills, workspaces, decisions, pronunciations and settings. Keys, permissions, your own description of the manner, conversations, bookmarks and the activity are not in it.")
        }
    }

    private var question: String {
        let old = Retention.old(after: wanted ?? 0), talks = old.talks.count
        return "Delete \(talks) older conversation\(talks == 1 ? "" : "s") and \(old.acts) older line\(old.acts == 1 ? "" : "s") of activity?"
    }

    private func add() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.prompt = "Exclude"
        guard panel.runModal() == .OK else { return }
        var apps = Excluded.all
        for url in panel.urls { if let id = Bundle(url: url)?.bundleIdentifier { apps[id] = FileManager.default.displayName(atPath: url.path).replacing(#/\.app$/#, with: "") } }
        Excluded.set(apps)
    }

    private func card(@ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 13, content: content).padding(13).frame(maxWidth: .infinity, alignment: .leading)
            .background(ink(0.04), in: RoundedRectangle(cornerRadius: 16, style: .continuous)).modifier(ContrastEdge(radius: 16))
    }
    private func row(_ title: String, @ViewBuilder control: () -> some View) -> some View {
        HStack {
            Text(title).lineLimit(1).accessibilityHidden(true)
            Spacer(minLength: 8)
            control().labelsHidden().fixedSize()
        }
        .id(title)
    }
    private func note(_ text: String) -> some View { Text(text).font(.system(size: 11)).foregroundStyle(ink(0.6)).fixedSize(horizontal: false, vertical: true) }
}
