import MetalKit
import SwiftUI

enum Phase: String {
    case listening = "Listening", thinking = "Working", speaking = "Speaking", asking = "Needs your OK", idle = "Ready"
    /// Linear RGB for the orb; `color` is a lighter version for text.
    /// The user's colour replaces every one except working, which stays amber, and asking, which stays red.
    var tint: SIMD3<Float> {
        if self != .thinking, self != .asking, let chosen = OrbColor.tint(Settings.orbColor) { return chosen }
        return switch self {
        case .thinking: [1, 0.46, 0.10]
        case .asking: [1, 0.12, 0.16]
        case .speaking: [0.12, 0.70, 1]
        case .listening: [0.05, 0.85, 0.80]
        case .idle: [0.10, 0.50, 0.95]
        }
    }
    var color: Color {
        let c = tint * 0.7 + 0.3
        return Color(red: Double(c.x), green: Double(c.y), blue: Double(c.z))
    }
}

final class OrbState: ObservableObject {
    @Published var phase = Phase.idle { didSet { if phase == .asking { showsPalette = false } } }
    @Published var caption = ""
    @Published var captionID = 0 // changes when a new caption replaces the old one, not when it grows
    @Published var visible = false
    @Published var isDeep = false // working on a deep dive
    @Published var deepNext = false // the next request will be one
    @Published var isPrivate = false // nothing of this conversation is kept
    var status: String { (isDeep && phase == .thinking ? "Deep dive" : phase.rawValue) + (isPrivate ? " · private" : "") }
    @Published var layout = OrbLayout() // of the pop-up
    @Published var log: [Entry] = [] { didSet { Talks.keep(log) } }
    @Published var talks: [Talk] = [] // saved conversations
    @Published var acts: [Act] = [] // what it did
    @Published var asked: Approval? // the action on screen that waits for the user
    @Published var grants: [Grant] = [] // allowed for longer than once
    @Published var isConfirming = false // the key is being held to allow something
    @Published var update: String? // a newer version
    @Published var problem: (title: String, command: String?)? // with the AI in use
    @Published var notes: [Note] = [] // the long-term memory
    @Published var waiting = 0 // actions that need the user's OK
    @Published var held: [Moments.Remark] = [] // what Eris wanted to say, but not now
    @Published var skills: [Forge.Kept] = []
    @Published var showsSkills = false
    @Published var showsPalette = false { didSet { if showsPalette, phase == .asking { showsPalette = false } } } // nothing may lie over a question
    @Published var setting: (page: String, row: String)? // to show in the settings
    @Published var timeline: Timeline.Look? // what was asked for, to show in the memory window
    @Published var hits: [FileIndex.Hit] = [] // files that were found
    @Published var goal: UUID? // the entry of the conversation to scroll to
    var isWritingNote = false // so the map stays, and what was written with it
    @Published var tasks: [Job] = [] // running in the background
    var paneHeight: CGFloat = 0 // of the text at the top of the screen in silent mode
    var level = 0.0 // read by the renderer every frame, so no need to publish it
}

struct Entry: Identifiable, Codable {
    var id = UUID()
    let fromUser: Bool
    let text: String
    var isPrivate: Bool? // it may hold something from the calendar or email
    var isSecret: Bool? // it may hold something from a private note that never left this Mac
    var isOutside: Bool? // anybody may have written a part of it, such as the name of a branch
    var ai: String? // the AI that was asked, or answered
}

/// Rests while nobody can see its window. Its clock would go on ticking 60 times a second.
class RestingView: MTKView {
    var isResting = false { didSet { rest() } } // its owner has nothing to show
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        if let window { NotificationCenter.default.addObserver(self, selector: #selector(rest), name: NSWindow.didChangeOcclusionStateNotification, object: window) }
        rest()
    }
    @objc private func rest() { isPaused = isResting || window?.occlusionState.contains(.visible) != true }
}

/// Draws the orb. Everything eases towards its target, so state changes flow into each other.
final class OrbRenderer: NSObject, MTKViewDelegate {
    private struct Uniforms { var motion: SIMD4<Float>; var color: SIMD4<Float> }

    let device: MTLDevice
    let state: OrbState
    var reduceMotion = false
    private let alwaysShown: Bool // in the command centre; the pop-up comes and goes
    var isShown: Bool { alwaysShown || state.visible }
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private var last = CACurrentMediaTime()
    private var time = 0.0, spin = 0.0, speed = 0.6, energy = 0.0, appear = 0.0
    private var tint = Phase.idle.tint

    init?(state: OrbState, alwaysShown: Bool = false) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: orbShader, options: nil) else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "orbVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "orbFragment")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        self.device = device
        self.state = state
        self.alwaysShown = alwaysShown
        self.queue = queue
        self.pipeline = pipeline
    }

    func advance(_ dt: Double) {
        func eased(_ value: Double, _ target: Double, _ rate: Double) -> Double { value + (target - value) * (1 - exp(-dt * rate)) }
        let pace = reduceMotion ? 0.1 : 1.0
        appear = eased(appear, isShown ? 1 : 0, isShown ? 3.2 : 4.5)
        speed = eased(speed, state.phase == .thinking ? 2.6 : state.phase == .idle ? 0.6 : 1.0, 2.5)
        let target: Double = switch state.phase {
        case .thinking: 0.42 + 0.14 * sin(time * 3.1)
        case .asking: state.isConfirming ? 1 : 0.3 + 0.1 * sin(time * 2)
        case .idle: 0.18
        case .listening, .speaking: 0.2 + 0.8 * state.level
        }
        energy = eased(energy, target, target > energy ? 18 : 6) // quick to flare, slow to fade
        time += dt * pace * (1 + energy * 0.6)
        spin += dt * pace * (speed + (1 - appear) * 5) // whirls into place as it opens
        tint += (state.phase.tint - tint) * Float(1 - exp(-dt * 4))
    }

    func encode(_ pass: MTLRenderPassDescriptor) -> MTLCommandBuffer? {
        guard let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        var uniforms = Uniforms(motion: SIMD4(Float(time), Float(spin), Float(energy), Float(appear)), color: SIMD4(tint, 1))
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return buffer
    }

    func draw(in view: MTKView) {
        guard view.window?.occlusionState.contains(.visible) == true else { return }
        // The command centre can stay open for hours, so idle at half the frame rate.
        let isCalm = alwaysShown && state.phase == .idle
        // Nobody is there to see it after two minutes without mouse and keys.
        let isAway = isCalm && CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) > 120
        view.preferredFramesPerSecond = isAway ? 5 : (isCalm ? 30 : 60) / (Settings.mode == .eco ? 2 : 1)
        let now = CACurrentMediaTime()
        advance(min(now - last, 0.05))
        last = now
        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable, let buffer = encode(pass) else { return }
        buffer.present(drawable)
        buffer.commit()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
}

private struct ReactorView: NSViewRepresentable {
    let renderer: OrbRenderer
    var running: Bool
    var reduceMotion: Bool

    func makeNSView(context: Context) -> RestingView {
        let view = RestingView(frame: .zero, device: renderer.device)
        view.delegate = renderer
        view.layer?.isOpaque = false
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        view.preferredFramesPerSecond = 60
        return view
    }

    func updateNSView(_ view: RestingView, context: Context) {
        renderer.reduceMotion = reduceMotion
        if running { view.isResting = false; return }
        // Let the closing animation finish, then stop using the GPU.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [renderer] in view.isResting = !renderer.isShown }
    }
}

/// The live orb, or a plain disc if Metal is unavailable.
struct Reactor: View {
    let renderer: OrbRenderer?
    var running: Bool
    var reduceMotion: Bool
    var color: Color

    var body: some View {
        if let renderer { ReactorView(renderer: renderer, running: running, reduceMotion: reduceMotion) }
        else { Circle().fill(color).padding(80) }
    }
}

struct OrbView: View {
    @ObservedObject var state: OrbState
    let renderer: OrbRenderer?
    var onStop: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let layout = state.layout
        ZStack(alignment: layout.captionAbove ? .bottom : .top) {
            Button(action: onStop) {
                Reactor(renderer: renderer, running: state.visible, reduceMotion: reduceMotion, color: state.phase.color)
                    .frame(width: layout.orb, height: layout.orb)
                    .contentShape(Circle().inset(by: layout.orb * 0.16))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(Settings.assistantName), \(state.status). Stop.")
            .offset(x: layout.shift)
            OrbCaption(state: state, side: abs(layout.shift) < 60 ? .center : layout.shift < 0 ? .leading : .trailing)
                .padding(layout.captionAbove ? .bottom : .top, max(0, layout.orb - 22))
        }
        .frame(width: OrbLayout.width, height: layout.orb + OrbLayout.caption, alignment: layout.captionAbove ? .bottom : .top)
        .opacity(state.visible ? 1 : 0)
        .blur(radius: state.visible || reduceMotion ? 0 : 10)
        .animation(.smooth(duration: 0.6), value: state.visible)
    }
}

struct OrbCaption: View {
    @ObservedObject var state: OrbState
    var maxHeight: CGFloat = 92
    var side = Alignment.center // where the orb is
    var backed = true // a soft shadow, so the words stay readable over any window. Only the pop-up has it
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 7) {
            ZStack {
                Text(state.status.uppercased())
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .tracking(4)
                    .foregroundStyle(state.phase.color)
                    .id(state.status)
                    .transition(.blurReplace)
            }
            .animation(.smooth(duration: 0.5), value: state.status)
            if hasWave { WaveView(state: state).transition(.opacity) }
            ZStack(alignment: .top) {
                if state.phase == .asking { question.transition(.opacity) } else {
                    // Speech runs at about three words a second; the words keep just ahead of it.
                    FlowingText(text: state.caption, maxHeight: hasWave ? maxHeight - Wave.tallest - 7 : maxHeight, interval: state.phase == .speaking ? 0.29 / Settings.speed : 0.065)
                        .id(state.captionID)
                        .transition(.opacity.animation(.smooth(duration: 0.25)))
                }
            }
        }
        .padding(.horizontal, 30).padding(.vertical, 18)
        .background {
            if backed { RoundedRectangle(cornerRadius: 34).fill(.black.opacity(0.8)).blur(radius: 15) }
        }
        .frame(maxWidth: 430, alignment: side)
        .animation(.smooth(duration: 0.5), value: state.captionID)
    }

    private var hasWave: Bool { backed && Wave.isShown(state.phase, visible: state.visible, reduceMotion: reduceMotion) }

    /// The question, what would be done exactly, and how to answer.
    private var question: some View {
        let lines = state.caption.split(separator: "\n").map(String.init)
        return VStack(spacing: 6) {
            Text(lines.first ?? "").font(.system(size: 15, weight: .medium, design: .rounded)).foregroundStyle(.white)
            if lines.count > 2 {
                Text(lines[1]).font(.system(size: 11, design: .monospaced)).foregroundStyle(.white.opacity(0.75)).lineLimit(4).truncationMode(.middle)
            }
            Text(state.isConfirming ? "Keep holding…" : lines.last ?? "").font(.system(size: 11.5)).foregroundStyle(state.phase.color)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 370)
    }
}

private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Floats above every app without taking keyboard focus. The orb can be dragged to a new spot.
final class OrbPanel: NSPanel, PopUp {
    private let state: OrbState
    private var grab: (mouse: CGPoint, origin: CGPoint)?
    private var isDragging = false
    var isBusy: Bool { isDragging }

    init(state: OrbState, onStop: @escaping () -> Void) {
        self.state = state
        super.init(contentRect: NSRect(x: 0, y: 0, width: OrbLayout.width, height: 400),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        appearance = NSAppearance(named: .darkAqua) // it lies over anything
        contentView = FirstClickHostingView(rootView: OrbView(state: state, renderer: OrbRenderer(state: state), onStop: onStop))
    }

    private func area(at point: CGPoint) -> CGRect? { (NSScreen.screens.first { $0.frame.contains(point) } ?? .main)?.visibleFrame }

    func present() {
        if let area = area(at: NSEvent.mouseLocation) {
            state.layout = OrbLayout(place: Settings.orbPlace, orb: 320 * Settings.orbSize, in: area)
            setFrame(state.layout.frame, display: true)
        }
        orderFrontRegardless()
    }

    override func sendEvent(_ event: NSEvent) {
        let mouse = event.type == .leftMouseDown || grab != nil ? convertPoint(toScreen: event.locationInWindow) : .zero
        switch event.type {
        case .leftMouseDown:
            grab = (mouse, frame.origin)
        case .leftMouseDragged:
            guard let grab else { break }
            let moved = CGPoint(x: mouse.x - grab.mouse.x, y: mouse.y - grab.mouse.y)
            isDragging = isDragging || hypot(moved.x, moved.y) > 4
            if isDragging { setFrameOrigin(CGPoint(x: grab.origin.x + moved.x, y: grab.origin.y + moved.y)) }
            return
        case .leftMouseUp:
            grab = nil
            guard isDragging else { break }
            isDragging = false
            let centre = state.layout.centre(at: frame.origin)
            if let area = area(at: centre) {
                let place = OrbLayout.place(of: centre, orb: state.layout.orb, in: area)
                Settings.store.set(place.x, forKey: "orbX")
                Settings.store.set(place.y, forKey: "orbY")
                state.layout = OrbLayout(place: place, orb: state.layout.orb, in: area)
                setFrame(state.layout.frame, display: true)
            }
            // Let go of the button away from the orb, so that a drag doesn't also count as a click.
            if let away = NSEvent.mouseEvent(with: .leftMouseUp, location: CGPoint(x: -9999, y: -9999), modifierFlags: [], timestamp: event.timestamp,
                                             windowNumber: windowNumber, context: nil, eventNumber: event.eventNumber, clickCount: 1, pressure: 0) {
                super.sendEvent(away)
            }
            return
        default: break
        }
        super.sendEvent(event)
    }
}
