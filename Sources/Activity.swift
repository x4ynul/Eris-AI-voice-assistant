import CryptoKit
import SwiftUI

/// One thing the assistant did, kept on this Mac so the user can look it up later.
struct Act: Identifiable, Codable {
    var id = UUID()
    var time = Date()
    let heard: String // the request behind it
    let what: String
    let detail: String
    var isHeld = false // it was stopped, or waited for the user
    var level: Level? // not known for what the app does by itself
    var isPrivate: Bool? // from a private session, so it is never saved
    var group: UUID? // the request or the skill run it belongs to. Older ones have none
    var look: String? // of the file, as this left it
    var was: String? // the same, before this. "none" if there was no file
}

/// The way files were before the assistant changed them.
struct Undo: Codable {
    struct File: Codable {
        let path: String
        let old: Data? // nil if it did not exist
        var mode: Int?
        var note: Note? // up to 1.2.4 notes were files, too
    }
    struct Note: Codable { let now: Data? }
    struct Move: Codable { let from, to: String; let isCopy: Bool }
    let files: [File]
    var notes: [Memory.Change]?
    var moved: Move?
    var items: [Timeline.Change]? // decisions and bookmarks
    var use = "" // of the tool, so that its end can be told
    var isSecret = false // then it is never written down, and only works until the app quits
    var selection: Selected.Change? // the text the user had selected

    /// The file that this is about.
    var path: String? { files.first?.path ?? moved?.to }
    static let changed = "Couldn't undo it, because it has changed since"

    /// Why it could not be done, or nil. `isMine` knows whether a file still looks the way Eris left it: newer work of the user stays.
    func run(_ isMine: (String) -> Bool = { _ in true }) -> String? {
        if let notes { return Memory.takeBack(notes) }
        if let moved {
            let isThere = Self.look(moved.to) != nil
            if !isThere, moved.isCopy || Self.look(moved.from) != nil { return nil } // it is back already
            if !isThere { return "Couldn't undo it, because it isn't there any more" }
            if moved.isCopy, !isMine(moved.to) { return Self.changed }
            if !moved.isCopy, Self.look(moved.from) != nil { return "Couldn't undo it, because something else is in its old place" }
            return Files.back([moved.from, moved.to], isCopy: moved.isCopy) ? nil : "Couldn't undo it"
        }
        if let items { return Timeline.takeBack(items) }
        if let selection { return selection.takeBack() }
        if files.contains(where: { $0.note != nil }) { return "Couldn't undo it, because my notes have moved since" }
        if files.contains(where: { Self.look($0.path) != nil && FileManager.default.contents(atPath: $0.path) != $0.old && !isMine($0.path) }) { return Self.changed }
        return files.map(Self.putBack).allSatisfy { $0 } ? nil : "Couldn't undo it"
    }
    /// Its size and when it was written, not what it says: that could be a secret. Of a folder, those of all its files. Nil if there is nothing.
    static func look(_ path: String) -> String? {
        func one(_ path: String) -> stat? { var about = stat(); return lstat(path, &about) == 0 ? about : nil }
        guard let about = one(path) else { return nil }
        var all = SHA256()
        all.update(data: Data(path.utf8))
        if about.st_mode & S_IFMT == S_IFDIR {
            for name in ((try? FileManager.default.subpathsOfDirectory(atPath: path)) ?? []).sorted() where !name.hasSuffix(".DS_Store") {
                if let about = one(path + "/" + name), about.st_mode & S_IFMT != S_IFDIR { all.update(data: Data("\(name) \(about.st_size) \(about.st_mtimespec.tv_sec).\(about.st_mtimespec.tv_nsec)\n".utf8)) }
            }
        } else { all.update(data: Data(" \(about.st_size) \(about.st_mtimespec.tv_sec).\(about.st_mtimespec.tv_nsec)".utf8)) }
        return all.finalize().prefix(12).map { String(format: "%02x", $0) }.joined()
    }
    static let none = "none"
    static func state(_ path: String) -> String { look(path) ?? none }
    static func written(_ path: String) -> Date? { (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date }
    /// What it holds now goes to the Trash, because it may have changed again since.
    private static func putBack(_ file: File) -> Bool {
        let files = FileManager.default, place = URL(fileURLWithPath: file.path), draft = place.deletingLastPathComponent().appending(path: ".eris-\(UUID().uuidString)")
        if files.contents(atPath: file.path) == file.old, file.old != nil || !files.fileExists(atPath: file.path) { return true } // an earlier try got this far
        var trashed: NSURL?
        do {
            if let old = file.old { // first, so that a full disk costs nothing
                try old.write(to: draft, options: .withoutOverwriting)
                copyfile(file.path, draft.path, nil, copyfile_flags_t(COPYFILE_XATTR | COPYFILE_ACL)) // such as Finder tags
                if let mode = file.mode { try? files.setAttributes([.posixPermissions: mode], ofItemAtPath: draft.path) }
            }
            if files.fileExists(atPath: file.path) { try files.trashItem(at: place, resultingItemURL: &trashed) }
            if file.old != nil { try files.moveItem(at: draft, to: place) }
            return true
        } catch {
            Log.add("an undo failed", error)
            if let trashed { try? files.moveItem(at: trashed as URL, to: place) }
            try? files.removeItem(at: draft)
            return false
        }
    }
    /// Then it is not written down either. It takes a while for a big file.
    var holdsKeys: Bool {
        let written = (notes ?? []).flatMap { [$0.old, $0.now] }.compactMap { $0.map { $0.name + "\n" + $0.facts } }
        if written.contains(where: { Redact.hide($0) != $0 }) { return true }
        return files.contains { file in
            [file.old, file.note?.now].contains { data in
                guard let data else { return false }
                let isWide = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
                let text = isWide ? String(data: data, encoding: .utf16) ?? "" : String(decoding: data, as: UTF8.self)
                return Redact.hide(text) != text
            } || URL(fileURLWithPath: file.path).lastPathComponent.contains(#/password|passwd|secret|credential/#.ignoresCase())
        }
    }
}

enum Activity {
    private static let file = URL.applicationSupportDirectory.appending(path: "Eris/activity.json")
    static let limit = 300
    private static let writing = DispatchQueue(label: "activity")
    static var onChange: () -> Void = {}
    private(set) static var all: [Act] = {
        guard let data = try? Data(contentsOf: file) else { return [] }
        if let acts = try? JSONDecoder().decode([Act].self, from: data) { return acts.map { Act(id: $0.id, time: $0.time, heard: Redact.hide($0.heard), what: $0.what, detail: Redact.hide($0.detail), isHeld: $0.isHeld, level: $0.level, group: $0.group, look: $0.look, was: $0.was) } } // older versions hid nothing
        try? data.write(to: file.appendingPathExtension("damaged")) // keep it, because the next action replaces the file
        return []
    }()
    // How to take back a note or an edit: on the disk, one file each, or in memory if it must not be written or isn't yet.
    static var undoFolder = URL.applicationSupportDirectory.appending(path: "Eris/undo")
    static var undoSpace = 100_000_000
    private static var undo: [UUID: Undo] = [:]
    private static var kept: Set<UUID> = Set(undoFiles().map(\.id))
    static var onTakeBack: () -> Void = {}
    static func canUndo(_ act: Act) -> Bool { undo[act.id] != nil || kept.contains(act.id) }

    private static func undoFile(_ id: UUID) -> URL { undoFolder.appending(path: id.uuidString + ".json") }
    private static func undoFiles() -> [(id: UUID, url: URL)] {
        ((try? FileManager.default.contentsOfDirectory(at: undoFolder, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])) ?? [])
            .compactMap { url in UUID(uuidString: url.deletingPathExtension().lastPathComponent).map { ($0, url) } }
    }
    private static func keepUndo(_ id: UUID) {
        guard let undo = undo[id], !undo.isSecret, undo.files.reduce(0, { $0 + ($1.old?.count ?? 0) }) < 10_000_000 else { return }
        writing.async {
            if undo.holdsKeys { return }
            do {
                try FileManager.default.createDirectory(at: undoFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try JSONEncoder().encode(undo).write(to: undoFile(id), options: .atomic)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: undoFile(id).path)
            } catch { return Log.add("an undo was not saved", error) } // it stays in memory
            // The oldest ones make room.
            var room = undoSpace, gone: [UUID] = []
            let all = undoFiles().map { file in (file, try? file.url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])) }
            for (file, about) in all.sorted(by: { $0.1?.contentModificationDate ?? .distantPast > $1.1?.contentModificationDate ?? .distantPast }) {
                room -= about?.fileSize ?? 0
                if room < 0, file.id != id { gone.append(file.id); try? FileManager.default.removeItem(at: file.url) }
            }
            DispatchQueue.main.async {
                if Self.undo.removeValue(forKey: id) == nil { forgetUndo([id]) } else { kept.insert(id) } // used or cleared meanwhile
                kept.subtract(gone)
                if !gone.isEmpty { onChange() }
            }
        }
    }
    private static func forgetUndo(_ ids: some Collection<UUID>) {
        kept.subtract(ids)
        let files = ids.map(undoFile)
        if !files.isEmpty { writing.async { files.forEach { try? FileManager.default.removeItem(at: $0) } } }
    }
    /// An undo goes with its line in the list.
    static func tidy() {
        let ids = Set(all.map(\.id))
        undo = undo.filter { ids.contains($0.key) }
        forgetUndo(kept.subtracting(ids))
    }
    static func finishWriting() { writing.sync {} }

    static var isChecking = false // then nothing is written down
    static func add(_ heard: String, _ what: String, _ detail: String, isHeld: Bool = false, level: Level? = nil, isPrivate: Bool = PrivateSession.isOn, group: UUID? = nil, undo: Undo? = nil, isDone: Bool = false) {
        let isPrivate = isPrivate || isChecking
        noteLooks() // an earlier change of the same file is over
        let file = undo?.files.first?.path, look = undo?.moved.flatMap { Undo.look($0.to) } ?? (isDone ? file.map(Undo.state) : nil)
        let act = Act(heard: Redact.hide(String(heard.prefix(10000))), what: what, detail: String(Redact.hide(String(detail.prefix(10000))).prefix(2000)), isHeld: isHeld, level: level, isPrivate: isPrivate ? true : nil, group: group, look: look, was: file.map { isDone ? Undo.none : Undo.state($0) })
        self.undo[act.id] = undo
        if let file, !isDone { expected.append((act.id, file, undo?.use ?? "")) } // it is about to be written
        all.append(act)
        if isPrivate { return onChange() }
        var extra = all.count { $0.isPrivate != true } - limit // private ones must not push out the others
        all.removeAll { act in
            guard extra > 0, act.isPrivate != true else { return false }
            extra -= 1
            return true
        }
        tidy()
        save()
        keepUndo(act.id)
    }
    static func endPrivate() { keep { $0.isPrivate != true } }
    static func forget(before date: Date) {
        keep { $0.time >= date }
        save()
    }
    private static func keep(_ isWanted: (Act) -> Bool) {
        all.removeAll { !isWanted($0) }
        tidy()
        onChange()
    }
    static func way(back act: Act) -> Undo? { undo[act.id] ?? (try? Data(contentsOf: undoFile(act.id))).flatMap { try? JSONDecoder().decode(Undo.self, from: $0) } }
    /// Files that an AI may write now. How they look afterwards is noted at the next sign of life from it.
    private static var expected: [(id: UUID, path: String, use: String)] = []
    /// With a group, that is over. With the uses of tools, only those are.
    static func noteLooks(of group: UUID? = nil, after uses: [String]? = nil) {
        guard !expected.isEmpty else { return }
        var isNew = false, idle: [UUID] = []
        expected.removeAll { one in
            guard let i = all.firstIndex(where: { $0.id == one.id }) else { return true }
            let look = Undo.state(one.path), isDone = look != all[i].was
            let isOver = group != nil && all[i].group == group && uses.map { !one.use.isEmpty && $0.contains(one.use) } ?? true
            guard isDone || isOver else { return false }
            all[i].look = look
            isNew = isNew || all[i].isPrivate != true
            if !isDone { idle.append(one.id) }
            return true
        }
        if !idle.isEmpty { // nothing was written, so there is nothing to take back, and what the user does to the file now is not Eris's
            for id in idle { undo[id] = nil }
            forgetUndo(idle)
        }
        if isNew { save() }
    }
    /// Whether the file still looks the way this change left it, or only Eris has changed it since.
    private static func isMine(_ path: String, _ act: Act) -> Bool {
        let now = Undo.state(path)
        guard var look = act.look else { return Undo.written(path).map { $0 < act.time + 30 } == true } // from an older version, or it was closed in the middle
        guard let i = all.firstIndex(where: { $0.id == act.id }) else { return look == now }
        for later in all[(i + 1)...] where look != now && later.was == look { look = later.look ?? look }
        return look == now
    }
    /// Nil if it worked, or why not.
    @discardableResult static func takeBack(_ act: Act) -> String? {
        noteLooks()
        let way = way(back: act), before = way?.files.first.map { Undo.state($0.path) }, problem = way.map { $0.run { isMine($0, act) } } ?? "Couldn't undo it"
        if problem == nil {
            undo[act.id] = nil
            forgetUndo([act.id])
            onTakeBack()
        }
        add(act.heard, problem ?? "Undone: \(act.what.lowercased())", act.detail, isHeld: problem != nil, isPrivate: act.isPrivate == true, group: act.group)
        if problem == nil, let file = way?.files.first, let last = all.indices.last { (all[last].was, all[last].look) = (before, Undo.state(file.path)); save() }
        return problem
    }
    /// What was changed in the notes can't be taken back any more, and the list doesn't say what it was. All of them, or only these.
    static func forgetNotes(_ notes: [(key: String, name: String)]? = nil) {
        let ids = all.filter { act in
            let what = act.what.lowercased().replacing("undone: ", with: ""), isChange = ["remembered something", "forgot something"].contains(what)
            guard isChange || what == "read a note" || what.hasPrefix("held back") && what.contains(#/remember this|forget this|changes to my notes/#) else { return false }
            guard let notes else { return true }
            let way = isChange ? Self.way(back: act) : nil
            return notes.contains { note in way?.notes?.contains { $0.key == note.key } == true || (act.heard + "\n" + act.detail).localizedCaseInsensitiveContains(note.name) }
        }.map(\.id)
        for id in ids { undo[id] = nil }
        forgetUndo(ids)
        keep { !ids.contains($0.id) }
        save()
    }
    static func clear() {
        all = []
        tidy()
        save()
        writing.async { try? FileManager.default.removeItem(at: file.appendingPathExtension("damaged")) }
    }
    private static func save() {
        onChange()
        let acts = all.filter { $0.isPrivate != true }
        writing.async {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            do { try JSONEncoder().encode(acts).write(to: file, options: .atomic) } catch { Log.add("the activity list was not saved", error) }
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        }
    }

    static func title(_ step: Step) -> String {
        switch step.tool {
        case "Bash": "Ran a command"
        case "Write": "Wrote a file"
        case "Edit", "MultiEdit", "NotebookEdit": "Changed a file"
        case "Read": "Read a file"
        case "Grep", "Glob": "Searched files"
        case "WebSearch": "Searched the web"
        case "WebFetch": "Read a web page"
        case "Task", "Agent": "Started a helper"
        default: step.tool
        }
    }
}

/// What to paste into a bug report. It leaves out requests and answers, but an error can name a file.
enum Diagnostics {
    private(set) static var errors: [String] = []

    /// How long each part of the last answers took: the wait after the last word, the transcript, the AI and the voice.
    private static var times: [String] = [], parts: [String] = [], last = DispatchTime.now()
    static func began(after quiet: Double) {
        (parts, last) = (["waited \(seconds(quiet))"], DispatchTime.now())
        Log.add("listened", nil, ["waited": quiet])
    }
    static func reached(_ part: StaticString, isEnd: Bool = false) {
        guard !parts.isEmpty, !parts.contains(where: { $0.hasPrefix("\(part) ") }) else { return }
        let took = Double(DispatchTime.now().uptimeNanoseconds - last.uptimeNanoseconds) / 1e9
        parts.append("\(part) \(seconds(took))")
        last = DispatchTime.now()
        Log.add(part, nil, ["seconds": took])
        if isEnd { (times, parts) = ((times + [parts.joined(separator: ", ")]).suffix(5), []) }
    }
    private static func seconds(_ time: Double) -> String { String(format: "%.1f s", min(time, 99)) }

    private static var opening: Double? // seconds
    static func opened() {
        opening = age
        Log.add("opened", nil, ["seconds": age, "memory": memory])
    }

    /// Seconds since macOS started this process.
    static var age: Double {
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride, name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&name, 4, &info, &size, nil, 0) == 0 else { return 0 }
        let start = info.kp_proc.p_starttime
        return Date().timeIntervalSince1970 - Double(start.tv_sec) - Double(start.tv_usec) / 1e6
    }
    /// In megabytes, as Activity Monitor counts it. The AI and the voice are processes of their own and not part of it.
    static var memory: Double {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) } }
        return result == 0 ? Double(info.ri_phys_footprint) / 1_048_576 : 0
    }
    static var resources: String {
        let processor = Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)) / 1e9 / max(age, 1) * 100
        return "Memory \(Int(memory)) MB, processor \(String(format: "%.1f", processor))% on average over \(Int(age / 60)) min, opened in \(opening.map(seconds) ?? "?")"
    }

    /// The text can say anything, so it stays in memory. The log gets only what kind of problem it was.
    static func add(_ event: StaticString, _ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { Log.add(event) }
        if !text.isEmpty { errors = (errors + ["\(Date().formatted(date: .omitted, time: .standard)) \(text.suffix(1500))"]).suffix(5) }
    }
    static func forget() { Velocity.recent.removeAll(); (errors, times, parts) = ([], [], []) }
    static func copy() {
        let provider = Settings.provider
        DispatchQueue.global().async {
            let version = Provider.version(of: provider.executable) ?? "not found"
            DispatchQueue.main.async {
                let report = Redact.hide("""
                Eris \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)
                \(provider.title): \(version), model \(Settings.model(for: provider)), thinking \(Settings.effort), \(Settings.mode.rawValue) mode
                \(resources)
                Last answers:
                \(times.isEmpty ? "none" : times.joined(separator: "\n"))
                Velocity (cumulative ms):
                \(Velocity.recent.map(\.report).joined(separator: "\n"))
                Last errors:
                \(errors.isEmpty ? "none" : errors.joined(separator: "\n"))
                Log:
                \(Log.recent)
                """).replacing(FileManager.default.homeDirectoryForCurrentUser.path, with: "~").replacing(NSUserName(), with: "user")
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(report, forType: .string)
            }
        }
    }
}

struct ActivityView: View {
    @ObservedObject var state: OrbState
    let actions: CentreActions
    @State private var isCopied = false
    @State private var asked: Whole?
    @State private var outcome = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("Activity").font(.system(size: 14, weight: .semibold, design: .rounded)).accessibilityAddTraits(.isHeader)
                Spacer()
                Chip(title: isCopied ? "Copied" : "Copy diagnostics") {
                    Diagnostics.copy()
                    isCopied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { isCopied = false }
                }
                .help("Versions and the last errors, for a bug report. Your requests are not included, but read it before you share it: an error can name a file.")
                Chip(title: "Clear", action: Activity.clear).disabled(state.acts.isEmpty)
            }
            let acts = Array(state.acts.reversed()), many = Whole.groups(in: acts)
            if !outcome.isEmpty { Text(outcome).font(.system(size: 12)).foregroundStyle(ink(0.75)).fixedSize(horizontal: false, vertical: true) }
            ScrollViewReader { reader in ScrollView {
                LazyVStack(alignment: .leading, spacing: 7) {
                    OverviewCard(state: state, actions: actions) { job in
                        if let first = acts.first(where: { $0.group == job.group }) { withAnimation(.glide) { reader.scrollTo(first.id, anchor: .top) } }
                    }
                    .padding(.bottom, 8)
                    if acts.isEmpty { Text("Everything \(Settings.assistantName) does on this Mac shows up here.").font(.system(size: 12)).foregroundStyle(ink(0.55)) }
                    ForEach(Array(acts.enumerated()), id: \.element.id) { index, act in
                        if index == 0 || acts[index - 1].heard != act.heard || acts[index - 1].group != act.group {
                            header(act, many).padding(.top, index == 0 ? 0 : 10)
                        }
                        row(act)
                    }
                }
                .padding(.vertical, 8)
            }
            .scrollIndicators(.never)
            .mask(fadedEdges) }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .glass()
        .padding(.bottom, 14)
        .confirmationDialog(asked?.question ?? "", isPresented: Binding { asked != nil } set: { if !$0 { asked = nil } }, presenting: asked) { whole in
            Button("Undo All of It") { outcome = whole.takeBack() }
        } message: { Text($0.detail) }
    }

    private func header(_ act: Act, _ many: [UUID: UUID]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("“\(act.heard)”").font(.system(size: 12.5, weight: .medium)).foregroundStyle(ink(0.92)).lineLimit(2)
            Spacer(minLength: 4)
            if let group = act.group, many[group] == act.id {
                Chip(title: "Undo all of it") { asked = Whole(group, in: state.acts) }.help("Takes back every file and note that this request changed, the last one first.")
            }
        }
    }
    private func row(_ act: Act) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Text(act.time.formatted(Calendar.current.isDateInToday(act.time) ? .dateTime.hour().minute() : .dateTime.day().month().hour().minute()))
                .font(.system(size: 10.5)).monospacedDigit().foregroundStyle(ink(0.5)).frame(width: 78, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(act.what).font(.system(size: 12)).foregroundStyle(act.isHeld ? warning : accent)
                if let level = act.level { Text("Level \(level.rawValue), \(level.title)").font(.system(size: 10.5)).foregroundStyle(ink(0.5)) }
                if !act.detail.isEmpty {
                    Text(act.detail).font(.system(size: 11, design: .monospaced)).foregroundStyle(ink(0.68)).lineLimit(4).textSelection(.enabled).help(act.detail)
                }
            }
            Spacer(minLength: 4)
            if Activity.canUndo(act) { Chip(title: "Undo") { Activity.takeBack(act) }.help("Puts it back the way it was before this. What a file holds now goes to the Trash.") }
        }
    }
}
