import AppKit
import CoreServices
import IOKit.ps

/// Names, dates, sizes and words of the files in the folders that the user chose, so that they can be found. Off until then. One SQLite file that only the app opens.
/// It works in small pieces, not in Eco mode and not on battery, and in between macOS tells what has changed.
final class FileIndex {
    struct Hit: Identifiable, Equatable {
        let path: String
        var id: String { path }
        var name: String { Timeline.tidy((path as NSString).lastPathComponent) }
        /// As people say it: "Documents/Home".
        var place: String {
            let folder = (path as NSString).deletingLastPathComponent, home = NSHomeDirectory()
            return Timeline.tidy(folder == home ? "your home folder" : folder.hasPrefix(home + "/") ? String(folder.dropFirst(home.count + 1)) : folder)
        }
    }

    static let shared = FileIndex(URL.applicationSupportDirectory.appending(path: "Eris/files.db"))
    static var tested: [String]? // instead of the setting
    static var chosen: [String] {
        get { tested ?? Settings.store.stringArray(forKey: "indexedFolders") ?? [] }
        set { if tested == nil { Settings.store.set(newValue, forKey: "indexedFolders") } else { tested = newValue } }
    }
    static func title(_ folder: String) -> String { Timeline.tidy((folder as NSString).lastPathComponent) }
    static let mostFiles = 20_000, mostText = 40_000_000 // letters
    /// What programs put there, not the user.
    private static let left: Set = ["node_modules", "bower_components", "__pycache__", "venv", "site-packages", "pods", "deriveddata"]

    private let file: URL, latency: Double, mayRead: (String) -> Bool, isPaused: () -> Bool, read: (String) -> String
    private let work = DispatchQueue(label: "file index", qos: .background)
    private let lock = NSRecursiveLock() // around everything below
    private var database: Database?
    private var folders: [String] = []
    private var toList: [(path: String, isDeep: Bool)] = []
    private var stream: FSEventStreamRef?
    private var files = 0, letters = 0
    private var turn = 0 // goes up when a folder is taken away: what is being read right now is dropped then
    private var isGoing = false, power: CFRunLoopSource?, listening: NSObjectProtocol?, mode = Settings.mode

    init(_ file: URL, latency: Double = 5, mayRead: @escaping (String) -> Bool = Guard.isOrdinary, isPaused: @escaping () -> Bool = { FileIndex.whyPaused != nil },
         read: @escaping (String) -> String = { (try? Reader.read($0, most: 200_000))?.text ?? "" }) {
        (self.file, self.latency, self.mayRead, self.isPaused, self.read) = (file, latency, mayRead, isPaused, read)
    }
    deinit { stopListening() }

    /// Why it waits, or nil.
    static var whyPaused: String? {
        if PrivateSession.isOn { return "this is a private session" }
        if Settings.mode == .eco { return "I'm in Eco mode" }
        let about = IOPSCopyPowerSourcesInfo()?.takeRetainedValue()
        return about.map { IOPSGetProvidingPowerSourceType($0)?.takeUnretainedValue() as String? == kIOPSBatteryPowerValue } == true ? "this Mac runs on battery" : nil
    }

    // MARK: Choosing

    /// The folder as macOS writes it, or nil if it isn't one that may be read.
    func real(_ folder: String) -> String? {
        let path = (try? URL(fileURLWithPath: Guard.full(folder)).resourceValues(forKeys: [.canonicalPathKey]).canonicalPath) ?? Guard.full(folder)
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && isFolder.boolValue && mayRead(path) && !Guard.isSecret(path) ? path : nil
    }

    /// Also after a start: what has changed since is looked for once.
    func begin(_ chosen: [String]) {
        lock.withLock {
            folders = chosen
            toList = chosen.map { ($0, true) }
            if chosen.isEmpty { return stopListening() }
            listen()
        }
        go()
    }
    func remove(_ folder: String) {
        lock.withLock {
            turn += 1
            folders.removeAll { $0 == folder }
            toList.removeAll { $0.path == folder || $0.path.hasPrefix(folder + "/") }
            if folders.isEmpty { return delete() }
            _ = try? open().together { try forget(under: folder) }
            count()
            listen()
        }
    }
    /// All of it, at once.
    func delete() {
        lock.withLock {
            turn += 1
            (folders, toList, files, letters, database) = ([], [], 0, 0, nil)
            stopListening()
            for ending in ["", "-journal", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: file.path + ending) }
        }
    }
    var exists: Bool { FileManager.default.fileExists(atPath: file.path) }

    /// How many files it knows, how many are still to be read, and whether no more fit.
    var state: (files: Int, waiting: Int, isFull: Bool) {
        lock.withLock {
            guard !folders.isEmpty, exists, let rows = try? open().run("select count(*) from files where state = 0") else { return (0, toList.count, false) }
            return (files, Int(rows[0][0] as? Double ?? 0) + toList.count, files >= Self.mostFiles || letters >= Self.mostText)
        }
    }

    // MARK: The file

    private func open() throws -> Database {
        if let database { return database }
        do { return try prepare() } catch CocoaError.fileReadCorruptFile { // it can be made again
            for ending in ["", "-journal"] { try? FileManager.default.removeItem(atPath: file.path + ending) }
            return try prepare()
        }
    }
    private func prepare() throws -> Database {
        let new = try Database(file)
        // state: 0 while its text is still to be read, 1 with its text, 2 with its name only
        try new.run("create table if not exists files (id integer primary key, path text not null unique, folder text not null, size real not null, changed real not null, state integer not null, letters real not null)")
        try new.run("create index if not exists folders on files (folder)")
        try new.run("create virtual table if not exists words using fts5(name, place, text, tokenize = 'porter unicode61 remove_diacritics 2')")
        _ = try? new.run("insert into words(words, rank) values ('secure-delete', 1)") // what goes, goes from the list of words as well
        database = new
        count()
        return new
    }
    private func count() {
        guard let row = try? database?.run("select count(*), total(letters) from files").first else { return }
        (files, letters) = (Int(row[0] as? Double ?? 0), Int(row[1] as? Double ?? 0))
    }
    private func forget(_ path: String) throws {
        try open().run("delete from words where rowid = (select id from files where path = ?)", path)
        try open().run("delete from files where path = ?", path)
    }
    private func forget(under folder: String) throws { // "0" comes right after "/"
        let ids = "select id from files where folder = ?1 or (folder >= ?1 || '/' and folder < ?1 || '0')"
        try open().run("delete from words where rowid in (\(ids))", folder)
        try open().run("delete from files where id in (\(ids))", folder)
    }

    // MARK: Going through the folders

    func go() {
        lock.withLock {
            guard !isGoing, !folders.isEmpty else { return }
            isGoing = true
            work.async { [weak self] in self?.goOn() }
        }
    }
    private func goOn() {
        for _ in 0..<20 where !autoreleasepool(invoking: step) {
            return lock.withLock {
                isGoing = false
                if !toList.isEmpty, !isPaused() { go() } // it came just now
            }
        }
        work.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.goOn() }
    }
    /// One folder or one file. Returns false if there is nothing to do, or not now.
    func step() -> Bool {
        if isPaused() { return false }
        lock.lock()
        let turn = turn
        if let next = toList.popLast() {
            defer { lock.unlock() }
            do { try list(next.path, next.isDeep) } catch { return failed(error) }
            return true
        }
        guard !folders.isEmpty else { lock.unlock(); return false }
        let row: [Any?]?
        do {
            row = try open().run("select id, path from files where state = 0 order by changed desc limit 1").first
            // Should this file bring the app down, it isn't the first one again after the next start.
            if let id = row?[0] as? Double { try open().run("update files set state = 2 where id = ?", id) }
        } catch { lock.unlock(); return failed(error) }
        let isFull = letters >= Self.mostText
        lock.unlock()
        guard let row, let id = row[0] as? Double, let path = row[1] as? String else { return false }
        // Without the lock: this may take a while.
        var text = isFull ? "" : read(path)
        if Redact.isKept(inFile: text) { text = "" } // it holds a password or a key
        return lock.withLock {
            guard turn == self.turn else { // another folder was taken away: this file is read again, if it is still here
                if !folders.isEmpty { _ = try? open().run("update files set state = 0 where path = ?", path) }
                return true
            }
            do {
                try open().together {
                    try open().run("update words set text = ? where rowid = cast(? as integer)", text, id)
                    try open().run("update files set state = ?, letters = ? where id = ?", text.isEmpty ? 2.0 : 1.0, Double(text.count), id)
                }
                letters += text.count
                return true
            } catch { return failed(error) }
        }
    }
    private func failed(_ error: Error) -> Bool { // it goes on when something changes, or after a start
        Log.add("the file index could not go on", error)
        lock.withLock { toList = [] }
        return false
    }

    private struct Entry { let isFolder: Bool, size: Double, changed: Double, isAway: Bool }
    /// Nil for what stays out: hidden things, links, and anything that is neither a file nor a folder.
    private func look(_ path: String) -> Entry? {
        let name = (path as NSString).lastPathComponent
        var about = stat()
        guard !name.hasPrefix("."), !name.hasPrefix("~$"), lstat(path, &about) == 0, about.st_flags & UInt32(UF_HIDDEN) == 0 else { return nil }
        let kind = about.st_mode & S_IFMT
        guard kind == S_IFREG || kind == S_IFDIR else { return nil }
        return Entry(isFolder: kind == S_IFDIR, size: Double(about.st_size), changed: Double(about.st_mtimespec.tv_sec), isAway: about.st_flags & Reader.isAway != 0)
    }
    private func mayEnter(_ path: String) -> Bool {
        look(path)?.isFolder == true && !Self.left.contains((path as NSString).lastPathComponent.lowercased()) && mayRead(path) && !Guard.isSecret(path)
            && (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isPackageKey]))?.isPackage != true
    }

    /// Compares one folder with what is known of it. `isDeep`: also those inside.
    private func list(_ path: String, _ isDeep: Bool) throws {
        guard let root = folders.filter({ path == $0 || path.hasPrefix($0 + "/") }).max(by: { $0.count < $1.count }) else { return }
        var place = root // nothing on the way there may be closed, either
        for part in path.dropFirst(root.count).split(separator: "/") {
            place += "/" + part
            if !mayEnter(place) { return try open().together { try forget(under: place) } }
        }
        // The disk may only be away, or macOS may not allow it: then what is known stays.
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: path) else { return }
        if path == root, isDeep {
            for row in try open().run("select distinct folder from files") {
                if let folder = row[0] as? String, folder.hasPrefix(root + "/"), !FileManager.default.fileExists(atPath: folder) { try open().together { try forget(under: folder) } }
            }
        }
        var known: [String: (size: Double, changed: Double)] = [:]
        for row in try open().run("select path, size, changed from files where folder = ?", path) { if let path = row[0] as? String { known[path] = (row[1] as? Double ?? 0, row[2] as? Double ?? 0) } }
        let above = (root as NSString).deletingLastPathComponent
        try open().together {
            for name in names {
                let path = path + "/" + name
                guard let entry = look(path) else { continue }
                if entry.isFolder {
                    if isDeep { if mayEnter(path) { toList.append((path, true)) } else { try forget(under: path) } }
                    continue
                }
                if Guard.isSecret(path) { continue } // and what is known of it goes
                let old = known.removeValue(forKey: path)
                if let old, old == (entry.size, entry.changed) { continue }
                if old == nil, files >= Self.mostFiles { continue }
                let state = Reader.canRead(name) && entry.size > 0 && entry.size <= Double(Reader.largest) && !entry.isAway ? 0.0 : 2.0
                if old == nil {
                    let folder = (path as NSString).deletingLastPathComponent
                    try open().run("insert into files (path, folder, size, changed, state, letters) values (?, ?, ?, ?, ?, 0)", path, folder, entry.size, entry.changed, state)
                    // "RentalContract" is two words.
                    let apart = name.replacing(#/(\p{Ll})(\p{Lu})/#, with: { "\($0.1) \($0.2)" })
                    try open().run("insert into words (rowid, name, place, text) values ((select id from files where path = ?), ?, ?, '')", path, apart == name ? name : name + " " + apart, String(folder.dropFirst(above.count + 1)))
                    files += 1
                } else {
                    try open().run("update files set size = ?, changed = ?, state = ? where path = ?", entry.size, entry.changed, state, path)
                    if state == 2 { try open().run("update words set text = '' where rowid = (select id from files where path = ?)", path) }
                }
            }
            for path in known.keys { try forget(path) }
        }
        if !known.isEmpty { count() }
    }

    // MARK: What changes

    private func listen() {
        stopListening()
        var about = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let heard: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info, let paths = unsafeBitCast(paths, to: NSArray.self) as? [String] else { return }
            Unmanaged<FileIndex>.fromOpaque(info).takeUnretainedValue().changed((0..<count).map { (paths[$0], Int(flags[$0])) })
        }
        let kinds = kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents
        if let stream = FSEventStreamCreate(nil, heard, &about, folders as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, FSEventStreamCreateFlags(kinds)) {
            FSEventStreamSetDispatchQueue(stream, work)
            FSEventStreamStart(stream)
            self.stream = stream
        }
        // Plugged in again, or out of Eco mode.
        power = IOPSNotificationCreateRunLoopSource({ info in info.map { Unmanaged<FileIndex>.fromOpaque($0).takeUnretainedValue().go() } }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue()
        if let power { CFRunLoopAddSource(CFRunLoopGetMain(), power, .defaultMode) }
        listening = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, mode != Settings.mode else { return }
            mode = Settings.mode
            go()
        }
    }
    private func stopListening() {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
        if let power { CFRunLoopRemoveSource(CFRunLoopGetMain(), power, .defaultMode) }
        if let listening { NotificationCenter.default.removeObserver(listening) }
        (stream, power, listening) = (nil, nil, nil)
    }
    private func changed(_ events: [(path: String, flags: Int)]) {
        lock.withLock {
            func add(_ path: String, _ isDeep: Bool) {
                if !toList.contains(where: { $0.path == path && ($0.isDeep || !isDeep) }) { toList.append((path, isDeep)) }
            }
            for (path, flags) in events {
                if flags & kFSEventStreamEventFlagMustScanSubDirs != 0 { add(path, true); continue } // it lost count
                if flags & kFSEventStreamEventFlagItemIsDir != 0 {
                    if folders.contains(path) { add(path, false); continue }
                    if !FileManager.default.fileExists(atPath: path) {
                        _ = try? open().together { try forget(under: path) }
                        count()
                    } else if flags & (kFSEventStreamEventFlagItemRenamed | kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemInodeMetaMod) != 0 { add(path, true) }
                }
                add((path as NSString).deletingLastPathComponent, false)
            }
        }
        go()
    }

    // MARK: Searching

    /// Words for the same thing, as in windows/fileindex.py. What the user calls something comes from the notes.
    private static let same: [Set<String>] = [["contract", "agreement", "lease", "tenancy"], ["invoice", "bill"], ["cv", "resume"], ["trip", "travel", "holiday", "vacation", "journey"], ["landlord", "landlady", "tenancy"],
                                              ["flat", "apartment"], ["car", "vehicle"], ["salary", "payslip", "wage"], ["doctor", "medical"], ["insurance", "policy"], ["photo", "picture"]]
    /// For each word that counts, the word itself and others for it.
    static func meanings(_ words: String, notes: [Note]) -> [[String]] {
        Recall.terms(words).prefix(8).map { term in
            let one = term.count > 3 && term.hasSuffix("s") ? String(term.dropLast()) : term
            let named = notes.filter { note in !note.isPrivate && ([note.name] + note.also).contains { Recall.terms($0) == [term] } }.flatMap { [$0.name] + $0.also }.map(WakeWord.words)
            var all = [term]
            for word in same.filter({ $0.contains(one) }).flatMap({ $0 }).sorted() + named where !word.isEmpty && word != one && !all.contains(word) { all.append(word) }
            return all
        }
    }
    private static let endings = ["pdf": ["pdf"], "sheet": ["xlsx", "xls", "csv", "tsv", "numbers", "ods"], "word": ["docx", "doc", "pages", "odt"]]

    /// The best first. At least half of what was asked for has to be in a file, by its word or by another for the same.
    func search(_ words: String, only: String = "", from: Date = .distantPast, to: Date = .distantFuture, notes: [Note] = []) -> [Hit] {
        let meanings = Self.meanings(words, notes: notes)
        guard !meanings.isEmpty, exists else { return [] }
        func any(_ words: [String]) -> String { words.map { "\"\($0)\"" }.joined(separator: " OR ") }
        return lock.withLock {
            guard !folders.isEmpty, let database = try? open() else { return [] }
            var fitting: [Double: Int] = [:]
            for one in meanings { for row in (try? database.run("select rowid from words where words match ?", any(one))) ?? [] { if let id = row[0] as? Double { fitting[id, default: 0] += 1 } } }
            let rows = (try? database.run("select files.id, path, changed, bm25(words, 8, 3, 1) from words join files on files.id = words.rowid where words match ? order by 4 limit 500", any(meanings.flatMap { $0 }))) ?? []
            let found = rows.compactMap { row -> (hit: Hit, score: Double)? in
                guard let id = row[0] as? Double, let path = row[1] as? String, let changed = row[2] as? Double, let rank = row[3] as? Double, let count = fitting[id], count * 2 >= meanings.count,
                      changed >= from.timeIntervalSince1970, changed < to.timeIntervalSince1970,
                      only.isEmpty || Self.endings[only]?.contains((path as NSString).pathExtension.lowercased()) == true else { return nil }
                return (Hit(path: path), (0.000001 - rank) * Double(count) / Double(meanings.count))
            }.sorted { ($1.score, $0.hit.path) < ($0.score, $1.hit.path) }
            return found.filter { $0.score >= (found.first?.score ?? 0) * 0.35 }.map(\.hit).filter { FileManager.default.fileExists(atPath: $0.path) && !Guard.isSecret($0.path) }.prefix(5).map { $0 }
        }
    }
    /// Files of that name, the latest first.
    func named(_ name: String) -> [String] {
        lock.withLock {
            guard !folders.isEmpty, exists else { return [] }
            let rows = (try? open().run("select path from files where path like ? escape '\\' order by changed desc limit 20", "%/" + name.replacing(#/[%_\\]/#, with: { "\\" + $0.0 }))) ?? []
            return rows.compactMap { $0[0] as? String }.filter { FileManager.default.fileExists(atPath: $0) && !Guard.isSecret($0) }
        }
    }
}
