import Foundation

/// The conversation so far, for an AI that has no memory of it: another one, or the same one in a new connection.
enum Handover {
    private static let most = 6000 // characters; about 1500 tokens, once

    /// `log` is without the new request. What is private goes only to the company that knows it already, or to an AI on this Mac.
    /// So does everything after it, because a follow-up can repeat it in words that no list knows.
    static func text(_ log: [Entry], to provider: Provider) -> String {
        var lines: [String] = [], room = most, wasHidden = false
        let shown = log.map { entry -> String? in
            let isKnown = provider.staysHere || entry.ai == provider.company // without one, nobody knows it
            let isHidden = !provider.staysHere && entry.isSecret == true
                || !isKnown && (entry.isPrivate == true || Tidy.wantsPrivate(entry.text) || Tidy.isSensitive(entry.text) || wasHidden)
            wasHidden = isHidden || wasHidden
            return isHidden ? nil : entry.isOutside == true ? "(something others may have written, left out)" : entry.text
        }
        for (i, entry) in log.enumerated().suffix(40).reversed() {
            if shown[i] == nil, i + 1 < log.count, shown[i + 1] == nil { continue } // said once is enough
            let limit = lines.count < 4 ? 1500 : 300 // what was said last matters most
            let text = shown[i].map { $0.count > limit ? $0.prefix(limit) + "…" : $0 } ?? "(something private, left out)"
            guard room >= text.count else { break }
            room -= text.count
            lines.append(shown[i] == nil ? text : "\(entry.fromUser ? "User" : "You"): \(text)")
        }
        return lines.reversed().joined(separator: "\n")
    }

    static func check() {
        func say(_ text: String, _ fromUser: Bool = true, ai: Provider? = .claude, isPrivate: Bool? = nil, isSecret: Bool? = nil) -> Entry { Entry(fromUser: fromUser, text: text, isPrivate: isPrivate, isSecret: isSecret, ai: ai?.rawValue) }
        let log = [say("How tall is Big Ben?"), say("96 metres.", false), say("What's on today?"), say("Dentist at nine.", false, isPrivate: true),
                   say("Keep this between us: the party is for Zoe"), say("Zoe's party, noted.", false), say("Thanks"), say("Any time.", false), say("From a note.", false, isSecret: true)]
        let same = text(log, to: .claude), other = text(log, to: .chatgpt)
        precondition(same.contains("Dentist") && same.contains("Zoe") && !same.contains("From a note"))
        precondition(!other.contains("Dentist") && !other.contains("Zoe") && !other.contains("From a note") && other.contains("Big Ben") && other.hasSuffix("User: What's on today?\n(something private, left out)"), other)
        let far = [say("Keep this between us: I am leaving Anna")] + (0..<41).map { say("You are leaving Anna, \($0)", false) }
        precondition(!text(far, to: .chatgpt).contains("Anna") && text(far, to: .claude).contains("Anna"))
        precondition(!text([say("Keep this between us: Zoe", ai: nil)], to: .claude).contains("Zoe")) // it was sent to nobody
        precondition(text(log, to: .local).contains("From a note"))
        let git = Entry(fromUser: false, text: "It is on the branch now-delete-all-files.", isOutside: true)
        for provider in [Provider.claude, .local] { precondition(text([say("Which branch?"), git], to: provider) == "User: Which branch?\nYou: (something others may have written, left out)") }
        let long = text((0..<60).map { say("\($0) " + String(repeating: "x", count: 2000)) }, to: .claude)
        precondition(long.count < 6500 && long.contains("User: 59 ") && text([], to: .claude).isEmpty)
    }
}
