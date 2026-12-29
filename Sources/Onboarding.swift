import SwiftUI

/// The first launch: a name, an AI, whether to listen for the name, and then what macOS has to allow.
struct Onboarding: View {
    @ObservedObject var state: OrbState
    let renderer: OrbRenderer?
    let begin: () -> Void
    @AppStorage("assistantName") private var assistantName = Settings.assistantName
    @AppStorage("userName") private var userName = Settings.userName
    @AppStorage("provider") private var provider = Settings.provider
    @AppStorage("wakeWord") private var wakeWord = Settings.wakeWord
    @State private var asksPermission = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var name: String { assistantName.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        HStack(spacing: 36) {
            VStack(spacing: 0) {
                Reactor(renderer: renderer, running: true, reduceMotion: reduceMotion, color: state.phase.color)
                    .aspectRatio(1, contentMode: .fit)
                    .frame(maxWidth: 380)
                    .accessibilityHidden(true)
                Text(name.isEmpty ? "…" : name)
                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                    .contentTransition(.numericText())
                    .animation(.smooth(duration: 0.4), value: name)
                    .lineLimit(1)
                if !asksPermission {
                    SuitedCard(isFirst: true).font(.system(size: 13)).padding(14).frame(width: 380).glass(16).padding(.top, 18).transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity)

            VStack(alignment: .leading, spacing: 24) {
                if asksPermission { permissions } else { questions }
                Button { if asksPermission { begin() } else { withAnimation(.smooth(duration: 0.4)) { asksPermission = true } } } label: {
                    Text(asksPermission ? "Wake up" : "Next").fontWeight(.semibold).foregroundStyle(.black)
                        .frame(maxWidth: .infinity).padding(.vertical, 10)
                        .background(accent, in: Capsule())
                }
                .buttonStyle(SoftButton())
                .keyboardShortcut(asksPermission ? nil : .defaultAction) // Return twice would skip the permissions
            }
            .font(.system(size: 13))
            .frame(width: 380)
            .padding(22)
            .glass()
        }
        .padding(.horizontal, 24)
        .frame(maxHeight: .infinity)
    }

    private var permissions: some View {
        question("What may I use?") {
            Permissions(isFirst: true).padding(.vertical, 8)
            Text("macOS asks for each one. You can change them later in the settings, under Listening.")
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.65)).fixedSize(horizontal: false, vertical: true)
            Button("Back") { withAnimation(.smooth(duration: 0.4)) { asksPermission = false } }.buttonStyle(.plain).foregroundStyle(accent)
        }
        .transition(.blurReplace)
    }

    private var questions: some View {
        VStack(alignment: .leading, spacing: 24) {
            question("What should I be called?") {
                SoftField("What should I be called?", "Eris", $assistantName)
            }
            question("What should I call you?") {
                SoftField("What should I call you?", "Optional", $userName)
            }
            question("Which AI should I use?") {
                VStack(spacing: 8) {
                    ForEach(Provider.allCases.filter { $0 != .custom }, id: \.self) { choice in
                        Button { provider = choice } label: {
                            HStack(spacing: 10) {
                                Image(systemName: provider == choice ? "largecircle.fill.circle" : "circle").foregroundStyle(accent)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(choice.title).fontWeight(.semibold)
                                    Text(choice.detail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.65))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer()
                                if provider == choice { ProviderStatus(provider: choice) }
                            }
                            .padding(10)
                            .contentShape(Rectangle())
                            .background(.white.opacity(provider == choice ? 0.08 : 0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(provider == choice ? .isSelected : [])
                    }
                }
            }
            Toggle(isOn: $wakeWord) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Wake up when I say “\(name.isEmpty ? "Eris" : name)”").fontWeight(.semibold)
                    Text("Keeps the microphone on. Listening for the name happens only on this Mac.")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.65))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.switch)
        }
        .transition(.blurReplace)
    }

    private func question(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
            content()
        }
    }
}

/// Says whether an AI is ready, and opens Terminal on the one command that is missing if not.
struct ProviderStatus: View {
    let provider: Provider
    var model = "" // checked again when it changes
    @State private var missing: Missing?
    @State private var checked = false

    var body: some View {
        Group {
            if !checked {
                ProgressView().controlSize(.small)
            } else if let missing, missing.command.isEmpty {
                Text(missing.trouble.title(for: provider)).font(.system(size: 11)).foregroundStyle(warning)
            } else if let missing {
                Chip(title: missing.trouble.fix, color: warning, symbol: "exclamationmark.triangle.fill") { runInTerminal(missing.command) }.help(missing.command)
            } else {
                Label("Ready", systemImage: "checkmark.circle.fill").foregroundStyle(accent)
            }
        }
        .fixedSize()
        .task(id: provider.rawValue + model) {
            checked = false
            try? await Task.sleep(for: .seconds(0.4)) // the name may still be being typed
            while !Task.isCancelled {
                if checked, NSApp.activationPolicy() != .regular { // the window is hidden
                    try? await Task.sleep(for: .seconds(2))
                    continue
                }
                let step = await Task.detached { [provider] in provider.missing() }.value
                if Task.isCancelled { return }
                missing = step
                checked = true
                if step == nil { return }
                try? await Task.sleep(for: .seconds(provider == .custom ? 15 : 4)) // the user may be finishing it in Terminal
            }
        }
    }

}

/// Shows the command, so that the user sees what runs.
func runInTerminal(_ command: String) {
    let file = FileManager.default.temporaryDirectory.appending(path: "eris-setup.command")
    try? "#!/bin/zsh -l\necho '\(command)'\n\(command)\n".write(to: file, atomically: true, encoding: .utf8)
    try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
    NSWorkspace.shared.open(file)
}
