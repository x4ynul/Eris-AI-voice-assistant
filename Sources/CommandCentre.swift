import AVFoundation
import Speech
import SwiftUI

struct CentreActions {
    var talk: () -> Void = {}
    var stop: () -> Void = {}
    var send: (String) -> Void = { _ in }
    var preview: () -> Void = {}
    var teach: () -> Void = {}
    var cancel: (Job) -> Void = { _ in }
    var newConversation: () -> Void = {}
    var begin: () -> Void = {}
}

let cyan = Color(red: 0.32, green: 0.88, blue: 1)
let magenta = Color(red: 1, green: 0.33, blue: 0.68)

/// The main window: conversation on the left, the orb in the middle, settings on the right.
struct CommandCentre: View {
    @ObservedObject var state: OrbState
    let renderer: OrbRenderer?
    let actions: CentreActions
    @AppStorage("onboarded") private var onboarded = Settings.onboarded
    @AppStorage("assistantName") private var assistantName = Settings.assistantName

    var body: some View {
        Group {
            if onboarded {
                HStack(spacing: 0) {
                    ConversationPanel(state: state, actions: actions).frame(width: 256)
                    Stage(state: state, renderer: renderer, actions: actions).frame(maxWidth: .infinity)
                    SettingsPanel(actions: actions).frame(width: 276)
                }
                .transition(.opacity)
            } else {
                Onboarding(state: state, renderer: renderer, begin: actions.begin).transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.7), value: onboarded)
        .padding(.horizontal, 18).padding(.bottom, 18).padding(.top, 40)
        .background(Backdrop(color: state.phase.color))
        .overlay(alignment: .top) {
            Text(onboarded ? assistantName.uppercased() : "")
                .font(.system(size: 12, weight: .semibold, design: .monospaced)).tracking(7)
                .foregroundStyle(.white.opacity(0.75))
                .padding(.top, 12)
                .accessibilityAddTraits(.isHeader)
        }
        .frame(minWidth: 980, minHeight: 640)
        .ignoresSafeArea()
        .tint(cyan)
        .preferredColorScheme(.dark)
    }
}

private struct Stage: View {
    @ObservedObject var state: OrbState
    let renderer: OrbRenderer?
    let actions: CentreActions
    @State private var draft = ""
    @FocusState private var typing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var active: Bool { state.phase != .idle }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            Button(action: active ? actions.stop : actions.talk) {
                Reactor(renderer: renderer, running: true, reduceMotion: reduceMotion, color: state.phase.color)
                    .frame(maxWidth: 400, maxHeight: 400)
                    .aspectRatio(1, contentMode: .fit)
                    .contentShape(Circle().inset(by: 60))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(active ? "Stop" : "Talk")

            OrbCaption(state: state, maxHeight: 92, backed: false)
                .frame(height: 130, alignment: .top)
            Spacer(minLength: 0)
            inputBar
        }
        .padding(.horizontal, 24)
    }

    private var inputBar: some View {
        HStack(spacing: 10) {
            TextField("Ask me anything", text: $draft)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .focused($typing)
                .onSubmit(send)
            Button(action: draft.isEmpty ? (active ? actions.stop : actions.talk) : send) {
                Image(systemName: draft.isEmpty ? (active ? "stop.fill" : "mic.fill") : "arrow.up")
                    .contentTransition(.symbolEffect(.replace))
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: 30, height: 30)
                    .background(active && draft.isEmpty ? magenta : cyan, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(draft.isEmpty ? (active ? "Stop" : "Talk") : "Send")
        }
        .padding(.leading, 18).padding(.trailing, 7).padding(.vertical, 7)
        .background(.white.opacity(0.05), in: Capsule())
        .overlay(Capsule().stroke(cyan.opacity(typing ? 0.7 : 0.22)))
        .shadow(color: cyan.opacity(typing ? 0.35 : 0), radius: 12)
        .frame(maxWidth: 460)
        .animation(.smooth(duration: 0.3), value: typing)
        .animation(.smooth(duration: 0.3), value: active)
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draft = ""
        actions.send(text)
    }
}

private struct ConversationPanel: View {
    @ObservedObject var state: OrbState
    let actions: CentreActions

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionTitle("Conversation")
                Spacer()
                Button(action: actions.newConversation) { Image(systemName: "square.and.pencil") }
                    .buttonStyle(.plain)
                    .foregroundStyle(cyan)
                    .help("Start a new conversation")
                    .accessibilityLabel("New conversation")
                    .disabled(state.log.isEmpty)
                    .opacity(state.log.isEmpty ? 0.35 : 1)
            }
            ForEach(state.tasks) { job in
                HStack(spacing: 8) {
                    ProgressView().controlSize(.mini)
                    Text(job.prompt).font(.system(size: 12)).lineLimit(2)
                    Spacer(minLength: 4)
                    Button { actions.cancel(job) } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.white.opacity(0.6))
                        .help("Cancel this task").accessibilityLabel("Cancel \(job.prompt)")
                }
                .padding(8)
                .background(cyan.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))
                .transition(.opacity.combined(with: .offset(y: -8)))
            }
            if state.log.isEmpty {
                Text("Hold the Option key, click the orb, or type below.")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(state.log) { entry in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.fromUser ? "You" : Settings.assistantName)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(entry.fromUser ? magenta : cyan)
                                Text(entry.text)
                                    .font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.88))
                                    .textSelection(.enabled)
                            }
                            .transition(.opacity.combined(with: .offset(y: 10)))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .defaultScrollAnchor(.bottom, for: .initialOffset)
                .defaultScrollAnchor(.bottom, for: .sizeChanges)
                .scrollIndicators(.never)
            }
        }
        .animation(.smooth(duration: 0.45), value: state.log.count)
        .animation(.smooth(duration: 0.45), value: state.tasks.count)
        .modifier(Panel())
    }
}

private struct SettingsPanel: View {
    let actions: CentreActions
    @AppStorage("assistantName") private var assistantName = Settings.assistantName
    @AppStorage("provider") private var provider = Settings.provider
    @AppStorage("chatgptModel") private var chatgptModel = Settings.model(for: .chatgpt)
    @AppStorage("localModel") private var localModel = Settings.model(for: .local)
    @AppStorage("wakeWord") private var wakeWord = Settings.wakeWord
    @AppStorage("voice") private var voice = Settings.voice
    @AppStorage("pace") private var pace = Settings.pace
    @AppStorage("claudeModel") private var claudeModel = Settings.model(for: .claude)
    @AppStorage("effort") private var effort = Settings.effort
    @AppStorage("userName") private var userName = Settings.userName
    @AppStorage("keepListening") private var keepListening = Settings.keepListening
    @AppStorage("endSilence") private var endSilence = Settings.endSilence
    @AppStorage("pause") private var pause = Settings.pause
    @AppStorage("hold") private var hold = Settings.hold

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                group("Assistant") {
                    row("Name") { field("Eris", $assistantName) }
                    row("Calls you") { field("Nothing", $userName) }
                    row("Voice") {
                        Picker("Voice", selection: $voice) {
                            ForEach(["lily", "emma", "alice", "isabella"], id: \.self) { Text($0.capitalized).tag($0) }
                        }
                    }
                    slider("Pace", $pace, 0.8...1.3, 0.05, String(format: "%.2f×", pace), whenDone: actions.preview)
                }
                group("Intelligence") {
                    row("AI") {
                        Picker("AI", selection: $provider) { ForEach(Provider.allCases, id: \.self) { Text($0.title).tag($0) } }
                    }
                    row("Status") { ProviderStatus(provider: provider) }
                    row("Model") {
                        switch provider {
                        case .claude:
                            Picker("Model", selection: $claudeModel) {
                                Text("Haiku").tag("haiku"); Text("Sonnet").tag("sonnet"); Text("Opus").tag("opus")
                            }
                        case .chatgpt: field("Automatic", $chatgptModel)
                        case .local: field("gpt-oss:20b", $localModel)
                        }
                    }
                    row("Thinking") {
                        Picker("Thinking", selection: $effort) {
                            Text("Quick").tag("low"); Text("Medium").tag("medium"); Text("Deep").tag("high")
                        }
                    }
                    Text("Bigger models and deeper thinking are slower and use more of your plan.")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                        .fixedSize(horizontal: false, vertical: true)
                }
                group("Listening") {
                    row("Wake on “\(assistantName)”") { Toggle("Wake word", isOn: $wakeWord) }
                    if wakeWord {
                        row("Not hearing it?") { Button("Teach…", action: actions.teach) }
                    }
                    row("Keep the conversation going") { Toggle("Keep the conversation going", isOn: $keepListening) }
                    slider("End after silence", $endSilence, 3...15, 1, "\(Int(endSilence)) s").disabled(!keepListening)
                    slider("Answer after a pause of", $pause, 0.8...3, 0.1, String(format: "%.1f s", pause))
                    slider("Hold ⌥ for", $hold, 0.6...3, 0.2, String(format: "%.1f s", hold))
                }
                group("Permissions") { Permissions() }
            }
            .font(.system(size: 12.5))
            .toggleStyle(.switch)
            .controlSize(.small)
        }
        .scrollIndicators(.never)
        .onChange(of: voice) { actions.preview() }
        .modifier(Panel())
    }

    private func group(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            SectionTitle(title)
            content()
        }
    }

    private func row(_ title: String, @ViewBuilder control: () -> some View) -> some View {
        HStack {
            Text(title).accessibilityHidden(true)
            Spacer(minLength: 8)
            control().labelsHidden().fixedSize()
        }
    }

    private func field(_ placeholder: String, _ text: Binding<String>) -> some View {
        TextField(placeholder, text: text).textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 120)
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double,
                        _ label: String, whenDone: @escaping () -> Void = {}) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(label).monospacedDigit().foregroundStyle(cyan)
            }
            // Rounding here instead of `step:` avoids a row of tick marks.
            Slider(value: Binding { value.wrappedValue } set: { value.wrappedValue = ($0 / step).rounded() * step }, in: range) {
                Text(title)
            } onEditingChanged: { if !$0 { whenDone() } }
                .labelsHidden()
        }
    }
}

private struct Permissions: View {
    var body: some View {
        // macOS doesn't announce permission changes, so look again every two seconds.
        TimelineView(.periodic(from: .now, by: 2)) { _ in
            VStack(spacing: 8) {
                row("Microphone", AVCaptureDevice.authorizationStatus(for: .audio) == .authorized, "Privacy_Microphone")
                row("Speech recognition", SFSpeechRecognizer.authorizationStatus() == .authorized, "Privacy_SpeechRecognition")
            }
        }
    }

    private func row(_ title: String, _ granted: Bool, _ page: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            if granted {
                Label("On", systemImage: "checkmark.circle.fill").foregroundStyle(cyan)
            } else {
                Button("Turn on…") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page)")!)
                }
                .tint(magenta)
            }
        }
    }
}

private struct SectionTitle: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title.uppercased())
            .font(.system(size: 10, weight: .bold, design: .monospaced)).tracking(2.5)
            .foregroundStyle(cyan)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A dark plate with two cut corners and a thin neon edge.
struct Panel: ViewModifier {
    var fills = true
    func body(content: Content) -> some View {
        content
            .padding(16)
            .frame(maxHeight: fills ? .infinity : nil, alignment: .top)
            .background(Plate().fill(Color(red: 0.03, green: 0.05, blue: 0.08).opacity(0.82)))
            .overlay(Plate().stroke(LinearGradient(colors: [cyan.opacity(0.55), cyan.opacity(0.1), magenta.opacity(0.4)],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing)))
    }
}

private struct Plate: Shape {
    func path(in r: CGRect) -> Path {
        let cut: CGFloat = 16
        return Path {
            $0.addLines([
                CGPoint(x: r.minX + cut, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY - cut),
                CGPoint(x: r.maxX - cut, y: r.maxY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.minX, y: r.minY + cut),
            ])
            $0.closeSubpath()
        }
    }
}

/// Near-black with a faint grid that catches the orb's light.
private struct Backdrop: View {
    let color: Color
    var body: some View {
        ZStack {
            Color(red: 0.012, green: 0.018, blue: 0.032)
            RadialGradient(colors: [color.opacity(0.17), .clear], center: .init(x: 0.49, y: 0.42), startRadius: 0, endRadius: 430)
            Canvas { context, size in
                var grid = Path()
                for x in stride(from: 0, through: size.width, by: 32) { grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: size.height)) }
                for y in stride(from: 0, through: size.height, by: 32) { grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: size.width, y: y)) }
                context.stroke(grid, with: .color(cyan.opacity(0.09)), lineWidth: 0.5)
            }
            .mask(RadialGradient(colors: [.white, .white.opacity(0.15)], center: .init(x: 0.49, y: 0.42), startRadius: 80, endRadius: 620))
        }
        .animation(.smooth(duration: 0.8), value: color)
    }
}
