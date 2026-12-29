import AppKit
import CoreAudio

/// Everyday commands the app carries out itself, at once and without the AI. Whatever it isn't sure about is left to the AI.
enum Quick: Equatable {
    case volume(Int), change(Int), mute(Bool)
    case play, pause, next, previous
    case brighter, dimmer, scroll(down: Bool)
    case open(URL), quit(URL)
    case centre(isOpen: Bool) // its own window
    case workspace(Chronos.Item)
    static var showCentre: (Bool) -> Void = { _ in }
    case timer(Int, String), cancelTimer(String), timeLeft(String) // seconds, and which one: "pasta", "5 minute", "all" or nothing
    case time, date
    case summary(String), due(String) // of what time

    /// Several commands in one sentence only count if every one of them is known.
    static func all(in text: String, name: String = Settings.assistantName, learned: [String] = Settings.heardAs, apps: [String: URL] = installed()) -> [Quick]? {
        let said = plain(WakeWord.remainder(of: text, name: name, learned: learned))
        guard !said.isEmpty else { return nil }
        if let one = Quick(said, apps) { return [one] }
        let parts = said.replacing(" and then ", with: " and ").replacing(" then ", with: " and ").components(separatedBy: " and ")
        var known: [Quick] = []
        for part in parts {
            if let next = Quick(part, apps) { known.append(next) }
            else if case .open? = known.last, let next = Quick("open " + part, apps) { known.append(next) } // "open Notes and Mail"
            else { return nil }
        }
        // "Set a timer for 20 minutes, then stop the music" means later, and an app that is still opening can't be played or scrolled.
        let hasTimer = known.contains { if case .timer = $0 { true } else { false } }, hasOpen = known.contains { switch $0 { case .open, .workspace: true; default: false } }
        for command in known {
            switch command {
            case .timer: break
            case .play, .pause, .next, .previous, .scroll: if hasTimer || hasOpen { return nil }
            default: if hasTimer { return nil }
            }
        }
        return known
    }

    /// Without the words that mean nothing here.
    static func plain(_ said: String) -> String {
        said.replacing(#/\b(please|right now|now|just|for me|hey|ok|okay|um|uh)\b/#, with: " ").split(separator: " ").joined(separator: " ").replacing(#/^(can|could|would|will) you /#, with: "")
    }

    private init?(_ said: String, _ apps: [String: URL]) {
        if let match = Self.digits(said).wholeMatch(of: #/(?:(set|turn|put|change|lower|decrease|reduce|raise|increase) )?(?:the |my )?(?:volume|sound)(?: (up|down))?(?: (to|at|by))? (\d{1,3})(?: percent)?/#) {
            guard let level = Int(match.4), level <= 100 else { return nil }
            let isDown = match.2 == "down" || ["lower", "decrease", "reduce"].contains(match.1 ?? "")
            // "Up 10" and "by 10" are steps; "to 10", or a bare number, is the level itself.
            self = match.3 == "by" || match.2 != nil && match.3 == nil ? .change(isDown ? -level : level) : .volume(level)
        } else if said.wholeMatch(of: #/(?:(?:turn |put )?(?:the |my )?(?:volume|sound) up|turn up (?:the |my )?(?:volume|sound|music)|turn (?:it|the music) up|(?:make it )?louder|(?:raise|increase) the volume)(?: a (?:bit|little|little bit|notch))?/#) != nil {
            self = .change(12)
        } else if said.wholeMatch(of: #/(?:(?:turn |put )?(?:the |my )?(?:volume|sound) down|turn down (?:the |my )?(?:volume|sound|music)|turn (?:it|the music) down|(?:make it )?quieter|(?:lower|decrease|reduce) the volume)(?: a (?:bit|little|little bit|notch))?/#) != nil {
            self = .change(-12)
        } else if said.wholeMatch(of: #/mute(?: (?:it|(?:the |my )?(?:sound|volume|mac|computer|music)))?/#) != nil {
            self = .mute(true)
        } else if said.wholeMatch(of: #/unmute(?: (?:it|(?:the |my )?(?:sound|volume|mac|computer|music)))?/#) != nil {
            self = .mute(false)
        } else if said.wholeMatch(of: #/(?:pause|stop) (?:the |my |this )?(?:music|song|video|podcast|playback)|pause(?: it)?|stop playing|turn off the music|turn the music off/#) != nil {
            self = .pause
        } else if said.wholeMatch(of: #/(?:play|resume|unpause|continue) (?:the |my |this )?(?:music|song|video|podcast|playback)|play|resume|unpause/#) != nil {
            self = .play
        } else if said.wholeMatch(of: #/(?:play |skip to |go to )?(?:the )?next (?:song|track)|next|skip(?: (?:it|this|that|(?:the |this )?(?:song|track)))?/#) != nil {
            self = .next
        } else if said.wholeMatch(of: #/(?:play |go back to |go to )?(?:the )?(?:previous|last) (?:song|track)|previous|go back a (?:song|track)/#) != nil {
            self = .previous
        } else if said.wholeMatch(of: #/(?:turn )?(?:the )?(?:screen )?brightness up|turn up the brightness|(?:increase|raise) the brightness|(?:make it |make the screen )?brighter/#) != nil {
            self = .brighter
        } else if said.wholeMatch(of: #/(?:turn )?(?:the )?(?:screen )?brightness down|turn down the brightness|(?:decrease|lower) the brightness|(?:make it |make the screen )?dimmer|dim the screen/#) != nil {
            self = .dimmer
        } else if let match = said.wholeMatch(of: #/scroll (up|down)(?: a (?:bit|little|page))?(?: (?:in|on) (?:this|the) (?:window|page))?/#) {
            self = .scroll(down: match.1 == "down")
        } else if said.wholeMatch(of: #/what time is it|(?:what|what is|tell me) the time|(?:do you know|tell me) what time it is/#) != nil {
            self = .time
        } else if said.wholeMatch(of: #/what (?:day|date) is it(?: today)?|(?:what|what is) the day(?: today)?|(?:what|what is) the date(?: today)?|(?:what|what is) today date/#) != nil {
            self = .date
        } else if let match = said.wholeMatch(of: #/(?:cancel|stop|delete|clear|remove|turn off) (?:(all|both) )?(?:of )?(?:the |my )?(?:(.+) )?(timers?)/#) {
            self = .cancelTimer(match.1 != nil || match.3 == "timers" && match.2 == nil ? "all" : String(match.2 ?? ""))
        } else if let match = said.wholeMatch(of: #/how (?:long|much time|much) (?:is |do i have |have i got )?(?:left|remaining)(?: (?:on|in|for) (?:the |my )?(?:(.+) )?timers?)?/#) {
            self = .timeLeft(String(match.1 ?? ""))
        } else if let match = said.wholeMatch(of: #/how (?:long|much time) (?:does |has )?(?:the |my )?(?:(.+) )?timer(?: have| got)? left/#) {
            self = .timeLeft(String(match.1 ?? ""))
        } else if let match = said.wholeMatch(of: #/(?:(?:set|start|make|create|put on|give me|i need) )?(?:me )?(?:an? |the |my |another )?(?:new |second )?(?:(\w+(?: \w+)?) )?timer (?:for |of |to )?(.+)/#), let seconds = Self.seconds(in: String(match.2)) {
            let label = String(match.1 ?? "")
            guard !["cancel", "stop", "pause", "reset", "restart", "extend", "add", "no", "not", "don", "dont", "resume", "delete", "clear", "remove", "change", "is", "was", "how"].contains(label.split(separator: " ").first.map(String.init) ?? "") else { return nil }
            self = .timer(seconds, label)
        } else if let match = said.wholeMatch(of: #/(?:(?:set|start|make|create|put on|give me|i need) )?(?:me )?(?:an? |the |my |another )?(.+?) timer/#), let seconds = Self.seconds(in: String(match.1)) {
            self = .timer(seconds, "")
        } else if let span = Summary.span(in: said) {
            self = .summary(span)
        } else if let span = Deadlines.span(in: said) {
            self = .due(span)
        } else if let match = said.wholeMatch(of: #/(open|launch|show|bring up|pull up|close|hide)(?: up)?(?: me)? (?:the |your |my )?command cent(?:re|er)(?: window)?/#) {
            self = .centre(isOpen: !["close", "hide"].contains(match.1))
        } else if let match = said.wholeMatch(of: #/(?:open|launch)(?: up)? (?:the |my )?(.+?)(?: app| application)?/#), let app = Self.app(String(match.1), in: apps) {
            self = .open(app)
        } else if let match = said.wholeMatch(of: #/quit (?:the )?(.+?)(?: app| application)?/#), let app = Self.app(String(match.1), in: apps) {
            self = .quit(app)
        } else if let item = Workspaces.opened(by: said) {
            self = .workspace(item)
        } else { return nil }
    }

    // MARK: Understanding

    /// "Twenty five" gives "25".
    private static func digits(_ text: String) -> String {
        var rest = " \(text) "
        let ones = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen",
                    "sixteen", "seventeen", "eighteen", "nineteen"], tens = ["twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]
        for (t, ten) in tens.enumerated() {
            for (o, one) in ones.prefix(9).enumerated() { rest = rest.replacing(" \(ten) \(one) ", with: " \((t + 2) * 10 + o + 1) ") }
            rest = rest.replacing(" \(ten) ", with: " \((t + 2) * 10) ")
        }
        for (o, one) in ones.enumerated() { rest = rest.replacing(" \(one) ", with: " \(o + 1) ") }
        return rest.trimmingCharacters(in: .whitespaces)
    }

    /// "1 hour and 30 minutes", "half an hour", "five minutes". Nil if there is anything else in it.
    static func seconds(in text: String) -> Int? {
        let plain = " \(text) ".replacing(" and a half hours ", with: " hours 30 minutes ").replacing(" and a half minutes ", with: " minutes 30 seconds ")
            .replacing(" an hour and a half ", with: " 90 minutes ").replacing(" a minute and a half ", with: " 90 seconds ")
            .replacing(#/ (a )?quarter of an hour /#, with: " 15 minutes ")
            .replacing(" half an hour ", with: " 30 minutes ").replacing(" half hour ", with: " 30 minutes ").replacing(" half a minute ", with: " 30 seconds ")
            .replacing(" an hour ", with: " 1 hour ").replacing(" a minute ", with: " 1 minute ").replacing(" and ", with: " ")
        let rest = digits(plain)
        guard let match = rest.wholeMatch(of: #/(?:(\d{1,2}) hours?)? ?(?:(\d{1,3}) (?:minutes?|mins?))? ?(?:(\d{1,3}) (?:seconds?|secs?))?/#) else { return nil }
        let total = (match.1.flatMap { Int($0) } ?? 0) * 3600 + (match.2.flatMap { Int($0) } ?? 0) * 60 + (match.3.flatMap { Int($0) } ?? 0)
        return total > 0 && total <= 24 * 3600 ? total : nil
    }

    private static func app(_ name: String, in apps: [String: URL]) -> URL? {
        if let exact = apps[name] ?? apps.first(where: { $0.key.replacing(" ", with: "") == name.replacing(" ", with: "") })?.value { return exact }
        if name == "settings" { return apps["system settings"] }
        if ["code", "vs code"].contains(name) { return apps["visual studio code"] }
        if let made = ["microsoft", "google", "adobe"].lazy.compactMap({ apps[$0 + " " + name] }).first { return made }
        // "Brave" for Brave Browser. Not for macOS's own apps: "photo" or "time" shouldn't open Photo Booth or Time Machine.
        let longer = apps.filter { $0.key.hasPrefix(name + " ") && !$0.value.path.hasPrefix("/System/") }
        return name.count > 3 && longer.count == 1 ? longer.first?.value : nil
    }

    private static var known: (at: Date, apps: [String: URL]) = (.distantPast, [:])
    static func installed() -> [String: URL] {
        if Date().timeIntervalSince(known.at) < 60 { return known.apps }
        let folders = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities", FileManager.default.homeDirectoryForCurrentUser.path + "/Applications"]
        var apps = ["finder": URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")]
        for folder in folders {
            for file in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where file.hasSuffix(".app") {
                let name = WakeWord.words(String(file.dropLast(4)))
                if apps[name] == nil { apps[name] = URL(fileURLWithPath: folder + "/" + file) }
            }
        }
        known = (Date(), apps)
        return apps
    }

    // MARK: Doing

    /// What to show, and whether to say it too.
    struct Outcome { var caption = "Done", isSpoken = false, told: String? } // `told` is for the AI, if it should not get all of it

    /// Nil if it can't be done this way, so that the AI can try.
    func run(_ timers: Timers) -> Outcome? {
        switch self {
        case .volume(let level): return Self.script("set volume output volume \(level) without output muted") == nil ? nil : Outcome(caption: "Volume \(level)%")
        case .change(let step):
            guard let now = Self.script("output volume of (get volume settings)"), now.descriptorType != typeType else { return nil } // a screen without its own volume
            return Quick.volume(min(100, max(0, Int(now.int32Value) + step))).run(timers)
        case .mute(let isMuted): return Self.script("set volume \(isMuted ? "with" : "without") output muted") == nil ? nil : Outcome()
        // One key does both, so look first which of the two it would do.
        case .play: return Self.isPlaying ? nil : Self.press(media: 16)
        case .pause: return Self.isPlaying ? Self.press(media: 16) : nil
        case .next: return Self.press(media: 17)
        case .previous: return Self.press(media: 18)
        case .brighter: return Self.press(key: 144, times: 3)
        case .dimmer: return Self.press(key: 145, times: 3)
        case .scroll(let down): return NSApp.isActive || NSWorkspace.shared.frontmostApplication.map { (try? Look.allow($0.localizedName ?? "", "", id: $0.bundleIdentifier ?? "")) == nil } ?? true ? nil : Self.press(key: down ? 121 : 116)
        case .open(let app):
            NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration()) { _, error in if let error { Diagnostics.add("an app did not open", "Opening an app: \(error.localizedDescription)") } }
            return Outcome()
        case .workspace(let item): return Workspaces.start(item)
        case .centre(let isOpen):
            Self.showCentre(isOpen)
            return Outcome()
        case .quit(let app):
            guard let running = NSWorkspace.shared.runningApplications.first(where: { $0.bundleURL?.standardizedFileURL == app.standardizedFileURL }), running != .current else { return nil }
            return running.terminate() ? Outcome() : nil // it still asks about unsaved work
        case .timer(let seconds, let label):
            timers.start(seconds, label)
            return Outcome(caption: "Timer set for \(Timers.spoken(seconds))")
        case .cancelTimer(let which): return timers.cancel(which)
        case .timeLeft(let which): return which.isEmpty && timers.isEmpty ? nil : Outcome(caption: timers.left(which), isSpoken: true)
        case .time: return Outcome(caption: "It's \(Date().formatted(date: .omitted, time: .shortened)).", isSpoken: true)
        case .summary(let span): return Outcome(caption: Summary.text(span), isSpoken: true, told: "it gave a summary of \(span)")
        case .due(let span): return Outcome(caption: Deadlines.text(span), isSpoken: true)
        case .date: return Outcome(caption: "It's \(Date().formatted(.dateTime.weekday(.wide).day().month(.wide))).", isSpoken: true)
        }
    }

    private static func script(_ source: String) -> NSAppleEventDescriptor? {
        var error: NSDictionary?
        return NSAppleScript(source: source)?.executeAndReturnError(&error)
    }

    /// Whether another app is playing something right now. An app that also uses the microphone is in a call.
    static var isPlaying: Bool { !sounds { _, isPlaying, isRecording, pid in isPlaying && !isRecording && pid != getpid() }.isEmpty }
    /// The programs that play or record something right now and fit.
    static func sounds(_ fits: (AudioObjectID, _ isPlaying: Bool, _ isRecording: Bool, pid_t) -> Bool) -> [AudioObjectID] {
        func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
            AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        }
        let system = AudioObjectID(kAudioObjectSystemObject)
        var list = address(kAudioHardwarePropertyProcessObjectList), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &list, 0, nil, &size) == noErr else { return [] }
        var processes = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &list, 0, nil, &size, &processes) == noErr else { return [] }
        return processes.filter { process in
            var running = address(kAudioProcessPropertyIsRunningOutput), recording = address(kAudioProcessPropertyIsRunningInput), owner = address(kAudioProcessPropertyPID)
            var isRunning: UInt32 = 0, isRecording: UInt32 = 0, pid: pid_t = 0, size = UInt32(MemoryLayout<UInt32>.size)
            AudioObjectGetPropertyData(process, &running, 0, nil, &size, &isRunning)
            AudioObjectGetPropertyData(process, &recording, 0, nil, &size, &isRecording)
            AudioObjectGetPropertyData(process, &owner, 0, nil, &size, &pid)
            return fits(process, isRunning != 0, isRecording != 0, pid)
        }
    }

    /// Pressing keys needs the Accessibility permission.
    private static func press(media key: Int) -> Outcome? {
        guard AXIsProcessTrusted() else { return nil }
        for state in [0xa, 0xb] { // down, up
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)), timestamp: 0, windowNumber: 0, context: nil,
                               subtype: 8, data1: key << 16 | state << 8, data2: -1)?.cgEvent?.post(tap: .cghidEventTap)
        }
        return Outcome()
    }
    private static func press(key: CGKeyCode, times: Int = 1) -> Outcome? {
        guard AXIsProcessTrusted() else { return nil }
        for _ in 0..<times { for isDown in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: isDown)?.post(tap: .cghidEventTap) } }
        return Outcome()
    }
}

final class Timers {
    private struct Running { var id = UUID(), end: Date, seconds: Int, name: String; var inPrivate = PrivateSession.isOn }
    private var running: [Running] = []
    var onRing: (String) -> Void = { _ in }
    var isEmpty: Bool { running.isEmpty }
    var isKept = false // on the disk, so that they outlast the app. Not for private ones
    func endPrivate() { running.removeAll(where: \.inPrivate) }

    func start(_ seconds: Int, _ label: String) {
        // "5 minute timer"
        let timer = Running(end: Date() + Double(seconds), seconds: seconds, name: "\(label.isEmpty ? Self.spoken(seconds).replacing(#/s\b/#, with: "") : label) timer")
        if isKept, !timer.inPrivate { Forge.write("the timer") { try $0.run("insert into timers values (?, ?, ?, ?)", timer.id.uuidString, timer.end.timeIntervalSince1970, Double(seconds), timer.name) } }
        run(timer)
    }
    private func run(_ timer: Running) {
        running.append(timer)
        DispatchQueue.main.asyncAfter(wallDeadline: .now() + max(0, timer.end.timeIntervalSinceNow)) { [weak self] in // by the clock, also if the Mac slept
            guard let self, self.running.contains(where: { $0.id == timer.id }) else { return }
            self.running.removeAll { $0.id == timer.id }
            self.forget([timer])
            self.onRing(timer.name)
        }
    }
    private func forget(_ timers: [Running]) {
        let ids = timers.filter { !$0.inPrivate }.map(\.id.uuidString)
        if isKept, !ids.isEmpty { Forge.write("that the timer is over") { database in for id in ids { try database.run("delete from timers where id = ?", id) } } }
    }

    /// Those from before the app was closed. Returns the ones that ended meanwhile, as something to say.
    func load(now: Date = Date()) -> [String] {
        isKept = true
        guard FileManager.default.fileExists(atPath: Forge.file.path), let rows = try? Forge.open().run("select id, ends, seconds, name from timers order by ends") else { return [] }
        var over: [Running] = []
        for row in rows {
            guard let id = (row[0] as? String).flatMap(UUID.init), let end = row[1] as? Double, let seconds = row[2] as? Double, let name = row[3] as? String else { continue }
            let timer = Running(id: id, end: Date(timeIntervalSince1970: end), seconds: Int(seconds), name: name, inPrivate: false)
            if timer.end <= now { over.append(timer) } else { run(timer) }
        }
        forget(over)
        return over.map { "Your \($0.name) was up at \($0.end.formatted(date: Calendar.current.isDate($0.end, inSameDayAs: now) ? .omitted : .abbreviated, time: .shortened)), while I was closed." }
    }

    /// The timers meant by "pasta", "5 minute", or nothing for all of them.
    private func find(_ which: String) -> [Running] {
        which.isEmpty || which == "all" ? running : running.filter { $0.name == which + " timer" || $0.seconds == Quick.seconds(in: which) }
    }
    private func missing(_ which: String) -> String {
        running.isEmpty ? "No timer is running." : "I have no \(which) timer, only the \(names(running))."
    }
    private func names(_ timers: [Running]) -> String { timers.map(\.name).formatted(.list(type: .and)) }

    func cancel(_ which: String) -> Quick.Outcome {
        let found = find(which)
        if found.isEmpty { return Quick.Outcome(caption: missing(which), isSpoken: true) }
        if which != "all", found.count > 1 { return Quick.Outcome(caption: "Which one? Say “cancel the \(found[0].name)”, or “cancel all timers”. I have the \(names(found)).", isSpoken: true) }
        running.removeAll { timer in found.contains { $0.id == timer.id } }
        forget(found)
        return Quick.Outcome(caption: "Cancelled the \(names(found))")
    }

    func left(_ which: String) -> String {
        let found = find(which).sorted { $0.end < $1.end }
        if found.isEmpty { return missing(which) }
        return found.map { timer in
            let left = Self.spoken(max(1, Int(timer.end.timeIntervalSinceNow.rounded()))) + " left"
            return found.count == 1 ? left.capitalizedFirst + "." : "\(left.capitalizedFirst) on the \(timer.name)."
        }.joined(separator: " ")
    }

    static func spoken(_ seconds: Int) -> String {
        let parts = [(seconds / 3600, "hour"), (seconds / 60 % 60, "minute"), (seconds % 60, "second")].filter { $0.0 > 0 }
        return parts.isEmpty ? "no time" : parts.map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }.joined(separator: " and ")
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// Whether a sentence sounds finished, to answer sooner without cutting anyone off.
enum Ending {
    case name, command, sentence, unclear, open // open: it stops on a word like "and", so more must follow

    init(_ text: String, name: String = Settings.assistantName, learned: [String] = Settings.heardAs, apps: [String: URL] = Quick.installed()) {
        let said = WakeWord.remainder(of: text, name: name, learned: learned).split(separator: " ").map(String.init)
        let more: Set<String> = ["and", "or", "but", "so", "because", "then", "the", "a", "an", "to", "for", "of", "with", "at", "from", "about", "into", "like", "my", "your", "our", "his",
                                 "their", "if", "when", "which", "um", "uh", "called", "named", "saying", "says", "also", "plus", "between", "than", "as"]
        let maybe: Set<String> = ["in", "on", "by", "that", "this", "is", "are", "was", "whether", "who", "me", "all", "some", "not", "it", "where", "how"] // more may follow
        if WakeWord.isAll(of: text, name: name, learned: learned) { self = .name }
        else if Quick.all(in: text, name: name, learned: learned, apps: apps) != nil { self = .command }
        else if said.last.map(more.contains) ?? false { self = .open }
        else if said.last.map(maybe.contains) ?? false { self = .unclear }
        else if said.count > 2, let first = said.first, WakeWord.isCommon(first) || ["can", "could", "would", "will", "is", "are", "do", "does", "did", "where", "which"].contains(first) { self = .sentence }
        else { self = .unclear }
    }

    /// How long to wait after the last word. The setting is the usual wait.
    func wait(_ usual: Double) -> Double {
        switch self {
        case .name: min(usual, 1.1) // then she answers. Whoever goes on after it rarely takes longer
        case .command: min(usual, max(0.7, usual * 0.5)) // someone who chose a long wait still gets more time
        case .sentence: min(usual, max(1.1, usual * 0.75))
        case .unclear: usual
        case .open: max(usual + 0.7, 1.6)
        }
    }
}
