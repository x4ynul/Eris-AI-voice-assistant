import AVFoundation
import Speech

/// The on-device recogniser can restart its text after a pause. This keeps the earlier part.
struct Transcript {
    private var earlier = "" // from recognisers that have ended
    private var committed = ""
    private var current = ""
    var text: String { [earlier, committed, current].filter { !$0.isEmpty }.joined(separator: " ") }

    mutating func update(_ new: String) {
        guard !new.isEmpty else { return }
        if !committed.isEmpty, new.lowercased().hasPrefix(committed.lowercased().prefix(12)) {
            committed = "" // the recogniser sent the whole sentence again
        } else if new.split(separator: " ").count * 2 < current.split(separator: " ").count {
            committed = [committed, current].filter { !$0.isEmpty }.joined(separator: " ")
        }
        current = new
    }

    /// The recogniser is about to start again from nothing.
    mutating func keep() { (earlier, committed, current) = (text, "", "") }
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

    /// Without the words that only sound like it, for the recogniser's less likely guesses.
    static func isExactlyIn(_ text: String) -> Bool { " \(words(text)) ".contains(" \(words(Settings.assistantName)) ") }

    /// What recognisers make of "Eris" at the start of a sentence, measured with several voices. These are ordinary words,
    /// so they only count when a command follows: "where is scroll down" is no normal English, "where is my phone" is.
    private static let opensLikeEris = ["where is", "here is", "hey siri", "a race", "play race", "paris", "harris", "arist", "eric", "aries", "nearest", "erase", "eros", "ferris", "terrace"]
    private static let commands: Set<String> = [
        "open", "close", "scroll", "play", "pause", "stop", "set", "go", "build", "make", "create", "write", "show", "tell",
        "please", "find", "search", "turn", "click", "press", "type", "run", "start", "launch", "quit", "switch", "move", "delete", "send", "read", "check",
        "give", "remind", "add", "put", "take", "increase", "decrease", "lower", "raise", "mute", "unmute", "skip", "hide", "minimise", "minimize", "maximise",
        "maximize", "zoom", "copy", "paste", "save", "undo", "explain", "summarise", "summarize", "translate", "look", "get", "help", "cancel", "refresh"]
    private static let questions: Set<String> = ["what", "who", "how", "why", "when"]
    static func isCommon(_ word: String) -> Bool { commands.contains(word) || questions.contains(word) }
    private static let requests: Set<String> = ["can you", "could you", "would you", "will you"]

    /// Puts the name back where the recogniser wrote something that sounds like it: "Where is scroll down" gives "Eris, scroll down".
    /// Only for a sentence that may be calling the assistant: "Erase call history" has to stay as it is anywhere else.
    static func corrected(_ text: String, name: String = Settings.assistantName, learned: [String] = Settings.heardAs) -> String {
        guard words(name) == "eris", !isIn(text, name: name, learned: learned) else { return text }
        let said = text.split(separator: " "), plain = said.map { words(String($0)) }
        for length in [2, 1] where plain.count >= length {
            let opening = plain.prefix(length).joined(separator: " ")
            guard opensLikeEris.contains(opening) else { continue }
            guard plain.count > length else { return text }
            let rest = said.dropFirst(length).joined(separator: " "), next = String(plain[length].prefix { $0 != " " })
            if commands.contains(next) || requests.contains(plain.dropFirst(length).prefix(2).joined(separator: " ")) || (questions.contains(next) && !opening.hasSuffix(" is"))
                || !rest.lowercased().hasPrefix("the ") && Silent.wanted(by: rest, name: name, learned: learned) != nil {
                return "\(name), \(rest)"
            }
        }
        return text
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
    private enum Mode { case off, armed, standby, active } // armed: recording a moment ahead, in case it is about to be needed

    var onText: (String) -> Void = { _ in }
    var onLevel: (Double) -> Void = { _ in }
    var onWake: (String) -> Void = { _ in }

    private let engine = AVAudioEngine()
    /// The user's own kind of English if this Mac can recognise it, so that an Indian or British accent is not taken for a mumbling American.
    private let recognizer = Locale.preferredLanguages.filter { $0.hasPrefix("en") }.lazy
        .compactMap { SFSpeechRecognizer(locale: Locale(identifier: $0)) }.first { $0.supportsOnDeviceRecognition } ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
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
    private var recent: [AVAudioPCMBuffer] = [] // the last moment of sound
    private var unheard = 0 // how many of those the recogniser has not been given
    private var lastVoice = Date.distantPast
    var onReady: () -> Void = {} // the microphone changed, so standing by may start again
    /// How long nobody has spoken. Text arrives late, so its absence does not mean silence.
    var quiet: Double { Date().timeIntervalSince(lastVoice) }
    private var background = 0.01
    private var loudBuffers = 0
    private var quietTime = 0.0
    private var segmentTime = 0.0

    init() {
        // The input changes when headphones connect, which stops the engine.
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            guard let self, self.hasTap else { return }
            if self.mode == .active { // keep what was said, and go on with the new microphone
                self.closeMicrophone()
                let current = self.generation
                return DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    guard self.mode == .active, self.completion == nil, self.generation == current, self.openMicrophone() == nil else { return }
                    self.recent = []
                    self.recognise(keeping: self.transcript)
                }
            }
            self.stop()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { if self.mode == .off { self.onReady() } }
        }
    }

    static func requestPermissions(then done: @escaping () -> Void) {
        SFSpeechRecognizer.requestAuthorization { _ in
            AVCaptureDevice.requestAccess(for: .audio) { _ in DispatchQueue.main.async(execute: done) }
        }
    }

    /// The wake word needs recognition on this Mac: the microphone is never streamed anywhere.
    var canStandBy: Bool { recognizer?.supportsOnDeviceRecognition == true }

    /// Starts recording a moment before listening, because opening a microphone takes a while and people start talking at once.
    func arm() {
        guard mode == .off, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized, openMicrophone() == nil else { return }
        mode = .armed
    }

    /// Returns a message for the user if listening could not start. `isFresh` leaves out what was heard just before.
    func start(isFresh: Bool = false) -> String? {
        let isOpen = hasTap && engine.isRunning && completion == nil
        let before = isOpen && !isFresh ? recent : []
        if isOpen { endRecognition() } else { stop() }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            return "I need microphone access. Turn it on in System Settings, Privacy and Security."
        }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            return "I need speech recognition access. Turn it on in System Settings, Privacy and Security."
        }
        guard recognizer?.isAvailable == true else { return "Speech recognition isn't available right now." }
        if !isOpen, let problem = openMicrophone() { return problem }
        mode = .active
        lastVoice = .distantPast
        (recent, unheard) = (before, before.count)
        recognise()
        return nil
    }

    func standBy() {
        if mode == .armed { stop() }
        guard mode == .off, canStandBy, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
              SFSpeechRecognizer.authorizationStatus() == .authorized, openMicrophone() == nil else { return }
        mode = .standby
    }

    func leaveStandby() { if mode == .standby || mode == .armed { stop() } }

    func finish(_ completion: @escaping (String) -> Void) {
        guard mode == .active else { return completion("") }
        self.completion = completion
        closeMicrophone()
        if recognitionEnded || request == nil { return deliver() }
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
        let duration = Double(buffer.frameLength) / buffer.format.sampleRate
        let isLoud = level > max(0.004, background * 2.5)
        background += (level - background) * (level < background ? 0.2 : 0.003)
        recent.append(buffer)
        if Double(recent.count) * duration > 1.5 { recent.removeFirst() }
        let isTaking = request != nil && !recognitionEnded && !audioEnded
        if isTaking { request?.append(buffer) } else { unheard += 1 }
        loudBuffers = isLoud ? loudBuffers + 1 : 0
        if loudBuffers >= 3 { lastVoice = Date() }
        if mode == .active { return onLevel(min(1, level * 12)) }
        guard mode == .standby else { return }
        guard let request else {
            if loudBuffers >= 3 { recognise() }
            return
        }
        guard isTaking else { return }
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
        let missed = recent.suffix(unheard)
        endRecognition()
        transcript = earlier
        transcript.keep()
        guard let recognizer else { return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.addsPunctuation = true
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        request.contextualStrings = [Settings.assistantName, "Hey \(Settings.assistantName)", Settings.silentPhrase, "\(Settings.assistantName), \(Settings.silentPhrase)"]
        missed.forEach(request.append)
        unheard = 0
        self.request = request
        let current = generation, began = Date()
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.generation == current else { return }
                if let result {
                    self.transcript.update(result.bestTranscription.formattedString)
                    let text = self.transcript.text
                    if self.mode == .active, self.completion == nil { self.onText(text) }
                    // The name is rare, so it is often only the second or third guess.
                    let others = self.mode == .standby ? result.transcriptions.map { WakeWord.corrected($0.formattedString) } : []
                    if self.mode == .standby, let called = WakeWord.isIn(text) ? text : others.first(where: WakeWord.isExactlyIn) {
                        self.mode = .active
                        self.onWake(called)
                        if self.audioEnded, self.mode == .active { return self.recognise(keeping: self.transcript) } // the name came through late: hear the rest
                    }
                }
                if error != nil || result?.isFinal == true {
                    self.recognitionEnded = true
                    if self.mode == .standby { return self.endRecognition() }
                    if self.completion != nil { return self.deliver() }
                    // It gives up after a pause or a minute, but the user may still be talking. Don't hurry if it fails at once.
                    if result?.isFinal != true, self.transcript.text.isEmpty { self.unheard = self.recent.count }
                    DispatchQueue.main.asyncAfter(deadline: .now() + (Date().timeIntervalSince(began) < 0.5 ? 0.5 : 0)) {
                        if self.generation == current, self.mode == .active, self.completion == nil { self.recognise(keeping: self.transcript) }
                    }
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
