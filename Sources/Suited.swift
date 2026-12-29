import SwiftUI

/// What this Mac can do, turned into one recommendation: an AI and a mode. The user takes it or not. Nothing is installed or downloaded by it.
enum Suited {
    struct Facts {
        var chip = "", memory: Int, free: Int? // in gigabytes
        var chosen: Provider, mode: Mode, state: [Provider: Trouble?] // no trouble: it is ready
    }
    struct Advice: Equatable { let provider: Provider, mode: Mode, why: String }

    /// What the user already chose wins if it works.
    static func advice(_ facts: Facts) -> Advice {
        func isIn(_ trouble: Trouble?, _ one: Provider) -> Bool { facts.state[one].map { $0 == trouble } ?? false }
        let online = [Provider.claude, .chatgpt], hasRoom = facts.memory >= 16
        let ready = ([facts.chosen] + online + [.local]).first { isIn(nil, $0) }, closed = online.first { isIn(.signedOut, $0) }
        let almost = hasRoom && (facts.free ?? 0) >= 20 && (isIn(.noModel, .local) || isIn(.unreachable, .local)) ? Provider.local : nil
        let provider = ready ?? closed ?? almost ?? (facts.chosen == .chatgpt ? .chatgpt : .claude)
        let isLocal = provider == .local, mode: Mode = facts.memory < 8 || isLocal && !hasRoom ? .eco : facts.mode == .performance && hasRoom ? .performance : .balanced
        var why = [String]()
        if isLocal {
            why.append("The model runs on this Mac, so \(ready == nil ? "it needs no account, but Ollama \(isIn(.noModel, .local) ? "still needs its model" : "isn't running")" : "nothing you say leaves it").")
            if !hasRoom { why.append("Only a small one fits into the memory, and it makes more mistakes.") }
        } else if ready != nil { why.append("\(provider.title) is ready, so you can start right away.") }
        else if closed != nil { why.append("\(provider.title) is installed and only needs you to sign in.") }
        else { why.append("\(provider.title) isn't installed yet. That takes one command, which I show you first, and an account.") }
        if mode == .eco { why.append("Eco mode leaves memory for your other apps.") }
        if let free = facts.free, free < 5 { why.append("There is little space left on the disk: \(free) GB.") }
        return Advice(provider: provider, mode: mode, why: why.joined(separator: " "))
    }

    /// Asks the programs themselves, without a request to an AI. Slow: call it off the main thread.
    static func look() -> Facts {
        let all = [Provider.claude, .chatgpt, .local] + (Settings.provider == .custom ? [.custom] : []), lock = NSLock()
        var state = [Provider: Trouble?]()
        DispatchQueue.concurrentPerform(iterations: all.count) { i in
            let trouble = all[i].missing()?.trouble
            lock.withLock { state.updateValue(trouble, forKey: all[i]) }
        }
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var chip = [CChar](repeating: 0, count: size + 1)
        sysctlbyname("machdep.cpu.brand_string", &chip, &size, nil, 0)
        let free = try? URL.homeDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        return Facts(chip: String(cString: chip), memory: Int(ProcessInfo.processInfo.physicalMemory >> 30), free: free.map { Int($0 / 1_000_000_000) }, chosen: Settings.provider, mode: Settings.mode, state: state)
    }

    static func words(_ facts: Facts) -> String {
        let computer = [facts.chip, "\(facts.memory) GB of memory", facts.free.map { "\($0) GB free" } ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
        let programs = Provider.allCases.compactMap { one in facts.state[one].map { $0?.title(for: one) ?? "\(one.title) is ready" } }
        return "\(computer). \(programs.joined(separator: ". "))."
    }
}

/// On the first start it looks by itself, later when asked.
struct SuitedCard: View {
    var isFirst = false
    @State var facts: Suited.Facts?
    @State private var isLooking = false
    @AppStorage("provider") private var provider = Settings.provider
    @AppStorage("mode") private var mode = Settings.mode

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("What suits this Mac").fontWeight(isFirst ? .semibold : .regular).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if isLooking { ProgressView().controlSize(.small).accessibilityLabel("Looking") }
                else if !isFirst || facts != nil { Chip(title: facts == nil ? "Look" : "Look again", action: look) }
            }
            if let facts {
                let advice = Suited.advice(facts), isSo = advice.provider == provider && advice.mode == mode
                note(Suited.words(facts))
                Text("I suggest \(advice.provider == .local ? "the model on this Mac" : advice.provider.title), in \(advice.mode.rawValue.capitalized) mode.").fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
                note(advice.why)
                if isSo { Label("Chosen", systemImage: "checkmark.circle.fill").foregroundStyle(accent) }
                else { Chip(title: "Use this") { (provider, mode) = (advice.provider, advice.mode) } }
            } else { note(isLooking ? "I'm looking at its memory, its disk and which AI is here." : "One suggestion for the AI and the mode, from its memory, its disk and which AI is here. Nothing is installed or downloaded.") }
        }
        .task { if isFirst, facts == nil { look() } }
    }

    private func note(_ text: String) -> some View { Text(text).font(.system(size: 11)).foregroundStyle(.white.opacity(0.65)).fixedSize(horizontal: false, vertical: true) }
    private func look() {
        guard !isLooking else { return }
        isLooking = true
        Task {
            facts = await Task.detached { Suited.look() }.value
            isLooking = false
        }
    }
}

/// With made-up computers. No program is asked.
func suitedCheck(_ file: String) throws {
    guard let start = (try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: file))) as? [String: Any])?["start"] as? [String: Any],
          let cases = start["suited"] as? [[Any]] else { preconditionFailure("tests/interface.json") }
    let troubles: [String: Trouble] = ["missing": .missing, "signed_out": .signedOut, "no_model": .noModel, "unreachable": .unreachable]
    for one in cases {
        let from = one[0] as! [String: Any], state = from["state"] as! [String: String]
        let facts = Suited.Facts(chip: "Apple M9", memory: from["memory"] as! Int, free: from["free"] as? Int, chosen: Provider(rawValue: from["chosen"] as! String)!, mode: Mode(rawValue: from["mode"] as! String)!,
                                 state: Dictionary(uniqueKeysWithValues: state.map { (Provider(rawValue: $0)!, troubles[$1]) }))
        let advice = Suited.advice(facts)
        precondition(advice.provider.rawValue == one[1] as! String && advice.mode.rawValue == one[2] as! String && advice.why.contains(one[3] as! String), "\(from): \(advice)")
        precondition(Suited.words(facts).hasPrefix("Apple M9, \(facts.memory) GB of memory"))
    }
}
