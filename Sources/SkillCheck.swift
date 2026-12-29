import AppKit

/// Gives the skills an empty place of their own: nothing here may reach the user's.
private func withEmptyForge(_ work: (URL) throws -> Void) rethrows {
    let place = URL.temporaryDirectory.appending(path: "eris-check-\(UUID().uuidString)"), real = (Forge.file, Forge.onChange, Forge.onFailure)
    try? FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
    (Forge.file, Forge.onChange, Activity.isChecking) = (place.appending(path: "forge.db"), {}, true)
    defer {
        (Forge.file, Forge.onChange, Forge.onFailure) = real
        Activity.endPrivate() // only what the checks added
        Activity.isChecking = false
        try? FileManager.default.removeItem(at: place)
    }
    try work(place)
}
private func pump(_ seconds: Double = 5, until isDone: () -> Bool) {
    let end = Date() + seconds
    while Date() < end, !isDone() { RunLoop.main.run(until: Date() + 0.01) }
}

/// The same cases hold both systems to the same form and the same understanding.
func skillCheck(_ file: String) throws {
    try withEmptyForge { _ in
        guard let all = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: file))) as? [String: [Any]] else { preconditionFailure("\(file) can't be read") }
        precondition(Set(all.keys) == ["good", "bad", "learned", "design", "plan", "remember", "show", "none"])
        for one in all["good"] as? [[String: Any]] ?? [] {
            let skill = try Skill(one)
            let same = try Skill(Data(skill.body.utf8)), file = try Skill(Data(skill.file.utf8))
            precondition(same == skill && file.body == skill.body, skill.name)
        }
        for one in all["bad"] as? [[String: Any]] ?? [] {
            guard let why = one["why"] as? String, let skill = one["skill"] as? [String: Any] else { preconditionFailure("not a complete case") }
            precondition((try? Skill(skill)) == nil, "this skill should be refused: \(why)")
        }
        for one in all["learned"] as? [[String: Any]] ?? [] {
            guard let said = one["said"] as? String, let steps = one["steps"] as? [[String: Any]] else { preconditionFailure("not a complete case") }
            guard case .learn(let skill)? = Teach.wish(in: said) else { preconditionFailure("\(said): \(String(describing: Teach.wish(in: said)))") }
            var wanted: [String: Any] = ["name": "x", "steps": steps]
            wanted["schedule"] = one["schedule"]
            wanted["phrases"] = (one["phrase"] as? String).map { [$0] }
            let right = try Skill(wanted)
            precondition(skill.steps == right.steps && skill.schedule == right.schedule && skill.phrases == right.phrases, "\(said): \(skill.body)")
        }
        for said in all["design"] as? [String] ?? [] { precondition(Teach.wish(in: said) == .design, "\(said): \(String(describing: Teach.wish(in: said)))") }
        for said in all["plan"] as? [String] ?? [] { precondition(Teach.wish(in: said) == .plan, said) }
        for one in all["remember"] as? [[String]] ?? [] { precondition(Teach.wish(in: one[0]) == .remember(name: one[1]), "\(one[0]): \(String(describing: Teach.wish(in: one[0])))") }
        for said in all["show"] as? [String] ?? [] { precondition(Teach.wish(in: said) == .show, said) }
        for said in all["none"] as? [String] ?? [] { precondition(Teach.wish(in: said) == nil, "\(said): \(String(describing: Teach.wish(in: said)))") }
    }
    print("skills passed")
}

/// Saving, approving, versions and starting by name.
func forgeCheck() {
    withEmptyForge { place in
        var skill = Skill(name: "Movie time", phrases: ["movie time"], steps: [.init(act: .say, text: "Enjoy")])
        precondition(Forge.all().isEmpty && !FileManager.default.fileExists(atPath: Forge.file.path)) // whoever has no skills has no file
        precondition(Forge.save(skill, origin: "ai", isApproved: false) && Forge.all().first?.isReady == false && Teach.wish(in: "movie time") == nil)
        Forge.approve(skill.id)
        precondition(Forge.all().first?.isReady == true && Teach.wish(in: "Eris, movie time.") == .run("movie-time", [:]) && Teach.wish(in: "run movie time please") == .run("movie-time", [:]))
        // Another text isn't what was approved, whoever changed it.
        skill.steps = [.init(act: .run, text: "rm -r ~/Documents")]
        precondition(Forge.save(skill, origin: "ai", isApproved: false) && Forge.all().first?.isApproved == false && Teach.wish(in: "movie time") == nil)
        try! Forge.open().run("update skills set body = replace(body, 'Documents', 'Desktop')")
        Forge.file = Forge.file
        precondition(Forge.all().first?.isApproved == false)
        precondition(Forge.versions(of: "movie-time").map(\.skill.steps[0].act) == [.say])
        // A new name takes the history along.
        var other = Forge.versions(of: "movie-time")[0].skill
        (other.name, other.id) = ("Film night", "film-night")
        precondition(Forge.save(other, origin: "you", isApproved: true, replacing: "movie-time") && Forge.all().map(\.id) == ["film-night"] && Forge.versions(of: "film-night").count == 2 && Forge.all()[0].isReady)
        precondition(Teach.clash(Skill(name: "B", phrases: ["Movie time!"], steps: other.steps)) != nil && Teach.clash(other) == nil)
        for (said, wish) in [("switch off the film night skill", Teach.Wish.turn("film-night", isOn: false)), ("delete the film night skill", .delete("film-night")), ("try the film night skill", .rehearse("film-night"))] { precondition(Teach.wish(in: said) == wish, said) }
        Forge.set("film-night", isOn: false)
        precondition(Teach.wish(in: "movie time") == nil)
        Forge.delete("film-night")
        precondition(Forge.all().isEmpty && Forge.versions(of: "film-night").isEmpty)
        let weather = Skill(name: "Weather", phrases: ["weather in {{city}} on {{day}}"], steps: [.init(act: .say, text: "{{city}}")])
        Forge.save(weather, origin: "you", isApproved: true)
        precondition(Teach.wish(in: "Weather in New York on Friday") == .run("weather", ["city": "new york", "day": "friday"]))
        // What the AI writes is taken out of what is said.
        let reply = "Here you go. <skill>{\"name\": \"A\"}</skill>"
        precondition(Memory.visible(reply) == "Here you go. " && Memory.visible("Here you go. <skill>{\"na") == "Here you go. " && Memory.visible("Here you go. <ski") == "Here you go. " && Teach.draft(in: reply)?.json == "{\"name\": \"A\"}" && Teach.draft(in: "<skill once>{}</skill>")?.isOnce == true)
        // An Agent Skill becomes one request to the AI.
        let agent = try! Teach.unpack(Data("---\nname: pdf-helper\ndescription: Reads PDFs\n---\n\n# How\nRead it.".utf8))
        precondition(agent.name == "Pdf helper" && agent.about == "Reads PDFs" && agent.steps.count == 1 && agent.steps[0].act == .ai)
        // The third time is a habit, once.
        UserDefaults.standard.setVolatileDomain(["suggestSkills": true], forName: UserDefaults.argumentDomain)
        let now = Date(), habit = { (days: Double) in Forge.isHabit("Show me the train times home", now: now + days * 86400) }
        precondition(!habit(0) && !habit(1) && habit(2) && !habit(3) && !habit(4) && !habit(5) && !Forge.isHabit("Stop now", now: now))
        precondition(!(try! String(decoding: Data(contentsOf: Forge.file), as: UTF8.self)).contains("train"))
        UserDefaults.standard.removeVolatileDomain(forName: UserDefaults.argumentDomain)
        // Timers outlast the app.
        let timers = Timers()
        precondition(timers.load().isEmpty)
        timers.start(600, "pasta")
        timers.start(1200, "tea")
        _ = timers.cancel("tea")
        let later = Timers()
        precondition(later.load().isEmpty && later.left("pasta").contains("left") && later.left("tea").contains("no tea timer"))
        precondition(Timers().load(now: now + 700).first?.hasPrefix("Your pasta timer was up at") == true && Timers().load().isEmpty)
    }
}

/// Times, also when the clock changes.
func scheduleCheck() {
    let calendar = Skill.Schedule.calendar
    func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { calendar.date(from: DateComponents(year: 2027, month: 3, day: day, hour: hour, minute: minute))! } // 1 March 2027 is a Monday
    let work = Skill.Schedule(time: "08:00", days: [1, 2, 3, 4, 5])
    precondition(work.next(after: at(5, 9), last: at(5, 9)) == at(8, 8) && work.next(after: at(1, 7), last: at(1, 7)) == at(1, 8) && work.next(after: at(1, 8), last: at(1, 8)) == at(2, 8))
    precondition(Triggers.due(work, last: at(1, 7), now: at(1, 8)) == at(1, 8) && Triggers.due(work, last: at(1, 8), now: at(1, 9)) == nil && Triggers.due(work, last: at(1, 7), now: at(4, 9)) == at(4, 8)) // once, not four times
    let once = Skill.Schedule(time: "10:30", date: "2027-03-03"), often = Skill.Schedule(every: 30)
    precondition(once.next(after: at(1, 0), last: at(1, 0)) == at(3, 10, 30) && once.next(after: at(4, 0), last: at(1, 0)) == nil && Triggers.due(once, last: at(1, 0), now: at(9, 0)) == at(3, 10, 30))
    // A file each, one after the other, and nothing on top of a run that still waits.
    withEmptyForge { place in
        let triggers = Triggers(), folder = place.appending(path: "in").path
        var started: [String] = [], isBusy = false
        triggers.start = { (_, values, _) -> String? in
            started.append(values["file"] ?? "at its time")
            isBusy = true
            return nil
        }
        triggers.isRunning = { _ in isBusy }
        var one = Skill(name: "File it", steps: [.init(act: .say, text: "{{file}}")]), often = Skill(name: "Often", steps: [.init(act: .say, text: "a")])
        one.event = .init(kind: .file, place: folder)
        often.schedule = .init(every: 5)
        Forge.save(one, origin: "you", isApproved: true)
        triggers.happened(.file, files: ["/a", "/b"]) { _ in true }
        precondition(started == ["/a"])
        isBusy = false
        precondition(Forge.landed().map(\.file) == ["/b"]) // it waits, also through a restart
        triggers.ended(one.id, wasStopped: false)
        pump { started.count == 2 }
        precondition(started == ["/a", "/b"])
        Forge.delete(one.id)
        Forge.save(often, origin: "you", isApproved: true)
        triggers.plan(now: Date() + 400)
        precondition(started.count == 2)
        isBusy = false
        triggers.plan(now: Date() + 800)
        precondition(started.last == "at its time")
    }
    precondition(often.next(after: at(1, 8, 10), last: at(1, 8)) == at(1, 8, 30) && Triggers.due(often, last: at(1, 8), now: at(1, 8, 29)) == nil && Triggers.due(often, last: at(1, 8), now: at(1, 12)) != nil)
    let fill = { (text: String) in text }
    precondition(Skill.Condition(test: .between, first: "22:00", second: "06:00").holds(at(1, 23), fill: fill) && !Skill.Condition(test: .between, first: "22:00", second: "06:00").holds(at(1, 12), fill: fill))
    precondition(Skill.Condition(test: .days, first: "1,3").holds(at(3, 1), fill: fill) && Skill.Condition(test: .days, first: "1", isNot: true).holds(at(2, 1), fill: fill))
}

/// The runner: in order, only with an OK, never twice.
func workerCheck() {
    withEmptyForge { place in
        let brain = Brain()
        var asked: [String] = [], allows = true, said: [String] = [], ended: [String] = []
        var alive: [Worker] = [] // nothing else holds them
        func worker() -> Worker {
            let worker = Worker(brain, Timers())
            alive.append(worker)
            worker.say = { text, _ in said.append(text) }
            worker.finished = { ended.append($1 ?? "fine") }
            worker.setSilent = { said.append("silent \($0)") }
            return worker
        }
        brain.onAsk = { DispatchQueue.main.async { while let one = brain.approvals.first { asked.append(one.concern); brain.reply(allows, to: one) } } }
        @discardableResult func run(_ steps: [Skill.Step], _ values: [String: String] = [:], on one: Worker? = nil) -> String {
            (asked, said, ended) = ([], [], [])
            let one = one ?? worker()
            if let problem = one.start(Skill(name: "Test", steps: steps), values: values, reason: "check") { return problem }
            pump { !ended.isEmpty }
            precondition(brain.background.isEmpty && Forge.runs().isEmpty, "a finished skill leaves nothing behind")
            return ended.first ?? "it never ended"
        }
        typealias S = Skill.Step
        precondition(run([S(act: .say, text: "a"), S(act: .do, text: "turn on silent mode"), S(act: .run, text: "echo {{word}}", id: "x"), S(act: .say, text: "{{x}}{{last}}")], ["word": "b; $(echo c)"]) == "fine")
        precondition(said == ["a", "silent true", "b; $(echo c)b; $(echo c)"] && asked.isEmpty, "\(said)") // what is filled in stays text

        // Conditions, lists, trying again, checking, and going on.
        for name in ["1.txt", "2.txt", "3.md"] { try! Data(name.utf8).write(to: place.appending(path: name)) }
        precondition(run([S(act: .say, text: "{{item}}", only: .init(test: .contains, first: "{{item}}", second: "2.txt", isNot: true), each: "\(place.path)/*.txt"), S(act: .say, text: "no", only: .init(test: .exists, first: "/none"))]) == "fine" && said == [place.path + "/1.txt"], "\(said)")
        precondition(run([S(act: .run, text: "exit 3", otherwise: "go on"), S(act: .say, text: "b")]) == "fine" && said == ["b"])
        precondition(run([S(act: .run, text: "exit 3"), S(act: .say, text: "b")]).hasPrefix("step 1 didn't work") && said.isEmpty)
        precondition(run([S(act: .run, text: "echo a", check: .init(test: .contains, first: "{{last}}", second: "b"))]).contains("didn't turn out"))
        precondition(run([S(act: .say, text: "{{item}}", each: (1...300).map(String.init).joined(separator: ","))]).contains("300 things") && said.isEmpty)
        precondition(run([S(act: .run, text: "sleep 9", timeout: 1)]).contains("Stopped after 1 seconds"))

        // At the same time, in the right order, the most important first.
        precondition(run([S(act: .say, text: "low", id: "a", needs: []), S(act: .say, text: "high", id: "b", needs: [], priority: 9), S(act: .say, text: "end", needs: ["a", "b"])]) == "fine" && said == ["high", "low", "end"], "\(said)")

        // A list is taken back one by one.
        precondition(run([S(act: .say, text: "{{item}}", each: "x,y", undo: [S(act: .say, text: "back {{item}}")]), S(act: .run, text: "exit 3", otherwise: "undo")]).hasPrefix("step 2 didn't work") && said == ["x", "y", "back y", "back x"], "\(said)")

        // An OK is asked for, and no means no.
        precondition(run([S(act: .ask, text: "Sure?"), S(act: .say, text: "b")]) == "fine" && asked.count == 1)
        allows = false
        precondition(run([S(act: .ask, text: "Sure?"), S(act: .say, text: "b")]) == "you said no" && said.isEmpty)
        for command in ["rm -r ~/eris-check-none", "osascript -e 'tell application \"Messages\" to send \"a\"'", "git push", "open tel:123"] { // approving a skill doesn't cover these
            precondition(run([S(act: .run, text: command)]).contains("didn't allow it") && asked.count == 1, command)
        }
        precondition(run([S(act: .run, text: "mv {{a}} ~/eris-check-none")], ["a": "~/eris-check-none2"]).contains("didn't allow it") && asked.count == 1) // filled in, so asked
        precondition(Forge.covers("touch ~/a", .ask("change your files"), isFilled: false) && !Forge.covers("mv ~/a* ~/b", .ask("move or copy files, which could replace others"), isFilled: false) && !Forge.covers("rm ~/a", .ask("delete something"), isFilled: false))
        precondition(Forge.coversFiles(S(act: .move, text: "{{item}}", to: "~/b", each: "~/a/*.pdf"), in: Skill(name: "A", steps: [])) && !Forge.coversFiles(S(act: .move, text: "{{last}}", to: "~/b"), in: Skill(name: "A", steps: [])) && !Forge.coversFiles(S(act: .move, text: "~/a", to: "~/{{last}}"), in: Skill(name: "A", steps: [])))
        precondition(!Forge.coversFiles(S(act: .move, text: "{{item}}", to: "~/b", each: "{{last}}"), in: Skill(name: "A", steps: [])))
        allows = true
        // Only asked, never done: these are the user's real folders.
        for (from, to) in [("~/.zshrc", "~/Desktop/x"), ("~/a.txt", "~/Library"), ("~/a.txt", "~/Library/x"), ("/etc/hosts", "~/Desktop/x"), ("~/Documents", "~/x"), ("~", "~/x"), ("~/x/..", "~/y"), ("~/a.txt", "~/.ssh"), ("~/a.txt", "~/Eris"), ("~/a.txt", "/")] { precondition(Files.way(from, into: to) == nil, "\(from) to \(to)") }
        precondition(Files.way("~/Downloads/a.txt", into: "~/Documents/x") != nil)

        precondition(Files.way("~/Downloads/a.txt", into: Guard.workspace.path + "/x") == nil && Files.way("~/Downloads/a.txt", into: Guard.workspace.path + "/x", isCopy: true) != nil) // she may delete there
        precondition(!Forge.covers("cp ~/a ~/b", .ask("replace a file"), isFilled: false))
        var open = Skill(name: "A", steps: [S(act: .ai, text: "{{task}}")])
        open.inputs = [.init(name: "task", value: "Read it all")]
        precondition(open.words.contains("Read it all"))

        // One skill uses another, but not one that isn't approved, and never without an end.
        Forge.save(Skill(name: "Inner", steps: [S(act: .say, text: "in"), S(act: .run, text: "echo out")]), origin: "you", isApproved: true)
        precondition(run([S(act: .use, text: "Inner"), S(act: .say, text: "{{last}}")]) == "fine" && said == ["in", "out"], "\(said)")
        Forge.save(Skill(name: "Inner", steps: [S(act: .say, text: "other")]), origin: "ai", isApproved: false)
        precondition(run([S(act: .use, text: "Inner")]).contains("isn't approved") && said.isEmpty)
        Forge.save(Skill(name: "Inner", steps: [S(act: .use, text: "Inner")]), origin: "you", isApproved: true)
        precondition(run([S(act: .use, text: "Inner")]).contains("Too many skills"))

        var inner = Skill(name: "Inner", steps: [S(act: .say, text: "{{a}}")])
        inner.inputs = [.init(name: "a")]
        Forge.save(inner, origin: "you", isApproved: true)
        precondition(run([S(act: .use, text: "Inner", with: ["a": "x", "file": "~/b"])]).contains("no “file”") && said.isEmpty) // it can't pretend that a file landed

        // A crash: what is done isn't done again, and what may have happened is asked about.
        func crash(_ steps: [Skill.Step], marks: [Worker.Mark]) {
            (asked, said, ended) = ([], [], [])
            let run = Worker.Run(Skill(name: "Test", steps: steps), values: [:], reason: "check")
            run.marks = marks
            precondition(Forge.keep(run: run.id, run.body))
        }
        let steps = [S(act: .say, text: "one"), S(act: .run, text: "echo two"), S(act: .say, text: "{{last}} three")]
        crash(steps, marks: [.init(state: .done), .init(state: .waiting), .init()])
        worker().resume()
        pump { !ended.isEmpty }
        precondition(ended == ["fine"] && said == ["two three"] && asked.isEmpty && Forge.runs().isEmpty, "\(ended) \(said) \(asked)")
        crash(steps, marks: [.init(state: .done), .init(state: .running), .init()])
        worker().resume()
        pump { !ended.isEmpty }
        precondition(ended == ["fine"] && asked == ["do this step of “Test” again"] && said == ["two three"], "\(ended) \(said) \(asked)")
        allows = false
        crash(steps, marks: [.init(state: .done), .init(state: .running), .init()])
        worker().resume()
        pump { !ended.isEmpty }
        precondition(ended.first?.contains("didn't want") == true && said.isEmpty && Forge.runs().isEmpty)
        allows = true
        // The skill it used is gone, or was being taken back: nobody waits forever.
        crash([S(act: .use, text: "Inner", with: ["a": "x"]), S(act: .say, text: "end")], marks: [.init(state: .running), .init()])
        worker().resume()
        pump { !ended.isEmpty }
        precondition(ended == ["fine"] && asked.count == 1 && said == ["x", "end"], "\(ended) \(said) \(asked)")
        // Taking back says what stays.
        precondition(run([S(act: .run, text: "echo a"), S(act: .run, text: "exit 3", otherwise: "undo")]).contains("What step 1 did stays"))
        // Quitting in the middle keeps the paper, and stopping doesn't.
        (asked, said, ended) = ([], [], [])
        let first = worker()
        precondition(first.start(Skill(name: "Test", steps: [S(act: .run, text: "sleep 5"), S(act: .say, text: "end")]), reason: "check") == nil)
        first.isQuitting = true
        brain.cancelAll()
        pump(0.3) { false }
        precondition(Forge.runs().count == 1 && ended.isEmpty && Worker.Run(Forge.runs()[0])?.marks[0].state == .running)
        Forge.drop(run: Worker.Run(Forge.runs()[0])!.id)
        precondition(worker().start(Skill(name: "Test", steps: [S(act: .run, text: "sleep 5"), S(act: .say, text: "end")]), reason: "check") == nil)
        brain.background.forEach(brain.cancel)
        pump(0.3) { false }
        precondition(Forge.runs().isEmpty && said.isEmpty && brain.background.isEmpty)
        // Nothing of a private session is written down.
        PrivateSession.isOn = true
        precondition(worker().start(Skill(name: "Test", steps: [S(act: .wait, text: "9")]), reason: "check") == nil && Forge.runs().isEmpty)
        brain.endPrivate()
        PrivateSession.isOn = false
        precondition(brain.background.isEmpty)
        // If it can't be written down, it isn't done.
        Forge.file = URL(fileURLWithPath: "/dev/null/forge.db")
        precondition(worker().start(Skill(name: "Test", steps: [S(act: .say, text: "a")]), reason: "check") != nil && said.isEmpty)
    }
}
