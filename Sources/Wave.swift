import SwiftUI

/// How loud it was in the last moments, as small bars. The numbers are the same as in windows/wave.py.
struct Wave: Equatable {
    static let count = 25, tallest = 18.0, least = 2.0
    private(set) var heights = [Double](repeating: least, count: count)

    static func height(_ level: Double) -> Double { level.isFinite ? least + (tallest - least) * min(1, max(0, level)).squareRoot() : least }
    /// The latest is on the right.
    mutating func add(_ level: Double) { heights = heights.dropFirst() + [Self.height(level)] }
    /// Only while the user speaks, somebody can see it and the system isn't asked for less motion.
    static func isShown(_ phase: Phase, visible: Bool, reduceMotion: Bool) -> Bool { phase == .listening && visible && !reduceMotion }
}

/// Below the orb while it listens. It takes the level that the microphone gives the orb anyway, and its clock ends with it.
struct WaveView: View {
    let state: OrbState
    private final class Past { var wave = Wave(), at = Date.distantPast }
    @State private var past = Past()

    var body: some View {
        TimelineView(.periodic(from: .now, by: Settings.mode == .eco ? 0.1 : 0.05)) { moment in
            Canvas { area, size in
                if moment.date > past.at { past.wave.add(state.level); past.at = moment.date }
                for (i, height) in past.wave.heights.enumerated() {
                    let x = size.width / 2 + (Double(i) - Double(Wave.count - 1) / 2) * 5, edge = min(1, Double(min(i, Wave.count - 1 - i) + 1) / 6)
                    area.fill(Path(roundedRect: CGRect(x: x - 1, y: (size.height - height) / 2, width: 2, height: height), cornerRadius: 1), with: .color(state.phase.color.opacity(0.75 * edge)))
                }
            }
        }
        .frame(width: 130, height: Wave.tallest)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

func waveCheck(_ file: String) throws {
    struct Cases: Decodable { let wave: [[Double]] }
    struct File: Decodable { let overview: Cases }
    for one in try JSONDecoder().decode(File.self, from: Data(contentsOf: URL(fileURLWithPath: file))).overview.wave { precondition(abs(Wave.height(one[0]) - one[1]) < 0.01, "\(one)") }
    var wave = Wave()
    precondition(Wave.height(.nan) == Wave.least)
    for _ in 0..<40 { wave.add(1) }
    wave.add(0)
    precondition(wave.heights.count == Wave.count && wave.heights.last == Wave.least && wave.heights[0] == Wave.tallest)
    precondition(Wave.isShown(.listening, visible: true, reduceMotion: false) && !Wave.isShown(.listening, visible: false, reduceMotion: false) && !Wave.isShown(.listening, visible: true, reduceMotion: true) && !Wave.isShown(.speaking, visible: true, reduceMotion: false) && !Wave.isShown(.idle, visible: true, reduceMotion: false))
}
