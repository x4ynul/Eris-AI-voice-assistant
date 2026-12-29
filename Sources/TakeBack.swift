import Foundation

/// Everything that one request, or one run of a skill, has changed and that can be taken back.
struct Whole {
    let group: UUID, heard: String
    let changes: [Act] // the last one first
    let stays: String // what can't be taken back, such as "2 commands", or nothing

    init?(_ group: UUID, in acts: [Act] = Activity.all) {
        let mine = acts.filter { $0.group == group }
        guard let first = mine.first(where: { $0.heard != "Something private" }) ?? mine.first else { return nil }
        (self.group, heard, changes, stays) = (group, first.heard, mine.reversed().filter(Activity.canUndo), Self.stays(mine))
    }

    // MARK: Understanding

    static func isMeant(by text: String) -> Bool {
        let said = WakeWord.remainder(of: text).replacing(#/^((please|hey|ok|okay|now) )+|( (please|now|again))+$/#, with: "").replacing(#/^(can|could|would|will) you (please )?/#, with: "")
        let request = "(?:(?:that|this|the|my|your)(?: (?:last|latest|previous|whole|entire))?|last) (?:request|task|command|skill|run|job)"
        let all = "(?:(?:all|everything) (?:of |from |in )?(?:that|this|it|\(request))|everything|everything (?:that )?(?:you|you ve|you have) (?:just )?(?:did|done|changed)(?: (?:just now|there|for \(request)))?|all (?:of )?(?:(?:the|those|these|your) )?(?:last )?changes(?: (?:you (?:just )?made|from \(request)))?|the (?:whole|entire) (?:thing|request|task)|all (?:that )?you (?:just )?(?:did|changed))"
        let short = "(?:the|your|my|that) (?:last|latest|previous|whole|entire) (?:request|task)|what you(?: ve| have)? (?:just )?(?:did|done|changed)"
        return (try? Regex("(?:undo|revert|reverse|take back|roll back) (?:\(all)|\(short))|(?:take|roll) \(all) back|(?:take|put) (?:it all|everything|all of it) back").wholeMatch(in: said)) != nil
    }

    /// The newest one that changed something which can still be taken back.
    static func latest(in acts: [Act] = Activity.all) -> Whole? { acts.last { $0.group != nil && Activity.canUndo($0) }?.group.flatMap { Whole($0, in: acts) } }
    /// Why there is nothing to do.
    static func nothing(in acts: [Act] = Activity.all) -> String {
        let stays = acts.last { $0.group != nil }?.group.flatMap { Whole($0, in: acts)?.stays } ?? ""
        return "There is no file or note that I could put back." + (stays.isEmpty ? "" : " The last request also did this, which I can't take back: \(stays).")
    }
    /// The groups with more than one change, and the newest line of each: that is where the button goes.
    static func groups(in newestFirst: [Act]) -> [UUID: UUID] {
        var counts: [UUID: Int] = [:], first: [UUID: UUID] = [:]
        for act in newestFirst {
            guard let group = act.group else { continue }
            if first[group] == nil { first[group] = act.id }
            if Activity.canUndo(act) { counts[group, default: 0] += 1 }
        }
        return first.filter { counts[$0.key] ?? 0 > 1 }
    }

    // MARK: Saying what will happen

    /// "2 commands and 1 everyday command": they were done, and what they sent or opened can't come back.
    private static func stays(_ acts: [Act]) -> String {
        var gone = acts.filter { $0.what.hasPrefix("Undone: ") }.map { $0.what.dropFirst(8).capitalized + $0.detail } // those are back already
        var counts: [(one: String, more: String, count: Int)] = [("command", "commands", 0), ("everyday command", "everyday commands", 0), ("other action", "other actions", 0), ("change I kept no copy for", "changes I kept no copy for", 0)]
        for act in acts where !act.isHeld && !Activity.canUndo(act) && (act.look == nil || act.look != act.was) { // else nothing was written
            if act.what.hasPrefix("Ran a command") { counts[0].count += 1 }
            else if act.what == "Did it without the AI" { counts[1].count += 1 }
            else if act.what.hasPrefix("mcp__") || act.what.hasPrefix("Used a connection") { counts[2].count += 1 }
            else if ["Wrote a file", "Changed a file", "Moved a file", "Copied a file", "Remembered something", "Forgot something"].contains(where: act.what.hasPrefix) {
                if let i = gone.firstIndex(of: act.what.capitalized + act.detail) { gone.remove(at: i) } else { counts[3].count += 1 }
            }
        }
        return counts.filter { $0.count > 0 }.map { "\($0.count) \($0.count == 1 ? $0.one : $0.more)" }.formatted(.list(type: .and).locale(Locale(identifier: "en_GB")))
    }

    /// One change that was just made is taken back at once. Anything else is shown first.
    func needsOK(in acts: [Act] = Activity.all, now: Date = Date()) -> Bool {
        changes.count > 1 || acts.last { $0.group != nil }?.group != group || now.timeIntervalSince(changes.first?.time ?? .distantPast) > 3600
    }
    private var count: String { changes.count == 1 ? "1 change" : "\(changes.count) changes" }
    var concern: String { "take back \(count)" }
    var question: String { "Undo \(count) from “\(heard.prefix(60))”?" }
    var detail: String {
        let lines = changes.prefix(12).map { "\($0.what.split(separator: ",")[0]): \(Self.name($0))" } + (changes.count > 12 ? ["and \(changes.count - 12) more"] : [])
        return "From “\(heard.prefix(100))”:\n" + lines.joined(separator: "\n") + (stays.isEmpty ? "" : "\nThis can't be taken back: \(stays).")
    }
    private static func name(_ act: Act) -> String {
        ["Moved a file", "Copied a file", "Wrote a file", "Changed a file"].contains(where: act.what.hasPrefix) ? ((Activity.way(back: act)?.path ?? act.detail) as NSString).lastPathComponent : act.detail
    }

    // MARK: Doing it

    /// The last change first. What can't be taken back is named, and the rest goes on.
    func takeBack() -> String {
        var back = 0, failed: [String] = []
        for act in changes {
            let name = Self.name(act)
            if let problem = Activity.takeBack(act) { failed.append("\(name): \(problem.split(separator: ", because ").dropFirst().first ?? "that didn't work")") } else { back += 1 }
        }
        let start = failed.isEmpty ? changes.count == 1 ? "I took back the change to \(changes.first.map(Self.name) ?? "it")." : "I took back all \(count)."
            : "I took back \(back) of \(count). These stay as they are. " + failed.joined(separator: "; ") + "."
        return start + (stays.isEmpty ? "" : " What can't be taken back: \(stays).")
    }
}

/// The same sentences hold both systems to the same understanding.
func takeBackCheck(_ file: String) throws {
    guard let cases = try (JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: file))) as? [String: Any])?["undo"] as? [String: [String]], let yes = cases["yes"], let no = cases["no"] else { preconditionFailure("\(file) can't be read") }
    for text in yes { precondition(Whole.isMeant(by: text) && Teach.isTaken(WakeWord.words(text)), text) }
    for text in no { precondition(!Whole.isMeant(by: text), text) }

    let place = FileManager.default.temporaryDirectory.appending(path: "eris-whole-\(UUID().uuidString)").resolvingSymlinksInPath(), before = Activity.undoFolder, files = FileManager.default
    try files.createDirectory(at: place, withIntermediateDirectories: true)
    (Activity.undoFolder, Activity.isChecking) = (place.appending(path: "undo"), true)
    defer {
        Activity.endPrivate()
        (Activity.undoFolder, Activity.isChecking) = (before, false)
        try? files.removeItem(at: place)
    }
    func path(_ name: String) -> String { place.appending(path: name).path }
    func text(_ name: String) -> String? { files.contents(atPath: path(name)).map { String(decoding: $0, as: UTF8.self) } }
    func write(_ name: String, _ text: String) { try! Data(text.utf8).write(to: place.appending(path: name)) }
    /// As with an AI: allowed first, written then, and noted at its next sign of life.
    func edit(_ name: String, _ new: String, _ group: UUID, _ heard: String = "tidy up") {
        Activity.add(heard, text(name) == nil ? "Wrote a file" : "Changed a file", path(name), group: group, undo: Undo(files: [.init(path: path(name), old: files.contents(atPath: path(name)))]))
        write(name, new)
        Activity.noteLooks()
    }
    let one = UUID(), two = UUID()
    write("a", "a0"); write("b", "b0"); write("c", "c0"); write("m", "m0")
    edit("a", "a1", one); edit("a", "a2 longer", one); edit("b", "b1", one); edit("new", "n1", one)
    Activity.add("tidy up", "Ran a command", "ls", group: one)
    edit("c", "c1", two) // the same words, but another request
    precondition(Whole.latest()?.group == two && Whole.latest()?.needsOK() == false && Whole.groups(in: Activity.all.reversed()).keys.contains(one) && !Whole.groups(in: Activity.all.reversed()).keys.contains(two))
    let moved = Files.back([path("m"), path("m2")], isCopy: false) // nothing is there to go back
    precondition(!moved)
    try files.moveItem(atPath: path("m"), toPath: path("m2"))
    Activity.add("tidy up", "Moved a file", "m → m2", group: one, undo: Undo(files: [], moved: .init(from: path("m"), to: path("m2"), isCopy: false)))
    write("b", "newer work of the user")
    let whole = Whole(one)!
    precondition(whole.changes.count == 5 && whole.stays == "1 command" && whole.needsOK() && whole.detail.contains("This can't be taken back: 1 command"), whole.detail)
    let said = whole.takeBack()
    precondition(said.hasPrefix("I took back 4 of 5 changes.") && said.contains("b: it has changed since"), said)
    precondition(text("a") == "a0" && text("b") == "newer work of the user" && text("c") == "c1" && text("new") == nil && text("m") == "m0" && text("m2") == nil)
    // What failed can be tried again, and what is back is not counted as lost.
    precondition(Whole(one)?.changes.count == 1 && Whole(one)?.stays == "1 command", "\(Whole(one)!)")
    // An earlier change on its own, though Eris has changed the file again: nothing of the user's is lost.
    edit("c", "c2", two)
    precondition(Activity.takeBack(Activity.all.first { $0.group == two }!) == nil && text("c") == "c0")
    // What the user wrote between two changes of Eris stays, whichever is taken back.
    let three = UUID(), four = UUID()
    write("t", "orig"); edit("t", "e1", three); write("t", "work of the user"); edit("t", "e2 longer", three)
    let kept = Whole(three)!.takeBack()
    precondition(kept.hasPrefix("I took back 1 of 2") && text("t") == "work of the user", kept)
    write("t", "orig"); edit("t", "e1", three); write("t", "work of the user"); edit("t", "e2 longer", four)
    precondition(Activity.takeBack(Activity.all.last { $0.group == three && Activity.canUndo($0) }!) == Undo.changed && text("t") == "e2 longer")
    // A change that failed leaves nothing to take back, whatever the user does to the file then.
    Activity.add("x", "Changed a file", path("t"), group: four, undo: Undo(files: [.init(path: path("t"), old: Data("e2 longer".utf8))], use: "u1"))
    Activity.noteLooks(of: four, after: ["u0"])
    precondition(Activity.canUndo(Activity.all.last!))
    Activity.noteLooks(of: four, after: ["u1"])
    write("t", "work of the user")
    precondition(!Activity.canUndo(Activity.all.last!) && Provider.claude.parse(Data(#"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"u1","is_error":true}]}}"#.utf8)) == [.finished(["u1"])])
    // A new file that was there at once, and that the user has worked on.
    write("version", "v1")
    Activity.add("x", "Wrote a file", path("version"), group: four, undo: Undo(files: [.init(path: path("version"), old: nil)]), isDone: true)
    write("version", "v1 and more")
    precondition(Activity.takeBack(Activity.all.last!) == Undo.changed && text("version") == "v1 and more")
    // A copy that the user went on with stays.
    try files.copyItem(atPath: path("a"), toPath: path("a copy"))
    Activity.add("x", "Copied a file", "a", group: UUID(), undo: Undo(files: [], moved: .init(from: path("a"), to: path("a copy"), isCopy: true)))
    write("a copy", "more")
    precondition(Activity.takeBack(Activity.all.last!) == Undo.changed && text("a copy") == "more")
    // Without a note of how it looked, the time decides.
    var old = Act(heard: "x", what: "Changed a file", detail: "")
    old.time = Date() - 3600
    precondition((try? JSONDecoder().decode(Act.self, from: Data(#"{"id":"\#(UUID().uuidString)","time":0,"heard":"x","what":"y","detail":"","isHeld":false}"#.utf8)))?.group == nil)
    for i in 1...3 { edit("many\(i)", "x", two) }
    precondition(Whole(two)!.takeBack().contains("I took back all") && text("many1") == nil)
}
