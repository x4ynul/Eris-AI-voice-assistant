import SwiftUI

/// One thing the assistant did, kept on this Mac so the user can look it up later.
struct Act: Identifiable, Codable {
    var id = UUID()
    var time = Date()
    let heard: String // the request behind it
    let what: String
    let detail: String
    var isHeld = false // it was stopped, or waited for the user
}

enum Activity {
    private static let file = URL.applicationSupportDirectory.appending(path: "Eris/activity.json")
    private static let limit = 300
    private static let writing = DispatchQueue(label: "activity")
    static var onChange: () -> Void = {}
    private(set) static var all: [Act] = {
        guard let data = try? Data(contentsOf: file) else { return [] }
        if let acts = try? JSONDecoder().decode([Act].self, from: data) { return acts }
        try? data.write(to: file.appendingPathExtension("damaged")) // keep it, because the next action replaces the file
        return []
    }()
    /// How to take back a note. Lasts until the app quits.
    private(set) static var undo: [UUID: () -> Bool] = [:]

    static func add(_ heard: String, _ what: String, _ detail: String, isHeld: Bool = false, undo action: (() -> Bool)? = nil) {
        let act = Act(heard: heard, what: what, detail: String(detail.prefix(2000)), isHeld: isHeld)
        undo[act.id] = action
        all = (all + [act]).suffix(limit)
        save()
    }
    static func takeBack(_ act: Act) {
        let isDone = undo.removeValue(forKey: act.id)?() == true
        add(act.heard, isDone ? "Undone: \(act.what.lowercased())" : "Couldn't undo it, because it has changed since", act.detail, isHeld: !isDone)
    }
    static func clear() {
        all = []
        undo = [:]
        save()
    }
    private static func save() {
        onChange()
        let acts = all
        writing.async {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard let data = try? JSONEncoder().encode(acts) else { return }
            try? data.write(to: file, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        }
    }

    static func title(_ step: Step) -> String {
        switch step.tool {
        case "Bash": "Ran a command"
        case "Write": "Wrote a file"
        case "Edit", "MultiEdit", "NotebookEdit": "Changed a file"
        case "Read": "Read a file"
        case "Grep", "Glob": "Searched files"
        case "WebSearch": "Searched the web"
        case "WebFetch": "Read a web page"
        case "Task", "Agent": "Started a helper"
        default: step.tool
        }
    }
}

/// What to paste into a bug report. It leaves out requests and answers, but an error can name a file.
enum Diagnostics {
    private(set) static var errors: [String] = []

    /// How long each part of the last answers took: the wait after the last word, the transcript, the AI and the voice.
    private static var times: [String] = [], parts: [String] = [], last = Date()
    static func began(after quiet: Double) { (parts, last) = (["waited \(seconds(quiet))"], Date()) }
    static func reached(_ part: String, isEnd: Bool = false) {
        guard !parts.isEmpty, !parts.contains(where: { $0.hasPrefix(part + " ") }) else { return }
        parts.append("\(part) \(seconds(Date().timeIntervalSince(last)))")
        last = Date()
        if isEnd { (times, parts) = ((times + [parts.joined(separator: ", ")]).suffix(5), []) }
    }
    private static func seconds(_ time: Double) -> String { String(format: "%.1f s", min(time, 99)) }

    private static var opening: Double? // seconds
    static func opened() { opening = age }

    /// Seconds since macOS started this process.
    static var age: Double {
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride, name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&name, 4, &info, &size, nil, 0) == 0 else { return 0 }
        let start = info.kp_proc.p_starttime
        return Date().timeIntervalSince1970 - Double(start.tv_sec) - Double(start.tv_usec) / 1e6
    }
    /// In megabytes, as Activity Monitor counts it. The AI and the voice are processes of their own and not part of it.
    static var memory: Double {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) } }
        return result == 0 ? Double(info.ri_phys_footprint) / 1_048_576 : 0
    }
    static var resources: String {
        let processor = Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)) / 1e9 / max(age, 1) * 100
        return "Memory \(Int(memory)) MB, processor \(String(format: "%.1f", processor))% on average over \(Int(age / 60)) min, opened in \(opening.map(seconds) ?? "?")"
    }

    static func add(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { errors = (errors + ["\(Date().formatted(date: .omitted, time: .standard)) \(text.suffix(1500))"]).suffix(5) }
    }
    static func copy() {
        let provider = Settings.provider
        DispatchQueue.global().async {
            let version = Provider.version(of: provider.executable) ?? "not found"
            DispatchQueue.main.async {
                let report = """
                Eris \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)
                \(provider.title): \(version), model \(Settings.model(for: provider)), thinking \(Settings.effort)
                \(resources)
                Last answers:
                \(times.isEmpty ? "none" : times.joined(separator: "\n"))
                Last errors:
                \(errors.isEmpty ? "none" : errors.joined(separator: "\n"))
                """.replacing(FileManager.default.homeDirectoryForCurrentUser.path, with: "~").replacing(NSUserName(), with: "user")
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(report, forType: .string)
            }
        }
    }
}

struct ActivityView: View {
    @ObservedObject var state: OrbState
    @State private var isCopied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("Activity").font(.system(size: 14, weight: .semibold, design: .rounded)).accessibilityAddTraits(.isHeader)
                Spacer()
                Chip(title: isCopied ? "Copied" : "Copy diagnostics") {
                    Diagnostics.copy()
                    isCopied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { isCopied = false }
                }
                .help("Versions and the last errors, for a bug report. Your requests are not included, but read it before you share it: an error can name a file.")
                Chip(title: "Clear", action: Activity.clear).disabled(state.acts.isEmpty)
            }
            if state.acts.isEmpty {
                Text("Everything \(Settings.assistantName) does on this Mac shows up here.").font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
                Spacer()
            } else {
                let acts = Array(state.acts.reversed())
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 7) {
                        ForEach(Array(acts.enumerated()), id: \.element.id) { index, act in
                            if index == 0 || acts[index - 1].heard != act.heard {
                                Text("“\(act.heard)”").font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.92)).lineLimit(2).padding(.top, index == 0 ? 0 : 10)
                            }
                            row(act)
                        }
                    }
                    .padding(.vertical, 8)
                }
                .scrollIndicators(.never)
                .mask(fadedEdges)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .glass()
        .padding(.bottom, 14)
    }

    private func row(_ act: Act) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Text(act.time.formatted(Calendar.current.isDateInToday(act.time) ? .dateTime.hour().minute() : .dateTime.day().month().hour().minute()))
                .font(.system(size: 10.5)).monospacedDigit().foregroundStyle(.white.opacity(0.5)).frame(width: 78, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(act.what).font(.system(size: 12)).foregroundStyle(act.isHeld ? warning : accent)
                if !act.detail.isEmpty {
                    Text(act.detail).font(.system(size: 11, design: .monospaced)).foregroundStyle(.white.opacity(0.68)).lineLimit(4).textSelection(.enabled).help(act.detail)
                }
            }
            Spacer(minLength: 4)
            if Activity.undo[act.id] != nil { Chip(title: "Undo") { Activity.takeBack(act) } }
        }
    }
}
