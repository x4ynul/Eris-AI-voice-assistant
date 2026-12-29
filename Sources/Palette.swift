import SwiftUI

/// ⌘K: type to find a page, a setting, a skill, a workspace, a saved conversation or a command. Return does it the way a click or a sentence does,
/// so every question stays. What was typed is only searched, never asked. Nothing here allows or deletes anything. The same as windows/palette.py.
enum Palette {
    enum Kind: String { case page = "Page", command = "Command", setting = "Setting", skill = "Skill", workspace = "Workspace", talk = "Conversation" }
    enum Go: Equatable { case page(String), setting(page: String, String), say(String), skill(String), talk(UUID), newTalk, beginPrivate, silent }
    struct Item: Identifiable {
        let kind: Kind, title: String
        var also = "" // other words for it
        let go: Go
        var id: String { "\(kind) \(title) \(go)" }
        var place: String { if case .setting(let page, _) = go { "Setting · \(page)" } else { kind.rawValue } }
    }

    /// `CommandCentre.go` opens them by their name.
    static let pages = [("Orb", "home start talk"), ("Activity", "history undo what it did"), ("Skills", "workspaces routines automation"), ("Memory", "notes map timeline projects"), ("Conversation", "chat messages"), ("Settings", "options preferences")]
    /// The name of the row, its page in the settings, and other words for it.
    static let settings = [
        ("Name", "Voice", "assistant rename"), ("Calls you", "Voice", "my name"), ("Start at login", "Voice", "automatically open"), ("Look for updates", "Voice", "version new"),
        ("Mode", "Voice", "eco balanced performance battery"), ("Manner", "Voice", "tone personality style"), ("Answers", "Voice", "liking preferences shorter longer units"), ("Voice", "Voice", "speaker sound"), ("Pace", "Voice", "speed faster slower"), ("Pronunciation", "Voice", "say words"),
        ("Size", "Orb", "orb bigger smaller"), ("Colour", "Orb", "orb color look"), ("Position", "Orb", "orb place move"), ("Appearance", "Orb", "theme dark light system look"),
        ("Which AI", "AI", "status claude chatgpt ollama local provider sign in"), ("Thinking", "AI", "effort deep quick"), ("If it can't answer", "AI", "backup other"), ("Compare your AIs", "AI", "test"),
        ("Read my calendar", "AI", "events"), ("Read my email", "AI", "mail inbox"), ("Remember things", "AI", "memory notes"), ("Keep private things here", "AI", "local"), ("Remind me of dates", "AI", "reminders due deadlines"),
        ("Wake word", "Listening", "name call hey"), ("Microphone", "Listening", "input hear"), ("Silent mode", "Listening", "text quiet mute"), ("Speak up by itself", "Listening", "proactive suggestions"),
        ("Quiet hours", "Listening", "night do not disturb"), ("Keep talking", "Listening", "conversation follow up"), ("Advanced", "Listening", "silence wait hold key"), ("Stop everything", "Listening", "shortcut cancel"), ("Shortcut to find things", "Listening", "hotkey global keyboard"), ("Notifications", "Listening", "alerts banner"),
        ("Connections", "Connections", "servers tools extensions mcp"), ("Private session", "Privacy", "incognito"), ("Save conversations", "Privacy", "keep history"), ("Excluded apps", "Privacy", "block hide"), ("Back up everything", "Privacy", "backup export"), ("Restore a backup", "Privacy", "import"),
        ("Listens for", "Listening", "language french german"), ("Permissions", "Listening", "macos allow accessibility screen"),
    ]
    /// Sentences that the app understands by itself.
    static let sentences = [("Brief me", "briefing morning day"), ("What did I do today?", "summary recap"), ("What is due soon?", "deadlines dates"), ("Where did we leave off?", "continue resume last"),
                            ("Show me around", "tour help try new"), ("Check yourself", "help not working broken trouble microphone")]

    /// What there is to find now. In a private session no conversations, and never one whose first words were private.
    static func items(skills: [Forge.Kept], places: [String], talks: [Talk], isPrivate: Bool, isSilent: Bool, losesTalk: Bool, excluded: (String) -> Bool = { Timeline.namesExcluded($0) }) -> [Item] {
        var all = pages.map { Item(kind: .page, title: $0.0, also: $0.1, go: .page($0.0)) }
        if !losesTalk { // otherwise what is on screen would be gone, and that needs its own button
            all.append(Item(kind: .command, title: "New conversation", also: "start fresh chat", go: .newTalk))
            if !isPrivate { all.append(Item(kind: .command, title: "Start a private session", also: "incognito", go: .beginPrivate)) }
        }
        all.append(Item(kind: .command, title: isSilent ? "Leave silent mode" : "Turn on silent mode", also: "quiet mute voice text", go: .silent))
        all.append(Item(kind: .command, title: "Stop everything", also: "cancel halt quit", go: .say("Stop everything")))
        all += sentences.map { Item(kind: .command, title: $0.0, also: $0.1, go: .say($0.0)) }
        all += skills.filter { !excluded($0.skill.name) }.map { Item(kind: .skill, title: line($0.skill.name), also: $0.isReady ? "run" : "", go: $0.isReady ? .skill($0.id) : .page("Skills")) }
        all += places.filter { !excluded($0) }.map { Item(kind: .workspace, title: line($0), also: "open setup", go: .say("open my \($0) setup")) }
        all += settings.map { Item(kind: .setting, title: $0.0, also: $0.2 + " " + $0.1, go: .setting(page: $0.1, $0.0)) }
        if !isPrivate, !losesTalk {
            all += talks.compactMap { talk in
                guard let first = talk.entries.first(where: \.fromUser) ?? talk.entries.first, first.isPrivate != true, first.isSecret != true, !excluded(first.text) else { return nil }
                let title = line(first.text)
                return title.isEmpty ? nil : Item(kind: .talk, title: title, go: .talk(talk.id))
            }
        }
        return all
    }

    /// Those that have a word beginning with each of the typed ones. First where the title begins that way, then where all are in the title.
    static func find(_ text: String, in all: [Item]) -> [Item] {
        let wanted = words(text)
        guard !wanted.isEmpty else { return text.contains { !$0.isWhitespace } ? [] : all.filter { $0.kind == .page || $0.kind == .command } }
        func rank(_ item: Item) -> Int? {
            let title = words(item.title), more = title + words(item.also)
            guard wanted.allSatisfy({ word in more.contains { $0.hasPrefix(word) } }) else { return nil }
            return title.joined(separator: " ").hasPrefix(wanted.joined(separator: " ")) ? 0 : wanted.allSatisfy { word in title.contains { $0.hasPrefix(word) } } ? 1 : 2
        }
        let ranked = all.compactMap { item in rank(item).map { (item, $0) } }
        return Array((0...2).flatMap { place in ranked.filter { $0.1 == place }.map(\.0) }.prefix(40))
    }
    private static func words(_ text: String) -> [String] {
        text.replacing(#/['’]/#, with: "").folding(options: .diacriticInsensitive, locale: nil).lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
    /// One line without signs that could turn it around.
    static func line(_ text: String) -> String {
        String(text.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) ? " " : String($0) }.joined().split(separator: " ").joined(separator: " ").prefix(80))
    }
}

struct PaletteView: View {
    let items: [Palette.Item]
    let choose: (Palette.Item) -> Void
    let close: () -> Void
    @State var text = ""
    @State private var place = 0

    var body: some View {
        let found = Palette.find(text, in: items)
        ZStack(alignment: .top) {
            Color.black.opacity(0.45).contentShape(Rectangle()).onTapGesture(perform: close).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                FindField(text: $text) {
                    switch $0 {
                    case .down: move(1, found)
                    case .up: move(-1, found)
                    case .open: if found.indices.contains(place) { choose(found[place]) }
                    case .close: close()
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                if found.isEmpty {
                    Text("Nothing found. This only searches; ask me anything in the box below.").font(.system(size: 12)).foregroundStyle(ink(0.6)).padding(10)
                } else {
                    ScrollViewReader { reader in
                        ScrollView {
                            LazyVStack(spacing: 2) { ForEach(Array(found.enumerated()), id: \.element.id) { row($1, isChosen: $0 == place) } }
                        }
                        .scrollIndicators(.never).frame(maxHeight: 340).fixedSize(horizontal: false, vertical: true)
                        .onChange(of: place) { if found.indices.contains(place) { reader.scrollTo(found[place].id) } }
                    }
                }
            }
            .padding(10).frame(width: 520)
            .background(raised, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .glass(20)
            .shadow(color: .black.opacity(0.5), radius: 30, y: 12)
            .padding(.top, 92)
            .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal).accessibilityLabel("Find")
        }
        .background { Button("Close", action: close).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true) }
        .onChange(of: text) { place = 0 }
    }

    private func move(_ step: Int, _ found: [Palette.Item]) {
        guard !found.isEmpty else { return }
        place = (place + step + found.count) % found.count
        AccessibilityNotification.Announcement("\(found[place].title), \(found[place].place)").post() // VoiceOver stays in the text box
    }

    private func row(_ item: Palette.Item, isChosen: Bool) -> some View {
        Button { choose(item) } label: {
            HStack {
                Text(item.title).font(.system(size: 13)).foregroundStyle(ink(0.92)).lineLimit(1)
                Spacer(minLength: 10)
                Text(item.place).font(.system(size: 11)).foregroundStyle(ink(0.6))
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(accent.opacity(isChosen ? 0.22 : 0), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.title), \(item.place)").accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// Has the keyboard as soon as it is there. With SwiftUI's own, the box behind sometimes kept it, and would have sent what is typed here.
private struct FindField: NSViewRepresentable {
    enum Key { case down, up, open, close }
    @Binding var text: String
    let press: (Key) -> Void

    final class Field: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            take()
            DispatchQueue.main.async { [weak self] in self?.take() } // the box behind may let go only now
        }
        private func take() { if let window, currentEditor() == nil { window.makeFirstResponder(self) } }
    }
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var owner: FindField
        init(_ owner: FindField) { self.owner = owner }
        func controlTextDidChange(_ notification: Notification) { owner.text = (notification.object as? NSTextField)?.stringValue ?? "" }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            switch command {
            case #selector(NSResponder.moveDown): owner.press(.down)
            case #selector(NSResponder.moveUp): owner.press(.up)
            case #selector(NSResponder.insertNewline): owner.press(.open)
            case #selector(NSResponder.cancelOperation): owner.press(.close)
            case #selector(NSResponder.insertTab), #selector(NSResponder.insertBacktab): break // the page behind is out of reach
            default: return false
            }
            return true
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> Field {
        let field = Field()
        (field.isBordered, field.drawsBackground, field.focusRingType, field.font, field.textColor, field.delegate) = (false, false, .none, .systemFont(ofSize: 16), inkColor(1), context.coordinator)
        field.placeholderString = "Find a page, a setting, a skill or a conversation"
        field.setAccessibilityLabel("Find")
        field.setAccessibilityHelp("Arrow keys choose, Return opens, Escape closes")
        field.setContentHuggingPriority(.required, for: .vertical)
        return field
    }
    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.owner = self
        if field.stringValue != text { field.stringValue = text }
    }
}

func paletteCheck(_ file: String) throws {
    struct Found: Decodable { let type: String, titles: [String] }
    struct Cases: Decodable { let pages: [String], settings: [[String]], sentences: [String], items: [[String]], find: [Found], line: [String: String] }
    struct File: Decodable { let reach: Cases }
    let cases = try JSONDecoder().decode(File.self, from: Data(contentsOf: URL(fileURLWithPath: file))).reach
    for name in cases.pages { precondition(Palette.pages.contains { $0.0 == name }, name) }
    for one in cases.settings { precondition(Palette.settings.contains { [$0.0, $0.1] == one }, one[0]) }
    precondition(Palette.sentences.map(\.0) == cases.sentences)
    for text in cases.sentences + ["Stop everything"] {
        precondition(Moments.wish(in: text) != nil || Helping.wish(in: text) != nil || Resume.isMeant(by: text) || Halt(text) != nil || Quick.all(in: text, name: "Eris", learned: [], apps: [:]) != nil, "for the AI: \(text)")
    }
    let some = cases.items.map { Palette.Item(kind: .setting, title: $0[0], also: $0[1], go: .newTalk) }
    for one in cases.find { precondition(Palette.find(one.type, in: some).map(\.title) == one.titles, "\(one.type): \(Palette.find(one.type, in: some).map(\.title))") }
    for (raw, clean) in cases.line { precondition(Palette.line(raw) == clean, raw) }

    let open = Talk(entries: [Entry(fromUser: true, text: "Plan the\ntrip")]), closed = Talk(entries: [Entry(fromUser: true, text: "My results", isSecret: true)])
    let skill = Forge.Kept(skill: Skill(name: "Movie time", steps: [.init(act: .do, text: "x")]), approved: nil)
    func all(isPrivate: Bool = false, losesTalk: Bool = false) -> [Palette.Item] { Palette.items(skills: [skill], places: ["podcast"], talks: [open, closed], isPrivate: isPrivate, isSilent: false, losesTalk: losesTalk) }
    precondition(all().filter { $0.kind == .talk }.map(\.title) == ["Plan the trip"] && !all(isPrivate: true).contains { $0.kind == .talk || $0.go == .beginPrivate })
    precondition(all().first { $0.kind == .skill }?.go == .page("Skills"), "a skill that isn't approved doesn't run")
    precondition(!all(losesTalk: true).contains { $0.go == .newTalk || $0.go == .beginPrivate || $0.kind == .talk }, "nothing is lost by pressing Return")
    precondition(Set(all().map(\.id)).count == all().count)
    let named = Palette.items(skills: [skill], places: ["podcast"], talks: [open, closed], isPrivate: false, isSilent: false, losesTalk: false) { _ in true }
    precondition(!named.contains { $0.kind == .skill || $0.kind == .workspace || $0.kind == .talk }, "excluded apps are not named")
    let state = OrbState()
    state.showsPalette = true
    state.phase = .asking
    precondition(!state.showsPalette, "a question is never covered")
    state.showsPalette = true
    precondition(!state.showsPalette)
}
