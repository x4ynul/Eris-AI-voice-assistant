import SwiftUI

/// The timeline inside the memory window: what happened, day by day, of everything or of one project.
struct EventList: View {
    @ObservedObject var state: OrbState
    @Binding var chosen: String? // the note
    var only = "" // the project whose page this is part of. Nothing private is shown there
    let open: (Talk) -> Void
    @State private var look = Timeline.Look()
    @State private var events: [Timeline.Event] = []
    @State private var projects: [String] = []
    @State private var gap: String?
    @State private var told: String? // about a version that was saved
    private static let most = 300

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                if only.isEmpty { choice("Project", look.project.isEmpty ? "All projects" : look.project, [("All projects", "")] + projects.map { ($0, $0) }) { look.project = $0 } }
                choice("Kind", Self.kinds.first { $0.1 == look.kind }?.0 ?? "Everything", Self.kinds) { look.kind = $0 }
                if !look.span.title.isEmpty { Chip(title: look.span.title.capitalizedFirst, symbol: "xmark") { look.span = .init() }.help("Show all of the time").accessibilityLabel("Only \(look.span.title). Show all of the time") }
            }
            if !look.file.isEmpty { Chip(title: (look.file as NSString).lastPathComponent, symbol: "xmark") { look = .init() }.help("Show everything again").accessibilityLabel("Only \(look.file). Show everything again") }
            if let told { note(told) }
            if events.isEmpty { Text("Nothing here.").font(.system(size: 12)).foregroundStyle(.white.opacity(0.55)).padding(.top, 20) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 7) {
                    let shown = Array(events.prefix(Self.most))
                    ForEach(Array(shown.enumerated()), id: \.offset) { i, event in
                        if i == 0 || !Calendar.current.isDate(event.at, inSameDayAs: shown[i - 1].at) {
                            Text(day(event.at)).font(.system(size: 13, weight: .semibold, design: .rounded)).padding(.top, 8).accessibilityAddTraits(.isHeader)
                        }
                        row(event)
                    }
                    if events.count > Self.most { note("The latest \(Self.most) of \(events.count).") }
                    if let gap { note(gap) }
                }
                .frame(maxWidth: 540).frame(maxWidth: .infinity).padding(.horizontal, 12).padding(.bottom, 10)
            }
        }
        .onAppear { look = only.isEmpty ? state.timeline ?? look : .init(project: only); load() }
        .onChange(of: state.timeline) { if only.isEmpty, let wanted = state.timeline { look = wanted } }
        .onChange(of: look) { told = nil; load() }
        .onChange(of: state.acts.last?.id) { load() }
        .onChange(of: state.notes) { load() }
        .onChange(of: state.talks.map(\.id)) { load() }
    }

    private static let kinds = [("Everything", ""), ("Conversations", "conversation"), ("Requests", "action"), ("Notes", "note"), ("Decisions", "decision"), ("Bookmarks", "bookmark"), ("Commits", "commit")]

    private func load() {
        let wanted = look, notes = state.notes
        projects = Timeline.projects(notes).map(\.name).sorted()
        gap = wanted.file.isEmpty ? Timeline.gap(from: wanted.span.from) : nil
        var all: [Timeline.Event] = []
        if wanted.file.isEmpty { all = Timeline.events(project: wanted.project.isEmpty ? nil : wanted.project, from: wanted.span.from, to: wanted.span.to) }
        if !only.isEmpty { all = all.filter(Projects.isShown) }
        events = wanted.kind.isEmpty ? all : all.filter { $0.kind == wanted.kind }
        if !(wanted.project.isEmpty && wanted.file.isEmpty), ["", "commit"].contains(wanted.kind) { DispatchQueue.global().async { addCommits(wanted, notes) } }
    }
    /// Git takes a moment.
    private func addCommits(_ wanted: Timeline.Look, _ notes: [Note]) {
        let found = wanted.file.isEmpty ? Versions.events(project: wanted.project, from: wanted.span.from, to: wanted.span.to, notes: notes) : Versions.events(at: wanted.file, notes: notes)
        DispatchQueue.main.async {
            guard wanted == look else { return }
            events = (events.filter { $0.kind != "commit" } + (only.isEmpty ? found : found.filter(Projects.isShown))).sorted { $0.at > $1.at }
        }
    }

    private func choice(_ title: String, _ now: String, _ options: [(String, String)], _ pick: @escaping (String) -> Void) -> some View {
        Menu { ForEach(options, id: \.1) { option in Button(option.0) { pick(option.1) } } } label: { Text(now).font(.system(size: 11.5, weight: .medium)) }
            .menuStyle(.borderlessButton).fixedSize().accessibilityLabel(title).accessibilityValue(now)
    }
    private func day(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? "Today" : Calendar.current.isDateInYesterday(date) ? "Yesterday" : date.formatted(.dateTime.weekday(.wide).day().month(.wide).year())
    }
    private func note(_ text: String) -> some View { Text(text).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).padding(.top, 8) }

    static func symbol(_ kind: String) -> String {
        ["action": "bolt", "note": "point.3.connected.trianglepath.dotted", "conversation": "bubble.left.and.text.bubble.right", "decision": "checkmark.seal", "bookmark": "bookmark", "workspace": "macwindow.on.rectangle", "commit": "arrow.triangle.branch"][kind] ?? "clock"
    }

    private func row(_ event: Timeline.Event) -> some View {
        HStack(spacing: 4) {
            line(event)
            if event.kind == "commit", !look.file.isEmpty, !isFolder {
                Button { bringBack(event) } label: { Image(systemName: "square.and.arrow.down").font(.system(size: 10.5)).foregroundStyle(accent).frame(width: 24, height: 20) }
                    .buttonStyle(SoftButton()).help("Save this version as a new file beside it").accessibilityLabel("Save the version “\(event.text)” beside the file")
            }
            if ["decision", "bookmark"].contains(event.kind) {
                Button { drop(event) } label: { Image(systemName: "trash").font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.55)).frame(width: 24, height: 20) }
                    .buttonStyle(SoftButton()).help("Delete this \(event.kind). You can undo that under Activity.").accessibilityLabel("Delete \(event.text)")
            }
        }
    }
    private func line(_ event: Timeline.Event) -> some View {
        Button { go(event) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(event.at.formatted(.dateTime.hour().minute())).font(.system(size: 10.5)).monospacedDigit().foregroundStyle(.white.opacity(0.5)).frame(width: 54, alignment: .trailing)
                Image(systemName: Self.symbol(event.kind)).font(.system(size: 10)).foregroundStyle(accent).frame(width: 16).accessibilityHidden(true)
                Text(event.text).font(.system(size: 12)).foregroundStyle(.white.opacity(0.85)).lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)
                if event.isPrivate { Image(systemName: "lock").font(.system(size: 9)).foregroundStyle(.white.opacity(0.5)).help("Private: never sent to an AI on the internet from here").accessibilityLabel("Private") }
                if look.project.isEmpty, !event.project.isEmpty { Text(event.project).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.5)).lineLimit(1).frame(maxWidth: 90, alignment: .trailing) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(event.kind): \(event.text)")
    }

    private func go(_ event: Timeline.Event) {
        switch event.kind {
        case "note": chosen = event.place
        case "conversation": if let talk = state.talks.first(where: { $0.id.uuidString == event.place }) { open(talk) }
        case "bookmark":
            guard let item = Chronos.all(.bookmark).first(where: { $0.id == event.place }), let talk = Timeline.talk(of: item) else { return }
            open(talk)
            state.goal = Timeline.place(of: item).flatMap { UUID(uuidString: $0.entry) }
        default: break
        }
    }
    private var isFolder: Bool { (try? FileManager.default.attributesOfItem(atPath: look.file))?[.type] as? FileAttributeType == .typeDirectory }
    private func bringBack(_ event: Timeline.Event) {
        let path = look.file
        DispatchQueue.global().async {
            let came = Versions.bringBack(path, event.place, at: event.at)
            DispatchQueue.main.async { told = came }
        }
    }
    private func drop(_ event: Timeline.Event) {
        if let item = Chronos.all().first(where: { $0.id == event.place }) { _ = Timeline.remove(item, heard: "Deleted by hand") }
        load()
    }
}
