import AVFoundation
import CryptoKit

/// The voice only knows English; other scripts come out as long nonsense.
func isSpeakable(_ text: String) -> Bool {
    let letters = text.unicodeScalars.filter(\.properties.isAlphabetic)
    return letters.filter { $0.value < 0x250 }.count * 2 >= letters.count
}

/// Plays speech from the local neural voice in voice/server.py.
final class Speaker {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 24000, channels: 1)!
    private var process: Process?
    private var input: FileHandle?
    private var generation: UInt32 = 1
    private var utterances = 0 // still being generated
    private var queue: [AVAudioPCMBuffer] = [] // still being played
    private var run = 0 // changes when the queue is played again on another output
    private var unheardWords = 0 // since it last fell silent
    private var reading = 0 // answers left on screen because the voice failed
    private var lastSign = Date() // of life from the voice
    private let writing = DispatchQueue(label: "voice input") // a stuck voice must not freeze the app
    var onFailure: () -> Void = {} // once
    private(set) var hasFailed = false
    var onStart: () -> Void = {}
    var onIdle: () -> Void = {}
    var onLevel: (Double) -> Void = { _ in }
    private(set) var saying = "" // since it last fell silent
    var isLoaded: Bool { process?.isRunning == true }
    var isSpeaking: Bool { utterances + queue.count + reading > 0 }

    init() {
        // Connecting headphones stops the engine.
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in self?.playAgain() }
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        player.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            let level = min(1, loudness(buffer) * 5)
            DispatchQueue.main.async {
                guard let self, self.isSpeaking else { return }
                if level > 0, self.trace?.marks[.playback] != nil { self.trace?.mark(.output) }
                self.onLevel(level)
            }
        }
    }

    /// Starts the voice if it is not running. It takes half a gigabyte of memory or more, so it waits until someone talks, and leaves again after a while.
    func warm() {
        lastSign = Date()
        if process?.isRunning != true { startVoice() }
    }

    private var trace: Velocity?

    /// `isKept` is for short words she says often. Their sound is kept on disk, so they come at once, even while the voice is still loading.
    func say(_ text: String, isKept: Bool = false, isAloud: Bool = true) {
        if !isSpeaking {
            trace = Velocity.current
            trace?.playing = true
        }
        trace?.mark(.sentence)
        let wasSpeaking = isSpeaking, shown = text, text = Pronunciation.applied(to: text) // the microphone hears it as it sounds
        saying += " " + text
        defer { if !wasSpeaking { onStart() } }
        let other = isKept ? nil : Languages.voice(for: shown), canSay = other != nil || isSpeakable(text)
        if isKept { isAnswering = true }
        if isKept, !wasSpeaking, !Settings.silentMode, canSay {
            let file = Self.file(for: text)
            if let sound = try? Data(contentsOf: file), Self.isSound(sound), play(sound) { return warm() }
            if !PrivateSession.isOn { recording = (file, Data()) }
        }
        if isAloud, !Settings.silentMode { warm() }
        // Languages without spaces have about two letters to a word.
        unheardWords += max(shown.split(separator: " ").count, other != nil || isSpeakable(shown) ? 0 : shown.count / 2)
        guard isAloud, canSay, !Settings.silentMode else { return leaveOnScreen() }
        trace?.mark(.tts)
        utterances += 1
        send(["gen": generation, "text": text.filter { !"*`#".contains($0) },
              "voice": other?.voice ?? Settings.voice, "pace": Settings.speed, "language": other?.language ?? ""])
    }

    func stop() {
        trace?.mark(.stop)
        generation += 1
        (utterances, queue, reading, unheardWords) = (0, [], 0, 0)
        saying = ""
        (recording, isAnswering) = (nil, false)
        player.stop()
        engine.pause()
        send(["gen": generation])
        trace?.mark(.interrupted)
        trace?.mark(.total)
        trace?.playing = false
        trace = nil
    }

    private func send(_ message: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: message) else { return }
        data.append(10)
        writing.async { [input] in try? input?.write(contentsOf: data) }
    }

    private func startVoice() {
        // install.sh puts the model and its Python here.
        let folder = URL.applicationSupportDirectory.appending(path: "Eris/voice")
        let p = Process(), stdin = Pipe(), stdout = Pipe()
        p.executableURL = folder.appending(path: ".venv/bin/python")
        p.arguments = ["-I", Bundle.main.path(forResource: "server", ofType: "py") ?? "", folder.path]
        p.standardInput = stdin
        p.standardOutput = stdout
        p.standardError = FileHandle.nullDevice
        input = stdin.fileHandleForWriting
        process = p
        do { try p.run() } catch { return DispatchQueue.main.async { self.voiceEnded(p) } }
        watch(p)

        Thread.detachNewThread { [weak self] in
            let output = stdout.fileHandleForReading
            func read(_ count: Int) -> Data? {
                var data = Data()
                while data.count < count {
                    guard let more = try? output.read(upToCount: count - data.count), !more.isEmpty else { return nil }
                    data.append(more)
                }
                return data
            }
            while let header = read(8) {
                let (gen, count) = header.withUnsafeBytes {
                    ($0.loadUnaligned(as: UInt32.self), Int($0.loadUnaligned(fromByteOffset: 4, as: UInt32.self)))
                }
                guard let samples = count == 0 ? Data() : read(count * 4) else { break }
                DispatchQueue.main.async { self?.receive(gen, samples) }
            }
            DispatchQueue.main.async { self?.voiceEnded(p) }
        }
    }

    /// Restarts a voice that hangs, and lets an unused one go.
    private func watch(_ p: Process) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.process === p, p.isRunning else { return }
            let quiet = Date().timeIntervalSince(self.lastSign)
            if quiet > (self.utterances > 0 && self.queue.isEmpty ? 20 : self.isSpeaking ? .infinity : Settings.silentMode ? 600 : Settings.mode.voiceRest) { kill(p.processIdentifier, SIGKILL) }
            if !self.queue.isEmpty, !self.engine.isRunning { self.playAgain() }
            self.watch(p)
        }
    }

    private func receive(_ gen: UInt32, _ samples: Data) {
        lastSign = Date()
        guard gen == generation else { return } // stopped since
        if samples.isEmpty {
            utterances -= 1
            keep()
            return idleIfDone()
        }
        trace?.mark(.pcm)
        recording?.sound.append(samples)
        _ = play(samples)
    }

    private func play(_ samples: Data) -> Bool {
        let count = samples.count / 4
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else { return false }
        buffer.frameLength = AVAudioFrameCount(count)
        samples.withUnsafeBytes { _ = memcpy(buffer.floatChannelData![0], $0.baseAddress!, samples.count) }
        if !engine.isRunning { do { try engine.start() } catch { return false } }
        queue.append(buffer)
        schedule(buffer)
        player.play()
        trace?.mark(.playback)
        return true
    }

    private(set) var isAnswering = false // her name; then it is the user's turn, whatever else she is doing
    private var recording: (file: URL, sound: Data)?
    static var kept = URL.applicationSupportDirectory.appending(path: "Eris/sounds")
    static func file(for text: String) -> URL {
        kept.appending(path: SHA256.hash(data: Data("\(Settings.voice)|\(Settings.speed)|\(text)".utf8)).prefix(12).map { String(format: "%02x", $0) }.joined())
    }
    /// A damaged file could be silent, or very loud.
    static func isSound(_ data: Data) -> Bool {
        guard data.count > 9600, data.count < 4_000_000, data.count % 4 == 0 else { return false }
        let samples = data.withUnsafeBytes { raw in stride(from: 0, to: data.count, by: 4).map { abs(raw.loadUnaligned(fromByteOffset: $0, as: Float.self)) } }
        return samples.allSatisfy { $0 <= 1.5 } && samples.contains { $0 > 0.01 } // what isn't a number fails the first
    }
    private func keep() {
        guard let (file, sound) = recording else { return }
        recording = nil
        guard Self.isSound(sound) else { return }
        writing.async {
            let files = FileManager.default
            // With another voice, speed or name, the old ones are of no use.
            if let old = try? files.contentsOfDirectory(at: Self.kept, includingPropertiesForKeys: nil), old.count >= 12 { old.forEach { try? files.removeItem(at: $0) } }
            try? files.createDirectory(at: Self.kept, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try? sound.write(to: file, options: .atomic)
        }
    }

    private func schedule(_ buffer: AVAudioPCMBuffer) {
        let (gen, run) = (generation, run)
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async {
                // An engine that stopped by itself reports everything as played.
                guard let self, self.generation == gen, self.run == run, self.engine.isRunning, !self.queue.isEmpty else { return }
                self.queue.removeFirst()
                self.idleIfDone()
            }
        }
    }

    /// Repeats the sentence that was cut off, then carries on.
    private func playAgain() {
        guard !queue.isEmpty else { return }
        run += 1
        player.stop()
        guard (try? engine.start()) != nil else { return }
        queue.forEach(schedule)
        player.play()
    }

    private func idleIfDone() {
        guard !isSpeaking else { return }
        unheardWords = 0
        saying = ""
        onLevel(0)
        engine.pause()
        trace?.playing = false
        trace?.finishIfIdle()
        trace = nil
        onIdle()
        isAnswering = false
    }

    /// The captions still show the answer, so leave time to read it. The next reply restarts the voice.
    private func voiceEnded(_ p: Process) {
        guard process === p, utterances > 0 else { return }
        if !hasFailed { onFailure() }
        hasFailed = true
        recording = nil
        utterances = 0
        leaveOnScreen()
    }

    private func leaveOnScreen() {
        reading += 1
        let current = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + min(Settings.silentMode ? 900 : 40, max(3, Double(unheardWords) * 0.3))) { [weak self] in
            guard let self, self.generation == current else { return }
            self.reading -= 1
            self.idleIfDone()
        }
    }
}
