import SwiftUI
import UniformTypeIdentifiers

/// Everything Eris has been taught: see it, try it without doing it, change it, or go back to how it was.
struct SkillsView: View {
    @ObservedObject var state: OrbState
    let run: (Forge.Kept) -> Void
    @AppStorage("suggestSkills") private var suggests = true
    @State private var chosen: String?
    @State private var draft: Skill?
    @State private var original: String? // the id it had
    @State private var asText = false
    @State private var text = ""
    @State private var problem: String?
    @State private var trial: String?
    @State private var past: [(at: Date, skill: Skill)] = []

    private var kept: Forge.Kept? { state.skills.first { $0.id == chosen } }

    var body: some View {
        VStack(spacing: 12) {
            tools
            if let draft { editor(draft) }
            else if state.skills.isEmpty { empty }
            else {
                list
                if let kept { card(kept).transition(.opacity.combined(with: .offset(y: 14))) }
            }
            if draft == nil { WorkspaceList() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, 14)
        .animation(.glide, value: chosen)
        .onAppear { state.skills = Forge.all(); if state.skills.count == 1 { chosen = state.skills[0].id } }
        .onChange(of: chosen) { (trial, problem) = (nil, nil); past = chosen.map(Forge.versions) ?? [] }
        .onChange(of: state.skills) { if kept == nil { chosen = nil }; past = chosen.map(Forge.versions) ?? [] }
    }

    private var tools: some View {
        HStack(spacing: 8) {
            Text("Skills").font(.system(size: 15, weight: .semibold, design: .rounded)).accessibilityAddTraits(.isHeader)
            Spacer()
            if draft == nil {
                Toggle("Suggest skills", isOn: $suggests).toggleStyle(.checkbox).font(.system(size: 11.5)).help("Offers to make a skill when you ask for the same thing for the third time. Only a fingerprint of the words is kept.")
                Chip(title: "Import…", action: bringIn)
                Chip(title: "New") { begin(Skill(name: "", steps: [.init(act: .do, text: "")]), nil) }
            }
        }
        .padding(.top, 10).frame(maxWidth: 540)
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "wand.and.stars").font(.system(size: 34, weight: .light)).foregroundStyle(accent).accessibilityHidden(true)
            Text("No skills yet").font(.system(size: 19, weight: .light, design: .rounded))
            Text("Teach me one, like “when I say movie time, dim the screen and turn on silent mode”. Or do something with me, then say “remember how you did that”.")
                .font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center).frame(maxWidth: 340)
            Spacer()
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 7) {
                ForEach(state.skills) { one in
                    Button { chosen = chosen == one.id ? nil : one.id } label: {
                        HStack(spacing: 10) {
                            Circle().fill(!one.isApproved ? warning : one.isOn ? accent : .white.opacity(0.3)).frame(width: 7, height: 7)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(one.skill.name).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.92)).lineLimit(1)
                                Text(one.isApproved ? one.isOn ? one.skill.starts.first.map { "Starts \($0)" } ?? "Say “run \(one.skill.name)”" : "Switched off" : "Waits for your approval").font(.system(size: 11)).foregroundStyle(one.isApproved ? .white.opacity(0.55) : warning).lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Text("\(one.skill.steps.count) step\(one.skill.steps.count == 1 ? "" : "s")").font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                        }
                        .padding(.horizontal, 13).padding(.vertical, 9)
                        .modifier(Glass(shape: RoundedRectangle(cornerRadius: 13, style: .continuous), strength: chosen == one.id ? 1.8 : 0.9))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(chosen == one.id ? .isSelected : [])
                }
            }
            .frame(maxWidth: 540).frame(maxWidth: .infinity)
        }
    }

    private func card(_ one: Forge.Kept) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(one.skill.name).font(.system(size: 14, weight: .semibold, design: .rounded)).lineLimit(1)
                Spacer(minLength: 4)
                if one.isApproved { Toggle("On", isOn: Binding { one.isOn } set: { Forge.set(one.id, isOn: $0) }).toggleStyle(.switch).controlSize(.mini).labelsHidden().accessibilityLabel("On") }
                Menu {
                    Button("Export…") { takeAlong(one.skill) }
                    if !past.isEmpty {
                        Menu("Earlier versions") { ForEach(past, id: \.at) { old in Button(old.at.formatted(date: .abbreviated, time: .shortened)) { begin(old.skill, one.id) } } }
                    }
                    Divider()
                    Button("Delete…", role: .destructive) { delete(one) }
                } label: { Image(systemName: "ellipsis.circle").font(.system(size: 14)) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("More")
            }
            if !one.skill.about.isEmpty { Text(one.skill.about).font(.system(size: 12)).foregroundStyle(.white.opacity(0.65)).fixedSize(horizontal: false, vertical: true) }
            ScrollView {
                Text(trial.map { "Nothing was done. This is what it would do now:\n\($0)" } ?? one.skill.words)
                    .font(.system(size: 12.5)).lineSpacing(3).foregroundStyle(.white.opacity(0.88)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 210).fixedSize(horizontal: false, vertical: true)
            if !one.isApproved {
                Text(one.origin == "imported" ? "This came from a file. Anyone could have written it, so read every step before you approve it." : "It has changed since you approved it.").font(.system(size: 11)).foregroundStyle(warning).fixedSize(horizontal: false, vertical: true)
            }
            if let problem { Text(problem).font(.system(size: 11)).foregroundStyle(warning) }
            HStack(spacing: 8) {
                if one.isReady { Chip(title: "Run", symbol: "play.fill") { run(one) } }
                if !one.isApproved { Chip(title: "Approve", color: warning) { if Grants.isByHand { Forge.approve(one.id); Activity.add("Settings", "Approved a skill", one.skill.name) } } }
                Chip(title: trial == nil ? "Try" : "Steps") { trial = trial == nil ? Worker.rehearsal(one.skill) : nil }.help("Shows what it would do now, without doing it")
                Chip(title: "Change") { begin(one.skill, one.id) }
            }
        }
        .padding(14).frame(maxWidth: 540).glass(18)
    }

    // MARK: Changing

    private func begin(_ skill: Skill, _ id: String?) { (draft, original, asText, problem, text) = (skill, id, false, nil, "") }

    private func editor(_ skill: Skill) -> some View {
        let now = Binding { draft ?? skill } set: { draft = $0 }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if asText { Text("As text").font(.system(size: 13, weight: .medium)) } else { SoftField("Name", "Name", now.name).frame(maxWidth: 200) }
                Spacer()
                Chip(title: asText ? "As a list" : "As text", color: .white.opacity(0.7), action: turnOver)
            }
            if asText {
                TextEditor(text: $text).font(.system(size: 11.5, design: .monospaced)).scrollContentBackground(.hidden).padding(6)
                    .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous)).accessibilityLabel("The skill as text")
            } else {
                SoftField("Phrases that start it", "Phrases that start it, with commas between", Binding { now.wrappedValue.phrases.joined(separator: ", ") } set: { now.wrappedValue.phrases = $0.components(separatedBy: ", ").filter { !$0.isEmpty } })
                if let when = (skill.schedule.map { [$0.words] } ?? []) + (skill.event.map { [$0.words] } ?? []) as [String]?, !when.isEmpty {
                    HStack { Text("Also \(when.joined(separator: " and "))").font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.65)); Chip(title: "Remove", color: .white.opacity(0.7)) { now.wrappedValue.schedule = nil; now.wrappedValue.event = nil } }
                }
                ScrollView {
                    VStack(spacing: 7) {
                        ForEach(skill.steps.indices, id: \.self) { i in row(now, i) }
                    }
                }
                Chip(title: "Add a step", symbol: "plus") { now.wrappedValue.steps.append(.init(act: .do, text: "")) }
            }
            if let problem { Text(problem).font(.system(size: 11.5)).foregroundStyle(warning).fixedSize(horizontal: false, vertical: true) }
            HStack(spacing: 8) {
                Text("Saving approves these steps.").font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                Spacer()
                Chip(title: "Cancel", color: .white.opacity(0.7)) { (draft, problem) = (nil, nil) }
                Chip(title: "Save and approve", action: save)
            }
        }
        .padding(14).frame(maxWidth: 580, maxHeight: .infinity).glass(18)
    }

    private func row(_ now: Binding<Skill>, _ i: Int) -> some View {
        // The list may have become shorter while this row is still on screen.
        let step = Binding { i < now.wrappedValue.steps.count ? now.wrappedValue.steps[i] : .init(act: .say, text: "") } set: { if i < now.wrappedValue.steps.count { now.wrappedValue.steps[i] = $0 } }
        var plain = step.wrappedValue
        (plain.act, plain.text, plain.to) = (.say, "", "")
        let more = plain.words.replacing("Say “” ", with: "").replacing("Say “”", with: "")
        let act = Binding { step.wrappedValue.act } set: {
            step.wrappedValue.act = $0
            if ![.move, .copy].contains($0) { step.wrappedValue.to = "" } // what is out of sight doesn't stay
            if $0 != .use { step.wrappedValue.with = [:] }
        }
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("\(i + 1)").font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.5)).frame(width: 16)
                Picker("Kind", selection: act) { ForEach(Skill.Act.allCases, id: \.self) { Text($0.title).tag($0) } }.labelsHidden().frame(width: 142)
                SoftField("Step \(i + 1)", hint(step.wrappedValue.act), step.text)
                if [.move, .copy].contains(step.wrappedValue.act) { SoftField("Folder to put them in", "To folder", step.to).frame(maxWidth: 130) }
                Button { now.wrappedValue.steps.swapAt(i, i - 1) } label: { Image(systemName: "chevron.up").font(.system(size: 10, weight: .semibold)).frame(width: 18, height: 20) }.buttonStyle(SoftButton()).disabled(i == 0).accessibilityLabel("Move step \(i + 1) up")
                Button { now.wrappedValue.steps.remove(at: i) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 18, height: 20) }.buttonStyle(SoftButton()).disabled(now.wrappedValue.steps.count < 2).accessibilityLabel("Remove step \(i + 1)")
            }
            if !more.isEmpty { Text(more).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).padding(.leading, 22).help("Change this under “As text”") }
        }
    }
    private func hint(_ act: Skill.Act) -> String {
        switch act {
        case .do: "dim the screen"
        case .say: "Enjoy the film"
        case .run: "open https://…"
        case .ai: "Tell me the weather in Berlin"
        case .ask: "Shall I go on?"
        case .use: "Movie time"
        case .move, .copy: "~/Downloads/a.pdf"
        case .wait: "5"
        }
    }

    private func turnOver() {
        if asText { read { draft = $0; asText = false } } else if let draft { (text, asText, problem) = (draft.file, true, nil) }
    }
    private func read(_ then: (Skill) -> Void) {
        do { problem = nil; then(try Skill(Data(text.utf8), isKept: true)) } catch { problem = (error as? Skill.Problem)?.text ?? "That isn't a skill." }
    }
    private func save() {
        if asText { read { draft = $0 }; if problem != nil { return } }
        guard var skill = draft, Grants.isByHand else { return }
        skill.name = skill.name.trimmingCharacters(in: .whitespaces)
        if original.map({ id in state.skills.first { $0.id == id }?.skill.name != skill.name }) ?? true { skill.id = Skill.id(for: skill.name) }
        do { skill = try Skill(Data(skill.body.utf8)) } catch { problem = (error as? Skill.Problem)?.text ?? "That isn't a skill."; return } // the same check as for one from outside
        if original != skill.id, state.skills.contains(where: { $0.id == skill.id }) { problem = "You have a skill with that name already."; return }
        if let clash = Teach.clash(skill) { problem = clash; return }
        guard Forge.save(skill, origin: "you", isApproved: true, replacing: original) else { problem = "It could not be saved."; return }
        Activity.add("Settings", "Changed a skill", skill.name)
        (draft, chosen) = (nil, skill.id)
    }

    // MARK: Files

    private func delete(_ one: Forge.Kept) {
        let alert = NSAlert()
        (alert.messageText, alert.informativeText) = ("Delete “\(one.skill.name)”?", "Its earlier versions go as well. This can't be undone.")
        alert.addButton(withTitle: "Delete").hasDestructiveAction = true
        let no = alert.addButton(withTitle: "Cancel")
        (alert.buttons[0].keyEquivalent, no.keyEquivalent) = ("", "\r")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        chosen = nil
        Forge.delete(one.id)
    }

    private func takeAlong(_ skill: Skill) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(skill.id).json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let file = panel.url else { return }
        do { try Data(skill.file.utf8).write(to: file, options: .atomic) } catch { problem = "I couldn't save the file: \(error.localizedDescription)" }
    }

    /// It is kept, but can do nothing before the user has read and approved it.
    private func bringIn() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, .init(filenameExtension: "md") ?? .plainText]
        guard panel.runModal() == .OK, let file = panel.url else { return }
        do {
            var skill = try Teach.unpack(Data(contentsOf: file))
            let name = skill.name
            for number in 2...99 where Forge.all().contains(where: { $0.id == skill.id }) { (skill.name, skill.id) = ("\(name) \(number)", Skill.id(for: "\(name) \(number)")) }
            if Teach.clash(skill) != nil { skill.phrases = [] }
            guard Forge.save(skill, origin: "imported", isApproved: false) else { return }
            Activity.add("Settings", "Imported a skill, not approved yet", skill.name)
            chosen = skill.id
        } catch {
            let alert = NSAlert()
            (alert.messageText, alert.informativeText) = ("I couldn't import that", (error as? Skill.Problem)?.text ?? error.localizedDescription)
            alert.runModal()
        }
    }
}
