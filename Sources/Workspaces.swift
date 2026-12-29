import AppKit

/// Which apps belong together, such as for a podcast: saved when the user says so, and opened again. Nothing is ever closed.
/// The words are the same as in windows/workspaces.py. Both have to pass "workspaces" in tests/chronos.json.
enum Workspaces {
    struct App: Codable, Equatable { var id: String; var name: String; var places: [Places.Place]? }
    struct Content: Codable, Equatable {
        var format = 1
        var apps: [App]
        var before: [App]? // from the last time it was replaced
        var folders: [String]? // whole paths
    }

    enum Wish: Equatable {
        case save(String) // the name, or nothing
        case rename(String, to: String), delete(String), back(String) // by their ids
        case add(folder: String, to: String), drop(folder: String, from: String)
        case project(String, of: String) // the project, or nothing
        case openProject(String) // with no workspace, or several
        case list, show
    }
    enum Reply {
        case say(String), show
        case ask(String, detail: String, then: (Bool) -> String?) // what to say afterwards
    }

    static let changed = Notification.Name("workspaces")
    static var tell: (String) -> Void = { _ in }
    static var projects: () -> [Note] = { Memory.all().filter { $0.kind == .project } }

    static func all() -> [Chronos.Item] { Chronos.all(.workspace) }
    static func content(_ item: Chronos.Item) -> Content? { (try? JSONDecoder().decode(Content.self, from: Data(item.body.utf8))).flatMap { $0.format == 1 ? $0 : nil } }
    /// Nil if it worked, or why not.
    static func keep(_ item: Chronos.Item, _ content: Content) -> String? {
        var item = item
        guard let body = try? JSONEncoder().encode(content) else { return "I couldn't save it." }
        item.body = String(decoding: body, as: UTF8.self)
        defer { NotificationCenter.default.post(name: changed, object: nil) }
        return Chronos.keep(item)
    }
    static func delete(_ item: Chronos.Item) -> Bool {
        defer { NotificationCenter.default.post(name: changed, object: nil) }
        return Chronos.delete([item.id])
    }

    // MARK: Understanding

    private static let kind = "(?:set ?up|work ?space)", my = "(?:(?:the|my|our) )?"

    private static func match(_ pattern: String, _ said: String) -> [String?]? { (try? Regex(pattern).wholeMatch(in: said))?.output.map { $0.substring.map(String.init) } }

    static func find(_ name: String, among items: [Chronos.Item]) -> Chronos.Item? {
        let bare = { (text: String) in Quick.plain(WakeWord.words(text)).replacing(" ", with: "") } // "pod cast"
        return items.first { bare($0.name) == bare(name) }
    }

    /// "Open my podcast setup". Only one that there is: "open my Slack workspace" is for the AI.
    static func opened(by said: String) -> Chronos.Item? {
        if let name = project(openedBy: said) {
            let items = all(ofProject: name)
            return items.count == 1 ? items[0] : nil
        }
        guard said.contains(#/set ?up|work ?space/#), let found = match("(?:(?:open|launch|start|load|restore|bring up|bring back|pull up|switch to|change to|go to|use|set up)(?: up)? )?\(my)(.+?) \(kind)", said), let name = found[1] else { return nil }
        return find(name, among: all())
    }

    private static func project(openedBy said: String) -> String? { said.hasSuffix(" project") ? match("(?:open|launch|start|load|bring up|switch to|go to)(?: up)? \(my)(.+?) project", said)?[1] : nil }
    /// The one in the memory that goes by this name.
    private static func project(_ name: String) -> Note? {
        let bare = { (text: String) in WakeWord.words(text).replacing(#/^(the|my|our) /#, with: "") }
        return projects().first { ([$0.name] + $0.also).contains { bare($0) == bare(name) } }
    }
    private static func all(ofProject name: String) -> [Chronos.Item] {
        let items = all().filter { !$0.project.isEmpty }
        if items.isEmpty { return [] }
        let names = [name, project(name)?.name ?? name].map(WakeWord.words)
        return items.filter { names.contains(WakeWord.words($0.project)) }
    }

    static func wish(in text: String) -> Wish? {
        let said = Quick.plain(WakeWord.remainder(of: text))
        if let name = project(openedBy: said) {
            let count = all(ofProject: name).count
            return count > 1 || count == 0 && !all().isEmpty && project(name)?.isPrivate == false ? .openProject(name) : nil
        }
        guard said.contains(#/set ?up|work ?space/#) else { return nil }
        if match("(?:list|what are|tell me)(?: me)? (?:all )?(?:(?:of )?(?:the|my|your) )?\(kind)s|(?:what|which) \(kind)s (?:do i have|have i (?:saved|made)|are there|do you (?:have|know))", said) != nil { return .list }
        if match("(?:show|open)(?: me)? (?:all )?(?:(?:of )?(?:the|my|your) )?\(kind)s", said) != nil { return .show }

        let verb = "(?:save|keep|store|remember)", this = "(?:this|the|my)(?: current| whole)? \(kind)"
        if match("\(verb) (?:\(this)|this as (?:a|my)(?: new)? \(kind))", said) != nil { return .save("") }
        let open = "(?:this|(?:these|my|the)(?: open)? (?:apps|windows)|what(?: is| i have| i ve)?(?: got)? open)"
        if let found = match("\(verb) \(open) (?:as|under|and call it) (?:(?:the|my|our|a)(?: new)? )?(.+?) \(kind)", said) ?? match("\(verb) \(this) (?:as|under|and call it|called|named) (?:(?:the|my|our|a)(?: new)? )?(.+?)(?: \(kind))?", said) ?? match("(?:create|make|set up) (?:a|my)(?: new)? \(kind) (?:called|named) ((?!.*\\b(?:in|on|for|at|with)\\b).+)", said), let name = found[1] {
            return isName(name) ? .save(written(name, in: text)) : nil
        }
        // What follows is about one that there is.
        let items = all()
        func one(_ words: String?) -> Chronos.Item? { words.flatMap { find($0, among: items) } }
        // Paths only make sense as they were written.
        if let found = Teach.plain(text).wholeMatch(of: #/(add|remove|drop|take) (.+) (?:to|from|out of) (?:(?:the|my|our) )?(.+?) (?:set ?up|work ?space)/#.ignoresCase()), let item = one(WakeWord.words(String(found.3))), let folder = folder(in: String(found.2)) {
            return found.1.lowercased() == "add" ? .add(folder: folder, to: item.id) : .drop(folder: folder, from: item.id)
        }
        if let found = match("(?:put|move|add|link) \(my)(.+?) \(kind) (?:in|into|to|under|with) \(my)(.+?) project|\(my)(.+?) \(kind) (?:belongs to|is for|is part of) \(my)(.+?) project", said), let item = one(found[1] ?? found[3]), let name = found[2] ?? found[4] { return .project(name, of: item.id) }
        if let found = match("(?:take|remove) \(my)(.+?) \(kind) (?:out of|from) (?:its|\(my)(?:.+?)) project", said), let item = one(found[1]) { return .project("", of: item.id) }
        if let found = match("(?:update|replace|overwrite) \(my)(.+?) \(kind)(?: with (?:\(open)|\(this)))?", said), let item = one(found[1]) { return .save(item.name) }
        if let found = match("rename \(my)(.+?) \(kind) (?:to|as|into) (?:(?:the|my|our|a) )?(.+?)(?: \(kind))?", said), let item = one(found[1]), let name = found[2], isName(name) { return .rename(item.id, to: written(name, in: text)) }
        if let found = match("(?:delete|remove|forget) \(my)(.+?) \(kind)", said), let item = one(found[1]) { return .delete(item.id) }
        if let found = match("(?:go back to|bring back|restore|get back) \(my)(?:old|earlier|previous|last)(?: version of)? \(my)(.+?) \(kind)|undo \(my)(?:last )?changes? to \(my)(.+?) \(kind)", said), let item = one(found[1] ?? found[2]) { return .back(item.id) }
        return nil
    }

    /// "the folder ~/a", "my Downloads folder", "~/a": what is left of it. Nil if it is no folder, and nothing if it isn't said which.
    private static func folder(in words: String) -> String? {
        let quotes = CharacterSet(charactersIn: "\"“”'‘’ ")
        guard let found = words.wholeMatch(of: #/(?:(?:the|my|this|a|another) )?(?:(folder)(?: |$))?(.*?)((?:^| )folder)?/#.ignoresCase()) else { return nil }
        let name = String(found.2).trimmingCharacters(in: quotes)
        return found.1 != nil || found.3 != nil || isPath(name) ? name : nil
    }
    private static func isPath(_ name: String) -> Bool { name.hasPrefix("/") || name.hasPrefix("~/") }

    private static func isName(_ name: String) -> Bool {
        let words = name.split(separator: " ").map(String.init)
        if words.count > 6 || !Set(words).isDisjoint(with: ["which", "that", "if", "when", "because", "then", "before", "after"]) || ["new", "current", "old", "next", "last", "other", "this", "same"].contains(name) { return false }
        return !zip(words, words.dropFirst()).contains { $0 == "and" && WakeWord.isCommon($1) } // "… and open Mail"
    }

    /// The name as it was typed: "iOS work", not "ios work".
    private static func written(_ name: String, in text: String) -> String {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init), count = name.split(separator: " ").count
        for i in words.indices.reversed() {
            for end in i + 1...min(words.count, i + count) where WakeWord.words(words[i..<end].joined(separator: " ")) == name {
                return Memory.clean(words[i..<end].joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: "\"“”'‘’.,!?:;"))).capitalizedFirst
            }
        }
        return name.capitalizedFirst
    }

    // MARK: Answering

    static func reply(to text: String) -> Reply? {
        guard let wish = wish(in: text) else { return nil }
        let items = all()
        func one(_ id: String) -> Chronos.Item { items.first { $0.id == id } ?? Chronos.Item(kind: .workspace, name: "") }
        switch wish {
        case .show: return .show
        case .list: return .say(items.isEmpty ? "You have no workspaces yet. Say “save this as my podcast setup”, and I keep which apps are open." : "You have \(items.count == 1 ? "one workspace" : "\(items.count) workspaces"): \(list(items.map(\.name))).")
        case .save("") where !PrivateSession.isOn: return .say("What is it for? Say “save this as my podcast setup”, for example.")
        case .save(let name): return save(name, open(), heard: text)
        case .rename(let id, let name): return .say(rename(one(id), to: name, heard: text) ?? "It's called “\(name)” now.")
        case .add(let folder, let id):
            let (path, problem) = folderAt(folder)
            return .say(path.map { add($0, to: one(id), heard: text) ?? "“\(one(id).name)” opens the folder “\(($0 as NSString).lastPathComponent)” now, too." } ?? problem)
        case .drop(let folder, let id):
            let name = WakeWord.words((folder as NSString).lastPathComponent)
            guard let path = content(one(id))?.folders?.first(where: { WakeWord.words(($0 as NSString).lastPathComponent) == name }) else { return .say("“\(one(id).name)” has no folder “\(folder)”.") }
            return .say(drop(path, from: one(id), heard: text) ?? "“\(one(id).name)” no longer opens “\((path as NSString).lastPathComponent)”.")
        case .project(let name, let id):
            guard !name.isEmpty else { return .say(put(one(id), in: "", heard: text) ?? "“\(one(id).name)” belongs to no project now.") }
            guard let note = project(name) else { return .say("I have no project called “\(name)” in my memory. Add it there first.") }
            if note.isPrivate { return .say("That project is a private note, and a workspace isn't encrypted, so I don't write its name there.") }
            return .say(put(one(id), in: note.name, heard: text) ?? "“\(one(id).name)” belongs to “\(note.name)” now. Say “open the \(note.name) project”.")
        case .openProject(let name):
            let names = all(ofProject: name).map(\.name)
            if names.isEmpty { return .say("No workspace belongs to that project yet. You have \(list(items.map(\.name))). Say “put my \(items[0].name) setup in the \(name) project”.") }
            return .say("\(names.count) workspaces belong to it: \(list(names)). Which one? Say “open my \(names[0]) setup”.")
        case .back(let id): return .say(goBack(one(id), heard: text) ?? "“\(one(id).name)” is as it was before.")
        case .delete(let id):
            let item = one(id)
            return .ask("delete the workspace “\(item.name)”", detail: words(item)) { isAllowed in
                guard isAllowed else { return nil }
                return remove(item, heard: text) ? "“\(item.name)” is gone." : nil
            }
        }
    }

    static func save(_ name: String, _ apps: [App], heard: String) -> Reply {
        if PrivateSession.isOn { return .say("This is a private session, so I can't keep that.") }
        if apps.isEmpty { return .say("No other app is open that I could keep.") }
        let names = "opens \(list(apps.map(\.name)))"
        let note = Places.isAllowed || !apps.contains { $0.places?.isEmpty == false } ? "" : " " + Places.need
        guard let old = find(name, among: all()) else {
            if let problem = problem(with: name) ?? keep(.init(kind: .workspace, name: name), Content(apps: apps)) { return .say(problem) }
            Activity.add(heard, "Saved a workspace", name, level: .files)
            return .say("Saved. “\(name)” \(names). Say “open my \(name) setup” when you need it.\(note)")
        }
        return .ask("replace the workspace “\(old.name)”", detail: "Now it \(words(old))\nThen it \(names)\nYou can go back to the version before once.") { isAllowed in
            guard isAllowed else { Activity.add(heard, "Held back: replacing a workspace", old.name, isHeld: true, level: .files); return nil }
            guard let old = all().first(where: { $0.id == old.id }) else { return "“\(old.name)” isn't there any more." }
            var new = content(old) ?? Content(apps: [])
            (new.before, new.apps) = (new.apps, apps)
            if let problem = keep(old, new) { return problem }
            Activity.add(heard, "Replaced a workspace", old.name, level: .files)
            return "Saved. “\(old.name)” \(names) now.\(note)"
        }
    }

    /// Why it can't have this name, or nil. The words that open it must be free.
    static func problem(with name: String) -> String? {
        if WakeWord.words(name).isEmpty { return "It needs a name." }
        if name.count > 60 { return "That name is too long." }
        if find(name, among: all()) != nil { return "You have a workspace called “\(name)” already." }
        for phrase in ["open my \(name) setup", "\(name) setup"] where Teach.isTaken(WakeWord.words(phrase)) || Teach.wish(in: phrase) != nil { return "“\(phrase.capitalizedFirst)” already means something else. Pick another name." }
        return nil
    }
    static func rename(_ item: Chronos.Item, to name: String, heard: String) -> String? {
        var item = item
        let isSame = find(name, among: [item]) != nil // only written differently
        guard let content = content(item) else { return unreadable }
        if let problem = isSame ? nil : problem(with: name) { return problem }
        let old = item.name
        item.name = name
        if let problem = keep(item, content) { return problem }
        Activity.add(heard, "Renamed a workspace", "\(old) → \(name)", level: .files)
        return nil
    }
    private static func change(_ item: Chronos.Item, _ what: String, _ detail: String, heard: String, _ work: (inout Content) -> Void) -> String? {
        guard var content = content(item) else { return unreadable }
        work(&content)
        if let problem = keep(item, content) { return problem }
        Activity.add(heard, what, detail, level: .files)
        return nil
    }
    static func add(_ folder: String, to item: Chronos.Item, heard: String) -> String? {
        let now = content(item)?.folders ?? []
        if now.contains(folder) { return "“\(item.name)” opens that folder already." }
        if now.count >= 10 { return "Ten folders are the most for one workspace." }
        return change(item, "Added a folder to a workspace", "\(folder) → \(item.name)", heard: heard) { $0.folders = now + [folder] }
    }
    static func drop(_ folder: String, from item: Chronos.Item, heard: String) -> String? {
        change(item, "Took a folder out of a workspace", "\(folder) ← \(item.name)", heard: heard) { $0.folders?.removeAll { $0 == folder } }
    }
    static func put(_ item: Chronos.Item, in project: String, heard: String) -> String? {
        var item = item
        item.project = project
        return change(item, project.isEmpty ? "Took a workspace out of its project" : "Put a workspace in a project", project.isEmpty ? item.name : "\(item.name) → \(project)", heard: heard) { _ in }
    }

    /// The two change places, so this can be taken back as well.
    static func goBack(_ item: Chronos.Item, heard: String) -> String? {
        guard var content = content(item) else { return unreadable }
        guard let before = content.before else { return "I have no earlier version of “\(item.name)”." }
        (content.apps, content.before) = (before, content.apps)
        if let problem = keep(item, content) { return problem }
        Activity.add(heard, "Went back to the version before of a workspace", item.name, level: .files)
        return nil
    }
    static func remove(_ item: Chronos.Item, heard: String) -> Bool {
        guard delete(item) else { return false }
        Activity.add(heard, "Deleted a workspace", item.name, level: .files)
        return true
    }

    private static let unreadable = "I can't read that workspace. It may come from a newer version of me."
    static func words(_ item: Chronos.Item) -> String {
        guard let content = content(item) else { return unreadable }
        let apps = content.apps.filter { !isExcluded($0) }.map(\.name)
        let folders = (content.folders ?? []).map { "the folder “\(($0 as NSString).lastPathComponent)”" }
        return (apps.isEmpty && folders.isEmpty ? "opens nothing any more" : "opens \(list(apps + folders))") + (item.project.isEmpty ? "" : ", for the project “\(item.project)”")
    }
    static func list(_ names: [String]) -> String { (names.count > 9 ? Array(names.prefix(8)) + ["\(names.count - 8) more"] : names).formatted(.list(type: .and).locale(Locale(identifier: "en"))) }

    // MARK: Folders

    /// Where a folder is that was named, or why it can't be used. Whether it is there is only looked up where skills may move files, too.
    static func folderAt(_ name: String, isThere: (String) -> Bool = isThere) -> (path: String?, problem: String) {
        if name.isEmpty { return (nil, "Which folder? Tell me its path, such as ~/Projects/podcast, or choose it in the Skills window.") }
        let places = (isPath(name) ? [name] : ["~/", "~/Documents/", "~/Desktop/"].map { $0 + name }).map(Guard.full).filter(Guard.isOrdinary)
        if places.isEmpty { return (nil, "I leave settings, hidden files and private places alone, so I can't open that folder.") }
        return (places.first(where: isThere), "I can't find a folder “\(name)”. Tell me its whole path, such as ~/Projects/podcast.")
    }
    /// An app is a folder as well, and would start.
    private static func isThere(_ path: String) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && isFolder.boolValue && !NSWorkspace.shared.isFilePackage(atPath: path)
    }
    /// Looked at again: what is there now may be a link to somewhere else.
    static func usable(_ folders: [String], isThere: (String) -> Bool = isThere) -> (found: [String], gone: [String]) {
        var found: [String] = [], gone: [String] = []
        for folder in folders {
            let full = Guard.full(folder)
            if Guard.isOrdinary(full), isThere(full) { found.append(full) } else { gone.append((folder as NSString).lastPathComponent) }
        }
        return (found, gone)
    }

    // MARK: The apps

    /// Only what was installed as an app, not something from a download or a helper inside another app.
    static func isOrdinary(_ url: URL) -> Bool {
        let path = url.resolvingSymlinksInPath().path
        let folders = ["/Applications/", "/System/Applications/", "/System/Volumes/Preboot/Cryptexes/App/System/Applications/", "/System/Cryptexes/App/System/Applications/", FileManager.default.homeDirectoryForCurrentUser.path + "/Applications/"]
        return path == finder.path || path.hasSuffix(".app") && !path.contains(".app/") && folders.contains { path.hasPrefix($0) }
    }
    private static let finder = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
    static func isExcluded(_ app: App) -> Bool { Excluded.name(ofApp: app.name, id: app.id) != nil || app.id == Bundle.main.bundleIdentifier }

    /// What is open now, the front one first.
    static func open() -> [App] {
        let windows = Places.now()
        func depth(_ one: NSRunningApplication) -> Int { windows.firstIndex { $0.pid == one.processIdentifier } ?? windows.count }
        return NSWorkspace.shared.runningApplications.sorted { depth($0) < depth($1) }.compactMap { one in
            guard one.activationPolicy == .regular, one != .current, let id = one.bundleIdentifier, let url = one.bundleURL, isOrdinary(url), url.path != finder.path || depth(one) < windows.count else { return nil } // the Finder always runs
            let app = App(id: id, name: one.localizedName ?? url.deletingPathExtension().lastPathComponent, places: depth(one) < windows.count ? windows[depth(one)].places : nil)
            return isExcluded(app) ? nil : app
        }
    }

    /// What can be opened, what can't be found, and whether some are left out because they are excluded.
    static func sorted(_ apps: [App], place: (App) -> URL? = place, isExcluded: (App) -> Bool = isExcluded) -> (found: [(app: App, url: URL)], gone: [String], hasExcluded: Bool) {
        let wanted = apps.filter { !isExcluded($0) }
        var found: [(app: App, url: URL)] = [], gone: [String] = []
        for app in wanted { if let url = place(app), isOrdinary(url) { found.append((app, url)) } else { gone.append(app.name) } }
        return (found, gone, wanted.count < apps.count)
    }
    private static func place(_ app: App) -> URL? { NSWorkspace.shared.urlsForApplications(withBundleIdentifier: app.id).first(where: isOrdinary) }

    private static var hasToldNeed = false // once is enough
    /// Opens all of it, the first app in front.
    static func start(_ item: Chronos.Item) -> Quick.Outcome {
        guard let content = content(item) else { return .init(caption: unreadable, isSpoken: true) }
        var (found, gone, hasExcluded) = sorted(content.apps), folders: [String] = []
        if let named = content.folders, !named.isEmpty {
            if isExcluded(App(id: "com.apple.finder", name: "Finder")) { hasExcluded = true } else {
                let (there, lost) = usable(named)
                (folders, gone) = (there, gone + lost)
            }
        }
        let before = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        Places.begin()
        if !folders.isEmpty {
            let how = NSWorkspace.OpenConfiguration()
            how.activates = found.isEmpty
            NSWorkspace.shared.open(folders.map { URL(fileURLWithPath: $0, isDirectory: true) }, withApplicationAt: finder, configuration: how) { _, error in if error != nil { DispatchQueue.main.async { tell("I couldn't open the folders.") } } }
        }
        for (i, one) in found.enumerated().reversed() {
            let how = NSWorkspace.OpenConfiguration()
            how.activates = i == 0
            NSWorkspace.shared.openApplication(at: one.url, configuration: how) { running, error in
                if let running, let places = one.app.places { DispatchQueue.main.async { Places.put(places, of: running.processIdentifier, isNew: !before.contains(one.app.id)) } }
                guard let error else { return }
                Diagnostics.add("an app did not open", "Opening an app: \(error.localizedDescription)")
                DispatchQueue.main.async { tell("I couldn't open \(one.app.name).") }
            }
        }
        var outcome = outcome(item.name, isAny: !found.isEmpty || !folders.isEmpty, gone, hasExcluded: hasExcluded)
        if !Places.isAllowed, !hasToldNeed, found.contains(where: { $0.app.places?.isEmpty == false }) {
            hasToldNeed = true
            outcome = .init(caption: outcome.caption + (outcome.isSpoken ? " " : ". ") + Places.need, isSpoken: true)
        }
        return outcome
    }
    static func outcome(_ name: String, isAny: Bool, _ gone: [String], hasExcluded: Bool) -> Quick.Outcome {
        let missing = gone.isEmpty ? "" : "I can't find \(list(gone)) any more"
        if !isAny { return .init(caption: missing.isEmpty ? hasExcluded ? "Everything in “\(name)” is on your list of excluded apps." : "There is nothing in “\(name)”." : missing + ", so “\(name)” has nothing to open.", isSpoken: true) }
        return missing.isEmpty ? .init(caption: "Opening “\(name)”") : .init(caption: "Opening “\(name)”. \(missing).", isSpoken: true)
    }
}

/// No app is opened, and nothing of the user's is saved.
func workspaceCheck(_ file: String) throws {
    guard let cases = (try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: file))) as? [String: Any])?["workspaces"] as? [String: Any] else { preconditionFailure("tests/chronos.json") }
    let was = Activity.isChecking
    Activity.isChecking = true
    defer { Activity.isChecking = was }
    try withEmptyChronos { _ in
        let app = { (name: String) in Workspaces.App(id: "check." + name.lowercased(), name: name) }
        var ids: [String: String] = [:]
        let real = Workspaces.projects
        defer { Workspaces.projects = real }
        Workspaces.projects = { [Note(name: "Radio hour", also: ["the show"], kind: .project), Note(name: "Garden", kind: .project), Note(name: "Surprise", kind: .project, isPrivate: true)] }
        for name in cases["names"] as? [String] ?? [] {
            let item = Chronos.Item(kind: .workspace, name: name, project: (cases["projects"] as? [String: String])?[name] ?? "")
            ids[item.id] = name
            precondition(Workspaces.keep(item, .init(apps: [app("Notes")])) == nil)
        }
        func told(_ text: String) -> [String] {
            if let commands = Quick.all(in: text) { return commands.map { if case .workspace(let item) = $0 { "open " + item.name } else { "other" } } }
            switch Workspaces.wish(in: text) {
            case nil: return []
            case .save(let name): return ["save", name]
            case .rename(let id, let name): return ["rename", ids[id]!, name]
            case .delete(let id): return ["delete", ids[id]!]
            case .back(let id): return ["back", ids[id]!]
            case .add(let folder, let id): return ["add", folder, ids[id]!]
            case .drop(let folder, let id): return ["drop", folder, ids[id]!]
            case .project(let name, let id): return ["project", name, ids[id]!]
            case .openProject(let name): return ["open project", name]
            case .list: return ["list"]
            case .show: return ["show"]
            }
        }
        for one in cases["said"] as? [[String]] ?? [] { precondition(told(one[0]) == Array(one.dropFirst()), "\(one[0]): \(told(one[0]))") }
        for text in cases["none"] as? [String] ?? [] { precondition(told(text).isEmpty && !Forge.knows(text), "\(text): \(told(text))") }
        precondition(Forge.knows("open my podcast setup") && Teach.problem(with: "open my podcast setup") != nil && Teach.problem(with: "save this as my studio setup") != nil)

        // Saving, replacing after an OK, and going back once.
        func said(_ reply: Workspaces.Reply?) -> String { if case .say(let words)? = reply { words } else { "" } }
        precondition(said(Workspaces.save("Studio", [app("Notes"), app("Mail")], heard: "")).contains("opens Notes and Mail") && said(Workspaces.save("Empty", [], heard: "")).hasPrefix("No other app"))
        func now() -> Workspaces.Content { Workspaces.content(Workspaces.find("studio", among: Workspaces.all())!)! }
        guard case .ask(_, let detail, let then) = Workspaces.save("studio", [app("Safari")], heard: "") else { preconditionFailure("it was replaced without asking") }
        precondition(detail.contains("Notes and Mail") && then(false) == nil && now().apps.count == 2)
        precondition(then(true)!.contains("Safari") && now().apps == [app("Safari")] && now().before?.count == 2)
        guard case .say = Workspaces.reply(to: "go back to the old studio setup") else { preconditionFailure() }
        precondition(now().apps.count == 2 && now().before == [app("Safari")])
        // Projects of the memory, and folders.
        precondition(said(Workspaces.reply(to: "put my podcast setup in the show project")).contains("“Radio hour”") && Workspaces.find("podcast", among: Workspaces.all())!.project == "Radio hour")
        precondition(said(Workspaces.reply(to: "put my podcast setup in the surprise project")).contains("private") && said(Workspaces.reply(to: "put my podcast setup in the moon project")).contains("no project") && said(Workspaces.reply(to: "open the garden project")).contains("No workspace belongs"))
        let there: (String) -> Bool = { $0.hasSuffix("/Documents/Podcast") || $0.contains("Library") || $0.contains(".ssh") }
        let podcast = Guard.full("~/Documents/Podcast")
        precondition(Workspaces.folderAt("Podcast", isThere: there).path == podcast && Workspaces.folderAt("~/Documents/Podcast", isThere: there).path == podcast && Workspaces.folderAt("Nothing", isThere: there).path == nil)
        for bad in ["~/Library/Mail", "~/.ssh", "/etc", "~/Documents/../Library/Mail", "~/", "/", "Library/Mail"] { precondition(Workspaces.folderAt(bad, isThere: there).path == nil, bad) }
        precondition(Workspaces.usable([podcast, Guard.full("~/Library/Mail")], isThere: there) == ([podcast], ["Mail"]) && Workspaces.usable([podcast]) { _ in false }.gone == ["Podcast"])
        let studio = { Workspaces.find("studio", among: Workspaces.all())! }
        precondition(Workspaces.add(podcast, to: studio(), heard: "") == nil && Workspaces.add(podcast, to: studio(), heard: "") != nil && now().folders == [podcast] && Workspaces.words(studio()).contains("the folder “Podcast”"))
        precondition(said(Workspaces.reply(to: "remove the podcast folder from my studio setup")).contains("no longer") && now().folders == [])
        precondition(said(Workspaces.reply(to: "rename my studio setup to podcast")).contains("already") && said(Workspaces.reply(to: "rename my studio setup to Radio")).contains("“Radio”") && Workspaces.find("radio", among: Workspaces.all()) != nil)
        guard case .ask(_, _, let gone) = Workspaces.reply(to: "delete my radio setup") else { preconditionFailure("it was deleted without asking") }
        precondition(gone(false) == nil && Workspaces.find("radio", among: Workspaces.all()) != nil && gone(true) != nil && Workspaces.find("radio", among: Workspaces.all()) == nil)
        PrivateSession.isOn = true
        precondition(said(Workspaces.save("Secret", [app("Notes")], heard: "")).contains("private") && Workspaces.find("secret", among: Workspaces.all()) == nil)
        PrivateSession.isOn = false

        // What may be opened.
        for (path, isFine) in [("/Applications/A.app", true), ("/System/Applications/Notes.app", true), ("/Applications/A.app/Contents/B.app", false), ("/Applications/../tmp/A.app", false), ("/Volumes/A/A.app", false), ("/tmp/A.app", false), ("/Applications/a.sh", false)] {
            precondition(Workspaces.isOrdinary(URL(fileURLWithPath: path)) == isFine, path)
        }
        precondition(Workspaces.open().allSatisfy { !Workspaces.isExcluded($0) })
        let (found, missing, _) = Workspaces.sorted([app("A"), app("B"), app("C")]) { $0.name == "A" ? URL(fileURLWithPath: "/Applications/A.app") : $0.name == "B" ? URL(fileURLWithPath: "/tmp/B.app") : nil }
        precondition(found.map(\.app.name) == ["A"] && missing == ["B", "C"] && Workspaces.outcome("X", isAny: true, missing, hasExcluded: false).caption == "Opening “X”. I can't find B and C any more.")
        precondition(!Workspaces.outcome("X", isAny: true, [], hasExcluded: true).isSpoken && Workspaces.outcome("X", isAny: false, [], hasExcluded: true).caption.contains("excluded"))
        let left = Workspaces.sorted([app("A"), app("B")], place: { _ in URL(fileURLWithPath: "/Applications/A.app") }, isExcluded: { $0.name == "A" })
        precondition(left.found.map(\.app.name) == ["B"] && left.hasExcluded && left.gone.isEmpty)
    }
}
