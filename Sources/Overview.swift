import SwiftUI

/// What Eris uses at the moment. Only looked at while somebody sees it. The words are the same as in windows/overview.py.
enum Overview {
    struct Use { var memory = 0.0, processor: Double? } // bytes, and the share of the whole processor from 0 to 1
    struct Stored { var mine = 0.0, voice = 0.0 } // bytes

    static func size(_ bytes: Double) -> String {
        let mega = max(0, bytes) / 1_000_000
        return mega < 1 ? "less than 1 MB" : mega < 1000 ? "\(Int(mega.rounded())) MB" : String(format: "%.1f GB", mega / 1000)
    }
    static func share(_ share: Double) -> String { share < 0.01 ? "less than 1%" : "\(Int((min(share, 1) * 100).rounded()))%" }
    static func words(_ use: Use?, _ stored: Stored?, hasVoice: Bool) -> [String] {
        let voice = hasVoice ? "The voice is loaded." : "The voice isn't loaded. It comes when you talk to me."
        guard let use else { return [voice] }
        return ["I use \(size(use.memory)) of memory\(use.processor.map { " and \(share($0)) of the processor" } ?? ""), with the helpers I started.", voice]
            + (stored.map { ["Stored: \(size($0.mine)) of notes, conversations and lists, and \(size($0.voice)) for the voice."] } ?? [])
    }

    /// Eris and everything it started, such as the AI and the voice.
    static func family(of first: pid_t = getpid()) -> [pid_t] {
        var found = [first], next = 0
        while next < found.count, found.count < 500 {
            var children = [pid_t](repeating: 0, count: 200)
            let count = Int(proc_listchildpids(found[next], &children, Int32(children.count * MemoryLayout<pid_t>.size)))
            found += children.prefix(max(0, min(count, children.count))).filter { $0 > 0 && !found.contains($0) }
            next += 1
        }
        return found
    }
    /// The memory, and the seconds of the processor since each began.
    static func look(_ family: [pid_t]) -> (memory: Double, seconds: [pid_t: Double]) {
        var memory = 0.0, seconds: [pid_t: Double] = [:], base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        for id in family {
            var info = rusage_info_v4()
            guard withUnsafeMutablePointer(to: &info, { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(id, RUSAGE_INFO_V4, $0) } }) == 0 else { continue }
            memory += Double(info.ri_phys_footprint)
            seconds[id] = Double(info.ri_user_time + info.ri_system_time) * Double(base.numer) / Double(base.denom) / 1e9
        }
        return (memory, seconds)
    }
    /// Of the whole processor. One that has only just begun or ended counts from the next look on.
    static func share(_ old: [pid_t: Double], _ new: [pid_t: Double], over time: Double, cores: Int) -> Double {
        guard time > 0, cores > 0 else { return 0 }
        var spent = 0.0
        for (id, seconds) in new { if let before = old[id] { spent += max(0, seconds - before) } }
        return min(1, spent / time / Double(cores))
    }
    static func stored(in folder: URL = URL.applicationSupportDirectory.appending(path: "Eris")) -> Stored {
        var stored = Stored()
        guard let all = FileManager.default.enumerator(atPath: folder.path) else { return stored }
        while let name = all.nextObject() as? String {
            guard let about = all.fileAttributes, about[.type] as? FileAttributeType == .typeRegular else { continue }
            let size = Double((about[.size] as? NSNumber)?.int64Value ?? 0)
            if name.hasPrefix("voice/") { stored.voice += size } else { stored.mine += size }
        }
        return stored
    }

    /// The last thing that was done for a request. Excluded apps are not named here.
    static func last(_ group: UUID, _ acts: [Act]) -> String? { acts.last { $0.group == group && !$0.what.contains("excluded apps") }?.what }
}

/// Measures every few seconds, only between `start` and `stop`.
final class Meter: ObservableObject {
    @Published private(set) var use: Overview.Use?
    @Published private(set) var stored: Overview.Stored?
    private var timer: Timer?, before: (at: Double, seconds: [pid_t: Double])?, turn = 0
    private let looking = DispatchQueue(label: "overview", qos: .utility)
    var isRunning: Bool { timer != nil }

    func start(every pause: TimeInterval = 3, folder: URL = URL.applicationSupportDirectory.appending(path: "Eris")) {
        guard timer == nil else { return }
        turn += 1
        let mine = turn
        timer = Timer.scheduledTimer(withTimeInterval: pause, repeats: true) { [weak self] _ in self?.measure() }
        measure()
        looking.async { [weak self] in
            let stored = Overview.stored(in: folder) // once is enough
            DispatchQueue.main.async { if self?.turn == mine { self?.stored = stored } }
        }
    }
    func stop() {
        timer?.invalidate()
        (timer, before, turn) = (nil, nil, turn + 1)
    }
    private func measure() {
        let mine = turn
        looking.async { [weak self] in
            let found = Overview.look(Overview.family()), now = ProcessInfo.processInfo.systemUptime
            DispatchQueue.main.async {
                guard let self, self.turn == mine else { return }
                self.use = .init(memory: found.memory, processor: self.before.map { Overview.share($0.seconds, found.seconds, over: now - $0.at, cores: ProcessInfo.processInfo.activeProcessorCount) } ?? self.use?.processor)
                self.before = (now, found.seconds)
            }
        }
    }
    deinit { timer?.invalidate() }
}

/// Tells whether its window can be seen: one that is closed, minimised or covered counts as gone.
struct WhileSeen: NSViewRepresentable {
    let change: (Bool) -> Void
    final class Watcher: NSView {
        var change: (Bool) -> Void = { _ in }
        private var wasSeen = false
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            if let window { NotificationCenter.default.addObserver(self, selector: #selector(look), name: NSWindow.didChangeOcclusionStateNotification, object: window) }
            look()
        }
        @objc func look() {
            let isSeen = window?.occlusionState.contains(.visible) == true
            if isSeen != wasSeen { wasSeen = isSeen; change(isSeen) }
        }
    }
    func makeNSView(context: Context) -> Watcher { Watcher() }
    func updateNSView(_ view: Watcher, context: Context) { view.change = change }
    static func dismantleNSView(_ view: Watcher, coordinator: ()) { view.change(false) }
}

/// At the top of the activity: what is at work, what waits, what is allowed and what it takes.
struct OverviewCard: View {
    @ObservedObject var state: OrbState
    let actions: CentreActions
    let show: (Job) -> Void
    @StateObject private var meter = Meter()

    private var unapproved: [Forge.Kept] { state.skills.filter { !$0.isApproved } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            part("At work now") {
                if state.tasks.isEmpty { note("Nothing.") }
                ForEach(state.tasks) { job in
                    row(job.prompt, "Since \(job.started.formatted(date: .omitted, time: .shortened))" + (Overview.last(job.group, state.acts).map { " · \($0)" } ?? "")) {
                        if state.acts.contains(where: { $0.group == job.group }) { Chip(title: "Show") { show(job) }.help("Goes to what it has done so far").accessibilityLabel("Show what was done for \(job.prompt)") }
                        Chip(title: "Stop", color: .white.opacity(0.8)) { actions.cancel(job) }.accessibilityLabel("Stop \(job.prompt)")
                    }
                }
            }
            if state.waiting > 0 || !state.held.isEmpty || !unapproved.isEmpty {
                part("Waits for you") {
                    if state.waiting > 0 {
                        row(state.waiting == 1 ? "A question that needs your OK" : "\(state.waiting) questions that need your OK", nil) {
                            if state.phase != .asking { Chip(title: "Open", action: actions.wake).accessibilityLabel("Open the question") }
                        }
                    }
                    if !state.held.isEmpty { row("Something I wanted to tell you", nil) { HeldChip(held: state.held, choose: actions.held) } }
                    if !unapproved.isEmpty {
                        row(unapproved.count == 1 ? "The skill “\(unapproved[0].skill.name)” needs your approval" : "\(unapproved.count) skills need your approval", nil) {
                            Chip(title: "Open") { state.showsSkills = true }.accessibilityLabel("Open the skills")
                        }
                    }
                }
            }
            GrantList(state: state).font(.system(size: 12.5))
            part("What I use") {
                ForEach(Overview.words(meter.use, meter.stored, hasVoice: actions.hasVoice()), id: \.self) { note($0) }
            }
        }
        .padding(13).frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .background { WhileSeen { $0 ? meter.start() : meter.stop() } }
        .onDisappear { meter.stop() }
    }

    private func part(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.system(size: 12.5)).accessibilityAddTraits(.isHeader)
            content()
        }
    }
    private func row(_ title: String, _ more: String?, @ViewBuilder _ control: () -> some View) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12)).foregroundStyle(.white.opacity(0.85)).lineLimit(1).help(title)
                if let more { note(more).lineLimit(1) }
            }
            Spacer(minLength: 6)
            control()
        }
    }
    private func note(_ text: String) -> some View { Text(text).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)) }
}

func overviewCheck(_ file: String) throws {
    struct Cases: Decodable { let sizes: [[String]], shares: [[String]] }
    struct File: Decodable { let overview: Cases }
    let cases = try JSONDecoder().decode(File.self, from: Data(contentsOf: URL(fileURLWithPath: file))).overview
    for one in cases.sizes { precondition(Overview.size(Double(one[0])!) == one[1], "\(one)") }
    for one in cases.shares { precondition(Overview.share(Double(one[0])!) == one[1], "\(one)") }
    precondition(Overview.words(nil, nil, hasVoice: true) == ["The voice is loaded."] && Overview.words(.init(memory: 5e8, processor: 0.02), .init(mine: 2e6, voice: 1e9), hasVoice: false).count == 3)
    precondition(Overview.share([1: 1, 2: 5], [1: 2, 3: 9], over: 2, cores: 5) == 0.1 && Overview.share([:], [1: 2], over: 0, cores: 8) == 0)
    precondition(Overview.look(Overview.family()).memory > 1_000_000 && Overview.family().first == getpid())

    let group = UUID(), acts = [Act(heard: "x", what: "Read a file", detail: "", group: group), Act(heard: "x", what: "Held back: Signal is on your list of excluded apps", detail: "", group: group)]
    precondition(Overview.last(group, acts) == "Read a file" && Overview.last(UUID(), acts) == nil)

    let place = URL.temporaryDirectory.appending(path: "eris-check-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: place.appending(path: "voice"), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: place) }
    try Data(count: 50_000).write(to: place.appending(path: "a.db"))
    try Data(count: 200_000).write(to: place.appending(path: "voice/b"))
    let stored = Overview.stored(in: place)
    precondition(stored.mine == 50_000 && stored.voice == 200_000, "\(stored)")

    // It measures between start and stop, and nothing is left running afterwards.
    let meter = Meter()
    precondition(!meter.isRunning && meter.use == nil)
    meter.start(every: 0.05, folder: place)
    let end = Date() + 5
    while meter.use?.processor == nil || meter.stored == nil, Date() < end { RunLoop.main.run(until: Date() + 0.02) }
    precondition(meter.isRunning && meter.use!.memory > 0 && meter.stored != nil)
    meter.stop()
    var changes = 0
    let watch = meter.objectWillChange.sink { changes += 1 }
    RunLoop.main.run(until: Date() + 0.3)
    precondition(!meter.isRunning && changes == 0)
    watch.cancel()
}
