import SwiftUI

struct CentreActions {
    var talk: () -> Void = {}
    var stop: () -> Void = {}
    var send: (String) -> Bool = { _ in true } // false gives the words back
    var preview: () -> Void = {}
    var previewOrb: () -> Void = {}
    var teach: () -> Void = {}
    var dictate: (@escaping (String) -> Void) -> Void = { _ in } // gives what the user says next, instead of asking it
    var cancel: (Job) -> Void = { _ in }
    var newConversation: () -> Void = {}
    var open: (Talk) -> Void = { _ in }
    var begin: () -> Void = {}
    var answer: (Bool, Span?) -> Void = { _, _ in } // to an action that waits for consent
    var setPrivate: (Bool) -> Void = { _ in }
    var run: (Forge.Kept) -> Void = { _ in }
    var held: (Moments.Remark, HeldChip.Choice) -> Void = { _, _ in } // about something that waits
    var wake: () -> Void = {} // shows the question that waits
    var hasVoice: () -> Bool = { false } // whether it is loaded
    var file: (FileIndex.Hit, Bool) -> Void = { _, _ in } // opens it, or shows it in its folder
}

/// The main window: the orb, with the conversation and the settings sliding in from the sides.
struct CommandCentre: View {
    @ObservedObject var state: OrbState
    let renderer: OrbRenderer?
    let actions: CentreActions
    @AppStorage("onboarded") private var onboarded = Settings.onboarded
    @AppStorage("assistantName") private var assistantName = Settings.assistantName
    @AppStorage("showChat") private var showChat = true
    @AppStorage("showSettings") private var showSettings = false
    @AppStorage("silentMode") private var silentMode = false
    @State private var showMemory = false
    @State private var showActivity = false
    @AppStorage("orbColor") private var orbColor = Settings.orbColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if onboarded {
                HStack(spacing: 0) {
                    if showChat {
                        ConversationPanel(state: state, actions: actions).frame(width: 272).transition(slide(from: .leading))
                    }
                    Stage(state: state, renderer: renderer, actions: actions, showMemory: showMemory, showActivity: showActivity, showSkills: state.showsSkills).frame(minWidth: 340, maxWidth: .infinity)
                    if showSettings {
                        SettingsPanel(state: state, actions: actions).frame(width: 308).transition(slide(from: .trailing))
                    }
                }
                .padding(.horizontal, 14).padding(.bottom, 14).padding(.top, 50)
                .overlay(alignment: .top) { header }
                .accessibilityHidden(state.showsPalette)
                .overlay { if state.showsPalette { palette } }
                .background { Button("Find") { state.showsPalette.toggle() }.keyboardShortcut("k").opacity(0).accessibilityHidden(true) }
                .animation(reduceMotion ? .smooth(duration: 0.2) : .glide, value: showChat)
                .animation(reduceMotion ? .smooth(duration: 0.2) : .glide, value: showSettings)
                .onChange(of: state.phase) { if state.phase != .idle, !state.isWritingNote, state.phase != .speaking || state.timeline == nil { (showMemory, showActivity, state.showsSkills) = (false, false, false) } } // back to the orb for the answer
                .onChange(of: state.timeline) { if state.timeline != nil { showMemory = true } }
                .onChange(of: showMemory) { if showMemory { (showActivity, state.showsSkills) = (false, false) } }
                .onChange(of: state.showsSkills) { if state.showsSkills { (showMemory, showActivity) = (false, false) } }
                .onChange(of: showActivity) { if showActivity { (showMemory, state.showsSkills) = (false, false) } }
                .transition(.opacity)
            } else {
                Onboarding(state: state, renderer: renderer, begin: actions.begin).padding(.top, 34).padding(.bottom, 14).transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.7), value: onboarded)
        .background(Backdrop(color: state.phase.color, isAwake: state.phase != .idle))
        .frame(minWidth: 960, minHeight: 640)
        .background {
            if state.phase != .idle, !state.showsPalette { Button("Stop", action: actions.stop).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true) }
        }
        .ignoresSafeArea()
        .tint(accent)
        .preferredColorScheme(.dark)
    }

    private var palette: some View {
        PaletteView(items: Palette.items(skills: state.skills, places: Workspaces.all().map(\.name), talks: state.talks, isPrivate: state.isPrivate, isSilent: silentMode, losesTalk: !Settings.keepsTalks && !state.log.isEmpty)) {
            state.showsPalette = false
            go($0.go)
        } close: { state.showsPalette = false }
    }
    /// The same ways as the buttons and the text box.
    private func go(_ target: Palette.Go) {
        switch target {
        case .page("Conversation"): showChat = true
        case .page("Settings"): showSettings = true
        case .page(let name): (showMemory, showActivity, state.showsSkills) = (name == "Memory", name == "Activity", name == "Skills")
        case .setting(let page, let row): (showSettings, state.setting) = (true, (page, row))
        case .say(let text): _ = actions.send(text)
        case .skill(let id): if let one = state.skills.first(where: { $0.id == id }) { actions.run(one) }
        case .talk(let id): if let one = state.talks.first(where: { $0.id == id }) { (showChat, _) = (true, actions.open(one)) }
        case .newTalk: actions.newConversation()
        case .beginPrivate: actions.setPrivate(true)
        case .silent: silentMode.toggle()
        }
    }

    private func slide(from edge: Edge) -> AnyTransition {
        reduceMotion ? .opacity : .move(edge: edge).combined(with: .opacity)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Spacer()
            if let problem = state.problem {
                Chip(title: problem.title, color: warning, symbol: "exclamationmark.triangle.fill") { if let command = problem.command, !command.isEmpty { runInTerminal(command) } else { showSettings = true } }
                    .help(problem.command.map { "Opens Terminal and runs: \($0)" } ?? "Open the settings")
            }
            if !state.held.isEmpty { HeldChip(held: state.held, choose: actions.held) }
            if let update = state.update { Chip(title: "Update to \(update)…", symbol: "arrow.down.circle", action: Updates.install).help("Opens Terminal and installs it. Eris restarts.") }
            toggle("Find", "magnifyingglass", $state.showsPalette, help: "Find anything: ⌘K")
            toggle("Private session", state.isPrivate ? "eye.slash.fill" : "eye.slash", Binding { state.isPrivate } set: { actions.setPrivate($0) },
                   help: state.isPrivate ? "End the private session" : "Private session: a new conversation that leaves nothing on this Mac")
            toggle("Silent mode", "rectangle.topthird.inset.filled", $silentMode, help: silentMode ? "Leave silent mode" : "Silent mode: answers as text at the top of the screen, and a button that is always there")
            toggle("Activity", "clock.arrow.circlepath", $showActivity)
            toggle("Skills", "wand.and.stars", $state.showsSkills)
            toggle("Memory", "point.3.connected.trianglepath.dotted", $showMemory)
            toggle("Conversation", "bubble.left.and.text.bubble.right", $showChat)
            toggle("Settings", "slider.horizontal.3", $showSettings)
        }
        .overlay {
            Text((assistantName.trimmingCharacters(in: .whitespaces).isEmpty ? "Eris" : assistantName) + (state.isPrivate ? " · Private session" : ""))
                .font(.system(size: 13, weight: .medium, design: .rounded)).foregroundStyle(.white.opacity(0.8))
                .lineLimit(1).frame(maxWidth: 300)
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.horizontal, 14).padding(.top, 10)
    }

    private func toggle(_ title: String, _ symbol: String, _ isOn: Binding<Bool>, help: String? = nil) -> some View {
        Button { isOn.wrappedValue.toggle() } label: {
            Image(systemName: symbol).font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(isOn.wrappedValue ? accent : .white.opacity(0.7))
                .frame(width: 34, height: 28)
                .modifier(Glass(shape: Capsule(), strength: isOn.wrappedValue ? 1.5 : 0.8))
        }
        .buttonStyle(SoftButton())
        .help(help ?? (isOn.wrappedValue ? "Hide \(title.lowercased())" : "Show \(title.lowercased())"))
        .accessibilityLabel(title)
        .accessibilityValue(isOn.wrappedValue ? "On" : "Off")
    }
}

private struct Stage: View {
    @ObservedObject var state: OrbState
    let renderer: OrbRenderer?
    let actions: CentreActions
    let showMemory: Bool
    let showActivity: Bool
    let showSkills: Bool
    @AppStorage("userName") private var userName = Settings.userName
    @AppStorage("assistantName") private var assistantName = Settings.assistantName
    @AppStorage("wakeWord") private var wakeWord = Settings.wakeWord
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var active: Bool { state.phase != .idle }

    var body: some View {
        VStack(spacing: 0) {
            if showMemory { MemoryView(state: state, dictate: actions.dictate, open: actions.open).transition(.opacity) }
            else if showActivity { ActivityView(state: state, actions: actions).transition(.opacity) }
            else if showSkills { SkillsView(state: state, run: actions.run).transition(.opacity) }
            else { orb.transition(.opacity) }
            if state.phase == .asking { consent.transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 8))) }
            HitList(state: state, open: actions.file)
            if !showActivity { tasks } // there they have more room
            InputBar(state: state, actions: actions)
        }
        .animation(.smooth(duration: 0.45), value: showMemory)
        .animation(.smooth(duration: 0.45), value: showActivity)
        .animation(.smooth(duration: 0.45), value: showSkills)
        .animation(.glide, value: state.phase == .asking)
        .padding(.horizontal, 22)
    }

    private var orb: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            Button(action: active ? actions.stop : actions.talk) {
                Reactor(renderer: renderer, running: true, reduceMotion: reduceMotion, color: state.phase.color)
                    .frame(maxWidth: 460, maxHeight: 460)
                    .aspectRatio(1, contentMode: .fit)
                    .contentShape(Circle().inset(by: 70))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(active ? "Stop" : "Talk")

            ZStack(alignment: .top) {
                if active || !state.caption.isEmpty {
                    OrbCaption(state: state, maxHeight: 92, backed: false).transition(.blurReplace)
                } else {
                    welcome.transition(.blurReplace)
                }
            }
            .animation(.smooth(duration: 0.5), value: active || !state.caption.isEmpty)
            .frame(height: 134, alignment: .top)
            .padding(.top, -14)

            Spacer(minLength: 0)
        }
    }

    private var consent: some View {
        VStack(spacing: 9) {
            if let asked = state.asked, asked.isLong {
                ScrollView { Text(asked.detail).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.9)).textSelection(.enabled).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxWidth: 540, maxHeight: 130).padding(12).glass(14)
            }
            HStack(spacing: 8) {
                Chip(title: "Don’t allow", color: .white.opacity(0.85)) { actions.answer(false, nil) }
                Chip(title: "Allow", color: warning) { actions.answer(true, nil) }
            }
            if let asked = state.asked {
                if let grant = asked.grant {
                    HStack(spacing: 8) {
                        ForEach(state.isPrivate ? [.conversation] : Span.allCases, id: \.self) { span in
                            Chip(title: span.title, color: .white.opacity(0.7)) { actions.answer(true, span) }.accessibilityLabel("Allow: \(span.title)")
                        }
                    }
                    Text("Level \(asked.level.rawValue), \(asked.level.title). For longer: \(grant.title.prefix(1).lowercased() + grant.title.dropFirst()).")
                } else {
                    Text("Level \(asked.level.rawValue), \(asked.level.title). Asked every time.")
                }
            }
        }
        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center)
        .padding(.bottom, 14)
    }

    private var welcome: some View {
        VStack(spacing: 7) {
            // Looks at the clock again each minute.
            TimelineView(.everyMinute) { Text(greeting($0.date)) }
                .font(.system(size: 25, weight: .light, design: .rounded)).foregroundStyle(.white.opacity(0.92))
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(wakeWord ? "Say “\(assistantName)”, hold ⌥, or type below" : "Hold ⌥, click the orb, or type below")
                .font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.6))
                .lineLimit(2).multilineTextAlignment(.center)
        }
        .padding(.top, 14)
    }

    private func greeting(_ date: Date) -> String {
        let part = switch Calendar.current.component(.hour, from: date) {
        case 5..<12: "Good morning"
        case 12..<18: "Good afternoon"
        default: "Good evening"
        }
        let name = userName.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? part : "\(part), \(name)"
    }

    /// Background work stays in view whichever panels are open.
    private var tasks: some View {
        VStack(spacing: 6) {
            ForEach(state.tasks) { job in
                HStack(spacing: 9) {
                    ProgressView().controlSize(.mini)
                    if job.isDeep { Image(systemName: "sparkles").font(.system(size: 10)).foregroundStyle(accent).accessibilityLabel("Deep dive") }
                    Text(job.prompt).font(.system(size: 12)).foregroundStyle(.white.opacity(0.85)).lineLimit(1).help(job.prompt)
                    Spacer(minLength: 4)
                    Button { actions.cancel(job) } label: {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.7)).frame(width: 20, height: 20)
                    }
                    .buttonStyle(SoftButton())
                    .help("Cancel this task").accessibilityLabel("Cancel \(job.prompt)")
                }
                .padding(.leading, 13).padding(.trailing, 7).padding(.vertical, 4)
                .modifier(Glass(shape: Capsule()))
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.94)))
            }
        }
        .frame(maxWidth: 400)
        .padding(.bottom, state.tasks.isEmpty ? 0 : 10)
        .animation(.glide, value: state.tasks.count)
    }
}

private struct InputBar: View {
    @ObservedObject var state: OrbState
    let actions: CentreActions
    @State private var draft = ""
    @FocusState private var typing: Bool

    private var active: Bool { state.phase != .idle }
    private var showsStop: Bool { active && draft.isEmpty }

    var body: some View {
        HStack(spacing: 10) {
            Button { state.deepNext.toggle() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles").symbolEffect(.bounce, value: state.deepNext)
                    Text("Deep dive")
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(state.deepNext ? accent : .white.opacity(0.62))
                .padding(.horizontal, 11).frame(height: 30)
                .background(state.deepNext ? accent.opacity(0.18) : .white.opacity(0.05), in: Capsule())
                .overlay(Capsule().strokeBorder(accent.opacity(state.deepNext ? 0.55 : 0), lineWidth: 0.75))
                .fixedSize()
            }
            .buttonStyle(SoftButton())
            .help("Your next request gets deeper work. Slower, and uses much more of your plan. Or just say “deep dive” in a request.")
            .accessibilityLabel("Deep dive").accessibilityValue(state.deepNext ? "On" : "Off")

            TextField("Ask me anything", text: $draft)
                .textFieldStyle(.plain).font(.system(size: 14))
                .focused($typing).accessibilityLabel("Ask me anything")
                .disabled(state.showsPalette) // or a search could end up here, and be sent
                .onChange(of: state.showsPalette) { if !state.showsPalette, state.phase != .asking { DispatchQueue.main.async { typing = true } } } // the keyboard has to be somewhere
                .onSubmit(send)

            Button(action: draft.isEmpty ? (active ? actions.stop : actions.talk) : send) {
                Image(systemName: draft.isEmpty ? (active ? "stop.fill" : "mic.fill") : "arrow.up")
                    .contentTransition(.symbolEffect(.replace))
                    .font(.system(size: 13, weight: .bold)).foregroundStyle(.black)
                    .frame(width: 32, height: 32)
                    .background(showsStop ? .white : accent, in: Circle())
                    .shadow(color: accent.opacity(0.5), radius: 8)
            }
            .buttonStyle(SoftButton())
            .accessibilityLabel(draft.isEmpty ? (active ? "Stop" : "Talk") : "Send")
        }
        .padding(7)
        .modifier(Glass(shape: Capsule(), strength: typing ? 1.6 : 1.1))
        .shadow(color: accent.opacity(typing ? 0.28 : 0), radius: 18)
        .frame(maxWidth: 540)
        .animation(.smooth(duration: 0.3), value: typing)
        .animation(.smooth(duration: 0.3), value: showsStop)
        .animation(.smooth(duration: 0.3), value: state.deepNext)
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if actions.send(text) { draft = "" }
    }
}

private struct ConversationPanel: View {
    @ObservedObject var state: OrbState
    let actions: CentreActions
    @State private var showsTalks = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(showsTalks ? "Saved conversations" : "Conversation").font(.system(size: 14, weight: .semibold, design: .rounded)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { showsTalks.toggle() } label: {
                    Image(systemName: "list.bullet").font(.system(size: 13)).foregroundStyle(showsTalks ? accent : .white.opacity(0.7)).frame(width: 26, height: 24)
                }
                .buttonStyle(SoftButton())
                .help(showsTalks ? "Back to the conversation" : "Show saved conversations")
                .accessibilityLabel("Saved conversations").accessibilityValue(showsTalks ? "On" : "Off")
                Button {
                    actions.newConversation()
                    showsTalks = false
                } label: {
                    Image(systemName: "square.and.pencil").font(.system(size: 13)).foregroundStyle(accent).frame(width: 26, height: 24)
                }
                .buttonStyle(SoftButton())
                .help("Start a new conversation")
                .accessibilityLabel("New conversation")
                .disabled(state.log.isEmpty)
            }
            if !showsTalks { HelpCards(state: state) }
            if showsTalks {
                TalkList(state: state) {
                    actions.open($0)
                    showsTalks = false
                }
            } else if state.log.isEmpty {
                Text(state.isPrivate ? "What we talk about shows up here and is gone when you end the private session." : "What we talk about shows up here.")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
                Spacer()
            } else {
                ScrollViewReader { reader in ScrollView {
                    LazyVStack(spacing: 14) {
                        ForEach(state.log) { entry in
                            message(entry).transition(.opacity.combined(with: .offset(y: 12)))
                        }
                    }
                    .padding(.vertical, 8)
                }
                .defaultScrollAnchor(.bottom, for: .initialOffset)
                .defaultScrollAnchor(.bottom, for: .sizeChanges)
                .scrollIndicators(.never)
                .mask(fadedEdges)
                .onChange(of: state.goal, initial: true) { // a bookmark
                    guard let goal = state.goal else { return }
                    showsTalks = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { // once the conversation is there
                        withAnimation(.glide) { reader.scrollTo(goal, anchor: .center) }
                        state.goal = nil
                    }
                } }
            }
        }
        .animation(.glide, value: state.log.count)
        .animation(.smooth(duration: 0.35), value: showsTalks)
        .onChange(of: state.log.count) { if state.log.last?.fromUser == true { showsTalks = false } }
        .padding(16)
        .frame(maxHeight: .infinity, alignment: .top)
        .glass()
    }

    private func styled(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }

    private func message(_ entry: Entry) -> some View {
        Text(entry.fromUser || entry.isOutside == true ? AttributedString(entry.text) : styled(entry.text))
            .font(.system(size: 12.5)).lineSpacing(2.5)
            .foregroundStyle(.white.opacity(entry.fromUser ? 0.95 : 0.85))
            .textSelection(.enabled)
            .padding(.horizontal, entry.fromUser ? 12 : 0).padding(.vertical, entry.fromUser ? 8 : 0)
            .background { if entry.fromUser { RoundedRectangle(cornerRadius: 15, style: .continuous).fill(accent.opacity(0.17)) } }
            .padding(entry.fromUser ? .leading : .trailing, entry.fromUser ? 30 : 8)
            .frame(maxWidth: .infinity, alignment: entry.fromUser ? .trailing : .leading)
            .accessibilityLabel("\(entry.fromUser ? "You" : Settings.assistantName): \(entry.text)")
    }
}

/// Lets scrolling content melt away instead of being cut off.
let fadedEdges = LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.025),
                                        .init(color: .black, location: 0.97), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
