import SwiftUI

/// Silent mode: a small button that is always there, and a pane at the top of the screen that shows the answers
/// instead of speaking them.
enum Silent {
    /// "Eris, turn on silent mode" is true, "leave silent mode" is false, and anything else is nil.
    /// The user can choose a phrase of their own; "silent mode" always works too.
    static func wanted(by text: String, phrase: String = Settings.silentPhrase, name: String = Settings.assistantName, learned: [String] = Settings.heardAs) -> Bool? {
        func plain(_ text: String) -> String {
            WakeWord.remainder(of: text, name: name, learned: learned)
                .replacing(#/\b(silent|silence|silently) ?(mode|mood|mod|moat)\b/#, with: "silent mode")
                .replacing(#/^((please|hey|ok|okay|now|just) )+|( (please|now|right now|again|thanks|thank you|for me))+$/#, with: "")
        }
        let said = plain(text), own = plain(phrase)
        // Whole sentences only, so that "what is silent mode" and "put my phone in silent mode" reach the AI.
        func matches(_ pattern: String) -> Bool { (try? Regex(pattern).wholeMatch(in: said)) != nil }
        let ask = "((can|could|will|would) you (please )?|lets |let s |i want (you to |to )?|i need |i d like (you to |to )?)?"
        // Verbs such as "open" and "close" are left out for the user's own phrase: with "notes", "open notes" means the app.
        for (phrase, more, less, the) in [(own, "", "", ""), ("silent mode", "|start|open|use|set|(switch|change)( over| back)? (in)?to|put yourself (in|into|on)|get into",
                                                          "|end|quit|close|cancel|remove|no more|(im|i m|i am) done with|(get|come|switch)( back)? (out of|from)", "(the |your )?")] where !phrase.isEmpty {
            // "of" is how "off" is often heard.
            if matches("\(ask)((turn|switch|shut)( back)? (off|of)|exit( from)?|leave|stop|disable|deactivate\(less)) \(the)\(phrase)|\(ask)(turn|switch|shut) \(the)\(phrase)( back)? (off|of)|\(phrase) off") { return false }
            if matches("(can|could|will|would) you use .*") { continue } // a question
            if matches("\(ask)(((turn|switch)( back)? on|go( back)?( in| into| to)?|enter|activate|enable\(more)) )?\(the)\(phrase)|\(ask)(turn|switch) \(the)\(phrase)( back)? on|\(phrase) on") { return true }
        }
        return said == "go silent" ? true : nil
    }

    /// Whether a phrase can switch it both on and off without taking the place of something people say anyway.
    static func allows(_ phrase: String) -> Bool {
        let said = WakeWord.words(phrase), words = said.split(separator: " ").map(String.init)
        let everyday: Set<String> = ["on", "off", "of", "out", "in", "to", "the", "a", "you", "i", "me", "it", "my", "and", "is", "yes", "yeah", "no", "hello", "hi", "hey", "ok", "okay", "thanks", "thank", "now", "again", "back", "exit", "leave", "enter", "end", "enable", "disable", "text", "talk", "speak", "work", "good", "great", "right", "sure", "deep", "dive",
                                     "music", "song", "songs", "video", "light", "lights", "lamp", "wifi", "bluetooth", "volume", "brightness", "screen", "display", "sound", "camera", "tv", "television", "alarm", "timer", "heating", "fan", "computer", "pc", "laptop", "next", "previous", "last", "up", "down", "call", "mum", "mom", "dad"]
        return said.count >= 3 && Halt(said) == nil && !words.allSatisfy { everyday.contains($0) || WakeWord.isCommon($0) }
            && wanted(by: said, phrase: said) == true && wanted(by: "turn off \(said)", phrase: said) == false && wanted(by: "\(said) off", phrase: said) == false && wanted(by: "turn off silent mode", phrase: said) == false
    }
}

/// What both kinds of pop-up can do.
protocol PopUp: NSPanel {
    var isBusy: Bool { get } // the user is moving or reading it, so it must not leave
    func present()
}

private func floatingPanel(_ panel: NSPanel) {
    panel.level = .statusBar
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.hidesOnDeactivate = false
    panel.appearance = NSAppearance(named: .darkAqua) // it lies over anything
}

private final class FirstClickView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: The pane

private struct ContentHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct SilentPane: View {
    static let width: CGFloat = 480, tallest: CGFloat = 220
    @ObservedObject var state: OrbState
    let onStop: () -> Void
    @State private var height: CGFloat = 0
    @State private var hasMore = false // below what is shown
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Circle().fill(state.phase.color).frame(width: 7, height: 7).shadow(color: state.phase.color, radius: 5)
                Text(state.phase == .speaking ? Settings.assistantName : state.status)
                    .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(state.phase.color).lineLimit(1)
                Spacer()
                Button(action: onStop) {
                    Image(systemName: "xmark").font(.system(size: 9.5, weight: .bold)).foregroundStyle(.white.opacity(0.7))
                        .frame(width: 22, height: 22).background(.white.opacity(0.1), in: Circle())
                }
                .buttonStyle(SoftButton())
                .accessibilityLabel(state.phase == .idle ? "Close" : "Stop")
            }
            if !state.caption.isEmpty {
                ScrollView {
                    Text(state.caption)
                        .font(.system(size: 14)).lineSpacing(3).foregroundStyle(.white.opacity(0.94))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(GeometryReader { Color.clear.preference(key: ContentHeight.self, value: $0.size.height) })
                }
                .id(state.captionID) // a new answer starts at its beginning
                .scrollBounceBehavior(.basedOnSize)
                .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.containerSize.height < $0.contentSize.height - 4 } action: { hasMore = $1 }
                .frame(height: min(Self.tallest, max(20, height)))
                .mask { // text fades out where there is more to scroll to
                    VStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .black.opacity(hasMore ? 0.25 : 1)], startPoint: .top, endPoint: .bottom).frame(height: 18)
                    }
                }
                .onPreferenceChange(ContentHeight.self) { height = $0 }
            }
        }
        .padding(.leading, 18).padding([.trailing, .vertical], 13)
        .frame(width: Self.width)
        .background(Color(red: 0.03, green: 0.035, blue: 0.05).opacity(0.93), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .glass()
        .background(GeometryReader { [state] area in Color.clear.onChange(of: area.size.height, initial: true) { state.paneHeight = area.size.height } })
        .shadow(color: .black.opacity(0.45), radius: 16, y: 6)
        .animation(.smooth(duration: 0.3), value: height)
        .padding(.horizontal, 24).padding(.bottom, 30).padding(.top, 8)
        .offset(y: state.visible || reduceMotion ? 0 : -50)
        .opacity(state.visible ? 1 : 0)
        .animation(.glide, value: state.visible)
        .frame(maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }
}

final class SilentPanel: NSPanel, PopUp {
    private static let size = CGSize(width: SilentPane.width + 48, height: SilentPane.tallest + 110)

    private let state: OrbState

    init(state: OrbState, onStop: @escaping () -> Void) {
        self.state = state
        super.init(contentRect: CGRect(origin: .zero, size: Self.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        floatingPanel(self)
        contentView = FirstClickView(rootView: SilentPane(state: state, onStop: onStop))
    }

    /// The pointer over the text keeps it open; the empty part of the window below doesn't count.
    var isBusy: Bool {
        let pane = CGRect(x: frame.minX + 24, y: frame.maxY - 8 - state.paneHeight, width: SilentPane.width, height: state.paneHeight)
        return isVisible && pane.contains(NSEvent.mouseLocation)
    }

    func present() {
        let mouse = NSEvent.mouseLocation
        if let area = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? .main)?.visibleFrame {
            setFrame(CGRect(x: area.midX - Self.size.width / 2, y: area.maxY - Self.size.height, width: Self.size.width, height: Self.size.height), display: true)
        }
        orderFrontRegardless()
    }
}

// MARK: The button

struct SilentButton: View {
    static let size: CGFloat = 76 // of the window; the button itself is smaller, to leave room for its glow
    @ObservedObject var state: OrbState
    @State private var isOver = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let color = state.phase.color, isActive = state.phase != .idle
        ZStack {
            Circle().fill(Color(red: 0.05, green: 0.06, blue: 0.08).opacity(0.88))
            Circle().strokeBorder(.white.opacity(0.18), lineWidth: 1)
            Circle().stroke(color.opacity(0.9), lineWidth: 2.5).frame(width: 29, height: 29)
            Circle().fill(RadialGradient(colors: [.white, color, color.opacity(0)], center: .center, startRadius: 0, endRadius: 13))
                .frame(width: 26, height: 26)
                .phaseAnimator([1.0, 0.72], trigger: isActive) { core, scale in
                    core.scaleEffect(isActive && !reduceMotion ? scale : 0.8)
                } animation: { _ in .easeInOut(duration: 0.7) }
        }
        .frame(width: 52, height: 52)
        .shadow(color: isActive ? color.opacity(0.8) : .black.opacity(0.4), radius: isActive ? 9 : 5)
        .opacity(isActive || isOver ? 1 : 0.55) // out of the way until it is needed
        .scaleEffect(isOver && !reduceMotion ? 1.06 : 1)
        .animation(.smooth(duration: 0.35), value: isActive)
        .animation(.smooth(duration: 0.25), value: isOver)
        .onHover { isOver = $0 }
        .frame(width: Self.size, height: Self.size)
        .accessibilityElement()
        .accessibilityLabel(isActive ? "\(Settings.assistantName), \(state.status). Stop." : "Talk to \(Settings.assistantName)")
        .accessibilityAddTraits(.isButton)
    }
}

/// Always on screen in silent mode. Click it to talk, drag it anywhere, and right-click it for more.
final class SilentButtonPanel: NSPanel {
    private let onClick: () -> Void
    private var grab: (mouse: CGPoint, origin: CGPoint)?
    private var isDragging = false

    init(state: OrbState, menu: NSMenu, onClick: @escaping () -> Void) {
        self.onClick = onClick
        super.init(contentRect: CGRect(x: 0, y: 0, width: SilentButton.size, height: SilentButton.size),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        floatingPanel(self)
        contentView = FirstClickView(rootView: SilentButton(state: state).accessibilityAction { onClick() })
        contentView?.menu = menu
        // Plugging in a screen can leave it outside all of them.
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            if self?.isVisible == true { self?.present() }
        }
    }

    private func area(at point: CGPoint) -> CGRect? { (NSScreen.screens.first { $0.frame.contains(point) } ?? .main)?.visibleFrame }

    func present() {
        if let area = area(at: isVisible ? CGPoint(x: frame.midX, y: frame.midY) : NSEvent.mouseLocation) {
            let place = Settings.silentPlace
            setFrameOrigin(CGPoint(x: area.minX + place.x * (area.width - frame.width), y: area.minY + place.y * (area.height - frame.height)))
        }
        orderFrontRegardless()
    }

    override func sendEvent(_ event: NSEvent) {
        let mouse = NSEvent.mouseLocation
        switch event.type {
        case .leftMouseDown where event.modifierFlags.contains(.control):
            if let view = contentView, let menu = view.menu { NSMenu.popUpContextMenu(menu, with: event, for: view) }
        case .leftMouseDown: grab = (mouse, frame.origin)
        case .leftMouseDragged:
            guard let grab else { return }
            let moved = CGPoint(x: mouse.x - grab.mouse.x, y: mouse.y - grab.mouse.y)
            isDragging = isDragging || hypot(moved.x, moved.y) > 4
            if isDragging { setFrameOrigin(CGPoint(x: grab.origin.x + moved.x, y: grab.origin.y + moved.y)) }
        case .leftMouseUp:
            guard grab != nil else { return }
            grab = nil
            if isDragging { isDragging = false; settle() } else { onClick() }
        default: super.sendEvent(event)
        }
    }

    /// Glides to the nearest side of the screen, so that it covers as little as possible.
    private func settle() {
        guard let area = area(at: CGPoint(x: frame.midX, y: frame.midY)) else { return }
        let x: CGFloat = frame.midX < area.midX ? 0 : 1
        let y = max(0, min(1, (frame.minY - area.minY) / max(1, area.height - frame.height)))
        Settings.store.set(x, forKey: "silentX")
        Settings.store.set(y, forKey: "silentY")
        let origin = CGPoint(x: area.minX + x * (area.width - frame.width), y: area.minY + y * (area.height - frame.height))
        NSAnimationContext.runAnimationGroup {
            $0.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.35
            $0.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
            animator().setFrame(CGRect(origin: origin, size: frame.size), display: true)
        }
    }
}
