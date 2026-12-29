import SwiftUI

/// The settings page for the services and programs that Eris may use. What they say about themselves is shown as text, and nothing runs before the user has seen what it is.
struct ConnectionsPage: View {
    @ObservedObject var state: OrbState
    @State private var all = Connections.all

    var body: some View {
        VStack(spacing: 12) {
            if all.isEmpty {
                card { note("Nothing yet. A connection lets \(Settings.assistantName) use another service or program for you, such as your notes or your smart home, if it offers “MCP”.") }
            }
            ForEach(all) { one in card { ConnectionRow(state: state, one: one) } }
            card { NewConnection() }
            card { ExtensionsCard() }
        }
        .onReceive(NotificationCenter.default.publisher(for: Use.changed)) { _ in all = Connections.all }
    }
}

/// One connection. Opened, it shows what it can do.
struct ConnectionRow: View {
    @ObservedObject var state: OrbState
    let one: Connection
    @State var isOpen = false
    @State private var isBusy = false
    @State private var isLeaving = false
    @State private var problem = ""
    @State private var key = ""
    @State private var hasKey = false

    var body: some View {
        let isApproved = Use.isApproved(one), name = Elements.clean(one.name, 60)
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Button { isOpen.toggle() } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.white.opacity(0.5)).rotationEffect(.degrees(isOpen ? 90 : 0))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(name).lineLimit(1)
                            Text(status).font(.system(size: 11)).foregroundStyle(isApproved || isBusy ? .white.opacity(0.6) : warning)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("\(name), \(status)").accessibilityHint(isOpen ? "Shows less" : "Shows what it can do")
                if isApproved { Toggle("Use \(name)", isOn: Binding { one.isOn } set: { turn($0) }).labelsHidden() }
            }
            if !isApproved { approval }
            let told = problem.isEmpty ? Connections.health(one.id) : problem
            if !told.isEmpty { note(Elements.clean(told, 300), warning) }
            if isOpen { details }
        }
        .animation(.smooth(duration: 0.25), value: isOpen)
        .confirmationDialog("Remove \(name)?", isPresented: $isLeaving) {
            Button("Remove", role: .destructive) {
                let gone = Connections.remove(one.id)
                problem = gone ? "" : "I couldn't remove all of it."
                Activity.add("Settings", "Removed a connection", name)
            }
        } message: { Text("Its key and its own folder on this Mac go, too. This can't be undone.") }
    }

    private var status: String {
        if isBusy { return "Connecting…" }
        if !Use.isApproved(one) { return "Waits for your OK" }
        if !one.isOn { return "Off" }
        let on = one.tools.filter(\.isApproved).count
        return one.tools.isEmpty ? "Not connected yet" : "\(on) of \(one.tools.count) tool\(one.tools.count == 1 ? "" : "s") on"
    }

    /// Word for word what will happen, before anything does.
    private var approval: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(Connections.words(one)).font(.system(size: 11.5)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .padding(10).frame(maxWidth: .infinity, alignment: .leading).background(.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            HStack {
                Chip(title: "Allow and connect", color: warning) {
                    guard Grants.isByHand else { return }
                    guard Connections.approve(one) else { return problem = "It has changed meanwhile. Look at it again." }
                    Activity.add("Settings", "Allowed a connection", Elements.clean(one.name, 60))
                    look()
                }
                Chip(title: "Remove…") { isLeaving = true }
            }
        }
    }

    @ViewBuilder private var details: some View {
        if Use.isApproved(one) {
            if !one.tools.isEmpty { note("The names and descriptions come from \(Elements.clean(one.name, 60)) itself. A tool is off until you switch it on, and again when it changes. I ask before each use and show what is sent, unless you allowed that tool for longer.") }
            ForEach(one.tools) { tool in ToolRow(state: state, offer: Use.Offer(connection: one, tool: tool)) { problem = $0 } }
            note(Connections.words(one) + (one.keyName.isEmpty ? "" : "\nWhile it runs, other programs on this Mac can read its key.")).textSelection(.enabled)
            HStack {
                SecureField(hasKey ? "A key is saved" : "Key, if it needs one", text: $key).textFieldStyle(.plain).onSubmit(save).accessibilityLabel("Key for \(Elements.clean(one.name, 60))")
                if !key.isEmpty { Chip(title: "Save", action: save) } else if hasKey { Chip(title: "Remove key") { set(nil) } }
            }
            .task(id: one.kind) { hasKey = await Task.detached { [id = one.id] in Connections.hasKey(id) }.value } // the keychain takes a moment
            HStack {
                if one.isOn { Chip(title: "Look again") { look() }.disabled(isBusy) }
                if one.tools.contains(where: { !$0.isApproved }) {
                    Chip(title: "All on") { if Grants.isByHand { for tool in one.tools where !tool.isApproved { _ = Connections.approve(one.id, tool) } } }
                }
                Chip(title: "Remove…") { isLeaving = true }
            }
        }
    }

    private func turn(_ isOn: Bool) {
        guard !isOn || Grants.isByHand else { return }
        var new = one
        new.isOn = isOn
        problem = Connections.save(new) ?? ""
    }
    private func look() {
        guard !isBusy else { return }
        (isBusy, problem) = (true, "")
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try Connections.discover(one.id) }
            DispatchQueue.main.async {
                isBusy = false
                switch result {
                case .success(let tools): (isOpen, problem) = (true, tools.isEmpty ? "It answers, but it has no tools." : "")
                case .failure(let error): problem = (error as? Connections.Problem)?.words ?? "That didn't work."
                }
            }
        }
    }
    private func save() { set(key.trimmingCharacters(in: .whitespacesAndNewlines)) }
    private func set(_ new: String?) {
        problem = Connections.setKey(one.id, new) ? "" : NewConnection.keyProblem(new ?? "", needsName: { if case .program = one.kind { one.keyName.isEmpty } else { false } }())
        if problem.isEmpty { (key, hasKey) = ("", new != nil) }
    }
}

/// One tool, with what the user allowed for it.
private struct ToolRow: View {
    @ObservedObject var state: OrbState
    let offer: Use.Offer
    let tell: (String) -> Void

    var body: some View {
        let tool = offer.tool, name = Elements.clean(tool.name, 128), title = Elements.clean(tool.title.isEmpty ? tool.name : tool.title, 80)
        let grant = state.grants.first { $0.kind == .tool && $0.place == Use.place(offer) && $0.isValid() }
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).lineLimit(2)
                if title != name { note(name) }
                if !tool.about.isEmpty { note(Elements.clean(tool.about, 200)) }
                if tool.isApproved {
                    HStack(spacing: 8) {
                        note(grant.map(\.end).map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "Asks each time", accent)
                        if let grant {
                            Chip(title: "Take back") {
                                tell(Grants.takeBack(grant) ? "" : "This permission is over for now, but it may be back after a restart.")
                                Activity.add("Settings", "Took back a permission", grant.title)
                            }
                            .accessibilityLabel("Take back: \(grant.title)")
                        }
                    }
                }
            }
            Spacer(minLength: 8)
            Toggle(title, isOn: Binding { tool.isApproved } set: { isOn in
                guard !isOn || Grants.isByHand else { return }
                tell(Connections.approve(offer.connection.id, tool, isOn) ? "" : "That tool has changed meanwhile. Look at it again.")
            }).labelsHidden()
        }
    }
}

/// Adds one. Nothing starts here: it waits in the list until the user has read what it does.
struct NewConnection: View {
    @State var isProgram = false
    @State private var name = ""
    @State private var address = ""
    @State private var command = ""
    @State private var folder = ""
    @State private var mayUseNetwork = false
    @State private var keyName = ""
    @State private var key = ""
    @State private var problem = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("Add a connection").accessibilityAddTraits(.isHeader)
            Segments(title: "Kind of connection", options: [("Address", false), ("Program on this Mac", true)], selection: $isProgram)
            SoftField("Name", "Name, such as Notion", $name)
            if isProgram {
                SoftField("Command", "Command: /path/to/notes-mcp --read", $command)
                HStack {
                    Text(folder.isEmpty ? "It sees only a folder of its own" : folder).lineLimit(1).truncationMode(.middle).foregroundStyle(.white.opacity(0.6))
                    Spacer(minLength: 8)
                    if !folder.isEmpty { Chip(title: "None") { folder = "" } }
                    Chip(title: "Folder…", action: choose)
                }
                HStack {
                    Text("May use the internet").accessibilityHidden(true)
                    Spacer()
                    Toggle("May use the internet", isOn: $mayUseNetwork).labelsHidden()
                }
                SoftField("Variable for the key", "Variable for its key: NOTION_TOKEN", $keyName)
            } else {
                SoftField("Address", "https://mcp.example.com/mcp", $address)
            }
            if !isProgram || !keyName.isEmpty { 
                SecureField("Key, if it needs one", text: $key).textFieldStyle(.plain).accessibilityLabel("Key")
                    .padding(.horizontal, 10).padding(.vertical, 6).background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            if !problem.isEmpty { note(problem, warning) }
            Chip(title: "Add", action: add)
            note("Nothing starts yet: first you see word for word what it does. " + (isProgram ? "I don't download or install programs. It runs in a box, apart from your files. While it runs, other programs on this Mac can read its key." : "The key stays in your keychain and only goes to this address. Services where you have to sign in with a browser don't work yet."))
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        (panel.canChooseDirectories, panel.canChooseFiles, panel.prompt) = (true, false, "Choose")
        if panel.runModal() == .OK { folder = panel.url?.path ?? "" }
    }
    private func add() {
        let words = Use.split(command)
        if isProgram, words == nil { return problem = "A quotation mark in the command has no partner." }
        let typed = key.trimmingCharacters(in: .whitespacesAndNewlines), wanted = isProgram && keyName.isEmpty ? "" : typed
        let new = Connection(name: name.trimmingCharacters(in: .whitespaces), kind: isProgram ? .program(command: words?.first ?? "", arguments: Array(words?.dropFirst() ?? []), folder: folder) : .address(url: address.trimmingCharacters(in: .whitespaces)),
                             mayUseNetwork: isProgram && mayUseNetwork, keyName: isProgram ? keyName.trimmingCharacters(in: .whitespaces) : "")
        if let wrong = Connections.save(new) { return problem = wrong }
        if !wanted.isEmpty, !Connections.setKey(new.id, wanted) {
            Connections.remove(new.id)
            return problem = Self.keyProblem(wanted, needsName: false)
        }
        (name, address, command, folder, mayUseNetwork, keyName, key, problem) = ("", "", "", "", false, "", "", "")
    }
    static func keyProblem(_ key: String, needsName: Bool) -> String {
        needsName ? "I don't know how to give this program a key. Remove it, and add it again with the name of the variable for the key." : !key.isEmpty && !Service.isKey(key) ? "That doesn't look like a key." : "The keychain didn't take it. Is it locked?"
    }
}

private func card(@ViewBuilder content: () -> some View) -> some View {
    VStack(alignment: .leading, spacing: 13, content: content).padding(13).frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
}
private func note(_ text: String, _ color: Color = .white.opacity(0.6)) -> some View { Text(text).font(.system(size: 11)).foregroundStyle(color).fixedSize(horizontal: false, vertical: true) }
