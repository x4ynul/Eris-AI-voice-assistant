import AVFoundation
import Speech

/// The on-device recogniser can restart its text after a pause. This keeps the earlier part.
struct Transcript {
    private var earlier = "" // from recognisers that have ended
    private var committed = ""
    private var current = ""
    var skipped = 0 // words at the start that were not for the assistant
    var all: String { [earlier, committed, current].filter { !$0.isEmpty }.joined(separator: " ") }
    var text: String {
        skipped == 0 ? all : all.split(separator: " ").dropFirst(skipped).joined(separator: " ")
    }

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
    mutating func keep() { (earlier, committed, current, skipped) = (text, "", "", 0) }
}

/// Finds the moment someone talks over the assistant. The microphone may still catch some of its own voice,
/// so a word only counts if the assistant isn't saying it itself.
enum Interruption {
    private static let stops = ["stop", "stop it", "stop that", "stop talking", "stop speaking", "be quiet", "quiet", "shush", "shut up", "enough", "that enough", "hold on", "wait", "never mind"]
    private static let fillers: Set<String> = ["ok", "okay", "no", "please", "wait", "hey", "oh", "just", "now", "right", "alright", "thanks", "stop", "can", "you"]

    /// The place of the first word that was meant for the assistant, or nil.
    static func start(in text: String, while saying: String, isFinal: Bool = false, name: String = Settings.assistantName, learned: [String] = Settings.heardAs, stops others: [String] = Languages.stops()) -> Int? {
        let shown = text.split(separator: " ").map(String.init), heard = shown.map(WakeWord.words), own = WakeWord.words(saying), ownWords = Set(own.split(separator: " ").map(String.init))
        /// Where the user's own words begin: after the last two words in a row that the assistant said.
        func opening(before end: Int) -> Int {
            let first = heard.indices.prefix(end).dropFirst().last { " \(own) ".contains(" \(heard[$0 - 1]) \(heard[$0]) ") }.map { $0 + 1 } ?? 0
            return heard[first..<end].allSatisfy(ownWords.contains) ? end : first
        }
        // While it says its name, or a word that sounds like it, the name could be its own.
        if !WakeWord.isIn(saying, name: name, learned: learned) {
            for i in heard.indices where (1...3).contains(where: { i + $0 <= heard.count && WakeWord.isName(heard[i..<(i + $0)].joined(separator: " "), name: name, learned: learned) }) {
                let first = opening(before: i)
                if WakeWord.isCalled(shown[first...].joined(separator: " "), isFinal: isFinal, name: name, learned: learned) { return first }
            }
            if WakeWord.corrected(text, name: name, learned: learned) != text { return 0 }
        }
        // "Stop" alone is enough, but "the next bus stop" and "they didn't stop" are not for the assistant.
        for stop in (stops + others).sorted(by: { $0.count > $1.count }) where !" \(own) ".contains(" \(stop) ") {
            let end = heard.count - stop.split(separator: " ").count
            if end >= 0, heard[end...].joined(separator: " ") == stop, heard[opening(before: end)..<end].allSatisfy(fillers.contains) { return end }
        }
        return nil
    }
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

    static func isName(_ word: String, name: String, learned: [String]) -> Bool { spellings(name, learned).contains(word) }

    static func isIn(_ text: String, name: String = Settings.assistantName, learned: [String] = Settings.heardAs) -> Bool {
        let padded = " \(words(text)) "
        return spellings(name, learned).contains { padded.contains(" \($0) ") }
    }

    /// Whether a sentence calls the assistant. The real name counts anywhere. A word that only sounds like it counts at the start,
    /// or at the end once the sentence is over: "I gave it to Iris yesterday" is about someone else.
    static func isCalled(_ text: String, isFinal: Bool, name: String = Settings.assistantName, learned: [String] = Settings.heardAs) -> Bool {
        let said = words(text), own = ([name] + learned).map(words).filter { !$0.isEmpty } + [words(name.replacing(".", with: ""))]
        if own.contains(where: { !$0.isEmpty && " \(said) ".contains(" \($0) ") }) { return true }
        guard words(name) == "eris" else { return false }
        let heard = words(text.replacing(#/['’]s\b/#, with: " s")) // "Iris's car" is about someone else
        let start = heard.replacing(#/^((hey|hi|hello|ok|okay|oh|um|so|please|now|alright|right|well|there) )+/#, with: "")
        return soundsLikeEris.contains { alike in
            if start == alike { return true }
            // "What's the time, Iris?" but not "I love Iris".
            if isFinal, heard.hasSuffix(" " + alike), let first = heard.split(separator: " ").first.map(String.init), isCommon(first) || ["can", "could", "would", "is", "are", "where"].contains(first) { return true }
            guard start.hasPrefix(alike + " ") else { return false }
            let next = start.dropFirst(alike.count + 1).split(separator: " ").map(String.init)
            if ["is", "was", "has", "had", "will", "are", "were", "won", "does", "did"].contains(next[0]) { // "Iris, is it raining" but not "Iris is coming"
                return next.count > 1 && ["it", "there", "this", "that", "my", "the", "you", "he", "she", "they", "we", "i", "any", "anyone"].contains(next[1])
            }
            return !["s", "and", "or", "of", "to", "from", "with", "said", "says", "told", "called", "went", "came", "wants", "likes", "loves", "flowers", "would"].contains(next[0])
        }
    }

    /// Without the words that only sound like it, for the recogniser's less likely guesses.
    static func isExactlyIn(_ text: String) -> Bool { " \(words(text)) ".contains(" \(words(Settings.assistantName)) ") }

    /// What recognisers make of "Eris" at the start of a sentence, measured with several voices. These are ordinary words,
    /// so they only count when a command follows. "Hey Siri" stays although some people use it: it is what most accents get for "Hey Eris".
    /// For the others: "where is scroll down" is no normal English, "where is my phone" is.
    private static let opensLikeEris = ["where is", "here is", "hey siri", "a race", "play race", "arist", "aries", "nearest", "erase", "eros", "ferris", "terrace"]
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
            .allSatisfy { ["hey", "hi", "hello", "ok", "okay", "oh", "um"].contains($0) || isName(String($0), name: name, learned: learned) }
    }
}

/// Requests the app answers itself instead of asking the AI.
enum Halt: Equatable {
    case quiet // stop talking and end the conversation
    case everything // stop all work, also in the background
    case cancel(String) // give up on a task; the words say which, or are empty for the latest

    init?(_ text: String, name: String = Settings.assistantName, learned: [String] = Settings.heardAs, stops: [String] = Languages.stops()) {
        func without(_ fillers: [String], _ words: [String]) -> [String] { words.filter { !fillers.contains($0) } }
        let said = without(["please", "hey", "ok", "okay", "just", "now"], WakeWord.remainder(of: text, name: name, learned: learned).split(separator: " ").map(String.init))
        if stops.contains(said.joined(separator: " ")) || said.joined(separator: " ").contains(#/^((wait|no|can you|could you|i said) )*((stop|abort|halt)( (it|working|right|here|stop|abort))*|(stop|abort|cancel|end|kill)( doing)? (everything|it all|all)( (of|the|my|it|that|them|this|tasks?|jobs?|work|background|running|you re doing|you are doing|in|right))*)$/#) {
            self = .everything
        } else if ["stop talking", "be quiet", "quiet", "shush", "shut up", "enough", "that enough", "thats enough", "never mind", "nevermind",
            "forget it", "stop speaking", "hold on", "wait"].contains(said.joined(separator: " ")) {
            self = .quiet
        } else if let first = said.first, ["cancel", "stop"].contains(first) {
            self = .cancel(without(["the", "my", "that", "this", "it", "task", "job", "request", "background", "working", "on"], Array(said.dropFirst())).joined(separator: " "))
        } else { return nil }
    }
}

/// Turns speech into text, either on demand or while standing by for the wake word.
final class Listener {
    private enum Mode { case off, armed, standby, interrupting, active }
    // armed: recording a moment ahead, in case it is about to be needed. interrupting: standing by while the assistant itself is talking

    var onText: (String) -> Void = { _ in }
    var onLevel: (Double) -> Void = { _ in }
    var onWake: (String) -> Void = { _ in }
    var onInterrupt: (String) -> Void = { _ in }
    var saying: () -> String = { "" } // what the assistant is saying right now
    var onTrace: ((String, Double) -> Void)? // for the sound test

    private var engine = AVAudioEngine()
    /// Takes the assistant's own voice out of what the microphone hears. Only used while it talks, because it changes the sound of other apps a little.
    private var isCancelling = false
    private let preparing = DispatchQueue(label: "echo cancelling")
    private var attempt = 0 // changes when a microphone that is still being opened is no longer wanted
    /// The user's own kind of English if this Mac can recognise it, so that an Indian or British accent is not taken for a mumbling American.
    private let english = Locale.preferredLanguages.filter { $0.hasPrefix("en") }.lazy
        .compactMap { SFSpeechRecognizer(locale: Locale(identifier: $0)) }.first { $0.supportsOnDeviceRecognition } ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    /// The one for the chosen language. Without it, it is looked for again after a minute: macOS may still be loading it.
    private var other: (language: String, recognizer: SFSpeechRecognizer?, at: Date)?
    private var recognizer: SFSpeechRecognizer? {
        let language = Settings.language
        guard !language.isEmpty else { return english }
        if let other, other.language == language, other.recognizer != nil || -other.at.timeIntervalSinceNow < 60 { return other.recognizer ?? english }
        other = (language, Languages.recognizer(for: language), Date())
        return other?.recognizer ?? english
    }
    private var mode = Mode.off
    private var hasTap = false
    private var microphone: AudioDeviceID? // the one that is open, if it isn't the one macOS uses
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var recognitionEnded = false
    private var audioEnded = false
    private var transcript = Transcript()
    private var completion: ((String) -> Void)?
    var isFinishing: Bool { completion != nil } // the last words are still being recognised
    private var talkedOver: String? // what the assistant was saying when it was interrupted
    private var generation = 0

    // Standby: nothing is recognised until the room gets louder than its usual background.
    private var recent: [AVAudioPCMBuffer] = [] // the last moment of sound
    private var unheard = 0 // how many of those the recogniser has not been given
    private(set) var lastVoiceTick: UInt64?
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
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] note in
            guard let self, self.hasTap, note.object as? AVAudioEngine === self.engine, !self.engine.isRunning else { return }
            self.changeMicrophone()
        }
        // The chosen one came, went or is another now.
        Microphones.onChange = { [weak self] in if let self, self.hasTap, self.microphone != Microphones.current() { self.changeMicrophone() } }
        Microphones.watch()
    }

    private func changeMicrophone() {
        if mode == .active { // keep what was said, and go on with the new microphone
            closeMicrophone()
            let current = generation
            return DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self, self.mode == .active, self.completion == nil, self.generation == current, self.openMicrophone() == nil else { return }
                self.recent = []
                self.recognise(keeping: self.transcript)
            }
        }
        stop()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in if let self, self.mode == .off { self.onReady() } }
    }

    static var mayListen: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized && SFSpeechRecognizer.authorizationStatus() == .authorized }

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
        let before = isOpen && !isFresh && mode != .interrupting ? recent : [] // or its own last words could count as the reply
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
        lastVoiceTick = nil
        lastVoice = .distantPast
        (recent, unheard) = (before, before.count)
        recognise()
        return nil
    }

    /// Stands by for the name, or "stop", while the assistant is talking.
    /// Opening the microphone this way takes a third of a second, so it happens aside, or the orb would stutter.
    func standByToInterrupt() {
        if mode == .armed || mode == .standby { stop() }
        guard mode == .off, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
              SFSpeechRecognizer.authorizationStatus() == .authorized else { return }
        mode = .interrupting
        attempt += 1
        let current = attempt, new = AVAudioEngine(), device = Microphones.current()
        preparing.async { [weak self] in
            let problem = self?.open(new, device, isCancelling: true)
            DispatchQueue.main.async {
                guard let self else { return }
                if problem == nil, self.attempt == current, self.mode == .interrupting { // still wanted
                    (self.engine, self.isCancelling, self.hasTap, self.microphone) = (new, true, true, device)
                    return
                }
                if let problem { Diagnostics.add("listening while talking failed", "Listening while talking: \(problem)") }
                if self.attempt == current, self.mode == .interrupting { self.mode = .off }
                self.preparing.async {
                    Self.close(new, isCancelling: true)
                    // A microphone that was opened meanwhile may have been left without sound.
                    DispatchQueue.main.async { self.reopen() }
                }
            }
        }
    }

    private func reopen() {
        guard hasTap, !isCancelling else { return }
        closeMicrophone()
        engine = AVAudioEngine()
        if openMicrophone() != nil, mode != .active { mode = .off }
    }

    func standBy() {
        if mode == .armed || mode == .interrupting { stop() }
        guard mode == .off, canStandBy, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
              SFSpeechRecognizer.authorizationStatus() == .authorized, openMicrophone() == nil else { return }
        mode = .standby
    }

    func leaveStandby() { if [.standby, .armed, .interrupting].contains(mode) { stop() } }

    /// `patience` is how long the last words may take to be recognised.
    func finish(within patience: Double = 1.5, _ completion: @escaping (String) -> Void) {
        guard mode == .active else { return completion("") }
        self.completion = completion
        closeMicrophone()
        if recognitionEnded || request == nil { return deliver() }
        request?.endAudio()
        let current = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + patience) { [weak self] in
            if self?.generation == current { self?.deliver() } // the final result never came
        }
    }

    func stop() {
        mode = .off
        attempt += 1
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
        // An engine that was open before another one cancelled echo may never deliver sound again. So start with a new one.
        // One that was given a microphone keeps it.
        if isCancelling || microphone != nil { engine = AVAudioEngine() }
        isCancelling = false
        microphone = Microphones.current()
        var problem = open(engine, microphone, isCancelling: false)
        if microphone != nil, let trouble = problem { // the one macOS uses may still work
            Diagnostics.add("the chosen microphone failed", "The chosen microphone: \(trouble)")
            (engine, microphone) = (AVAudioEngine(), nil)
            problem = open(engine, nil, isCancelling: false)
        }
        hasTap = problem == nil
        return problem
    }

    private func closeMicrophone() {
        guard hasTap else { return }
        hasTap = false
        Self.close(engine, isCancelling: isCancelling)
    }

    /// Returns what went wrong, in words for the user.
    private func open(_ engine: AVAudioEngine, _ device: AudioDeviceID?, isCancelling: Bool) -> String? {
        Self.open(engine, device, isCancelling: isCancelling) { [weak self, weak engine] buffer, level in if let self, self.engine === engine { self.hear(buffer, level) } }
    }
    static func open(_ engine: AVAudioEngine, _ device: AudioDeviceID?, isCancelling: Bool, hear: @escaping (AVAudioPCMBuffer, Double) -> Void) -> String? {
        if isCancelling {
            guard (try? engine.inputNode.setVoiceProcessingEnabled(true)) != nil else { return "I can't cancel my own voice." }
            engine.inputNode.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
        }
        if var device {
            // Echo cancelling has a place of its own for the microphone; the other one is for the speakers.
            let status = engine.inputNode.audioUnit.map { AudioUnitSetProperty($0, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, isCancelling ? 1 : 0, &device, UInt32(MemoryLayout<AudioDeviceID>.size)) }
            guard status == noErr else { return "I can't use this microphone." }
        }
        // The engine may still name the rate of the microphone it had before, and a tap with the wrong one ends the app.
        let format = device == nil || isCancelling ? engine.inputNode.outputFormat(forBus: 0) : engine.inputNode.inputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return "I can't find a microphone." }
        engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            guard let buffer = mono(buffer) else { return }
            let level = loudness(buffer)
            DispatchQueue.main.async { hear(buffer, level) }
        }
        engine.prepare()
        do { try engine.start() } catch {
            close(engine, isCancelling: false)
            return "I couldn't open the microphone."
        }
        return nil
    }

    /// Echo cancelling has to be switched off again, or every microphone opened later stays silent.
    static func close(_ engine: AVAudioEngine, isCancelling: Bool) {
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        if isCancelling { try? engine.inputNode.setVoiceProcessingEnabled(false) }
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
        if loudBuffers >= 3 { lastVoice = Date(); lastVoiceTick = DispatchTime.now().uptimeNanoseconds }
        if mode == .active { return onLevel(min(1, level * 12)) }
        guard mode == .standby || mode == .interrupting else { return }
        onTrace?("", level)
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
                if let self, self.generation == current, self.mode == .standby || self.mode == .interrupting { self.endRecognition() }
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
        request.contextualStrings = [Settings.assistantName, "Hey \(Settings.assistantName)", Settings.silentPhrase, "\(Settings.assistantName), \(Settings.silentPhrase)"] + Languages.stops()
        missed.forEach(request.append)
        unheard = 0
        self.request = request
        let current = generation, began = Date()
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.generation == current else { return }
                if let result {
                    self.transcript.update(result.bestTranscription.formattedString)
                    // The words before the name can still change, and with them its place.
                    if let said = self.talkedOver, let start = Interruption.start(in: self.transcript.all, while: said) { self.transcript.skipped = start }
                    let text = self.transcript.text
                    if self.mode == .active, self.completion == nil { self.onText(text) }
                    if self.mode == .interrupting {
                        self.onTrace?(text, 0)
                        let said = self.saying()
                        if let start = Interruption.start(in: text, while: said, isFinal: self.audioEnded || result.isFinal) {
                            self.mode = .active
                            self.talkedOver = said
                            self.transcript.skipped = start
                            self.onInterrupt(self.transcript.text)
                            if self.audioEnded, self.mode == .active { return self.recognise(keeping: self.transcript) }
                        }
                    }
                    // The name is rare, so it is often only the second or third guess.
                    let others = self.mode == .standby ? result.transcriptions.map { WakeWord.corrected($0.formattedString) } : []
                    if self.mode == .standby, let called = WakeWord.isCalled(text, isFinal: self.audioEnded || result.isFinal) ? text : others.first(where: WakeWord.isExactlyIn) {
                        self.mode = .active
                        self.onWake(called)
                        if self.audioEnded, self.mode == .active { return self.recognise(keeping: self.transcript) } // the name came through late: hear the rest
                    }
                }
                if error != nil || result?.isFinal == true {
                    self.recognitionEnded = true
                    if self.mode == .standby || self.mode == .interrupting { return self.endRecognition() }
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
        talkedOver = nil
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

/// The first channel. Echo cancelling can deliver several, which the recogniser doesn't take.
func mono(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
    guard buffer.format.channelCount > 1 else { return buffer }
    guard let format = AVAudioFormat(standardFormatWithSampleRate: buffer.format.sampleRate, channels: 1), let from = buffer.floatChannelData,
          let one = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength), let to = one.floatChannelData else { return nil }
    one.frameLength = buffer.frameLength
    let step = buffer.stride
    for i in 0..<Int(buffer.frameLength) { to[0][i] = from[0][i * step] }
    return one
}

func loudness(_ buffer: AVAudioPCMBuffer) -> Double {
    guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
    let sum = (0..<Int(buffer.frameLength)).reduce(Float(0)) { $0 + samples[$1] * samples[$1] }
    return Double((sum / Float(buffer.frameLength)).squareRoot())
}
