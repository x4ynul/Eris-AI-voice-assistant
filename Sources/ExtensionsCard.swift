import SwiftUI
import UniformTypeIdentifiers

/// The extensions: what is installed, what comes along with Eris, and all that a new one wants before it is added.
struct ExtensionsCard: View {
    /// What the user is looking at. It is read once, so what is added is what was on the screen.
    private struct Offer { var files: [String: Data], now: Extension, answers: [String: String] }
    @State private var kept = Extensions.all
    @State private var offer: Offer?
    @State private var news = ""
    @State private var isBad = false

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("Extensions").accessibilityAddTraits(.isHeader)
            if let offer { look(offer) } else { list }
            if !news.isEmpty { note(news, isBad ? warning : .white.opacity(0.6)) }
        }
        .onAppear { kept = Extensions.all; Extensions.onChange = { kept = Extensions.all } }
    }

    @ViewBuilder private var list: some View {
        let shelf = Extensions.offered().filter { ["", Extension.system].contains($0.system) }
        ForEach(kept) { one in
            HStack(alignment: .top) {
                about(one.name + (one.now.map { " \($0.version)" } ?? ""), one.now?.about ?? "Its files can't be read any more.")
                Spacer(minLength: 8)
                if let new = shelf.first(where: { $0.id == one.id }), let now = one.now, Updates.isNewer(new.version, than: now.version) { Chip(title: "Update…") { bring(new) }.accessibilityLabel("Update \(one.name)") }
                Chip(title: "Remove") { remove(one) }.accessibilityLabel("Remove \(one.name)")
            }
        }
        let others = shelf.filter { one in !kept.contains { $0.id == one.id } }
        if !others.isEmpty { Text("Come along with Eris").font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.7)) }
        ForEach(others) { one in
            HStack(alignment: .top) {
                about(one.name, one.about)
                Spacer(minLength: 8)
                Chip(title: "Add…") { bring(one) }.accessibilityLabel("Add \(one.name)")
            }
        }
        note("An extension brings skills and connections that somebody made. You see all it wants before it is added, and it can't give itself more. Nothing is downloaded.")
        Chip(title: "From a file…", action: choose)
    }

    @ViewBuilder private func look(_ offer: Offer) -> some View {
        let one = offer.now, old = Extensions.find(one.id)?.now, problem = Extensions.problem(one)
        about("\(one.name) \(one.version)", one.about)
        note("By \(one.author). Anyone could have written that name.")
        ForEach(one.settings, id: \.name) { setting in
            VStack(alignment: .leading, spacing: 5) {
                Text(setting.question).fixedSize(horizontal: false, vertical: true)
                HStack {
                    SoftField(setting.question, setting.isFolder ? "~/Documents/…" : "https://…", Binding { offer.answers[setting.name] ?? setting.value } set: { fill(setting.name, $0) })
                    if setting.isFolder { Chip(title: "Choose…") { folder(for: setting.name) } }
                }
            }
        }
        if one.missing == nil {
            if let old {
                let news = one.news(since: old)
                note(news.isEmpty ? "It wants nothing that it didn't want before." : news.joined(separator: "\n"), news.isEmpty ? .white.opacity(0.6) : warning)
                let changed = Extensions.changed(one.id)
                if !changed.isEmpty { note("You changed \(changed.map { "“\($0.name)”" }.joined(separator: " and ")). That stays as it is.") }
            }
            ScrollView { Text(one.words).font(.system(size: 12)).lineSpacing(3).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                .frame(maxHeight: 260).fixedSize(horizontal: false, vertical: true)
        }
        if let problem { note(problem, warning) } else { note("Read all of it. Adding it approves these skills and connections, as they stand here.") }
        HStack {
            Chip(title: "Cancel", color: .white.opacity(0.7)) { (self.offer, news) = (nil, "") }
            if problem == nil { Chip(title: old == nil ? "Add" : "Update", color: warning) { add(one) } }
        }
    }

    private func about(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) { Text(title).lineLimit(1); note(text) }
    }
    private func note(_ text: String, _ color: Color = .white.opacity(0.6)) -> some View { Text(text).font(.system(size: 11)).foregroundStyle(color).fixedSize(horizontal: false, vertical: true) }

    // MARK: Doing

    private func choose() {
        let panel = NSOpenPanel()
        (panel.canChooseDirectories, panel.allowedContentTypes, panel.prompt) = (true, [.zip, .json], "Look at it")
        panel.message = "The zip file or the folder of an extension"
        if panel.runModal() == .OK, let place = panel.url { bring(place) }
    }
    private func bring(_ one: Extensions.Shelved) { if let shelf = Extensions.shelf { bring(shelf.appending(path: one.id)) } }
    private func bring(_ place: URL) {
        (news, isBad) = ("", false)
        do {
            let files = try Extension.read(place), first = try Extension(files), answers = Extensions.given(first.id)
            offer = Offer(files: files, now: try Extension(files, answers: answers), answers: answers)
        } catch { (news, isBad) = ("I can't add that. \((error as? Extension.Problem)?.text ?? error.localizedDescription)", true) }
    }
    private func fill(_ name: String, _ value: String) {
        guard var new = offer else { return }
        new.answers[name] = value
        do { new.now = try Extension(new.files, answers: new.answers); (offer, news) = (new, "") } catch { (news, isBad) = ((error as? Extension.Problem)?.text ?? error.localizedDescription, true) }
    }
    private func folder(for name: String) {
        let panel = NSOpenPanel()
        (panel.canChooseDirectories, panel.canChooseFiles, panel.canCreateDirectories, panel.prompt) = (true, false, true, "Choose")
        if panel.runModal() == .OK, let place = panel.url { fill(name, place.path) }
    }
    private func add(_ one: Extension) {
        guard Grants.isByHand else { return }
        if let problem = Extensions.add(one) { (news, isBad) = (problem, true); return }
        let keys = one.connections.filter { one.keys[$0.id] != nil }.map(\.name)
        (offer, news, isBad) = (nil, "“\(one.name)” is ready." + (keys.isEmpty ? "" : " Now enter the key for \(keys.joined(separator: " and ")) under Connections.")
            + (one.connections.isEmpty ? "" : " Its tools are off until you look at them."), false)
    }
    private func remove(_ one: Extensions.Kept) {
        let alert = NSAlert()
        (alert.messageText, alert.informativeText) = ("Remove “\(one.name)”?", "Its skills, connections and keys go as well. Skills you changed stay.")
        alert.addButton(withTitle: "Remove").hasDestructiveAction = true
        let no = alert.addButton(withTitle: "Cancel")
        (alert.buttons[0].keyEquivalent, no.keyEquivalent) = ("", "\r")
        if alert.runModal() == .alertFirstButtonReturn { (news, isBad) = (Extensions.remove(one.id), false) }
    }
}
