import SwiftUI
import UniformTypeIdentifiers

/// The voices that can be chosen: those that came with Kokoro, and those the user added.
enum Voices {
    static var folder = URL.applicationSupportDirectory.appending(path: "Eris/voice")
    static let groups = [("bf", "British women"), ("bm", "British men"), ("af", "American women"), ("am", "American men")]
    private static let languages: [Character: String] = ["e": "Spanish", "f": "French", "h": "Hindi", "i": "Italian", "j": "Japanese", "p": "Portuguese", "z": "Chinese"]

    /// The full name of one that a version up to 1.2.2 saved, such as "bf_lily" for "lily".
    static func id(_ old: String) -> String { "bf_" + old }

    /// The file is a zip archive, and the list of what it holds is at its end.
    static let included: [String] = {
        guard let file = try? FileHandle(forReadingFrom: folder.appending(path: "voices-v1.0.bin")), let size = try? file.seekToEnd() else { return ["bf_lily"] }
        try? file.seek(toOffset: size - min(size, 16384))
        let names = String(decoding: (try? file.readToEnd()) ?? Data(), as: UTF8.self).matches(of: #/([a-z][fm]_[a-z]+)\.npy/#).map { String($0.1) }
        return names.isEmpty ? ["bf_lily"] : Set(names).sorted()
    }()
    static func added() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "added").path)) ?? []).filter { $0.hasSuffix(".bin") }.map { "added:" + $0.dropLast(4) }.sorted()
    }

    /// "bf_lily" is Lily, "ff_siwis" is Siwis, French, and "added:my_voice" is my voice.
    static func title(_ id: String) -> String {
        if id.hasPrefix("added:") { return id.dropFirst(6).replacingOccurrences(of: "_", with: " ") }
        let name = id.dropFirst(3).capitalized
        return languages[id.first ?? " "].map { "\(name), \($0)" + (id.dropFirst().first == "m" ? ", man" : ", woman") } ?? name
    }

    /// server.py checks the file, and copies only the numbers in it.
    static func add(_ file: URL, then: @escaping (_ voice: String?, _ problem: String?) -> Void) {
        let p = Process(), output = Pipe()
        p.executableURL = folder.appending(path: ".venv/bin/python")
        p.arguments = ["-I", Bundle.main.path(forResource: "server", ofType: "py") ?? "", folder.path, "--add", file.path]
        p.standardOutput = output
        p.standardError = FileHandle.nullDevice
        DispatchQueue.global().async {
            let data = (try? p.run()) == nil ? Data() : output.fileHandleForReading.readDataToEndOfFile()
            let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: String]
            DispatchQueue.main.async { then(answer?["voice"], answer?["voice"] == nil ? answer?["problem"] ?? "The voice could not be added." : nil) }
        }
    }
    static func remove(_ id: String) throws {
        let file = folder.appending(path: "added/\(id.dropFirst(6)).bin")
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.trashItem(at: file, resultingItemURL: nil) }
    }
}

/// The menu, and a way to add and remove voices.
struct VoicePicker: View {
    let preview: () -> Void
    @AppStorage("voiceName") private var saved = Settings.voice
    @State private var added = Voices.added()
    @State private var problem: String?
    @State private var isAdding = false

    var body: some View {
        let voice = Binding { saved.isEmpty ? Settings.voice : saved } set: { saved = $0 }, isAdded = voice.wrappedValue.hasPrefix("added:")
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Voice").accessibilityHidden(true)
                Spacer(minLength: 8)
                Picker("Voice", selection: voice) { // no .labelsHidden() on a picker inside a Menu: it hides the choices too
                    if !added.isEmpty { Section("Added by you") { choices(added) } }
                    ForEach(Voices.groups, id: \.0) { prefix, title in Section(title) { choices(Voices.included.filter { $0.hasPrefix(prefix) }) } }
                    Section("Other languages") { choices(Voices.included.filter { id in !Voices.groups.contains { id.hasPrefix($0.0) } }) }
                }
                .pickerStyle(.menu).labelsHidden().fixedSize()
            }
            note("Voices from other languages speak English with an accent and may sound off.")
            HStack {
                Chip(title: isAdding ? "Adding…" : "Add voice…", action: add).disabled(isAdding)
                if isAdded { Chip(title: "Remove") { remove(voice.wrappedValue) }.accessibilityLabel("Remove \(Voices.title(voice.wrappedValue))") }
            }
            note(problem ?? "Takes a .pt or .bin voice made for Kokoro. If its name starts with bf_ or bm_, it uses British pronunciation, otherwise American.", color: problem == nil ? .white.opacity(0.6) : warning)
        }
        .onChange(of: saved) { preview() }
    }
    private func choices(_ ids: [String]) -> some View { ForEach(ids, id: \.self) { Text(Voices.title($0)).tag($0) } }
    private func note(_ text: String, color: Color = .white.opacity(0.6)) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
    }

    private func add() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["pt", "bin"].compactMap { UTType(filenameExtension: $0) }
        panel.prompt = "Add"
        guard panel.runModal() == .OK, let file = panel.url else { return }
        (isAdding, problem) = (true, nil)
        Voices.add(file) { voice, trouble in
            (isAdding, problem, added) = (false, trouble, Voices.added())
            guard let voice else { return }
            if saved == voice { preview() } else { saved = voice }
        }
    }
    private func remove(_ id: String) {
        do {
            try Voices.remove(id)
            (saved, problem) = ("bf_lily", nil)
        } catch { problem = "The voice could not be removed." }
        added = Voices.added()
    }
}
