import AppKit

/// Starts approved skills at their time, or when a file lands or an app opens. It sleeps in between: no clock ticks for it.
final class Triggers {
    var start: (Forge.Kept, [String: String], String) -> String? = { _, _, _ in nil } // or why not
    var missed: (String) -> Void = { _ in }, due: (String) -> Void = { _ in }
    var moment: (Date) -> Date? = { _ in nil } // what Eris wants to say by itself, and when to look again
    var isRunning: (String) -> Bool = { _ in false }
    private var landed: [String: [String]] = [:] // files that a skill has yet to see
    private var alarm: DispatchWorkItem?
    private var folders: [String: (source: DispatchSourceFileSystemObject, known: Set<String>)] = [:]
    private var lately: [String: [Date]] = [:] // what events have started
    private var settling: [String: DispatchWorkItem] = [:]
    private static let mostAnHour = 20

    func begin() {
        for name in [NSNotification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange] { NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.plan() } }
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.plan() }
        for (name, kind) in [(NSWorkspace.didLaunchApplicationNotification, Skill.Event.Kind.opens), (NSWorkspace.didTerminateApplicationNotification, .quits)] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let app = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.localizedName else { return }
                self?.happened(kind) { $0.place.localizedCaseInsensitiveCompare(app) == .orderedSame }
            }
        }
        refresh()
        resume()
    }

    /// What landed before a restart and is still there.
    func resume() {
        for (id, file) in Forge.landed() where FileManager.default.fileExists(atPath: file) { landed[id, default: []].append(file) }
        landed.keys.forEach(feed)
    }

    /// After a skill has changed, or a private session has ended.
    func refresh() {
        plan()
        watch()
    }

    // MARK: Time

    /// Runs what is due, and sets one alarm for what comes next.
    func plan(now: Date = Date()) {
        alarm?.cancel()
        guard !PrivateSession.isOn else { return } // it starts nothing that would leave traces
        var next: Date?
        for one in Forge.all() where one.isReady {
            guard let schedule = one.skill.schedule else { continue }
            var last = Date(timeIntervalSince1970: min(one.fired, now.timeIntervalSince1970))
            if let due = Self.due(schedule, last: last, now: now), Forge.fired(one.id, at: now) {
                last = now
                if isRunning(one.id) { // it may wait for an answer: no second question on top of the first
                    Activity.add("Skill: \(one.skill.name)", "Left out", "It was still at work from the time before", isHeld: true)
                } else if now.timeIntervalSince(due) <= 3600 {
                    if let problem = start(one, [:], schedule.words.capitalizedFirst) { missed("“\(one.skill.name)” didn't start: \(problem)") }
                } else {
                    let when = due.formatted(.dateTime.weekday().hour().minute())
                    Activity.add("Skill: \(one.skill.name)", "Missed", "I wasn't running at \(when)", isHeld: true)
                    if !schedule.date.isEmpty { missed("I missed “\(one.skill.name)” on \(when), because I wasn't running.") }
                }
            }
            if let soon = schedule.next(after: now, last: last) { next = min(next ?? soon, soon) }
        }
        let deadlines = Deadlines.check(now: now)
        if let news = deadlines.news { due(news) }
        if let soon = deadlines.next { next = min(next ?? soon, soon) }
        if let soon = moment(now) { next = min(next ?? soon, soon) }
        guard let next else { return }
        let work = DispatchWorkItem { [weak self] in self?.plan() }
        alarm = work
        DispatchQueue.main.asyncAfter(wallDeadline: .now() + max(1, next.timeIntervalSince(now)) + 0.5, execute: work) // by the clock, also if the Mac slept
    }

    /// The latest time that has come since `last`. Those before it are over: nothing is made up for twice.
    static func due(_ schedule: Skill.Schedule, last: Date, now: Date) -> Date? {
        if schedule.every > 0 { return now.timeIntervalSince(last) >= Double(schedule.every * 60) ? now : nil }
        var due: Date?, at = max(last, now - 8 * 86400)
        while let one = schedule.next(after: at, last: last), one <= now { (due, at) = (one, one) }
        return due
    }

    // MARK: Events

    func happened(_ kind: Skill.Event.Kind, files: [String] = [], _ fits: (Skill.Event) -> Bool) {
        guard !PrivateSession.isOn else { return }
        for one in Forge.all() where one.isReady {
            guard let event = one.skill.event, event.kind == kind, fits(event) else { continue }
            let mine = files.filter { event.ending.isEmpty || ($0 as NSString).pathExtension.lowercased() == event.ending }
            guard kind != .file || !mine.isEmpty else { continue }
            // One that sets itself off again must end some time.
            lately[one.id] = (lately[one.id] ?? []).filter { -$0.timeIntervalSinceNow < 3600 } + [Date()]
            guard lately[one.id]!.count <= Self.mostAnHour else {
                if lately[one.id]!.count == Self.mostAnHour + 1 { missed("“\(one.skill.name)” has started \(Self.mostAnHour) times within an hour, so I'm pausing it for a while.") }
                if !mine.isEmpty {
                    landed[one.id, default: []] += mine
                    _ = Forge.keep(landed: landed)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 3601) { [weak self] in self?.feed(one.id) }
                continue
            }
            if kind == .file {
                landed[one.id, default: []] += mine
                _ = Forge.keep(landed: landed)
                feed(one.id)
            } else if !isRunning(one.id), let problem = start(one, [:], event.words.capitalizedFirst) { missed("“\(one.skill.name)” didn't start: \(problem)") }
        }
    }

    /// Gives a skill the files that landed: all at once if it can take several, or else one after the other.
    func feed(_ id: String) {
        guard let files = landed[id], !files.isEmpty, !isRunning(id), !PrivateSession.isOn else { return }
        guard let one = Forge.all().first(where: { $0.id == id }), one.isReady, let event = one.skill.event else {
            landed[id] = nil
            _ = Forge.keep(landed: landed)
            return
        }
        guard (lately[id] ?? []).filter({ -$0.timeIntervalSinceNow < 3600 }).count <= Self.mostAnHour else { return }
        let isOneByOne = one.skill.body.contains(#/\{\{\s*file\s*\}\}/#) && !one.skill.body.contains(#/\{\{\s*files\s*\}\}/#)
        let now = isOneByOne ? [files[0]] : files
        landed[id] = Array(files.dropFirst(now.count))
        guard Forge.keep(landed: landed) else { return } // or it could get them twice
        if let problem = start(one, ["file": now[0], "files": now.joined(separator: "\n")], event.words.capitalizedFirst) { missed("“\(one.skill.name)” didn't start: \(problem)") }
    }

    /// A run is over. If the user stopped it, they don't want the rest either.
    func ended(_ id: String, wasStopped: Bool) {
        if wasStopped, landed.removeValue(forKey: id) != nil { _ = Forge.keep(landed: landed) }
        DispatchQueue.main.async { [weak self] in self?.feed(id) }
    }

    private static func files(in folder: String) -> Set<String> {
        // Half of a download isn't a file yet.
        Set(((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { !$0.hasPrefix(".") && !["crdownload", "download", "part", "partial", "tmp", "opdownload"].contains(($0 as NSString).pathExtension.lowercased()) })
    }

    private func watch() {
        let wanted = PrivateSession.isOn ? [] : Set(Forge.all().filter(\.isReady).compactMap { $0.skill.event }.filter { $0.kind == .file }.map { Guard.full($0.place) }.filter(Guard.isOrdinary))
        for (path, one) in folders where !wanted.contains(path) { one.source.cancel(); folders[path] = nil }
        for path in wanted where folders[path] == nil {
            let handle = Darwin.open(path, O_EVTONLY)
            guard handle >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: handle, eventMask: [.write, .delete, .rename], queue: .main)
            source.setEventHandler { [weak self] in self?.look(at: path, after: 2) }
            source.setCancelHandler { close(handle) }
            folders[path] = (source, Self.files(in: path))
            source.resume()
        }
    }

    /// Waits until the new files have stopped growing.
    private func look(at path: String, after delay: Double, sizes: [String: Int] = [:]) {
        settling[path]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let known = self.folders[path]?.known else { return }
            let now = Self.files(in: path), new = now.subtracting(known).sorted()
            if new.isEmpty { self.folders[path]?.known = now; return }
            let size = Dictionary(uniqueKeysWithValues: new.map { ($0, (try? FileManager.default.attributesOfItem(atPath: path + "/" + $0))?[.size] as? Int ?? 0) })
            guard size == sizes else { return self.look(at: path, after: 2, sizes: size) }
            self.folders[path]?.known = now
            self.happened(.file, files: new.map { path + "/" + $0 }) { Guard.full($0.place) == path }
        }
        settling[path] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}
