import AppKit

/// Carries out skills, one step after the other or a few at the same time.
///
/// Before a step does something, that is written down. So after a crash or a restart it is known what is done, what never began, and
/// what may or may not have happened: only that is asked about, and nothing is done twice.
final class Worker {
    struct Mark: Codable, Equatable {
        enum State: String, Codable { case waiting, running, done, skipped, failed }
        var state = State.waiting, tries = 0
        var items: [String]?, at = 0 // of a step that is done for each of several things
        var did: [Int] = [] // which of them, without those left out
        var output = "", moved: [[String]] = [] // from and to
        var isUntouched = false // it runs, but has only looked things up so far
    }

    final class Run {
        struct Paper: Codable { let id: String, skill: String, approved: Bool, values: [String: String], marks: [Mark], started: Date, reason: String, parent: String?, place: Int, depth: Int, isUndoing: Bool }
        let id: String, skill: Skill, job: Job, reason: String, started: Date, depth: Int
        var values: [String: String], marks: [Mark]
        var isApproved = true // false for a plan that the user agreed to, but whose steps cover nothing
        var parent: String?, place = 0 // the run that uses this one, and its step
        var isOver = false, isUndoing = false, hasSpoken = false, isResumed = false
        var isByItself: Bool { job.isByItself } // started by its schedule or an event, and not by the user a moment ago
        fileprivate var working: [Int: UUID] = [:] // the try that counts; an answer to another one is late
        fileprivate var process: [Int: Process] = [:], child: [Int: Job] = [:]
        fileprivate var actions = 0, isClearing = false, isWaiting = false
        fileprivate var done: ((Bool, String) -> Void)?

        init(_ skill: Skill, values: [String: String], reason: String, depth: Int = 0) {
            (id, self.skill, self.values, self.reason, self.depth, started) = (UUID().uuidString, skill, values, reason, depth, Date())
            marks = skill.steps.map { _ in Mark() }
            job = Job(prompt: skill.name, isDeep: false)
            job.isByItself = [skill.schedule?.words, skill.event?.words].contains { $0?.capitalizedFirst == reason }
            job.group = UUID(uuidString: id) ?? job.id // the same after a restart
        }
        init?(_ body: String) {
            let decoder = JSONDecoder()
            guard let paper = try? decoder.decode(Paper.self, from: Data(body.utf8)), let skill = try? Skill(Data(paper.skill.utf8), isKept: true), skill.steps.count == paper.marks.count else { return nil }
            (id, self.skill, values, marks, reason, started, depth) = (paper.id, skill, paper.values, paper.marks, paper.reason, paper.started, paper.depth)
            (parent, place, isUndoing, isApproved, isResumed) = (paper.parent, paper.place, paper.isUndoing, paper.approved, true)
            job = Job(prompt: skill.name, isDeep: false)
            job.isByItself = true
            job.group = UUID(uuidString: id) ?? job.id // the same after a restart
        }
        var body: String {
            let paper = Paper(id: id, skill: skill.body, approved: isApproved, values: values, marks: marks, started: started, reason: reason, parent: parent, place: place, depth: depth, isUndoing: isUndoing)
            return (try? JSONEncoder().encode(paper)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        }
    }

    private let brain: Brain, timers: Timers
    private(set) var runs: [Run] = []
    /// What the app does with news: say it, or only show that it is done.
    var say: (String, Run) -> Void = { _, _ in }
    var finished: (Run, String?) -> Void = { _, _ in } // and what went wrong
    var onEnd: (Run, Bool) -> Void = { _, _ in } // also of one that belongs to another, and whether the user stopped it
    var setSilent: (Bool) -> Void = { _ in }
    var isQuitting = false // then what is ended now was only interrupted

    init(_ brain: Brain, _ timers: Timers) { (self.brain, self.timers) = (brain, timers) }

    // MARK: Starting

    /// Nil if it began, or why not.
    @discardableResult
    func start(_ skill: Skill, values: [String: String] = [:], reason: String, isApproved: Bool = true, parent: Run? = nil, place: Int = 0, done: ((Bool, String) -> Void)? = nil) -> String? {
        let depth = parent.map { $0.depth + 1 } ?? 0
        guard depth < Skill.deepest else { return "Too many skills use each other." }
        guard runs.count < 10 else { return "Ten skills are at work already. Let one finish first." }
        if let missing = skill.inputs.first(where: { values[$0.name] == nil && $0.value == nil }) { return "I don't know the \(missing.name) for it." }
        let run = Run(skill, values: Dictionary(skill.inputs.compactMap { input in input.value.map { (input.name, $0) } }) { $1 }.merging(values) { $1 }, reason: reason, depth: depth)
        if let parent { run.job.isByItself = parent.isByItself }
        (run.isApproved, run.parent, run.place, run.done) = (isApproved, parent?.id, place, done)
        if let parent { run.job.inPrivate = parent.job.inPrivate }
        guard save(run) else { return "I couldn't write down what I'm doing, so I left it." }
        begin(run, parent)
        return nil
    }

    private func begin(_ run: Run, _ parent: Run?) {
        if let parent { run.job.group = parent.job.group }
        runs.append(run)
        run.job.onCancel = { [weak self, weak run] in if let run { self?.cancelled(run) } }
        brain.add(run.job, below: parent?.job)
        next(run)
    }

    /// What was going on when the app ended.
    func resume(now: Date = Date()) {
        let left = Forge.runs().compactMap(Run.init)
        for run in left where run.isUndoing {
            Forge.drop(run: run.id)
            say("I was stopped while taking back “\(run.skill.name)”. Please have a look whether everything is as it was.", run)
        }
        let alive = left.filter { !$0.isUndoing }
        for run in alive { if let parent = run.parent, !alive.contains(where: { $0.id == parent }) { run.parent = nil } }
        var unsure: [String: [Int]] = [:]
        for run in alive { // all of them before the first one goes on, because it could be over at once
            for i in run.marks.indices where run.marks[i].state == .running {
                run.working[i] = UUID() // busy until it is known
                if let child = alive.first(where: { $0.parent == run.id && $0.place == i }) { child.done = answer(run, i) } else if isHarmless(run, i) { (run.marks[i].state, run.working[i]) = (.waiting, nil) } else { unsure[run.id, default: []].append(i) }
            }
        }
        for run in alive.sorted(by: { $0.depth > $1.depth }) { // what is used by another one first
            let unsure = unsure[run.id] ?? []
            if now.timeIntervalSince(run.started) > 24 * 3600 {
                runs.append(run)
                run.job.onCancel = { [weak self, weak run] in if let run { self?.cancelled(run) } }
                brain.add(run.job, below: nil)
                ask(run, "go on with “\(run.skill.name)”", "It began on \(run.started.formatted(date: .abbreviated, time: .shortened)), and I was stopped in between.", .everyday) { [weak self] isAllowed in
                    guard let self else { return }
                    if isAllowed { self.settle(run, unsure) } else { self.finish(run, "you didn't want to go on") }
                }
            } else {
                begin(run, nil)
                settle(run, unsure)
            }
        }
    }

    /// Nobody knows whether these happened, so the user says.
    private func settle(_ run: Run, _ unsure: [Int]) {
        for i in unsure {
            ask(run, "do this step of “\(run.skill.name)” again", "I was stopped in the middle of it, so it may have happened already: \(words(run, i))", .files) { [weak self] isAllowed in
                guard let self, !run.isOver else { return }
                run.working[i] = nil
                guard isAllowed else { return self.finish(run, "you didn't want me to do step \(i + 1) again") }
                run.marks[i].state = .waiting
                guard self.save(run) else { return self.finish(run, "I couldn't write down what I'm doing") }
                self.next(run)
            }
        }
        next(run)
    }

    /// Doing it once more changes nothing.
    private func isHarmless(_ run: Run, _ i: Int) -> Bool {
        let step = run.skill.steps[i]
        switch step.act {
        case .say, .ask, .wait: return true
        case .ai: return run.marks[i].isUntouched
        case .do: return (Quick.all(in: step.text) ?? []).allSatisfy { switch $0 { case .volume, .mute, .open, .workspace, .centre, .time, .date, .timeLeft, .summary, .due: true; default: false } }
        case .run, .use, .move, .copy: return false
        }
    }

    // MARK: Going on

    private func save(_ run: Run) -> Bool { run.job.inPrivate || Forge.keep(run: run.id, run.body) }

    private func next(_ run: Run) {
        guard !run.isOver, !run.isUndoing else { return }
        let isDone = { (i: Int) in [.done, .skipped].contains(run.marks[i].state) || run.marks[i].state == .failed && run.skill.steps[i].otherwise == "go on" }
        let left = run.marks.indices.filter { !isDone($0) }
        if left.isEmpty { return finish(run, nil) }
        let ready = left.filter { i in
            guard run.marks[i].state == .waiting, run.working[i] == nil else { return false }
            guard let needs = run.skill.steps[i].needs else { return i == 0 || (0..<i).allSatisfy(isDone) }
            return needs.allSatisfy { id in run.skill.steps.firstIndex { $0.id == id }.map(isDone) ?? false }
        }.sorted { (-run.skill.steps[$0].priority, $0) < (-run.skill.steps[$1].priority, $1) }
        for i in ready {
            guard !run.isOver, run.working.count < 3 else { return }
            if run.skill.steps[i].act == .ai, brain.isFull { // the user's own requests come first
                if !run.isWaiting { // one look for all of them
                    run.isWaiting = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                        run.isWaiting = false
                        self?.next(run)
                    }
                }
                continue
            }
            run.working[i] = UUID()
            act(run, i)
        }
    }

    private func value(_ name: String, _ run: Run, _ i: Int) -> String? {
        let mark = i < run.marks.count ? run.marks[i] : Mark()
        switch name {
        case "item": return mark.items.flatMap { mark.at < $0.count ? $0[mark.at] : nil }
        case "last":
            let before = i < run.skill.steps.count ? run.skill.steps[i].needs.map { needs in run.marks.indices.filter { needs.contains(run.skill.steps[$0].id) } } ?? Array(0..<i) : []
            return before.last { run.marks[$0].state == .done && !run.marks[$0].output.isEmpty }.map { run.marks[$0].output } ?? ""
        case "today": return Date().formatted(.iso8601.year().month().day())
        case "time": return Date().formatted(date: .omitted, time: .shortened)
        default: return run.values[name] ?? run.skill.steps.firstIndex { $0.id == name }.map { run.marks[$0].output }
        }
    }

    private func act(_ run: Run, _ i: Int) {
        let step = run.skill.steps[i]
        let fill = { [weak self] (text: String) in Forge.fill(text) { self?.value($0, run, i) } }
        if !step.each.isEmpty, run.marks[i].items == nil {
            let items = Self.items(fill(step.each), isListed: !step.each.hasPrefix("{{"))
            guard items.count <= Skill.mostItems else { return failed(run, i, "that is for \(items.count) things, and I stop at \(Skill.mostItems)") }
            run.marks[i].items = items
        }
        if let items = run.marks[i].items, run.marks[i].at >= items.count { return complete(run, i, items.isEmpty ? .skipped : .done) }
        if let only = step.only, !only.holds(fill: fill) {
            if run.marks[i].items == nil { return complete(run, i, .skipped) }
            run.marks[i].at += 1
            guard save(run) else { return finish(run, "I couldn't write down what I'm doing") }
            return DispatchQueue.main.async { [weak self] in self?.act(run, i) }
        }
        run.actions += 1
        guard run.actions <= Skill.mostActions else { return finish(run, "it did more than \(Skill.mostActions) things") }
        run.working[i] = UUID()
        perform(step, run, i, fill: fill, then: answer(run, i))
    }

    /// What is called once this try is over. It only counts once, and not if it comes after another try has begun.
    private func answer(_ run: Run, _ i: Int) -> (Bool, String) -> Void {
        let mine = run.working[i]
        return { [weak self] works, output in
            DispatchQueue.main.async {
                guard let self, mine != nil, run.working[i] == mine else { return }
                run.working[i] = UUID()
                self.over(run, i, works, output)
            }
        }
    }

    private func over(_ run: Run, _ i: Int, _ works: Bool, _ output: String) {
        guard !run.isOver, !isQuitting else { return }
        (run.process[i], run.child[i]) = (nil, nil)
        let step = run.skill.steps[i], output = String(output.prefix(30_000)).trimmingCharacters(in: .whitespacesAndNewlines)
        var works = works, reason = output
        if works, let check = step.check, !check.holds(fill: { text in Forge.fill(text) { $0 == "last" ? output : self.value($0, run, i) } }) { (works, reason) = (false, "it didn't turn out as it should: \(check.words)") }
        if works {
            run.marks[i].output = run.marks[i].items == nil ? output : (run.marks[i].output + "\n" + output).trimmingCharacters(in: .whitespacesAndNewlines)
            run.marks[i].tries = 0
            guard let items = run.marks[i].items else { return complete(run, i, .done) }
            run.marks[i].did.append(run.marks[i].at)
            run.marks[i].at += 1
            if run.marks[i].at >= items.count { return complete(run, i, .done) }
            run.marks[i].state = .waiting
            guard save(run) else { return finish(run, "I couldn't write down what I'm doing") }
            return act(run, i)
        }
        if !works, reason == Brain.away { // it may take days until the user is back
            return ask(run, "try step \(i + 1) of “\(run.skill.name)” again", "It needed your OK while you were away, so I stopped there. Part of it may be done already: \(words(run, i))", .files) { [weak self] in
                $0 ? self?.act(run, i) : self?.failed(run, i, reason)
            }
        }
        if run.marks[i].tries < step.retries, !reason.contains(#/(?:^|: )you (?:didn't|said no)/#) { // a no is a no
            run.marks[i].tries += 1
            run.marks[i].state = .waiting
            guard save(run) else { return finish(run, "I couldn't write down what I'm doing") }
            let now = run.working[i]
            return DispatchQueue.main.asyncAfter(deadline: .now() + pow(3, Double(run.marks[i].tries))) { [weak self] in if !run.isOver, run.working[i] == now { self?.act(run, i) } }
        }
        failed(run, i, reason)
    }

    private func words(_ run: Run, _ i: Int) -> String {
        let mark = run.marks[i], items = mark.items ?? []
        return run.skill.steps[i].words + (mark.at < items.count ? "\nNow for: \(items[mark.at])" : "")
    }

    private func failed(_ run: Run, _ i: Int, _ reason: String) {
        run.working[i] = nil
        run.marks[i].state = .failed
        let step = run.skill.steps[i], short = String(reason.split(whereSeparator: \.isNewline).last ?? "").prefix(200)
        Activity.add("Skill: \(run.skill.name)", "Step \(i + 1) didn't work", reason, isPrivate: run.job.inPrivate, group: run.job.group)
        if step.otherwise == "go on" {
            guard save(run) else { return finish(run, "I couldn't write down what I'm doing") }
            return next(run)
        }
        let problem = "step \(i + 1) didn't work: \(short.isEmpty ? "no reason given" : String(short))"
        step.otherwise == "undo" ? takeBack(run, problem) : finish(run, problem)
    }

    private func complete(_ run: Run, _ i: Int, _ state: Mark.State) {
        run.working[i] = nil
        run.marks[i].state = state
        guard save(run) else { return finish(run, "I couldn't write down what I'm doing") }
        let step = run.skill.steps[i], output = run.marks[i].output
        if state == .done, step.act == .ai, !output.isEmpty, run.done == nil, !isUsed(run, i) {
            run.hasSpoken = true
            say(output, run)
        }
        next(run)
    }
    /// Whether a later step does something with the answer. Otherwise it is for the user.
    private func isUsed(_ run: Run, _ i: Int) -> Bool {
        let steps = run.skill.steps, id = steps[i].id
        return steps.indices.dropFirst(i + 1).contains { j in
            let used = steps[j].placeholders + Skill.placeholders(in: steps[j].each) + [steps[j].only, steps[j].check].compactMap { $0 }.flatMap { Skill.placeholders(in: $0.first + $0.second) }
            return !id.isEmpty && used.contains(id) || used.contains("last") && (steps[j].needs.map { $0.contains(id) } ?? (j == i + 1))
        }
    }

    // MARK: Ending

    private func finish(_ run: Run, _ problem: String?) {
        guard !run.isOver else { return }
        run.isOver = true
        clear(run)
        runs.removeAll { $0 === run }
        if !run.job.inPrivate { Forge.drop(run: run.id) }
        brain.remove(run.job)
        onEnd(run, false)
        Activity.add("Skill: \(run.skill.name)", problem.map { "Stopped: \($0)" } ?? "Finished", run.reason, isHeld: problem != nil, isPrivate: run.job.inPrivate, group: run.job.group)
        if let done = run.done { return done(problem == nil, problem ?? run.marks.last { !$0.output.isEmpty }?.output ?? "") }
        finished(run, problem)
    }

    /// The user stopped it, or it belongs to one that was stopped.
    private func cancelled(_ run: Run) {
        guard !run.isOver, !isQuitting else {
            run.process.values.forEach(Hands.end) // or it would go on without anyone watching
            return run.isOver = true
        }
        run.isOver = true
        clear(run)
        runs.removeAll { $0 === run }
        if !run.job.inPrivate { Forge.drop(run: run.id) }
        onEnd(run, true)
        Activity.add("Skill: \(run.skill.name)", "Stopped by you", run.reason, isHeld: true, isPrivate: run.job.inPrivate, group: run.job.group)
        run.done?(false, "it was stopped")
    }
    private func clear(_ run: Run) {
        run.process.values.forEach(Hands.end)
        run.child.values.forEach(brain.cancel)
        for child in runs where child.parent == run.id { brain.cancel(child.job) }
        (run.process, run.child, run.working) = ([:], [:], [:])
        run.isClearing = true // nobody said no to what is taken off the screen now
        brain.decline(for: run.job)
        run.isClearing = false
    }

    /// Takes the finished steps back, the last one first.
    private func takeBack(_ run: Run, _ problem: String) {
        run.isUndoing = true
        clear(run)
        guard save(run) else { return finish(run, problem) }
        var left: [(Skill.Step, Int, [String]?, Int?)] = [], failed = 0
        for i in run.marks.indices.reversed() {
            left += run.marks[i].moved.reversed().map { (run.skill.steps[i], i, $0, nil) }
            let times: [Int?] = run.marks[i].items != nil ? run.marks[i].did.reversed() : run.marks[i].state == .done ? [nil] : []
            for at in times { left += run.skill.steps[i].undo.map { ($0, i, nil, at) } }
        }
        let isAny = !left.isEmpty
        let stays = run.marks.indices.filter { run.marks[$0].state == .done && [.do, .run, .ai, .use].contains(run.skill.steps[$0].act) && run.skill.steps[$0].undo.isEmpty }.map { String($0 + 1) }
        func one() {
            guard !run.isOver else { return }
            guard !left.isEmpty else { return finish(run, problem + (!isAny ? "" : failed > 0 ? ". I couldn't take back \(failed) of the things done before" : stays.isEmpty ? ". I took back what was done before" : ". I took back what I could") + (stays.isEmpty ? "" : ". What \(stays.count == 1 ? "step" : "steps") \(stays.joined(separator: ", ")) did stays as it is")) }
            let (step, i, moved, at) = left.removeFirst()
            if let at { run.marks[i].at = at }
            let then = { (works: Bool, _: String) in DispatchQueue.main.async { if !works { failed += 1 }; one() } }
            if let moved { return then(Files.back(moved, isCopy: step.act == .copy), "") }
            run.working[i] = UUID()
            perform(step, run, i, fill: { text in Forge.fill(text) { self.value($0, run, i) } }, then: then)
        }
        one()
    }

    // MARK: Doing a step

    private func perform(_ step: Skill.Step, _ run: Run, _ i: Int, fill: @escaping (String) -> String, then: @escaping (Bool, String) -> Void) {
        let isFilled = !step.placeholders.isEmpty, name = "Skill: \(run.skill.name)"
        /// Written down first. Whoever can't write it down doesn't do it.
        let begin = { [weak self] (work: () -> Void) in
            guard let self, !run.isOver else { return }
            if !run.isUndoing {
                run.marks[i].state = .running
                run.marks[i].isUntouched = step.act == .ai
                guard self.save(run) else { return self.finish(run, "I couldn't write down what I'm doing") }
            }
            work()
        }
        switch step.act {
        case .say:
            let text = fill(step.text)
            begin { run.hasSpoken = true; say(text, run); then(true, "") }
        case .wait:
            begin { DispatchQueue.main.asyncAfter(wallDeadline: .now() + (Double(step.text) ?? 1)) { then(true, "") } }
        case .ask:
            ask(run, "go on with “\(run.skill.name)”", fill(step.text), .everyday) { [weak self] in $0 ? then(true, "") : self?.finish(run, "you said no") }
        case .do:
            let text = fill(step.text)
            if let isWanted = Silent.wanted(by: text) { return begin { setSilent(isWanted); then(true, "") } }
            guard let commands = Quick.all(in: text) else { return then(false, "“\(text)” isn't an everyday command") }
            begin {
                Activity.add(name, "Did it without the AI", text, isPrivate: run.job.inPrivate, group: run.job.group)
                var said = ""
                for command in commands {
                    if let outcome = command.run(timers) {
                        if outcome.isSpoken { said = outcome.caption }
                    } else if ![.play, .pause].contains(command) || !AXIsProcessTrusted() { // it already plays, or is quiet
                        return then(false, AXIsProcessTrusted() ? "“\(text)” can't be done right now" : "I need the Accessibility permission for “\(text)”")
                    }
                }
                if !said.isEmpty, !isUsed(run, i) { run.hasSpoken = true; say(said, run) }
                then(true, said)
            }
        case .run:
            let command = Forge.fill(step.text, isCommand: true) { [weak self] in self?.value($0, run, i) }
            let action = Step(id: "1", tool: "Bash", input: ["command": command])
            let front = NSWorkspace.shared.frontmostApplication
            if let excluded = Guard.excluded(action, front: front.map { ($0.localizedName ?? "", $0.bundleIdentifier) }) { return then(false, "\(excluded) is on your list of excluded apps") }
            if Lookup.isMeant(by: command) || Memory.isMeant(by: command) { return then(false, "only the AI can look that up") }
            var verdict = Forge.verdict(command, isFilled: isFilled)
            if verdict == .boxed, !Guard.boxHolds { verdict = .ask("run a command without the box, which doesn't hold on this version of macOS") }
            let level = Guard.level(action, verdict)
            let go = { (note: String) in
                begin {
                    Activity.add(name, Activity.title(action) + note, command, level: level, isPrivate: run.job.inPrivate, group: run.job.group)
                    try? FileManager.default.createDirectory(at: Guard.workspace, withIntermediateDirectories: true)
                    run.process[i] = Hands.run(verdict == .boxed ? Guard.box(command) : command, for: (step.timeout ?? 120) * 1000) { text, works in then(works, text == "(No output)" ? "" : text) }
                }
            }
            guard case .ask(let concern) = verdict else { return go("") }
            if run.isApproved, Forge.covers(command, verdict, isFilled: isFilled) || Grants.allowsCommand(command, isForgotten: true) { return go(", as you approved") }
            ask(run, concern, command, level) { $0 ? go(", which you allowed") : then(false, "you didn't allow it") }
        case .move, .copy:
            let from = fill(step.text), to = fill(step.to)
            if from.trimmingCharacters(in: .whitespaces).isEmpty { return then(false, "there is no file to \(step.act.rawValue)") }
            let go = {
                begin {
                    let (moved, problem) = Files.put(from, into: to, isCopy: step.act == .copy)
                    if let moved { run.marks[i].moved.append(moved) }
                    Activity.add(name, step.act == .copy ? "Copied a file" : "Moved a file", moved?.joined(separator: " → ") ?? from, level: .files, isPrivate: run.job.inPrivate, group: run.job.group,
                                 undo: moved.map { Undo(files: [], moved: .init(from: $0[0], to: $0[1], isCopy: step.act == .copy)) })
                    then(problem == nil, problem ?? moved?[1] ?? "")
                }
            }
            if run.isApproved, Forge.coversFiles(step, in: run.skill) { return go() }
            ask(run, "\(step.act.rawValue) a file", "\(from) → \(to)", .files) { $0 ? go() : then(false, "you didn't allow it") }
        case .use:
            guard let other = Forge.named(fill(step.text)) else { return then(false, "there is no skill called “\(fill(step.text))”") }
            guard other.isReady else { return then(false, "the skill “\(other.skill.name)” isn't approved or is switched off") }
            // “file” in particular is only for what really landed: moving that needs no question.
            if let unknown = step.with.keys.sorted().first(where: { key in !other.skill.inputs.contains { $0.name == key } }) { return then(false, "the skill “\(other.skill.name)” has no “\(unknown)” to fill in") }
            begin { if let problem = start(other.skill, values: step.with.mapValues(fill), reason: "Used by “\(run.skill.name)”", parent: run, place: i, done: then) { then(false, problem) } }
        case .ai:
            let prompt = fill(step.text)
            begin {
                let job = brain.work(on: prompt, below: run.job, hasReadOthers: isFilled) { answer, problem in then(problem == nil, problem ?? answer) }
                job.onAct = { [weak self] in
                    guard run.marks[i].isUntouched else { return }
                    run.marks[i].isUntouched = false
                    _ = self?.save(run)
                }
                run.child[i] = job
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(step.timeout ?? 1800)) { [weak self, weak job] in
                    guard let self, let job, run.child[i] === job else { return }
                    then(false, "the AI took longer than \(Timers.spoken(step.timeout ?? 1800))")
                    run.child[i] = nil
                    self.brain.cancel(job)
                }
            }
        }
    }

    /// Waits as long as it takes: the user may be away. Nothing goes on without them.
    private func ask(_ run: Run, _ concern: String, _ detail: String, _ level: Level, then: @escaping (Bool) -> Void) {
        brain.ask(Approval(job: run.job, concern: concern, detail: detail, level: level, grant: nil) { [weak self] isAllowed, _ in
            guard let self, !run.isOver, !run.isClearing, !self.isQuitting else { return }
            Activity.add("Skill: \(run.skill.name)", isAllowed ? "You allowed: \(concern)" : "Held back: \(concern)", detail, isHeld: !isAllowed, level: level, isPrivate: run.job.inPrivate, group: run.job.group)
            then(isAllowed)
        })
    }

    /// What would happen right now, without doing any of it.
    static func rehearsal(_ skill: Skill) -> String {
        let known = Dictionary(skill.inputs.map { ($0.name, $0.value ?? "…") }) { $1 }.merging(["today": Date().formatted(.iso8601.year().month().day())]) { $1 }
        let lines = skill.steps.enumerated().map { i, step in
            let fill = { (text: String) in Forge.fill(text) { known[$0] ?? "…" } }
            var line = "\(i + 1). \(step.words)", notes: [String] = []
            if let only = step.only, !(only.first + only.second).contains("{{") { notes.append(only.holds(fill: fill) ? "that is so right now" : "not now, so this is left out") }
            if !step.each.isEmpty, !step.each.contains("{{") {
                let items = items(step.each)
                notes.append(items.isEmpty ? "nothing fits right now" : "\(items.count) right now: \(items.prefix(3).map { ($0 as NSString).lastPathComponent }.joined(separator: ", "))\(items.count > 3 ? " …" : "")")
            }
            if let need = Forge.need(of: step, in: skill) { notes.append(need) }
            if !notes.isEmpty { line += "\n    " + notes.joined(separator: "; ") }
            return line
        }
        return lines.joined(separator: "\n")
    }

    /// The files of a pattern such as "~/Downloads/*.png", or the lines of a list.
    static func items(_ text: String, isListed: Bool = true) -> [String] {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if isListed, text.hasPrefix("~") || text.hasPrefix("/"), !text.contains("\n") {
            let path = (text as NSString).expandingTildeInPath, folder = (path as NSString).deletingLastPathComponent, pattern = (path as NSString).lastPathComponent
            guard pattern.contains(#/[*?]/#) else { // a folder means what is in it
                return ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).filter { !$0.hasPrefix(".") }.sorted().map { path + "/" + $0 }
            }
            return ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { !$0.hasPrefix(".") && fnmatch(pattern, $0, FNM_CASEFOLD) == 0 }.sorted().map { folder + "/" + $0 }
        }
        let parts = text.contains("\n") || !isListed ? text.split(whereSeparator: \.isNewline) : text.split(separator: ",")
        return parts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

/// Moving and copying for skills. The app does it itself, so nothing is ever replaced, and it can be taken back.
enum Files {
    /// The folders that macOS made, such as Documents, stay where they are.
    private static let fixed = Set(["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public", "Library", "Applications", "Eris"].map { (NSHomeDirectory() + "/" + $0).lowercased() })

    /// Where it really comes from and goes to, or nil if it may not. Nothing is done here.
    static func way(_ from: String, into folder: String, isCopy: Bool = false) -> (source: String, place: String)? {
        let written = (from as NSString).expandingTildeInPath as NSString
        let source = Guard.full(written.deletingLastPathComponent) + "/" + written.lastPathComponent, place = Guard.full(folder) // a link is moved itself
        guard written.hasPrefix("/"), !["", ".", ".."].contains(written.lastPathComponent), !fixed.contains(source.lowercased()), Guard.isOrdinary(source), Guard.isOrdinary(Guard.full(source)), Guard.isOrdinary(place) else { return nil }
        if !isCopy, Guard.isOwn(place), !Guard.isOwn(source) { return nil } // from there it could be deleted without a question
        return (source, place)
    }

    static func put(_ from: String, into folder: String, isCopy: Bool) -> (moved: [String]?, problem: String?) {
        let files = FileManager.default
        guard let (source, place) = way(from, into: folder, isCopy: isCopy) else { return (nil, "I leave settings, hidden files and private places alone, and move nothing into my own folder") }
        guard files.fileExists(atPath: source) else { return (nil, "“\((source as NSString).lastPathComponent)” isn't there any more") }
        guard !(place + "/").hasPrefix(source + "/") else { return (nil, "a folder can't go into itself") }
        do {
            try files.createDirectory(atPath: place, withIntermediateDirectories: true)
            let name = (source as NSString).lastPathComponent as NSString, end = name.pathExtension.isEmpty ? "" : "." + name.pathExtension
            for number in 1...1000 {
                let target = place + "/" + (number == 1 ? name as String : "\(name.deletingPathExtension) \(number)\(end)")
                if target == source { return (nil, "it is there already") }
                do { try isCopy ? files.copyItem(atPath: source, toPath: target) : files.moveItem(atPath: source, toPath: target) } catch CocoaError.fileWriteFileExists { continue }
                return ([source, target], nil)
            }
            return (nil, "too many files have that name")
        } catch { return (nil, error.localizedDescription) }
    }

    static func back(_ moved: [String], isCopy: Bool) -> Bool {
        guard moved.count == 2 else { return false }
        let files = FileManager.default
        if isCopy { return (try? files.trashItem(at: URL(fileURLWithPath: moved[1]), resultingItemURL: nil)) != nil }
        return (try? files.moveItem(atPath: moved[1], toPath: moved[0])) != nil // fails if something is there again
    }
}
