import SwiftUI

/// One place for each project, put together when somebody looks: from its notes, the timeline and the workspaces. Nothing is stored for it.
/// Private notes and excluded apps stay out of it. The same as windows/projects.py; both have to pass "overview" in tests/interface.json.
enum Projects {
    struct About: Identifiable, Equatable {
        var name: String
        var facts = "", latest: Timeline.Event?
        var workspaces: [Chronos.Item] = [], places: [String] = []
        var id: String { name }
    }

    private static func isShown(_ text: String) -> Bool { !Timeline.namesExcluded(text) && !Tidy.isSensitive(text) && !Tidy.wantsPrivate(text) }
    static func isShown(_ event: Timeline.Event) -> Bool { !event.isPrivate && !Timeline.namesExcluded(event.text) }

    /// The one with the latest news first.
    static func all(_ notes: [Note], acts: [Act] = Activity.all, talks: [Talk] = Talks.all, items: [Chronos.Item] = Chronos.all()) -> [About] {
        let open = Timeline.projects(notes).filter { !$0.isPrivate && isShown($0.name) }
        if open.isEmpty { return [] }
        let events = Timeline.events(project: nil, from: .distantPast, to: .distantFuture, notes: notes, acts: acts, talks: talks, items: items).filter(isShown)
        return open.map { project in
            let known = notes.filter { !$0.isPrivate }, scope = Timeline.Scope(project, known), names = ([project.name] + project.also).map(WakeWord.words)
            let mine = items.filter { $0.kind == .workspace && names.contains(WakeWord.words($0.project)) && isShown($0.name) }
            let folders = mine.flatMap { Workspaces.content($0)?.folders ?? [] }.map(Guard.full)
            return About(name: project.name, facts: isShown(project.facts) ? Timeline.tidy(project.facts) : "", latest: events.first { $0.project == project.name },
                         workspaces: mine, places: Array(Set(scope.places + folders)).filter { !Timeline.namesExcluded($0) }.sorted())
        }.sorted { ($0.latest?.at ?? .distantPast, $1.name) > ($1.latest?.at ?? .distantPast, $0.name) }
    }

    /// "Show me my projects", "show me the podcast project". Only for those that aren't private; everything else is for the AI.
    static func wish(_ said: String, _ notes: () -> [Note]) -> Timeline.Wish? {
        guard said.contains("project") else { return nil }
        if said.wholeMatch(of: #/(?:show|list)(?: me)? (?:all )?(?:of )?(?:the |my |our )?projects|(?:what|which) projects do (?:i|we) have/#) != nil {
            return Timeline.projects(notes()).contains { !$0.isPrivate && isShown($0.name) } ? .init(kind: "project") : nil
        }
        guard let found = said.wholeMatch(of: #/show(?: me)? (?:the |my |our )?(.+) project/#), let one = Timeline.project(String(found.1), among: notes()), !one.isPrivate, isShown(one.name) else { return nil }
        return .init(kind: "project", about: one.name)
    }
    static func reply(to wish: Timeline.Wish, _ notes: [Note] = Memory.all()) -> Timeline.Reply {
        let look = Timeline.Look(project: wish.about, isProject: true)
        if !wish.about.isEmpty { return .init(text: "Here is all I have about \(wish.about).", look: look) }
        let names = Timeline.projects(notes).filter { !$0.isPrivate && isShown($0.name) }.map(\.name).sorted()
        return .init(text: names.count == 1 ? "You have one project: \(names[0])." : "You have \(names.count) projects: \(Workspaces.list(names)).", look: look)
    }
}

/// Inside the memory window: all projects, or one of them with everything that belongs to it.
struct ProjectsView: View {
    @ObservedObject var state: OrbState
    @Binding var chosen: String? // the note
    @Binding var project: String
    let open: (Talk) -> Void
    @State private var all: [Projects.About] = []
    @State private var news: String?

    var body: some View {
        VStack(spacing: 8) {
            if let one = all.first(where: { $0.name == project }) {
                card(one)
                EventList(state: state, chosen: $chosen, only: one.name, open: open).id(one.name)
            } else {
                if all.isEmpty { note("No projects yet. Tell me about one, like “remember that the podcast is my project”.").padding(.top, 20) }
                ScrollView {
                    LazyVStack(spacing: 7) { ForEach(all) { row($0) } }.frame(maxWidth: 540).frame(maxWidth: .infinity).padding(.horizontal, 12).padding(.vertical, 8)
                }
            }
        }
        .onAppear(perform: load)
        .onChange(of: state.notes) { load() }
        .onChange(of: state.acts.last?.id) { load() }
        .onChange(of: state.talks.map(\.id)) { load() }
        .onReceive(NotificationCenter.default.publisher(for: Workspaces.changed)) { _ in load() }
        .onChange(of: project) { news = nil }
    }
    private func load() { all = Projects.all(state.notes) }

    private func row(_ one: Projects.About) -> some View {
        Button { project = one.name } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(one.name).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.92)).lineLimit(1)
                note(one.latest.map { "\($0.at.formatted(.dateTime.day().month().hour().minute())) · \($0.text)" } ?? (one.facts.isEmpty ? "Nothing has happened yet." : one.facts)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 13).padding(.vertical, 9).contentShape(Rectangle())
            .modifier(Glass(shape: RoundedRectangle(cornerRadius: 13, style: .continuous), strength: 0.9))
        }
        .buttonStyle(SoftButton()).accessibilityLabel("Project \(one.name)")
    }
    private func card(_ one: Projects.About) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Text(one.name).font(.system(size: 14, weight: .semibold, design: .rounded)).lineLimit(1).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                Chip(title: "All projects", symbol: "chevron.left") { project = "" }
            }
            if !one.facts.isEmpty { Text(one.facts).font(.system(size: 12)).foregroundStyle(.white.opacity(0.85)).lineLimit(3) }
            ForEach(one.workspaces) { item in
                line(item.name, Workspaces.words(item).capitalizedFirst) { Chip(title: "Open", symbol: "play.fill") { start(item) }.accessibilityLabel("Open the workspace \(item.name)") }
            }
            ForEach(one.places.prefix(4), id: \.self) { path in
                line((path as NSString).lastPathComponent, (path as NSString).abbreviatingWithTildeInPath) {
                    Chip(title: "Show in Finder") { show(path) }.accessibilityLabel("Show \((path as NSString).lastPathComponent) in Finder")
                }
            }
            if one.places.count > 4 { note("And \(one.places.count - 4) more places.") }
            if let news { note(news) }
        }
        .padding(14).frame(maxWidth: 540).glass(18).padding(.horizontal, 12).padding(.top, 4)
    }
    private func line(_ title: String, _ more: String, @ViewBuilder _ control: () -> some View) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                note(more).lineLimit(1).help(more)
            }
            Spacer(minLength: 6)
            control()
        }
    }
    private func show(_ path: String) {
        let isThere = FileManager.default.fileExists(atPath: path)
        if isThere { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) } else { news = "It isn't there any more." }
        Activity.add("Projects", "Showed a file in its folder", path, isHeld: !isThere, level: .everyday)
    }
    private func start(_ item: Chronos.Item) {
        let outcome = Workspaces.start(item)
        Activity.add("Projects", "Opened a workspace", outcome.caption, level: .everyday)
        news = outcome.isSpoken ? outcome.caption : nil
    }
    private func note(_ text: String) -> some View { Text(text).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)) }
}

func projectsCheck(_ file: String) throws {
    struct Cases: Decodable { let projects: [String], said: [[String]], other: [String] }
    struct File: Decodable { let overview: Cases }
    let cases = try JSONDecoder().decode(File.self, from: Data(contentsOf: URL(fileURLWithPath: file))).overview
    let known = cases.projects.map { Note(name: $0, kind: .project) } + [Note(name: "Clinic", kind: .project, isPrivate: true)]
    func wish(_ text: String) -> Timeline.Wish? { Timeline.wish(in: text, notes: { known }, items: { [] }, find: { _ in [] }) }
    for one in cases.said { precondition(wish(one[0]) == .init(kind: "project", about: one[1]), "\(one)") }
    for text in cases.other { precondition(wish(text)?.kind != "project", text) }
    precondition(Timeline.wish(in: "Show me my projects", notes: { [] }, items: { [] }, find: { _ in [] }) == nil)
    precondition(Timeline.wish(in: "Show me my projects", notes: { [Note(name: "My therapy", key: "t", created: 1, kind: .project)] }, items: { [] }, find: { _ in [] }) == nil)
    precondition(Projects.reply(to: .init(kind: "project"), known).look == .init(isProject: true) && !Projects.reply(to: .init(kind: "project"), known).text.contains("Clinic"))

    let now = Date(), notes = [Note(name: "Podcast", facts: "A show about tea.", key: "a", created: 1, kind: .project), Note(name: "Garden", facts: "Roses.", key: "b", created: 2, kind: .project),
                               Note(name: "Clinic", facts: "x", key: "c", created: 3, kind: .project, isPrivate: true), Note(name: "Visits", facts: "/usr/share is where the visits are", key: "d", created: 4, project: "Podcast", isPrivate: true)]
    let real = Timeline.isOrdinary
    Timeline.isOrdinary = { _ in true }
    defer { Timeline.isOrdinary = real }
    let items = [Chronos.Item(kind: .workspace, name: "Studio", project: "podcast", at: 1), Chronos.Item(kind: .decision, name: "Use blue", project: "Podcast", at: now.timeIntervalSince1970)]
    let all = Projects.all(notes, acts: [], talks: [], items: items)
    precondition(all.map(\.name) == ["Podcast", "Garden"] && all[0].latest?.text == "Use blue" && all[0].facts == "A show about tea." && all[0].workspaces.map(\.name) == ["Studio"], "\(all)")
    precondition(all[0].places.isEmpty) // the only one is in a private note
}
