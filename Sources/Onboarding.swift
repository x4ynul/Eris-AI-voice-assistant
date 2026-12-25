import SwiftUI

/// The first launch: a name, an AI, and whether to listen for the name.
struct Onboarding: View {
    @ObservedObject var state: OrbState
    let renderer: OrbRenderer?
    let begin: () -> Void
    @AppStorage("assistantName") private var assistantName = Settings.assistantName
    @AppStorage("userName") private var userName = Settings.userName
    @AppStorage("provider") private var provider = Settings.provider
    @AppStorage("wakeWord") private var wakeWord = Settings.wakeWord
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
            }
            .frame(maxWidth: .infinity)

            VStack(alignment: .leading, spacing: 24) {
                question("What should I be called?") {
                    TextField("Eris", text: $assistantName).textFieldStyle(.roundedBorder).controlSize(.large)
                }
                question("What should I call you?") {
                    TextField("Optional", text: $userName).textFieldStyle(.roundedBorder).controlSize(.large)
                }
                question("Which AI should I use?") {
                    VStack(spacing: 8) {
                        ForEach(Provider.allCases, id: \.self) { choice in
                            Button { provider = choice } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: provider == choice ? "largecircle.fill.circle" : "circle").foregroundStyle(cyan)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(choice.title).fontWeight(.semibold)
                                        Text(choice.detail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.65))
                                    }
                                    Spacer()
                                    if provider == choice { ProviderStatus(provider: choice) }
                                }
                                .padding(10)
                                .contentShape(Rectangle())
                                .background(.white.opacity(provider == choice ? 0.08 : 0.03), in: RoundedRectangle(cornerRadius: 8))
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
                Button(action: begin) {
                    Text("Wake up").fontWeight(.semibold).foregroundStyle(.black)
                        .frame(maxWidth: .infinity).padding(.vertical, 10)
                        .background(cyan, in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
            }
            .font(.system(size: 13))
            .frame(width: 380)
            .modifier(Panel(fills: false))
        }
        .padding(.horizontal, 24)
        .frame(maxHeight: .infinity)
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
    @State private var missing: String?
    @State private var checked = false

    var body: some View {
        Group {
            if !checked {
                ProgressView().controlSize(.small)
            } else if let missing {
                Button("Set up…") { runInTerminal(missing) }.tint(magenta).help(missing)
            } else {
                Label("Ready", systemImage: "checkmark.circle.fill").foregroundStyle(cyan)
            }
        }
        .fixedSize()
        .task(id: provider) {
            checked = false
            while !Task.isCancelled {
                let step = await Task.detached { [provider] in provider.missingStep() }.value
                if Task.isCancelled { return }
                missing = step
                checked = true
                if step == nil { return }
                try? await Task.sleep(for: .seconds(4)) // the user may be finishing it in Terminal
            }
        }
    }

    private func runInTerminal(_ command: String) {
        let file = FileManager.default.temporaryDirectory.appending(path: "eris-setup.command")
        try? "#!/bin/zsh -l\necho '\(command)'\n\(command)\n".write(to: file, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        NSWorkspace.shared.open(file)
    }
}
