import AVFoundation
import Speech
import SwiftUI

/// Things to try, with real sentences. Each ticks itself off when it was done, in the tour or without it.
enum Tour: String, CaseIterable {
    case talk, timer, note, ask, look, day, stop

    var title: String {
        switch self {
        case .talk: "Talk to me"
        case .timer: "Set a timer"
        case .note: "Let me remember something"
        case .ask: "Ask anything"
        case .look: "Show me a window"
        case .day: "Look back"
        case .stop: "Stop me"
        }
    }
    var sentence: String {
        switch self {
        case .talk: "What time is it?"
        case .timer: "Set a timer for one minute"
        case .note: "Remember that my bins go out on Tuesday"
        case .ask: "Explain a solar eclipse in two sentences"
        case .look: "What does this window say?"
        case .day: "What did I do today?"
        case .stop: "Stop everything"
        }
    }
    var hint: String {
        switch self {
        case .talk: Settings.wakeWord ? "Say “\(Settings.assistantName)” first, or hold ⌥ until the orb listens." : "Hold ⌥ until the orb listens, and let go when you have said it."
        case .timer: "Said or typed. For this I need no AI."
        case .note: "It shows up under Memory, where you can change or delete it."
        case .ask: "Your AI answers this one."
        case .look: "Open another app first. macOS asks once whether I may see the screen."
        case .day: "From what I kept on this Mac. Nothing is sent."
        case .stop: "Ends all I'm doing, in every app also with ⌃⌘⎋."
        }
    }

    static var done: Set<String> { Set(Settings.store.stringArray(forKey: "tourDone") ?? []) }
    static func did(_ step: Tour) {
        guard Settings.onboarded, !PrivateSession.isOn, !done.contains(step.rawValue) else { return }
        Settings.store.set(done.union([step.rawValue]).sorted(), forKey: "tourDone")
    }
    /// Some steps end as a line of the activity.
    static func saw(_ act: Act?) {
        guard let act, act.isPrivate != true, !act.isHeld else { return }
        if act.what == "Remembered something" { did(.note) } else if ["Looked at a window", "Read a window"].contains(act.what) { did(.look) }
    }
}

/// "Something isn't working": looks at one part after the other, repairs nothing, and offers the one step that helps.
final class Checkup: ObservableObject {
    enum Fix { case permission, install, ai, settings, network }
    struct Facts {
        var hasMicrophone = true, gone = "" // the chosen one, if it isn't there
        var permission = "" // what is missing: "microphone" or "speech"
        var voice = "" // or "missing", "failed", "silent"
        var ai = Provider.claude, trouble: Trouble?, command: String?
        var isOffline = false, needsInternet = true
        var connections = 0, broken: [String] = []
    }
    struct Line: Equatable { let part: String, isFine: Bool, words: String; var fix: Fix? }

    static let shared = Checkup()
    @Published var isOn = false
    @Published private(set) var lines: [Line] = []
    @Published private(set) var isLooking = false
    private(set) var facts = Facts()
    var own: () -> (hasVoiceFailed: Bool, isOffline: Bool) = { (false, false) } // what only the app knows

    static func lines(_ facts: Facts) -> [Line] {
        func quoted(_ name: String) -> String { "“\(name.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(40))”" }
        let waits = facts.isOffline && facts.needsInternet && [nil, .unreachable].contains(facts.trouble)
        return [
            !facts.hasMicrophone ? Line(part: "Microphone", isFine: false, words: "I can't find one. Connect one, or type to me.")
                : Line(part: "Microphone", isFine: true, words: facts.gone.isEmpty ? "There is one. To see whether it hears you, press Test in the settings, under Listening." : "\(quoted(facts.gone)) isn't connected, so I use another one."),
            facts.permission.isEmpty ? Line(part: "Permission", isFine: true, words: "I may listen.")
                : Line(part: "Permission", isFine: false, words: facts.permission == "speech" ? "macOS doesn't let me turn speech into text." : "macOS doesn't let me use the microphone.", fix: .permission),
            ["missing", "failed"].contains(facts.voice) ? Line(part: "Voice", isFine: false, words: facts.voice == "failed" ? "It stopped working, so I show my answers. Installing me again should fix it." : "It isn't installed, so I only show my answers.", fix: .install)
                : Line(part: "Voice", isFine: true, words: facts.voice == "silent" ? "Silent mode is on, so I show answers instead of speaking." : "It is installed."),
            waits ? Line(part: "AI", isFine: false, words: "\(facts.ai.title) waits for the internet.")
                : facts.trouble.map { Line(part: "AI", isFine: false, words: facts.command?.isEmpty == false ? $0.title(for: facts.ai) + "." : $0.words(for: facts.ai), fix: facts.command.map { $0.isEmpty ? .settings : .ai }) }
                ?? Line(part: "AI", isFine: true, words: "\(facts.ai.title) is ready."),
            !facts.isOffline ? Line(part: "Internet", isFine: true, words: "This Mac is connected.")
                : facts.needsInternet ? Line(part: "Internet", isFine: false, words: "This Mac is offline.", fix: .network) : Line(part: "Internet", isFine: true, words: "This Mac is offline. Your AI doesn't need it."),
            facts.broken.isEmpty ? Line(part: "Connections", isFine: true, words: facts.connections == 0 ? "Nothing is connected." : "I know of no problem with them.")
                : Line(part: "Connections", isFine: false, words: "The last time, \(quoted(facts.broken[0])) didn't work\(facts.broken.count > 1 ? ", and \(facts.broken.count - 1) more" : ""). Look under Connections in the settings.", fix: .settings),
        ]
    }
    /// The first trouble that a step can end.
    static func fix(in lines: [Line]) -> Line? { lines.first { !$0.isFine && $0.fix != nil } }

    func start() {
        isOn = true
        guard !isLooking else { return }
        (isLooking, lines) = (true, [])
        let provider = Settings.provider, own = own()
        DispatchQueue.global(qos: .userInitiated).async {
            let all = Microphones.all(), missing = provider.missing(), connections = Connections.all.filter(\.isOn)
            let python = URL.applicationSupportDirectory.appending(path: "Eris/voice/.venv/bin/python")
            var facts = Facts(hasMicrophone: !all.isEmpty, ai: provider, trouble: missing?.trouble, command: missing?.command, isOffline: own.isOffline, needsInternet: provider.needsInternet)
            if !Settings.microphone.isEmpty, Microphones.pick(Settings.microphone, Settings.microphoneName, among: all) == nil { facts.gone = Settings.microphoneName }
            facts.permission = AVCaptureDevice.authorizationStatus(for: .audio) != .authorized ? "microphone" : SFSpeechRecognizer.authorizationStatus() != .authorized ? "speech" : ""
            facts.voice = !FileManager.default.isExecutableFile(atPath: python.path) ? "missing" : own.hasVoiceFailed ? "failed" : Settings.silentMode ? "silent" : ""
            (facts.connections, facts.broken) = (connections.count, connections.filter { !Connections.health($0.id).isEmpty }.map(\.name))
            DispatchQueue.main.async { [facts] in
                var facts = facts
                if facts.trouble == nil { facts.trouble = Health.problem(provider)?.trouble } // such as a used-up plan
                (self.facts, self.lines, self.isLooking) = (facts, Self.lines(facts), false)
            }
        }
    }

    var button: String {
        switch Self.fix(in: lines)?.fix {
        case .permission: "Allow…"
        case .install: "Install again…"
        case .ai: facts.trouble?.fix ?? "Set up…"
        case .network: "Network settings…"
        default: "Open the settings"
        }
    }
    /// Only after a click.
    func help() {
        switch Self.fix(in: lines)?.fix {
        case .permission:
            if facts.permission == "microphone", AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined { return AVCaptureDevice.requestAccess(for: .audio) { _ in } }
            if facts.permission == "speech", SFSpeechRecognizer.authorizationStatus() == .notDetermined { return SFSpeechRecognizer.requestAuthorization { _ in } }
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(facts.permission == "speech" ? "Privacy_SpeechRecognition" : "Privacy_Microphone")")!)
        case .install: Updates.install()
        case .ai: if let command = facts.command { runInTerminal(command) }
        case .network: NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.network")!)
        case .settings: Settings.store.set(true, forKey: "showSettings")
        case nil: break
        }
    }
}

enum Helping {
    /// "Show me around" is the tour, "something isn't working" the check-up. Only as a whole sentence: "the printer isn't working" is for the AI.
    static func wish(in text: String, name: String = Settings.assistantName, learned: [String] = Settings.heardAs) -> String? {
        let said = WakeWord.remainder(of: text, name: name, learned: learned).replacing(#/^(please|can you|could you) | please$/#, with: "")
        if said.wholeMatch(of: #/show me around|(give me|show me|start|take|continue|open) (a|the) (short |quick )?tour|what can i try/#) != nil { return "tour" }
        return said.wholeMatch(of: #/something( isn t| is not| not) (working|right)( with you)?|something( is| s)? wrong with you|(you re|you are) not working|you (don t|do not) work|check yourself|why (can t|don t) you hear me|what( s| is)? wrong with you/#) != nil ? "checkup" : nil
    }
    static func open(_ part: String) {
        Settings.store.set(true, forKey: "showChat")
        if part == "tour" { Checkup.shared.isOn = false; Settings.store.set(true, forKey: "tourOpen") } else { Checkup.shared.start() }
    }
    static func reply(_ part: String) -> String {
        part == "tour" ? "Seven things to try are on the left of my window. I tick them off as you do them." : "I'm looking at one part after the other. What I find is on the left of my window."
    }
}

/// Above the conversation: the check-up while it is open, otherwise the tour until it is left.
struct HelpCards: View {
    @ObservedObject var state: OrbState
    @ObservedObject var checkup = Checkup.shared
    @AppStorage("tourOpen") private var isTourOpen = false

    var body: some View {
        if checkup.isOn {
            CheckupCard(lines: checkup.lines, isLooking: checkup.isLooking, button: checkup.button, help: checkup.help, again: checkup.start) { checkup.isOn = false }
        } else if isTourOpen { TourCard(isPrivate: state.isPrivate) { isTourOpen = false } }
    }
}

struct TourCard: View {
    let isPrivate: Bool
    let close: () -> Void
    @State private var done = Tour.done

    var body: some View {
        let next = Tour.allCases.first { !done.contains($0.rawValue) }
        HelpCard(title: next == nil ? "You know your way around" : "Things to try", close: close) {
            ForEach(Tour.allCases, id: \.self) { step in
                let isDone = done.contains(step.rawValue)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: isDone ? "checkmark.circle.fill" : "circle").foregroundStyle(isDone ? accent : .white.opacity(0.5)).font(.system(size: 11))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(step.title).foregroundStyle(.white.opacity(isDone ? 0.55 : 0.92))
                        if step == next {
                            Text("“\(step.sentence)”").foregroundStyle(accent)
                            Text(step.hint).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(isDone ? step.title : "\(step.title): \(step.sentence) \(step.hint)").accessibilityValue(isDone ? "Done" : "To do")
            }
            Text(isPrivate ? "In a private session I tick nothing off." : next == nil ? "There is more under Skills and Connections." : "Leave it whenever you like. “Show me around” brings it back.")
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: DispatchQueue.main)) { _ in if done != Tour.done { done = Tour.done } }
    }
}

struct CheckupCard: View {
    let lines: [Checkup.Line], isLooking: Bool, button: String
    let help: () -> Void, again: () -> Void, close: () -> Void

    var body: some View {
        let isFine = lines.allSatisfy(\.isFine)
        HelpCard(title: isLooking ? "Looking…" : isFine ? "Everything I can check works" : "This is what I found", close: close) {
            if isLooking { ProgressView().controlSize(.small).accessibilityLabel("Looking") }
            ForEach(lines, id: \.part) { line in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: line.isFine ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(line.isFine ? accent : warning).font(.system(size: 11))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.part).foregroundStyle(.white.opacity(0.92))
                        Text(line.words).font(.system(size: 11)).foregroundStyle(line.isFine ? .white.opacity(0.6) : warning)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(line.part): \(line.words)").accessibilityValue(line.isFine ? "Fine" : "Needs attention")
            }
            if !isLooking {
                HStack(spacing: 8) {
                    if Checkup.fix(in: lines) != nil { Chip(title: button, color: warning, action: help) }
                    Chip(title: "Check again", action: again)
                }
            }
        }
    }
}

private struct HelpCard<Content: View>: View {
    let title: String
    let close: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.7)).frame(width: 20, height: 20) }
                    .buttonStyle(SoftButton()).help("Close").accessibilityLabel("Close: \(title)")
            }
            content()
        }
        .font(.system(size: 12))
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// In the settings, where both are found again.
struct HelpRows: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            row("New here?", "Show me around", "tour")
            row("Something isn't working", "Check", "checkup")
        }
    }
    private func row(_ title: String, _ button: String, _ part: String) -> some View {
        HStack {
            Text(title).lineLimit(1)
            Spacer(minLength: 8)
            Chip(title: button) { Helping.open(part) }.accessibilityLabel("\(title): \(button)")
        }
    }
}

/// With made-up facts. Nothing is asked, opened or repaired.
func helpingCheck(_ file: String) throws {
    guard let start = (try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: file))) as? [String: Any])?["start"] as? [String: Any],
          let wishes = start["wishes"] as? [String: String], let tour = start["tour"] as? [String], let checkups = start["checkup"] as? [[Any]] else { preconditionFailure("tests/interface.json") }
    for (text, wanted) in wishes { precondition(Helping.wish(in: text, name: "Eris", learned: []) ?? "" == wanted, text) }
    precondition(Tour.allCases.map(\.sentence) == tour)
    // Each sentence does what the tour promises.
    let isTimer = Quick.all(in: Tour.timer.sentence)?.contains { if case .timer(60, _) = $0 { true } else { false } } ?? false
    precondition(Quick.all(in: Tour.talk.sentence) == [.time] && isTimer && Look.isAsked(Tour.look.sentence, name: "Eris", learned: []) && Reading.wish(in: Tour.look.sentence) == nil)
    precondition(Timeline.wish(in: Tour.day.sentence) != nil && Halt(Tour.stop.sentence) == .everything && Quick.all(in: Tour.ask.sentence) == nil && Quick.all(in: Tour.note.sentence) == nil)
    let troubles: [String: Trouble] = ["signed_out": .signedOut, "limit": .limit, "unreachable": .unreachable, "no_address": .noAddress], fixes: [Checkup.Fix: String] = [.permission: "permission", .install: "install", .ai: "ai", .settings: "settings", .network: "network"]
    for one in checkups {
        let from = one[0] as! [String: Any]
        var facts = Checkup.Facts()
        facts.hasMicrophone = from["microphone"] as? Bool ?? true
        facts.gone = from["gone"] as? String ?? ""
        facts.permission = from["permission"] as? String ?? ""
        facts.voice = from["voice"] as? String ?? ""
        facts.trouble = (from["trouble"] as? String).map { troubles[$0]! }
        facts.command = from["command"] as? String
        facts.isOffline = from["offline"] as? Bool ?? false
        facts.needsInternet = from["needs"] as? Bool ?? true
        facts.broken = from["broken"] as? [String] ?? []
        let lines = Checkup.lines(facts), wrong = lines.filter { !$0.isFine }
        precondition(lines.count == 6 && wrong.map(\.part) == one[1] as! [String] && (Checkup.fix(in: lines)?.fix).map { fixes[$0]! } ?? "" == one[2] as! String, "\(from): \(wrong)")
        precondition(lines.contains { $0.words.contains(one[3] as! String) }, "\(from): \(lines)")
    }
}
