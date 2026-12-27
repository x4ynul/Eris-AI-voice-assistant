import SwiftUI

/// One conversation as it was shown, kept on this Mac.
struct Talk: Codable, Identifiable {
    var id = UUID()
    var updated = Date()
    var entries: [Entry]
    var title: String { (entries.first(where: \.fromUser) ?? entries.first)?.text ?? "" }

    func contains(_ words: String) -> Bool { entries.contains { $0.text.localizedStandardContains(words) } }
}

enum Talks {
    static var folder = URL.applicationSupportDirectory.appending(path: "Eris/conversations")
    private static let limit = 200
    private static let writing = DispatchQueue(label: "conversations")
    static var onChange: () -> Void = {}
    private(set) static var all: [Talk] = load() // the latest first
    private(set) static var current = UUID() // the file that what is on screen belongs to
    private(set) static var screen = UUID() // stays the same until another conversation is on screen
    private static var shown: [UUID] = []
    private static var unsaved = Set<UUID>() // entries that must not be saved
    private static var lastEntry = Date()
    static var breakLength = 2.0 * 60 * 60
    /// After a long break the next request starts a new conversation.
    static var isOld: Bool { !shown.isEmpty && Date().timeIntervalSince(lastEntry) > breakLength }

    private static func file(_ id: UUID) -> URL { folder.appending(path: "\(id.uuidString).json") }

    private static func files() -> [(id: UUID, url: URL)] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .compactMap { url in url.pathExtension == "json" ? UUID(uuidString: url.deletingPathExtension().lastPathComponent).map { ($0, url) } : nil }
    }
    static func load() -> [Talk] {
        files().compactMap { id, url in (try? JSONDecoder().decode(Talk.self, from: Data(contentsOf: url))).flatMap { $0.id == id && !$0.entries.isEmpty ? $0 : nil } }
            .sorted { $0.updated > $1.updated }
    }

    /// Called whenever the conversation on screen changes.
    static func keep(_ log: [Entry]) {
        guard log.map(\.id) != shown else { return }
        (shown, lastEntry) = (log.map(\.id), Date())
        guard Settings.savesTalks else { return leaveOut() }
        let entries = log.filter { !unsaved.contains($0.id) }
        if entries.contains(where: \.fromUser) { save(Talk(id: current, entries: entries)) }
    }

    /// An answer that came after another conversation was opened still goes where it was asked.
    static func add(_ entry: Entry, to id: UUID) {
        guard Settings.savesTalks, let talk = all.first(where: { $0.id == id }) else { return } // deleted meanwhile
        save(Talk(id: id, entries: talk.entries + [entry]))
    }

    private static func save(_ talk: Talk) {
        all = [talk] + all.filter { $0.id != talk.id }
        let old = all.dropFirst(limit)
        all = Array(all.prefix(limit))
        onChange()
        writing.async {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            guard let data = try? JSONEncoder().encode(talk) else { return }
            try? data.write(to: file(talk.id), options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file(talk.id).path)
            old.forEach { try? FileManager.default.removeItem(at: file($0.id)) }
        }
    }

    /// What is on screen now is never saved; what follows is, as a conversation of its own.
    private static func leaveOut() {
        unsaved.formUnion(shown)
        current = UUID()
    }
    static func leaveOut(_ entry: Entry) { unsaved.insert(entry.id) }

    static func startNew() { (current, screen, shown, unsaved) = (UUID(), UUID(), [], []) }

    /// Goes on with an earlier one. Set the log to its entries afterwards.
    static func open(_ talk: Talk) {
        startNew()
        (current, shown) = (talk.id, talk.entries.map(\.id))
        touch()
    }
    /// The user chose to go on with what is on screen, however old it is.
    static func touch() { lastEntry = Date() }

    static func delete(_ gone: [Talk]) {
        let ids = Set(gone.map(\.id)), isAll = ids.count == all.count
        if ids.contains(current) { leaveOut() }
        all.removeAll { ids.contains($0.id) }
        onChange()
        writing.async { (isAll ? files().map(\.url) : ids.map(file)).forEach { try? FileManager.default.removeItem(at: $0) } } // all: damaged ones too
    }

    static func finishWriting() { writing.sync {} }
}

/// The saved conversations, in place of the current one.
struct TalkList: View {
    @ObservedObject var state: OrbState
    let open: (Talk) -> Void
    @State private var search = ""
    @State private var doomed: [Talk] = []

    var body: some View {
        let words = search.trimmingCharacters(in: .whitespaces), talks = words.isEmpty ? state.talks : state.talks.filter { $0.contains(words) }
        VStack(alignment: .leading, spacing: 10) {
            if state.talks.isEmpty {
                Text(Settings.savesTalks ? "Your conversations will be listed here." : "Saving conversations is switched off in the settings, under AI.")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
                Spacer()
            } else {
                SoftField("Search conversations", "Search", $search)
                if talks.isEmpty { Text("Nothing found.").font(.system(size: 12)).foregroundStyle(.white.opacity(0.55)) }
                ScrollView {
                    LazyVStack(spacing: 4) { ForEach(talks) { row($0) } }.padding(.vertical, 8)
                }
                .scrollIndicators(.never)
                .mask(fadedEdges)
                Chip(title: "Delete all…") { doomed = state.talks }
            }
        }
        .confirmationDialog(doomed.count == 1 ? "Delete “\(doomed[0].title.prefix(60))”?" : "Delete all \(doomed.count) saved conversations?", isPresented: Binding { !doomed.isEmpty } set: { if !$0 { doomed = [] } }) {
            Button("Delete", role: .destructive) { Talks.delete(doomed) }
        } message: { Text("This can't be undone.") }
    }

    private func row(_ talk: Talk) -> some View {
        HStack(spacing: 4) {
            Button { open(talk) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(talk.title).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.92)).lineLimit(1)
                    Text(talk.updated.formatted(Calendar.current.isDateInToday(talk.updated) ? .dateTime.hour().minute() : .dateTime.day().month().hour().minute()))
                        .font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.5))
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(SoftButton())
            .help(talk.title.prefix(300))
            .accessibilityAddTraits(talk.id == Talks.current ? .isSelected : [])
            Button { doomed = [talk] } label: {
                Image(systemName: "trash").font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.55)).frame(width: 24, height: 24)
            }
            .buttonStyle(SoftButton())
            .help("Delete this conversation").accessibilityLabel("Delete \(talk.title.prefix(60))")
        }
        .padding(.leading, 10).padding(.trailing, 4).padding(.vertical, 6)
        .background(talk.id == Talks.current ? accent.opacity(0.13) : .white.opacity(0.04), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }
}
