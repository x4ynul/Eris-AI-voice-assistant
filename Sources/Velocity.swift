import Foundation

/// Main queue only. Scope follows synchronous routing. Jobs and the speaker retain
/// their own reference after that scope returns, including across interruptions.
final class Velocity {
    enum Stage: String {
        case endpoint, transcript, typed, routed, localDone, connect, context, prepared
        case ready, submitted, firstText, sentence, tts, pcm, playback, output, providerDone
        case retry, stop, interrupted, cancelled, total, dispatchEnd
    }
    static var current: Velocity?
    static var recent: [Velocity] = []
    let id = UUID()
    private let start: UInt64
    private(set) var marks: [Stage: Double] = [:]
    // A duration, separate from the timeline because warming can precede speech.
    var initMS: Double?
    var pending = false
    var playing = false

    init(lastVoice: UInt64? = nil) {
        start = lastVoice ?? DispatchTime.now().uptimeNanoseconds
    }

    func mark(_ stage: Stage) {
        guard marks[.total] == nil, marks[stage] == nil else { return }
        marks[stage] = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
    }

    func route<T>(_ work: () -> T) -> T {
        let previous = Self.current
        Self.current = self
        if !PrivateSession.isOn { Self.recent = Array((Self.recent + [self]).suffix(5)) }
        defer {
            Self.current = previous
            mark(.dispatchEnd)
            finishIfIdle()
        }
        return work()
    }

    func finishIfIdle() {
        if !pending && !playing { mark(.total) }
    }

    var report: String {
        let fields = marks.sorted { $0.value < $1.value }.map {
            "\($0.key.rawValue)=\(String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), $0.value))"
        }
        return "velocity \(id) ms " + fields.joined(separator: " ") +
            (initMS.map { " initMS=" + String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), $0) } ?? "")
    }
}

/// Fixed fixtures only. No microphone, network, provider process or speaker.
func velocityBenchmark() {
    while readLine() != nil {
        let local = Velocity()
        local.route {
            guard let commands = Quick.all(in: "What time is it?", name: "Eris", learned: [], apps: [:]),
                  commands == [.time] else { fatalError("local route") }
            local.mark(.routed)
            precondition(commands[0].run(Timers())?.isSpoken == true)
        }
        let ai = Velocity()
        precondition(!Provider.input("Test").isEmpty)
        ai.mark(.submitted)
        let line = Data(#"{"type":"stream_event","event":{"delta":{"text":"Ready. "}}}"#.utf8)
        guard case .delta(let text) = Provider.claude.parse(line).first else { fatalError("mock delta") }
        ai.mark(.firstText)
        precondition(completeSentences(Memory.visible(text)) > 0)
        ai.mark(.sentence)
        precondition(ai.id != local.id && Velocity.current == nil)
        print("\(local.marks[.total]!) \(ai.marks[.sentence]!)")
    }
}
