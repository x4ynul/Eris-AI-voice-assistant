import AVFoundation

/// Plays speech from the local neural voice in voice/server.py.
final class Speaker {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 24000, channels: 1)!
    private var process: Process?
    private var input: FileHandle?
    private var generation: UInt32 = 1
    private var utterances = 0 // still being generated
    private var buffers = 0 // still being played
    var onIdle: () -> Void = {}
    var onLevel: (Double) -> Void = { _ in }
    var isSpeaking: Bool { utterances + buffers > 0 }

    init() {
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        player.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            let level = min(1, loudness(buffer) * 5)
            DispatchQueue.main.async { if self?.isSpeaking == true { self?.onLevel(level) } }
        }
        startVoice()
    }

    func say(_ text: String) {
        if process?.isRunning != true { startVoice() }
        utterances += 1
        send(["gen": generation, "text": text.filter { !"*`#".contains($0) },
              "voice": Settings.voice, "pace": Settings.pace])
    }

    func stop() {
        generation += 1
        utterances = 0
        buffers = 0
        player.stop()
        engine.pause()
        send(["gen": generation])
    }

    private func send(_ message: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: message) else { return }
        data.append(10)
        try? input?.write(contentsOf: data)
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

    private func receive(_ gen: UInt32, _ samples: Data) {
        guard gen == generation else { return } // stopped since
        if samples.isEmpty {
            utterances -= 1
            return idleIfDone()
        }
        let count = samples.count / 4
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else { return }
        buffer.frameLength = AVAudioFrameCount(count)
        samples.withUnsafeBytes { _ = memcpy(buffer.floatChannelData![0], $0.baseAddress!, samples.count) }
        if !engine.isRunning { do { try engine.start() } catch { return } }
        buffers += 1
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.generation == gen else { return }
                self.buffers -= 1
                self.idleIfDone()
            }
        }
        player.play()
    }

    private func idleIfDone() {
        guard !isSpeaking else { return }
        onLevel(0)
        engine.pause()
        onIdle()
    }

    /// The captions still show the answer, so carry on without sound; the next reply restarts the voice.
    private func voiceEnded(_ p: Process) {
        guard process === p, utterances > 0 else { return }
        utterances = 0
        idleIfDone()
    }
}
