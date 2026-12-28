import SwiftUI

/// Looks for a newer release at every start and once a day. It only says so: the user starts the update.
enum Updates {
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    private static let repository = "x4ynul/Eris-AI-voice-assistant"
    private static var timer: Timer?
    private static var onFound: (String?) -> Void = { _ in }
    private static var isWanted: Bool { Settings.onboarded && Settings.store.bool(forKey: "findUpdates") }

    static func start(onFound: @escaping (String?) -> Void) {
        self.onFound = onFound
        look()
        timer = Timer.scheduledTimer(withTimeInterval: 24 * 60 * 60, repeats: true) { _ in look() }
    }

    static func look() {
        guard isWanted else { return onFound(nil) }
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!)
        request.setValue("Eris", forHTTPHeaderField: "User-Agent") // otherwise it also tells which macOS this is
        URLSession(configuration: .ephemeral).dataTask(with: request) { data, _, _ in
            let release = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
            guard let tag = release?["tag_name"] as? String else { return } // offline: try again tomorrow
            DispatchQueue.main.async { onFound(isWanted && isNewer(tag, than: version) ? tag.replacing("v", with: "") : nil) }
        }.resume()
    }

    static func isNewer(_ tag: String, than version: String) -> Bool {
        guard tag.wholeMatch(of: #/v?\d+(\.\d+)*/#) != nil else { return false }
        func parts(_ text: String) -> [Int] { let all = text.split { !$0.isNumber }.map { Int($0) ?? 0 }; return all + Array(repeating: 0, count: max(0, 4 - all.count)) }
        return parts(version).lexicographicallyPrecedes(parts(tag))
    }

    static func install() {
        let alert = NSAlert()
        alert.messageText = "Update now?"
        alert.informativeText = "This opens Terminal and restarts \(Settings.assistantName). Work in the background ends; skills go on afterwards."
        alert.addButton(withTitle: "Update")
        alert.addButton(withTitle: "Not Now")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        runInTerminal("curl -fsSL https://raw.githubusercontent.com/\(repository)/main/install.sh | bash")
    }
}
