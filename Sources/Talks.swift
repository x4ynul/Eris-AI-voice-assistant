import SwiftUI

/// One conversation as it was shown, kept on this Mac.
struct Talk: Codable, Identifiable {
    var id = UUID()
    var updated = Date()
    var entries: [Entry]
    var sessions: [String]? // of Claude Code, which keeps copies of its own
    var isBranch: Bool? // it began as a copy of another one, to try another way
    var title: String { (entries.first(where: \.fromUser) ?? entries.first)?.text ?? "" }

    func contains(_ words: String) -> Bool { entries.contains { $0.text.localizedStandardContains(words) } }
}

enum Talks {
    static var folder = URL.applicationSupportDirectory.appending(path: "Eris/conversations")
    private static let limit = 200
    private static let writing = DispatchQueue(label: "conversations")
    static var onChange: () -> Void = {}
    static var onDelete: ([String]) -> Void = { _ in }
    static var onGone: ([String]) -> Void = { _ in } // the conversations themselves, for their bookmarks
    static var onFailure: (Error) -> Void = { _ in }
    private static var isFailing = false
    private(set) static var all: [Talk] = load() // the latest first
    private(set) static var current = UUID() // the file that what is on screen belongs to
    private(set) static var screen = UUID() // stays the same until another conversation is on screen
    private static var shown: [UUID] = []
    private static var unsaved = Set<UUID>() // entries that must not be saved
    private static var lastEntry = Date()
    static var breakLength = 2.0 * 60 * 60
    /// After a long break the next request starts a new conversation.
    static var isOld: Bool { !shown.isEmpty && Date().timeIntervalSince(lastEntry) > breakLength }

    private static func file(_ id: UUID, in folder: URL) -> URL { folder.appending(path: "\(id.uuidString).json") }

    private static func files(in folder: URL) -> [(id: UUID, url: URL)] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .compactMap { url in url.pathExtension == "json" ? UUID(uuidString: url.deletingPathExtension().lastPathComponent).map { ($0, url) } : nil }
    }
    static func load() -> [Talk] {
        files(in: folder).compactMap { id, url in (try? JSONDecoder().decode(Talk.self, from: Data(contentsOf: url))).flatMap { $0.id == id && !$0.entries.isEmpty ? $0 : nil } }
            .sorted { $0.updated > $1.updated }
    }

    /// Called whenever the conversation on screen changes.
    static func keep(_ log: [Entry]) {
        guard log.map(\.id) != shown else { return }
        (shown, lastEntry) = (log.map(\.id), Date())
        guard Settings.keepsTalks else { return leaveOut() }
        let entries = log.filter { !unsaved.contains($0.id) }
        if entries.contains(where: \.fromUser) { save(all.first { $0.id == current } ?? Talk(id: current, entries: []), with: entries) }
    }

    /// An answer that came after another conversation was opened still goes where it was asked.
    static func add(_ entry: Entry, to id: UUID) {
        guard Settings.savesTalks, let talk = all.first(where: { $0.id == id }) else { return } // deleted meanwhile
        save(talk, with: talk.entries + [entry])
    }
    private static func save(_ talk: Talk, with entries: [Entry]) {
        var talk = talk
        (talk.entries, talk.updated) = (entries, Date())
        save(talk)
    }
    /// What Claude Code calls it, so that its copy can go along. If the conversation is gone already, the copy goes now.
    static func add(session: String, to id: UUID) {
        guard var talk = all.first(where: { $0.id == id }) else { return ClaudeFiles.delete([session]) }
        guard talk.sessions?.contains(session) != true else { return }
        talk.sessions = (talk.sessions ?? []) + [session]
        save(talk)
    }

    private static func save(_ talk: Talk) {
        all = [talk] + all.filter { $0.id != talk.id }
        let old = all.dropFirst(limit)
        all = Array(all.prefix(limit))
        if !old.isEmpty { onGone(old.map(\.id.uuidString)) }
        onChange()
        let folder = folder // where it is now: a self-check changes it, and this runs later
        writing.async {
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try JSONEncoder().encode(talk).write(to: file(talk.id, in: folder), options: .atomic)
            } catch {
                Log.add("a conversation was not saved", error)
                return DispatchQueue.main.async { // once, until it works again: it is saved after every sentence
                    if !isFailing { onFailure(error) }
                    isFailing = true
                }
            }
            DispatchQueue.main.async { isFailing = false }
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file(talk.id, in: folder).path)
            old.forEach { try? FileManager.default.removeItem(at: file($0.id, in: folder)) }
            if !old.isEmpty { DispatchQueue.main.async { ClaudeFiles.delete(old.flatMap { $0.sessions ?? [] }) } }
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
    /// Goes on in a copy, which is a conversation of its own from the start.
    static func branch(_ copy: Talk) {
        if Settings.savesTalks { save(copy) }
        open(copy)
    }
    /// The user chose to go on with what is on screen, however old it is.
    static func touch() { lastEntry = Date() }

    /// `isAll` also removes damaged files.
    static func delete(_ gone: [Talk], isAll: Bool = false) {
        let ids = Set(gone.map(\.id))
        if ids.contains(current) { leaveOut() }
        all.removeAll { ids.contains($0.id) }
        onChange()
        let sessions = gone.flatMap { $0.sessions ?? [] }
        ClaudeFiles.delete(sessions)
        onDelete(sessions)
        onGone(ids.map(\.uuidString))
        let folder = folder // as above. Otherwise the user's own could go
        writing.async { (isAll ? files(in: folder).map(\.url) : ids.map { file($0, in: folder) }).forEach { try? FileManager.default.removeItem(at: $0) } }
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
                Text(Settings.savesTalks ? "Your conversations will be listed here." : "Saving conversations is switched off in the settings, under Privacy.")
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
            Button("Delete", role: .destructive) { Talks.delete(doomed, isAll: doomed.count == state.talks.count) }
        } message: { Text("This can't be undone.") }
    }

    private func row(_ talk: Talk) -> some View {
        let title = (talk.isBranch == true ? "Another way: " : "") + talk.title
        return HStack(spacing: 4) {
            Button { open(talk) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.92)).lineLimit(1)
                    Text(talk.updated.formatted(Calendar.current.isDateInToday(talk.updated) ? .dateTime.hour().minute() : .dateTime.day().month().hour().minute()))
                        .font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.5))
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(SoftButton())
            .help(title.prefix(300))
            .accessibilityAddTraits(talk.id == Talks.current ? .isSelected : [])
            Button { doomed = [talk] } label: {
                Image(systemName: "trash").font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.55)).frame(width: 24, height: 24)
            }
            .buttonStyle(SoftButton())
            .help("Delete this conversation").accessibilityLabel("Delete \(title.prefix(60))")
        }
        .padding(.leading, 10).padding(.trailing, 4).padding(.vertical, 6)
        .background(talk.id == Talks.current ? accent.opacity(0.13) : .white.opacity(0.04), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }
}
