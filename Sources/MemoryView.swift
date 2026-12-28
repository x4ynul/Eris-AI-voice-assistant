import SwiftUI
import UniformTypeIdentifiers

/// Everything it remembers, as a constellation. Click a note to read it and see what it is linked to.
struct MemoryView: View {
    @ObservedObject var state: OrbState
    @State private var chosen: String?
    @State private var map = NoteMap()
    @State private var words = "" // to search for
    @State private var kind: Kind?
    @State private var showPast = false
    @State private var draft: Note? // the note that is being changed
    @State private var opened: Note? // as it was then
    @AppStorage("orbColor") private var orbColor = Settings.orbColor

    private var note: Note? { state.notes.first { $0.id == chosen } }

    var body: some View {
        VStack(spacing: 12) {
            if state.notes.isEmpty {
                Spacer()
                Image(systemName: "point.3.connected.trianglepath.dotted").font(.system(size: 34, weight: .light)).foregroundStyle(accent)
                Text("Nothing to remember yet").font(.system(size: 19, weight: .light, design: .rounded))
                Text("Tell me something worth keeping, like “my dog is called Rex” or “the tax files are in Documents”.")
                    .font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center).frame(maxWidth: 320)
                Chip(title: "Import…", action: bringIn)
                Spacer()
            } else {
                tools
                if showPast { past } else { graph }
                if let draft { editor(draft).transition(.opacity.combined(with: .offset(y: 14))) }
                else if let note { card(note).transition(.opacity.combined(with: .offset(y: 14))) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, 14)
        .animation(.glide, value: chosen)
        .onChange(of: chosen) { draft = nil }
        .onAppear { state.notes = Memory.all() }
        .task(id: state.notes) {
            let new = await Task.detached { [notes = state.notes] in NoteMap(notes) }.value
            if Task.isCancelled { return }
            withAnimation(map.places.isEmpty ? nil : .glide) { map = new }
        }
    }

    /// What the search and the chosen kind leave over, or nil if all of it.
    private var fitting: Set<String>? {
        let words = words.trimmingCharacters(in: .whitespaces)
        if words.isEmpty, kind == nil { return nil }
        let notes = state.notes.filter { kind == nil || $0.kind == kind }
        if words.isEmpty { return Set(notes.map(\.id)) }
        return Set(notes.filter { ([$0.name, $0.facts, $0.project] + $0.also).contains { $0.localizedStandardContains(words) } }.map(\.id)).union(Memory.search(words, among: notes).map(\.id))
    }

    private var tools: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                SoftField("Search the memory", "Search", $words).frame(maxWidth: 200)
                    .onSubmit { if let first = state.notes.first(where: { fitting?.contains($0.id) == true }) { chosen = first.id } }
                Segments(title: "Memory view", options: [("Map", false), ("Changes", true)], selection: $showPast).frame(width: 150)
                Menu {
                    Button("Export…", action: takeAlong)
                    Button("Import…", action: bringIn)
                    Divider()
                    Button("Forget everything…", role: .destructive, action: forgetEverything)
                } label: { Image(systemName: "ellipsis.circle").font(.system(size: 14)) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("More")
            }
            // How much it knows of each kind.
            HStack(spacing: 6) {
                ForEach(Kind.allCases.filter { kind in state.notes.contains { $0.kind == kind } }, id: \.self) { one in
                    Chip(title: "\(one.title) \(state.notes.count { $0.kind == one })", color: kind == one ? accent : .white.opacity(0.6)) { kind = kind == one ? nil : one }
                        .accessibilityAddTraits(kind == one ? .isSelected : [])
                }
            }
        }
        .padding(.top, 10).padding(.horizontal, 12)
    }

    /// What was learned and what no longer holds, the latest first.
    private var past: some View {
        let shown = state.notes.filter { fitting?.contains($0.id) != false }
        let lines = shown.flatMap { note in
            (note.past.isEmpty ? [Note.Past(at: note.created ?? 0, text: note.facts, isGone: false)] : note.past).map { (note: note, line: $0) }
        }.sorted { $0.line.at > $1.line.at }.prefix(300)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 7) {
                ForEach(Array(lines.enumerated()), id: \.offset) { i, one in
                    let month = Date(timeIntervalSince1970: one.line.at).formatted(.dateTime.month(.wide).year())
                    if i == 0 || month != Date(timeIntervalSince1970: lines[lines.startIndex + i - 1].line.at).formatted(.dateTime.month(.wide).year()) {
                        Text(month).font(.system(size: 13, weight: .semibold, design: .rounded)).padding(.top, 8)
                    }
                    Button { chosen = one.note.id } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(one.note.id == "me" ? "You" : one.note.name).font(.system(size: 11.5, weight: .medium)).foregroundStyle(accent).frame(width: 110, alignment: .trailing).lineLimit(1)
                            Text(plain(one.line.text)).strikethrough(one.line.isGone).font(.system(size: 12)).foregroundStyle(.white.opacity(one.line.isGone ? 0.45 : 0.85)).lineLimit(3)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(one.note.name): \(one.line.isGone ? "no longer: " : "")\(one.line.text)")
                }
            }
            .frame(maxWidth: 540).frame(maxWidth: .infinity).padding(.horizontal, 12)
        }
    }
    private func plain(_ text: String) -> String { text.replacing("[[", with: "").replacing("]]", with: "") }

    /// Every change made here can be taken back under Activity.
    private func change(_ what: String, _ work: () -> Void) {
        Memory.change(for: what, isPrivate: PrivateSession.isOn, work)
        state.notes = Memory.all()
    }

    private func ask(_ title: String, _ text: String, _ action: String, isSerious: Bool = false) -> NSApplication.ModalResponse {
        let alert = NSAlert()
        (alert.messageText, alert.informativeText) = (title, text)
        alert.addButton(withTitle: action).hasDestructiveAction = isSerious
        let no = alert.addButton(withTitle: "Cancel")
        if isSerious { alert.buttons[0].keyEquivalent = ""; no.keyEquivalent = "\r" }
        return alert.runModal()
    }
    private func tell(_ title: String, _ text: String) {
        let alert = NSAlert()
        (alert.messageText, alert.informativeText) = (title, text)
        alert.runModal()
    }

    private func forgetEverything() {
        let files = FileManager.default.fileExists(atPath: Memory.folder.path) ? " The old note files in ~/Eris/memory stay; delete them in Finder if you want them gone, too." : ""
        guard ask("Forget everything?", "This deletes all \(state.notes.count) notes for good, also the private ones. It can't be undone. Conversations and reports stay.\(files)", "Forget Everything", isSerious: true) == .alertFirstButtonReturn else { return }
        if Memory.forgetEverything() { Activity.forgetNotes() } else { tell("I couldn't delete the notes", "Another program may be using them. Nothing was deleted.") }
        (chosen, draft) = (nil, nil)
        state.notes = Memory.all()
    }

    private func takeAlong() {
        let panel = NSSavePanel(), box = NSButton(checkboxWithTitle: "Also private notes. Anyone with the file can read them", target: nil, action: nil)
        panel.nameFieldStringValue = "Eris memory \(Date().formatted(.iso8601.year().month().day())).json"
        panel.allowedContentTypes = [.json]
        if state.notes.contains(where: \.isPrivate) {
            box.sizeToFit()
            let room = NSView(frame: NSRect(x: 0, y: 0, width: box.frame.width + 40, height: 44))
            box.setFrameOrigin(NSPoint(x: 20, y: 12))
            room.addSubview(box)
            panel.accessoryView = room
        }
        guard panel.runModal() == .OK, let file = panel.url else { return }
        do {
            try Portable.pack(withPrivate: box.state == .on).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch { tell("I couldn't save the file", error.localizedDescription) }
    }

    private func bringIn() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let file = panel.url else { return }
        do {
            let found = try Portable.unpack(Data(contentsOf: file))
            let alert = NSAlert(), box = NSButton(checkboxWithTitle: "Also the names, silent phrase and pace from the file", target: nil, action: nil)
            alert.messageText = found.notes.count == 1 ? "Import one note?" : "Import \(found.notes.count) notes?"
            alert.informativeText = "They are added to what I know, and marked as imported. Only do this with a file that you trust: your AI will take them as facts. You can undo it under Activity."
            alert.addButton(withTitle: "Import")
            alert.addButton(withTitle: "Cancel")
            box.sizeToFit()
            if found.identity != nil { alert.accessoryView = box }
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            var lost = 0
            change("Import \(file.lastPathComponent)") { lost = found.addNotes() }
            if box.state == .on { found.applyIdentity() }
            if lost > 0 { tell("Not everything was imported", "I couldn't save \(lost) of the notes.") }
        } catch { tell("I couldn't import that", (error as? Portable.Problem)?.text ?? error.localizedDescription) }
    }

    private var graph: some View {
        GeometryReader { area in
            let fitting = fitting, near = Set(map.edges.flatMap { $0.0 == chosen ? [$0.1] : $0.1 == chosen ? [$0.0] : [] })
            let at = { (id: String) -> CGPoint in
                let p = map.places[id] ?? CGPoint(x: 0.5, y: 0.5)
                return CGPoint(x: 55 + p.x * (area.size.width - 110), y: 26 + p.y * (area.size.height - 62))
            }
            let named = names(at: at, near: near)
            let scale = min(1, max(0.3, (area.size.width * area.size.height / CGFloat(max(1, state.notes.count)) / 5000).squareRoot()))
            ZStack {
                ForEach(Array(map.edges.enumerated()), id: \.offset) { _, edge in
                    let isLit = edge.0 == chosen || edge.1 == chosen
                    Line(from: at(edge.0), to: at(edge.1)).stroke(accent.opacity(isLit ? 0.8 : 0.22), lineWidth: isLit ? 1.4 : 0.8)
                }
                ForEach(state.notes.filter { map.places[$0.id] != nil }) { note in
                    let isFaded = fitting.map { !$0.contains(note.id) } ?? (chosen != nil && chosen != note.id && !near.contains(note.id))
                    Button { chosen = chosen == note.id ? nil : note.id } label: { 
                        dot(note, isChosen: chosen == note.id, isNamed: named.contains(note.id), scale: scale)
                    }
                    .help(note.name)
                        .buttonStyle(SoftButton())
                        .opacity(isFaded ? 0.35 : 1)
                        .zIndex(named.contains(note.id) ? 1 : 0)
                        .position(x: at(note.id).x, y: at(note.id).y + 9)
                        .accessibilityLabel(note.name)
                        .accessibilityAddTraits(chosen == note.id ? .isSelected : [])
                }
            }
        }
    }

    /// The names that fit without covering each other: the chosen note, then those linked to it, then the best connected.
    private func names(at: (String) -> CGPoint, near: Set<String>) -> Set<String> {
        func order(_ id: String) -> Int { id == chosen ? -2 : near.contains(id) ? -1 : map.rank[id, default: 0] }
        var taken: [CGRect] = [], shown = Set<String>()
        for note in state.notes.sorted(by: { order($0.id) < order($1.id) }) {
            let width = min(100, CGFloat(note.name.count) * 6.2 + 8), centre = at(note.id)
            let label = CGRect(x: centre.x - width / 2, y: centre.y + 10, width: width, height: 16)
            if note.id == chosen || !taken.contains(where: label.intersects) {
                taken.append(label)
                shown.insert(note.id)
            }
        }
        return shown
    }

    private func dot(_ note: Note, isChosen: Bool, isNamed: Bool, scale: CGFloat) -> some View {
        let size = scale * min(22, 9 + 2.5 * CGFloat(map.degree[note.id, default: 0]))
        return VStack(spacing: 4) {
            Circle().fill(isChosen ? .white : accent).frame(width: size, height: size)
                .shadow(color: accent.opacity(0.9), radius: isChosen ? 12 : 6)
                .frame(height: 22)
            (note.isPrivate ? Text("\(Image(systemName: "lock.fill")) \(note.name)") : Text(note.id == "me" ? "You" : note.name))
                .font(.system(size: 10.5, weight: isChosen ? .semibold : .regular)).foregroundStyle(.white.opacity(0.85))
                .lineLimit(1).frame(maxWidth: 100)
                .opacity(isNamed ? 1 : 0)
        }
    }

    private func card(_ note: Note) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(note.id == "me" ? "You" : note.name).font(.system(size: 14, weight: .semibold, design: .rounded)).lineLimit(1)
                Text(note.also.joined(separator: ", ")).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                Spacer(minLength: 4)
                Chip(title: "Change") { (draft, opened) = (note, note) }
                Chip(title: "Forget", color: warning) {
                    chosen = nil
                    change("Forget \(note.name)") { Memory.remove(note) }
                }
                .help("Deletes this note. You can undo that under Activity.")
            }
            ScrollView {
                Text(note.facts.replacing("[[", with: "").replacing("]]", with: ""))
                    .font(.system(size: 12.5)).lineSpacing(2.5).foregroundStyle(.white.opacity(0.85)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 96).fixedSize(horizontal: false, vertical: true)
            Text("\(note.confidence.rawValue). From \(Source.list(note.sources)).").font(.system(size: 11)).foregroundStyle(note.confidence == .unsure ? warning : .white.opacity(0.55))
            let about = [note.kind.title + (note.day.map { " on \($0.formatted(date: .long, time: .omitted))" } ?? ""), note.project.isEmpty ? "" : "Part of \(note.project)", note.isPrivate ? "Private: encrypted, and only sent with your OK" : ""].filter { !$0.isEmpty }
            Text(about.joined(separator: " · ")).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
            if let clash = Tidy.clashes(note.facts).first {
                Text("These can't both be true: “\(clash.old)” and “\(clash.new)”").font(.system(size: 11)).foregroundStyle(warning).fixedSize(horizontal: false, vertical: true)
            }
            if let twin = Tidy.twins(of: note, among: state.notes).first {
                HStack(spacing: 8) {
                    Text("Seems to be the same as “\(twin.name)”.").font(.system(size: 11)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                    Chip(title: "Make one note") { change("Join \(twin.name) and \(note.name)") { Memory.merge(twin, into: note) } }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: 540)
        .glass(18)
    }
}

private extension MemoryView {
    func editor(_ note: Note) -> some View {
        let now = Binding { draft ?? note } set: { draft = $0 }
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                SoftField("Name", "Name", now.name).disabled(note.id == "me").frame(maxWidth: 180)
                Picker("Kind", selection: now.kind) { ForEach(Kind.allCases, id: \.self) { Text($0.title).tag($0) } }.labelsHidden().frame(width: 110)
                if now.wrappedValue.kind == .event {
                    SoftField("Date, year first", "2027-03-01", Binding { now.wrappedValue.date ?? "" } set: { now.wrappedValue.date = $0.isEmpty ? nil : $0 }).frame(width: 96)
                } else { SoftField("Project it belongs to", "Project", now.project) }
            }
            TextEditor(text: now.facts).font(.system(size: 12.5)).scrollContentBackground(.hidden).padding(6).frame(height: 96)
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous)).accessibilityLabel("What I know")
            HStack(spacing: 8) {
                Toggle("Private", isOn: now.isPrivate).toggleStyle(.checkbox).font(.system(size: 12)).help("Encrypted, and only sent to an AI on the internet when you allow it.")
                Spacer()
                Chip(title: "Cancel", color: .white.opacity(0.7)) { draft = nil }
                Chip(title: "Save") {
                    guard var new = draft, let opened else { return }
                    new.facts = new.facts.trimmingCharacters(in: .whitespacesAndNewlines)
                    var problem: String?
                    change("Change \(opened.name)") { if new.facts.isEmpty { Memory.remove(opened) } else { problem = Memory.edit(new, instead: opened) } }
                    if let problem { return tell("I didn't change the note", problem) }
                    draft = nil
                    chosen = state.notes.first { $0.key == opened.key }?.id
                }
            }
        }
        .padding(14).frame(maxWidth: 540).glass(18)
    }
}

/// A line whose ends glide when the notes move.
private struct Line: Shape {
    var from: CGPoint, to: CGPoint
    var animatableData: AnimatablePair<CGPoint.AnimatableData, CGPoint.AnimatableData> {
        get { .init(from.animatableData, to.animatableData) }
        set { (from.animatableData, to.animatableData) = (newValue.first, newValue.second) }
    }
    func path(in rect: CGRect) -> Path { Path { $0.move(to: from); $0.addLine(to: to) } }
}

/// Where each note goes on the map. Worked out once whenever the notes change.
struct NoteMap {
    var edges: [(String, String)] = []
    var places: [String: CGPoint] = [:]
    var degree: [String: Int] = [:] // how many links each note has
    var rank: [String: Int] = [:] // 0 is the best connected

    init() {}
    init(_ notes: [Note]) {
        edges = Self.edges(notes)
        for (a, b) in edges {
            degree[a, default: 0] += 1
            degree[b, default: 0] += 1
        }
        let order = notes.map(\.id).sorted { (degree[$0] ?? 0, $1) > (degree[$1] ?? 0, $0) }
        rank = Dictionary(order.enumerated().map { ($1, $0) }) { first, _ in first }
        places = Self.places(notes, edges)
    }

    static func edges(_ notes: [Note]) -> [(String, String)] {
        var owner: [String: String] = [:]
        for note in notes { for word in note.also { owner[word.lowercased()] = note.id } }
        for note in notes { owner[note.id] = note.id }
        var seen = Set<[String]>()
        return notes.flatMap { note in
            (note.links + (note.project.isEmpty ? [] : [note.project.lowercased()])).compactMap { link in
                guard let other = owner[link], other != note.id, seen.insert([note.id, other].sorted()).inserted else { return nil }
                return (note.id, other)
            }
        }
    }

    /// Notes push each other apart and links pull them together. Always gives the same picture for the same notes.
    static func places(_ notes: [Note], _ edges: [(String, String)]) -> [String: CGPoint] {
        guard notes.count > 1 else { return notes.isEmpty ? [:] : [notes[0].id: CGPoint(x: 0.5, y: 0.5)] }
        let index = Dictionary(notes.enumerated().map { ($1.id, $0) }) { first, _ in first }
        let links = edges.compactMap { a, b in index[a].flatMap { a in index[b].map { (a, $0) } } }
        var p = notes.indices.map { i in // a sunflower spiral, with room for everyone
            let r = Double(i + 1).squareRoot(), a = Double(i) * 2.39996
            return SIMD2(cos(a) * r, sin(a) * r)
        }
        // shortcut: every pair is compared, which is instant up to a few hundred notes; use a grid beyond that.
        for step in 0..<(notes.count > 150 ? 60 : 200) {
            var push = p.map { $0 * -0.03 } // a little gravity
            for i in p.indices {
                for j in 0..<i {
                    let d = p[i] - p[j], force = d / max(0.05, (d * d).sum()) * 0.9
                    push[i] += force
                    push[j] -= force
                }
            }
            for (a, b) in links {
                let pull = (p[b] - p[a]) * 0.12
                push[a] += pull
                push[b] -= pull
            }
            let heat = 0.6 * (1 - Double(step) / 220)
            for i in p.indices { p[i] += push[i] * min(1, heat / max(0.001, (push[i] * push[i]).sum().squareRoot())) }
        }
        let low = p.reduce(p[0]) { pointwiseMin($0, $1) }, high = p.reduce(p[0]) { pointwiseMax($0, $1) }, size = pointwiseMax(high - low, SIMD2(0.001, 0.001))
        return Dictionary(zip(notes, p).map { ($0.id, CGPoint(x: ($1.x - low.x) / size.x, y: ($1.y - low.y) / size.y)) }) { first, _ in first }
    }
}
