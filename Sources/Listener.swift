import AVFoundation
import Speech

/// The on-device recogniser can restart its text after a pause. This keeps the earlier part.
struct Transcript {
    private var committed = ""
    private var current = ""
    var text: String { [committed, current].filter { !$0.isEmpty }.joined(separator: " ") }

    mutating func update(_ new: String) {
        guard !new.isEmpty else { return }
        if !committed.isEmpty, new.lowercased().hasPrefix(committed.lowercased().prefix(12)) {
            committed = "" // the recogniser sent the whole sentence again
        } else if new.split(separator: " ").count * 2 < current.split(separator: " ").count {
            committed = text
        }
        current = new
    }

    /// The recogniser is about to start again from nothing.
    mutating func keep() { (committed, current) = (text, "") }
}

/// Finds the assistant's name in a sentence.
enum WakeWord {
    /// "Eris" is rare enough that recognisers often write a word that sounds the same.
    private static let soundsLikeEris = ["aris", "ares", "iris", "arris", "erris", "eres", "heiress", "heris", "airis"]

    static func words(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).replacing("’s", with: "").replacing("'s", with: "")
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static func spellings(_ name: String, _ learned: [String]) -> [String] {
        let undotted = words(name.replacing(".", with: "")), name = words(name) // "J.A.R.V.I.S." is heard as "Jarvis"
        return ([name, undotted] + (name == "eris" ? soundsLikeEris : []) + learned.map(words)).filter { !$0.isEmpty }
    }

    static func isIn(_ text: String, name: String = Settings.assistantName, learned: [String] = Settings.heardAs) -> Bool {
        let padded = " \(words(text)) "
        return spellings(name, learned).contains { padded.contains(" \($0) ") }
    }

    /// What was said besides the name: "Eris, stop that" gives "stop that".
    static func remainder(of text: String, name: String = Settings.assistantName, learned: [String] = Settings.heardAs) -> String {
        var rest = " \(words(text)) "
        for spelling in spellings(name, learned) { rest = rest.replacing(" \(spelling) ", with: " ") }
        return rest.trimmingCharacters(in: .whitespaces)
    }

    /// True for just "Eris" or "hey Eris", with nothing asked yet.
    static func isAll(of text: String, name: String = Settings.assistantName, learned: [String] = Settings.heardAs) -> Bool {
        isIn(text, name: name, learned: learned) && remainder(of: text, name: name, learned: learned).split(separator: " ")
            .allSatisfy { ["hey", "hi", "hello", "ok", "okay", "oh", "um"].contains($0) }
    }
}

/// Requests the app answers itself instead of asking the AI.
enum Halt: Equatable {
    case quiet // stop talking and end the conversation
    case cancel(String) // give up on a task; the words say which, or are empty for the latest

    init?(_ text: String, name: String = Settings.assistantName, learned: [String] = Settings.heardAs) {
        func without(_ fillers: [String], _ words: [String]) -> [String] { words.filter { !fillers.contains($0) } }
        let said = without(["please", "hey", "ok", "okay", "just", "now"], WakeWord.remainder(of: text, name: name, learned: learned).split(separator: " ").map(String.init))
        if ["stop", "stop talking", "be quiet", "quiet", "shush", "shut up", "enough", "that enough", "thats enough", "never mind", "nevermind",
            "forget it", "stop speaking"].contains(said.joined(separator: " ")) {
            self = .quiet
        } else if let first = said.first, ["cancel", "stop"].contains(first) {
            self = .cancel(without(["the", "my", "that", "this", "it", "task", "job", "request", "background", "working", "on"], Array(said.dropFirst())).joined(separator: " "))
        } else { return nil }
    }
}

/// Turns speech into text, either on demand or while standing by for the wake word.
final class Listener {
    private enum Mode { case off, standby, active }

    var onText: (String) -> Void = { _ in }
    var onLevel: (Double) -> Void = { _ in }
    var onWake: (String) -> Void = { _ in }

    private let engine = AVAudioEngine()
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var mode = Mode.off
    private var hasTap = false
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var recognitionEnded = false
    private var audioEnded = false
    private var transcript = Transcript()
    private var completion: ((String) -> Void)?
    private var generation = 0

    // Standby: nothing is recognised until the room gets louder than its usual background.
    private var recent: [AVAudioPCMBuffer] = [] // the moment before speech was noticed
    private var background = 0.01
    private var loudBuffers = 0
    private var quietTime = 0.0
    private var segmentTime = 0.0

    init() {
        // The input changes when headphones connect, which stops the engine.
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            guard let self, self.mode == .standby else { return }
            self.stop()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { if self.mode == .off { self.standBy() } }
        }
    }

    static func requestPermissions(then done: @escaping () -> Void) {
        SFSpeechRecognizer.requestAuthorization { _ in
            AVCaptureDevice.requestAccess(for: .audio) { _ in DispatchQueue.main.async(execute: done) }
        }
    }

    /// The wake word needs recognition on this Mac: the microphone is never streamed anywhere.
    var canStandBy: Bool { recognizer?.supportsOnDeviceRecognition == true }

    /// Returns a message for the user if listening could not start.
    func start() -> String? {
        stop()
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            return "I need microphone access. Turn it on in System Settings, Privacy and Security."
        }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            return "I need speech recognition access. Turn it on in System Settings, Privacy and Security."
        }
        guard recognizer?.isAvailable == true else { return "Speech recognition isn't available right now." }
        if let problem = openMicrophone() { return problem }
        mode = .active
        recognise()
        return nil
    }

    func standBy() {
        guard mode == .off, canStandBy, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
              SFSpeechRecognizer.authorizationStatus() == .authorized, openMicrophone() == nil else { return }
        mode = .standby
    }

    func leaveStandby() { if mode == .standby { stop() } }

    func finish(_ completion: @escaping (String) -> Void) {
        guard request != nil else { return }
        self.completion = completion
        closeMicrophone()
        if recognitionEnded { return deliver() }
        request?.endAudio()
        let current = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            if self?.generation == current { self?.deliver() } // the final result never came
        }
    }

    func stop() {
        mode = .off
        completion = nil
        closeMicrophone()
        endRecognition()
        recent = []
    }

    /// Plays a recording through standby, to test the wake word without speaking.
    func rehearse(_ file: URL, done: @escaping () -> Void) throws {
        let audio = try AVAudioFile(forReading: file)
        mode = .standby
        Timer.scheduledTimer(withTimeInterval: 1024 / audio.processingFormat.sampleRate, repeats: true) { timer in
            guard let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 1024),
                  (try? audio.read(into: buffer, frameCount: 1024)) != nil, buffer.frameLength > 0 else {
                timer.invalidate()
                return DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: done)
            }
            self.hear(buffer, loudness(buffer))
        }
    }

    private func openMicrophone() -> String? {
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return "I can't find a microphone." }
        engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            let level = loudness(buffer)
            DispatchQueue.main.async { self?.hear(buffer, level) }
        }
        hasTap = true
        engine.prepare()
        do { try engine.start() } catch {
            closeMicrophone()
            return "I couldn't open the microphone."
        }
        return nil
    }

    private func closeMicrophone() {
        guard hasTap else { return }
        hasTap = false
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
    }

    private func hear(_ buffer: AVAudioPCMBuffer, _ level: Double) {
        guard mode != .off, completion == nil else { return }
        if mode == .active {
            request?.append(buffer)
            return onLevel(min(1, level * 12))
        }
        let duration = Double(buffer.frameLength) / buffer.format.sampleRate
        let isLoud = level > max(0.006, background * 2.5)
        guard let request else {
            background += (level - background) * (level < background ? 0.2 : 0.003)
            recent.append(buffer)
            if Double(recent.count) * duration > 0.8 { recent.removeFirst() }
            loudBuffers = isLoud ? loudBuffers + 1 : 0
            if loudBuffers >= 3 {
                recognise()
                recent.forEach { self.request?.append($0) }
                recent = []
            }
            return
        }
        request.append(buffer)
        segmentTime += duration
        quietTime = isLoud ? 0 : quietTime + duration
        if quietTime > 1 || segmentTime > 30 {
            request.endAudio()
            audioEnded = true
            // Give the final result a moment to arrive before listening afresh.
            let current = generation
            quietTime = -.infinity
            segmentTime = 0
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
                if let self, self.generation == current, self.mode == .standby { self.endRecognition() }
            }
        }
    }

    private func recognise(keeping earlier: Transcript = Transcript()) {
        endRecognition()
        transcript = earlier
        transcript.keep()
        guard let recognizer else { return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.addsPunctuation = true
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        request.contextualStrings = [Settings.assistantName]
        self.request = request
        let current = generation
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.generation == current else { return }
                if let result {
                    self.transcript.update(result.bestTranscription.formattedString)
                    let text = self.transcript.text
                    if self.mode == .active, self.completion == nil { self.onText(text) }
                    if self.mode == .standby, WakeWord.isIn(text) {
                        self.mode = .active
                        self.onWake(text)
                        if self.audioEnded, self.mode == .active { return self.recognise(keeping: self.transcript) } // the name came through late: hear the rest
                    }
                }
                if error != nil || result?.isFinal == true {
                    self.recognitionEnded = true
                    if self.mode == .standby { self.endRecognition() } else { self.deliver() }
                }
            }
        }
    }

    private func endRecognition() {
        generation += 1
        task?.cancel()
        task = nil
        request = nil
        recognitionEnded = false
        audioEnded = false
        transcript = Transcript()
        loudBuffers = 0
        quietTime = 0
        segmentTime = 0
    }

    private func deliver() {
        guard let completion else { return } // still listening; finish() will deliver
        let text = transcript.text
        stop()
        completion(text)
    }
}

func loudness(_ buffer: AVAudioPCMBuffer) -> Double {
    guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
    let sum = (0..<Int(buffer.frameLength)).reduce(Float(0)) { $0 + samples[$1] * samples[$1] }
    return Double((sum / Float(buffer.frameLength)).squareRoot())
}
