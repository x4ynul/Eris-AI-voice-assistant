import SwiftUI

/// The saved workspaces, below the skills.
struct WorkspaceList: View {
    @State private var items = Workspaces.all()
    @State private var chosen: String?
    @State private var name = ""
    @State private var news: String?
    @State private var projects: [String] = [] // not the private ones

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Workspaces").font(.system(size: 13, weight: .semibold, design: .rounded)).accessibilityAddTraits(.isHeader)
            if items.isEmpty {
                Text("Say “save this as my podcast setup”, and I keep which apps are open and where their windows are. “Open my podcast setup” brings them back.").font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView { LazyVStack(spacing: 7) { ForEach(items) { row($0) } } }.frame(maxHeight: chosen == nil ? 132 : 220).fixedSize(horizontal: false, vertical: true)
            }
            if let news { Text(news).font(.system(size: 11)).foregroundStyle(warning).fixedSize(horizontal: false, vertical: true) }
        }
        .frame(maxWidth: 540, alignment: .leading)
        .onReceive(NotificationCenter.default.publisher(for: Workspaces.changed)) { _ in items = Workspaces.all() }
        .onChange(of: chosen) { (name, news) = (items.first { $0.id == chosen }?.name ?? "", nil); projects = Workspaces.projects().filter { !$0.isPrivate }.map(\.name) }
    }

    private func row(_ item: Chronos.Item) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button { chosen = chosen == item.id ? nil : item.id } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.92)).lineLimit(1)
                        Text(Workspaces.words(item).capitalizedFirst).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).lineLimit(chosen == item.id ? 4 : 1).multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(chosen == item.id ? .isSelected : [])
                Chip(title: "Open", symbol: "play.fill") { open(item) }.accessibilityLabel("Open \(item.name)")
            }
            if chosen == item.id {
                HStack(spacing: 8) {
                    SoftField("Name", "Name", $name).frame(maxWidth: 200).onSubmit { rename(item) }
                    if name != item.name { Chip(title: "Rename") { rename(item) } }
                    if Workspaces.content(item)?.before != nil { Chip(title: "Version before", color: .white.opacity(0.7)) { news = Workspaces.goBack(item, heard: "Settings") }.help("Goes back to how it was before you replaced it") }
                    Chip(title: "Delete…", color: .white.opacity(0.7)) { delete(item) }
                }
                HStack(spacing: 8) {
                    ForEach(Workspaces.content(item)?.folders ?? [], id: \.self) { folder in
                        let name = (folder as NSString).lastPathComponent
                        Chip(title: name, color: .white.opacity(0.7), symbol: "xmark") { news = Workspaces.drop(folder, from: item, heard: "Settings") }.help("Takes \((folder as NSString).abbreviatingWithTildeInPath) out").accessibilityLabel("Take out the folder \(name)")
                    }
                    Chip(title: "Add folder…", symbol: "plus") { addFolder(to: item) }
                    if !projects.isEmpty || !item.project.isEmpty {
                        Menu(item.project.isEmpty ? "Project" : item.project) {
                            ForEach(projects, id: \.self) { name in Button(name) { news = Workspaces.put(item, in: name, heard: "Settings") } }
                            if !item.project.isEmpty { Divider(); Button("No project") { news = Workspaces.put(item, in: "", heard: "Settings") } }
                        }
                        .menuStyle(.borderlessButton).fixedSize().font(.system(size: 11.5)).accessibilityLabel("Project")
                    }
                }
            }
        }
        .padding(.horizontal, 13).padding(.vertical, 9)
        .modifier(Glass(shape: RoundedRectangle(cornerRadius: 13, style: .continuous), strength: chosen == item.id ? 1.8 : 0.9))
    }

    private func open(_ item: Chronos.Item) {
        let outcome = Workspaces.start(item)
        Activity.add("Settings", "Opened a workspace", outcome.caption, level: .everyday)
        news = outcome.isSpoken ? outcome.caption : nil
    }
    private func rename(_ item: Chronos.Item) {
        let new = Memory.clean(name).capitalizedFirst
        if new != item.name { news = Workspaces.rename(item, to: new, heard: "Settings") }
    }
    private func addFolder(to item: Chronos.Item) {
        let panel = NSOpenPanel()
        (panel.canChooseDirectories, panel.canChooseFiles) = (true, false)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let (path, problem) = Workspaces.folderAt(url.path)
        news = path.map { Workspaces.add($0, to: item, heard: "Settings") } ?? problem
    }
    private func delete(_ item: Chronos.Item) {
        let alert = NSAlert()
        (alert.messageText, alert.informativeText) = ("Delete “\(item.name)”?", "Your apps stay as they are. This can't be undone.")
        alert.addButton(withTitle: "Delete").hasDestructiveAction = true
        let no = alert.addButton(withTitle: "Cancel")
        (alert.buttons[0].keyEquivalent, no.keyEquivalent) = ("", "\r")
        if alert.runModal() == .alertFirstButtonReturn, Workspaces.remove(item, heard: "Settings") { chosen = nil }
    }
}
