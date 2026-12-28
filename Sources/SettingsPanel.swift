import AVFoundation
import EventKit
import Speech
import SwiftUI

struct SettingsPanel: View {
    private enum Page: String, CaseIterable {
        case voice = "Voice", orb = "Orb", ai = "AI", listening = "Listening", privacy = "Privacy"
    }

    @ObservedObject var state: OrbState
    let actions: CentreActions
    @State private var page = Page.voice
    @State private var showsTiming = false
    @AppStorage("assistantName") private var assistantName = Settings.assistantName
    @AppStorage("userName") private var userName = Settings.userName
    @AppStorage("pace") private var pace = Settings.pace
    @AppStorage("orbSize") private var orbSize = Settings.orbSize
    @AppStorage("orbColor") private var orbColor = Settings.orbColor
    @AppStorage("mode") private var mode = Settings.mode
    @AppStorage("provider") private var provider = Settings.provider
    @AppStorage("claudeModel") private var claudeModel = Settings.model(for: .claude)
    @AppStorage("chatgptModel") private var chatgptModel = Settings.model(for: .chatgpt)
    @AppStorage("localModel") private var localModel = Settings.model(for: .local)
    @AppStorage("effort") private var effort = Settings.effort
    @AppStorage("remember") private var remember = Settings.remembers
    @AppStorage("findUpdates") private var findsUpdates = true
    @AppStorage("readCalendar") private var readsCalendar = Settings.readsCalendar
    @AppStorage("readMail") private var readsMail = Settings.readsMail
    @AppStorage("wakeWord") private var wakeWord = Settings.wakeWord
    @AppStorage("interrupt") private var interrupt = Settings.interrupt
    @AppStorage("heardAs") private var heardAs = ""
    @AppStorage("silentMode") private var silentMode = Settings.silentMode
    @AppStorage("silentPhrase") private var silentPhrase = ""
    @AppStorage("keepListening") private var keepListening = Settings.keepListening
    @AppStorage("endSilence") private var endSilence = Settings.endSilence
    @AppStorage("pause") private var pause = Settings.pause
    @AppStorage("hold") private var hold = Settings.hold

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Settings").font(.system(size: 14, weight: .semibold, design: .rounded)).frame(height: 24).accessibilityAddTraits(.isHeader)
            Segments(title: "Settings page", options: Page.allCases.map { ($0.rawValue, $0) }, selection: $page)
            ScrollView {
                VStack(spacing: 12) {
                    switch page {
                    case .voice: voicePage
                    case .orb: orbPage
                    case .ai: aiPage
                    case .listening: listeningPage
                    case .privacy: PrivacyPage(state: state, setPrivate: actions.setPrivate)
                    }
                }
                .padding(.vertical, 8)
                .id(page)
                .transition(.blurReplace)
            }
            .scrollIndicators(.never)
            .mask(fadedEdges)
            .animation(.smooth(duration: 0.35), value: page)
        }
        .font(.system(size: 12.5))
        .toggleStyle(.switch)
        .controlSize(.small)
        .tint(accent)
        .animation(.glide, value: wakeWord)
        .animation(.glide, value: provider)
        .animation(.glide, value: readsCalendar)
        .animation(.glide, value: readsMail)
        .onChange(of: findsUpdates) { Updates.look() }
        .onChange(of: readsCalendar) { if readsCalendar { Lookup.askForCalendar() } }
        .onChange(of: orbSize) { actions.previewOrb() }
        .padding(16)
        .frame(maxHeight: .infinity, alignment: .top)
        .glass()
    }

    // MARK: Pages

    @ViewBuilder private var voicePage: some View {
        card {
            row("Name") { SoftField("Name", "Eris", $assistantName, alignment: .trailing).frame(width: 140) }
            row("Calls you") { SoftField("Calls you", "Nothing", $userName, alignment: .trailing).frame(width: 140) }
            LoginSwitch()
            row("Look for updates") { Toggle("Look for updates", isOn: $findsUpdates) }
            note("Version \(Updates.version). At every start and once a day, Eris asks GitHub whether there is a newer one.")
        }
        card {
            stack("Mode") { Segments(title: "Mode", options: Mode.allCases.map { ($0.rawValue.capitalized, $0) }, selection: $mode) }
            note(mode.note)
        }
        card {
            VoicePicker(preview: actions.preview)
            slider("Pace", $pace, 0.8...1.3, 0.05, String(format: "%.2f×", pace), whenDone: actions.preview)
        }
    }

    @ViewBuilder private var orbPage: some View {
        card {
            slider("Size", $orbSize, 0.4...1.25, 0.05, "\(Int((orbSize * 100).rounded()))%")
            OrbSettings(preview: actions.previewOrb)
        }
    }

    @ViewBuilder private var aiPage: some View {
        card {
            Segments(title: "AI", options: Provider.allCases.map { ($0.title, $0) }, selection: $provider)
            row("Status") { ProviderStatus(provider: provider, model: provider == .local ? localModel : "") }
            switch provider {
            case .claude:
                stack("Model") {
                    Segments(title: "Model", options: [("Haiku", "haiku"), ("Sonnet", "sonnet"), ("Opus", "opus")], selection: $claudeModel)
                }
            case .chatgpt: row("Model") { SoftField("Model", "Automatic", $chatgptModel, alignment: .trailing).frame(width: 140) }
            case .local: row("Model") { SoftField("Model", "gpt-oss:20b", $localModel, alignment: .trailing).frame(width: 140) }
            }
            stack("Thinking") {
                Segments(title: "Thinking", options: [("Quick", "low"), ("Medium", "medium"), ("Deep", "high")], selection: $effort)
            }
            note("Bigger models and deeper thinking are slower and use more of your plan. For one big job, say “deep dive” in the request: "
                + (provider == .claude ? "it gets the strongest model and helpers working side by side." : "it gets the most thinking this model can do."))
        }
        card { UsageMeter(provider: provider) }
        card {
            row("Read my calendar") { Toggle("Read my calendar", isOn: $readsCalendar) }
            if readsCalendar {
                TimelineView(.periodic(from: .now, by: 2)) { _ in // macOS doesn't announce permission changes
                    if !Lookup.mayReadCalendar { row("macOS permission") { Chip(title: "Allow…", color: warning, action: Lookup.askForCalendar) } }
                }
            }
            row("Read my email") { Toggle("Read my email", isOn: $readsMail) }
            if readsMail {
                note("Reads the inbox of Apple's Mail app. For Gmail, add your Google account there once. The first time, macOS asks whether Eris may control Mail.")
                row("Accounts") { Chip(title: "Open Mail") { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Mail.app")) } }
            }
            note(provider == .claude ? "\(assistantName) looks only when a request needs it, and changes nothing without asking. What it reads is sent to Claude. Later actions in that conversation need your OK more often." : "This only works with Claude.", color: provider == .claude ? .white.opacity(0.6) : warning)
        }
        card {
            row("Remember things") { Toggle("Remember things", isOn: $remember) }
            note("Keeps short notes on this Mac about you, your projects and where things are. Only the ones that fit a request are sent to your AI.")
            if FileManager.default.fileExists(atPath: Memory.folder.path) {
                row("Old note files") { Chip(title: "Show") { NSWorkspace.shared.open(Memory.folder) } }
                note("Up to version 1.2.4, notes were files. They were copied into the new memory, and stay as a backup: changing them changes nothing, and forgetting a note leaves its old file, which your AI can only read with your OK. Delete them whenever you like.")
            }
        }
    }

    @ViewBuilder private var listeningPage: some View {
        card {
            row("Wake on “\(assistantName)”") { Toggle("Wake word", isOn: $wakeWord) }
            if wakeWord {
                if WakeWord.words(assistantName).count < 3 {
                    note("This name is too short to listen for. Pick one with at least three letters.", color: warning)
                }
                row("Talk over \(assistantName)") { Toggle("Talk over \(assistantName)", isOn: $interrupt) }
                note("Say “\(assistantName)…” or “stop” while an answer is being spoken.")
                row("Not hearing it?") {
                    HStack(spacing: 6) {
                        if !heardAs.isEmpty { Chip(title: "Forget") { heardAs = "" }.help("Forget the spellings it was taught") }
                        Chip(title: "Teach…", action: actions.teach)
                    }
                }
            }
        }
        card {
            row("Silent mode") { Toggle("Silent mode", isOn: $silentMode) }
            row("Say") { SoftField("Phrase for silent mode", "silent mode", $silentPhrase, alignment: .trailing).frame(width: 190) }
            if silentPhrase.contains(where: { !$0.isWhitespace }), !Silent.allows(silentPhrase) {
                note("This phrase is too short or means something else already, so “silent mode” is used. Try two words that are easy to say.", color: warning)
            } else {
                let own = silentPhrase.trimmingCharacters(in: .whitespaces), phrase = own.isEmpty ? "silent mode" : own
                note("“\(wakeWord ? "\(assistantName), " : "")\(phrase)” shows answers as text instead of speaking them. “Turn off \(phrase)” brings the voice back.\(wakeWord ? "" : " Hold ⌥ to say it.")")
            }
        }
        card {
            row("Keep talking") { Toggle("Keep the conversation going", isOn: $keepListening) }
            row("Advanced") { Chip(title: showsTiming ? "Hide" : "Show") { withAnimation(.glide) { showsTiming.toggle() } } }
            if showsTiming {
                slider("End after silence", $endSilence, 3...15, 1, "\(Int(endSilence)) s").disabled(!keepListening).opacity(keepListening ? 1 : 0.4)
                slider("Wait after you speak", $pause, 0.8...3, 0.1, String(format: "%.1f s", pause))
                note("Shorter when your sentence sounds finished, longer when it stops on a word like “and”.")
                slider("Hold ⌥ for", $hold, 0.6...3, 0.2, String(format: "%.1f s", hold))
            }
        }
        card {
            row("Stop everything") { Text("⌃⌘⎋").foregroundStyle(accent).accessibilityLabel("Control Command Escape") }
            note(StopKey.isOn ? "Works in every app. It ends what \(assistantName) is doing, also in the background, and says no to anything that waits for your OK." : "Another app uses these keys. “Stop everything”, by voice or in the menu bar, still works.", color: StopKey.isOn ? .white.opacity(0.6) : warning)
        }
        card { Permissions() }
    }

    // MARK: Parts

    private func card(@ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 13, content: content)
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func row(_ title: String, @ViewBuilder control: () -> some View) -> some View {
        HStack {
            Text(title).lineLimit(1).accessibilityHidden(true)
            Spacer(minLength: 8)
            control().labelsHidden().fixedSize()
        }
    }

    private func stack(_ title: String, @ViewBuilder control: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).accessibilityHidden(true)
            control()
        }
    }

    private func note(_ text: String, color: Color = .white.opacity(0.6)) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double,
                        _ label: String, whenDone: @escaping () -> Void = {}) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(label).monospacedDigit().foregroundStyle(accent).contentTransition(.numericText()).animation(.smooth(duration: 0.2), value: label)
            }
            // Rounding here instead of `step:` avoids a row of tick marks.
            Slider(value: Binding { value.wrappedValue } set: { value.wrappedValue = ($0 / step).rounded() * step }, in: range) {
                Text(title)
            } onEditingChanged: { if !$0 { whenDone() } }
                .labelsHidden()
        }
    }
}

/// What the user allowed for longer than once, each with a button to take it back.
struct GrantList: View {
    @ObservedObject var state: OrbState
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("Allowed for longer").accessibilityAddTraits(.isHeader)
            TimelineView(.periodic(from: .now, by: 30)) { _ in // one may end meanwhile
                let valid = state.grants.filter { $0.isValid() }
                VStack(alignment: .leading, spacing: 11) {
                    ForEach(valid) { grant in
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(grant.title).lineLimit(2).truncationMode(.middle).help(grant.title)
                                Text(grant.end.prefix(1).uppercased() + grant.end.dropFirst()).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                            }
                            Spacer(minLength: 8)
                            Chip(title: "Take back") {
                                failed = !Grants.takeBack(grant)
                                Activity.add("Settings", "Took back a permission", grant.title)
                            }
                            .accessibilityLabel("Take back: \(grant.title)")
                        }
                    }
                    Text(failed ? "This one is over for now, but could not be removed from the disk, so it may be back after a restart." : valid.isEmpty
                        ? "Nothing. When \(Settings.assistantName) asks to change files in a folder or to open a site, this window offers to allow it for longer."
                        : "Everything else is still asked. Whatever is serious, such as deleting, installing or sending, is asked every time.")
                        .font(.system(size: 11)).foregroundStyle(failed ? warning : .white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// What macOS has to allow. On the first launch only what is needed from the start, with a reason.
struct Permissions: View {
    var isFirst = false
    @State private var hasAsked = false // macOS shows its own way to the settings the first time

    var body: some View {
        // macOS doesn't announce permission changes, so look again every two seconds.
        TimelineView(.periodic(from: .now, by: 2)) { _ in
            VStack(spacing: isFirst ? 16 : 11) {
                row("Microphone", "To hear you", AVCaptureDevice.authorizationStatus(for: .audio) == .authorized, "Privacy_Microphone") {
                    guard AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined else { return true }
                    AVCaptureDevice.requestAccess(for: .audio) { _ in }
                    return false
                }
                row("Speech recognition", "To turn what you say into text", SFSpeechRecognizer.authorizationStatus() == .authorized, "Privacy_SpeechRecognition") {
                    guard SFSpeechRecognizer.authorizationStatus() == .notDetermined else { return true }
                    SFSpeechRecognizer.requestAuthorization { _ in }
                    return false
                }
                row("Click, type and scroll", "Optional: to use your apps for you", AXIsProcessTrusted(), "Privacy_Accessibility") {
                    // This also puts the app on the list, so that the user only has to switch it on.
                    AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
                    defer { hasAsked = true }
                    return hasAsked
                }
                if !isFirst {
                    row("Look at a window when asked", "", CGPreflightScreenCaptureAccess(), "Privacy_ScreenCapture") { !CGRequestScreenCaptureAccess() }
                }
            }
        }
    }

    /// `ask` lets macOS ask, and returns true if the user has to go to System Settings.
    private func row(_ title: String, _ reason: String, _ granted: Bool, _ page: String, ask: @escaping () -> Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(isFirst ? .semibold : .regular)
                if isFirst { Text(reason).font(.system(size: 11)).foregroundStyle(.white.opacity(0.65)) }
            }
            Spacer()
            if granted {
                Label("On", systemImage: "checkmark.circle.fill").foregroundStyle(accent)
            } else {
                Chip(title: isFirst ? "Allow…" : "Turn on…", color: isFirst ? accent : warning, symbol: isFirst ? nil : "exclamationmark.triangle.fill") {
                    if ask() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page)")!) }
                }
                .accessibilityLabel("Allow \(title)")
            }
        }
    }
}
