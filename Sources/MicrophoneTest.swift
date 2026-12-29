import AVFoundation
import SwiftUI

/// Shows whether the microphone hears anything: opened by a click, for ten seconds at most, and only while it is on screen.
/// Only how loud it is reaches this place, never the sound. Nothing is recorded, kept or recognised.
final class MicrophoneTest: ObservableObject {
    static let shared = MicrophoneTest()
    static let seconds = 10.0
    @Published private(set) var isOn = false
    @Published private(set) var level = 0.0
    @Published private(set) var said = ""
    var mayStart: () -> Bool = { false } // also ends standing by for the name: one microphone at a time
    var onEnd: () -> Void = {}
    private var engine: AVAudioEngine?
    private var levels: [Double] = []

    func start() {
        guard !isOn else { return }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: break
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
            return said = "macOS asks whether I may use the microphone. Allow it, then press Test again."
        default: return said = "macOS doesn't let me use the microphone. Turn it on under “Microphone”, at the end of this page."
        }
        guard mayStart() else { return said = "I'm listening or talking right now. Try again in a moment." }
        let new = AVAudioEngine()
        if let problem = Listener.open(new, Microphones.current(), isCancelling: false, hear: { [weak self, weak new] _, level in
            guard let self, self.isOn, self.engine === new else { return }
            self.levels.append(level)
            self.level = min(1, level * 12)
        }) {
            said = problem
            return onEnd()
        }
        (engine, levels, isOn, said) = (new, [], true, "Say something. It ends by itself after ten seconds.")
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.seconds) { [weak self, weak new] in if let self, let new, self.engine === new { self.stop() } }
    }

    func stop() {
        guard isOn, let engine else { return }
        Listener.close(engine, isCancelling: false)
        said = Self.verdict(levels)
        (self.engine, levels, level, isOn) = (nil, [], 0, false)
        onEnd()
    }

    /// What the loudness of some moments in a row says. It goes by the same rule as listening does, but can't tell a voice from another sound.
    static func verdict(_ levels: [Double]) -> String {
        guard let peak = levels.max() else { return "No sound arrives from this microphone. Choose another one, or unplug it and plug it in again." }
        guard peak > 0.00001 else { return "The microphone is open, but completely silent. It may be muted, on the device itself or in the sound settings." }
        let room = levels.sorted()[levels.count / 10] // the quietest moments
        var run = 0, longest = 0
        for level in levels {
            run = level > max(0.004, room * 2.5) ? run + 1 : 0
            longest = max(longest, run)
        }
        if longest >= 3 { return peak < 0.012 ? "I hear something, but softly. Come closer, or turn the microphone up." : "I hear something, and it's loud enough for me." }
        return room > 0.03 ? "I hear only a steady noise. It would make you hard to understand." : "The microphone is open, but I heard nothing louder than the room. Speak while the test runs, or choose another one."
    }
}

struct MicrophoneTestRow: View {
    @ObservedObject var test: MicrophoneTest

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Does it hear you?").accessibilityHidden(true)
                Spacer(minLength: 8)
                Chip(title: test.isOn ? "Stop" : "Test") { test.isOn ? test.stop() : test.start() }.accessibilityLabel(test.isOn ? "Stop the microphone test" : "Test the microphone")
            }
            if test.isOn { LevelBar(level: test.level) }
            Text(test.said.isEmpty ? "Opens the microphone for ten seconds and shows how loud it is. Nothing is recorded." : test.said)
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
        }
        .onDisappear { test.stop() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) { // closed, in the Dock, covered or behind the lock screen
            if let window = $0.object as? NSWindow, window.styleMask.contains(.miniaturizable), !window.occlusionState.contains(.visible) { test.stop() }
        }
    }
}

struct LevelBar: View {
    let level: Double
    var body: some View {
        GeometryReader { place in
            Capsule().fill(.white.opacity(0.09)).overlay(alignment: .leading) { Capsule().fill(accent).frame(width: place.size.width * level) }
        }
        .frame(height: 4)
        .accessibilityElement().accessibilityLabel("Loudness").accessibilityValue("\(Int(level * 100)) percent")
    }
}

/// With made-up loudness. No microphone is opened.
func microphoneTestCheck(_ file: String) throws {
    let start = (try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: file))) as? [String: Any])?["start"] as? [String: Any]
    guard let cases = start?["heard"] as? [[Any]] else { preconditionFailure("tests/interface.json") }
    for one in cases {
        let levels = (one[0] as! [[Double]]).flatMap { Array(repeating: $0[0], count: Int($0[1])) }, said = MicrophoneTest.verdict(levels)
        precondition(said.contains(one[1] as! String), "\(one): \(said)")
    }
}
