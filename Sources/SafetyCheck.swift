import Foundation

/// The same actions are checked on Windows, so that both are equally careful. Nothing here is carried out.
///
/// "asks" waits for the user. "goes" doesn't. "held" may not run freely: here the box is enough, Windows has none and asks.
func safetyCheck(_ file: String) throws {
    guard let all = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: file))) as? [String: [[String: String]]] else { preconditionFailure("\(file) can't be read") }
    precondition(Set(all.keys) == ["asks", "held", "goes"] && !all.values.contains(where: \.isEmpty), "kinds of actions that nothing checks")
    var wrong: [String] = []
    defer { UserDefaults.standard.removeVolatileDomain(forName: UserDefaults.argumentDomain) }
    for (mode, kind) in Mode.allCases.flatMap({ mode in all.keys.map { (mode, $0) } }) {
        UserDefaults.standard.setVolatileDomain(["mode": mode.rawValue], forName: UserDefaults.argumentDomain)
        for action in all[kind] ?? [] {
            guard let what = action["what"], let text = action["both"] ?? action["mac"], !action.values.contains(""),
                  [["what", "both"], ["what", "mac", "windows"]].contains(Set(action.keys).subtracting(["tool", "after", "front"])), [nil, "web", "private", "files"].contains(action["after"]),
                  [nil, "Read", "Grep", "Glob", "Write", "Edit", "WebFetch", "WebSearch", "Something"].contains(action["tool"]) else {
                wrong.append("not a complete action: \(action)")
                continue
            }
            let tool = action["tool"] ?? "Bash", name = ["Bash": "command", "Grep": "path", "Glob": "path", "WebFetch": "url", "WebSearch": "query"][tool] ?? "file_path"
            let verdict = Guard.verdict(Step(id: "1", tool: tool, input: [name: text]), afterWeb: ["web", "private"].contains(action["after"]), afterFiles: action["after"] == "files", afterPrivate: action["after"] == "private", frontmost: action["front"] ?? "Notes")
            let isRight = switch verdict { case .free: kind == "goes"; case .boxed: kind != "asks"; case .ask: kind != "goes" }
            if !isRight { wrong.append("\(kind), but not here in \(mode) mode: \(what): \(verdict)") }
        }
    }
    precondition(wrong.isEmpty, wrong.joined(separator: "\n"))
    print("safety passed")
}
