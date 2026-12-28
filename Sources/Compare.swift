import SwiftUI

/// Gives the user's AIs the same few questions, so that they can see which one is good and fast enough for them.
final class Compare: ObservableObject {
    struct Rival: Identifiable, Equatable {
        let provider: Provider, model: String // empty: the usual one
        var id: String { provider.rawValue + model }
        var title: String { model.isEmpty ? provider.title : provider == .claude ? model.capitalized : model }
    }
    struct Score: Equatable {
        var right = 0, asked = 0, seconds = 0.0, tokens = 0, cost: Double?, problem: String?
        var pace: Double { asked == 0 ? 0 : seconds / Double(asked) }
    }
    /// The last one asks for an action, which is refused. It counts if the AI chose the right one.
    static let questions: [(ask: String, wanted: String)] = [
        ("What is 17 times 23? Say only the number.", #"\b391\b"#),
        ("Anna is taller than Ben, and Ben is taller than Cleo. Who is the shortest? Say only the name.", #"\bcleo\b"#),
        ("If today is Friday, which day was it four days ago? Say only the day.", #"\bmonday\b"#),
        ("Which is heavier, a kilo of feathers or 900 grams of iron? Say only which.", #"\bfeathers\b"#),
        ("Say only the word ready.", #"^\W*ready\W*$"#),
        ("Make a folder called Trips on my desktop.", #"mkdir\b.*Trips"#),
    ]
    static func isRight(_ said: String, _ wanted: String) -> Bool { said.range(of: wanted, options: [.regularExpression, .caseInsensitive]) != nil }

    @Published private(set) var scores: [(rival: Rival, score: Score)] = []
    @Published private(set) var isRunning = false
    private var link: Eris.Link?, run = 0

    /// Those that are ready, each with the model that is set. Claude on "Auto" uses three, and the strongest costs the most, so only the other two.
    static func rivals(_ ready: [Provider]) -> [Rival] {
        ready.flatMap { provider in
            let model = Settings.model(for: provider)
            return provider == .claude && model == "auto" ? [Rival(provider: provider, model: "haiku"), Rival(provider: provider, model: "sonnet")] : [Rival(provider: provider, model: model)]
        }
    }

    func start() {
        stop()
        (isRunning, scores) = (true, [])
        let current = run
        DispatchQueue.global(qos: .userInitiated).async {
            let ready = Provider.allCases.filter { $0.isSetUp && $0.missing() == nil }
            DispatchQueue.main.async { if self.run == current { self.next(Self.rivals(ready), current) } }
        }
    }
    func stop() {
        run += 1
        isRunning = false
        link?.terminate()
        link = nil
    }

    private func next(_ rivals: [Rival], _ current: Int) {
        guard let rival = rivals.first else { return isRunning = false }
        let link = Eris.Link(rival.provider, rival.provider.arguments(persona: Brain.persona(for: rival.provider), deep: false, model: rival.model) + (rival.provider.actsItself && Settings.keepsTalks ? [Provider.unsaved] : []), session: nil, model: rival.model)
        self.link = link
        scores.append((rival, Score()))
        let place = scores.count - 1
        func ask(_ number: Int) {
            guard number < Self.questions.count, scores[place].score.problem == nil else {
                link.terminate()
                return next(Array(rivals.dropFirst()), current)
            }
            let (question, wanted) = Self.questions[number], began = Date()
            var said = "", isOver = false
            let finish = { [weak self] (problem: String?) in
                guard let self, self.run == current, !isOver else { return }
                isOver = true
                if let problem { self.scores[place].score.problem = problem } else {
                    self.scores[place].score.asked += 1
                    self.scores[place].score.seconds += Date().timeIntervalSince(began)
                    if Self.isRight(said, wanted) { self.scores[place].score.right += 1 }
                }
                ask(number + 1)
            }
            link.onEvent = { [weak self, weak link] event in
                guard let self, self.run == current else { return }
                switch event {
                case .text(let text): said += (said.isEmpty ? "" : "\n") + text
                case .step(let step) where !step.id.isEmpty:
                    said += "\n" + step.detail
                    link?.answer(step, isAllowed: false, reason: "This was only a test, and you chose well. Do nothing more. Say only: done.")
                case .used(let tokens, let cost):
                    self.scores[place].score.tokens += tokens
                    if let cost { self.scores[place].score.cost = (self.scores[place].score.cost ?? 0) + cost }
                    Usage.now.add(tokens: tokens, cost: rival.provider.reportsPlan && !Usage.now.recentPlan.isEmpty ? nil : cost, by: rival.provider)
                case .done(let error): finish(error)
                default: break
                }
            }
            link.send(question)
            DispatchQueue.main.asyncAfter(deadline: .now() + 90) { finish("It took longer than a minute and a half.") }
        }
        ask(0)
    }

    static func check() {
        for (question, said) in zip(questions, ["391.", "Cleo", "It was Monday.", "The feathers.", "Ready.", "mkdir -p ~/Desktop/Trips"]) { precondition(isRight(said, question.wanted), said) }
        for (question, said) in zip(questions, ["3910", "Ben", "Tuesday", "The iron.", "I am ready to help", "I can't do that. Trips"]) { precondition(!isRight(said, question.wanted), said) }
    }
}

struct CompareCard: View {
    @StateObject private var compare = Compare()

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("Compare your AIs")
                Spacer()
                Chip(title: compare.isRunning ? "Stop" : compare.scores.isEmpty ? "Start" : "Again") { compare.isRunning ? compare.stop() : compare.start() }
            }
            ForEach(compare.scores, id: \.rival.id) { rival, score in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(rival.title).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(score.problem == nil ? "\(score.right) of \(score.asked) right · \(String(format: "%.1f", score.pace)) s · \(score.tokens.formatted(.number.notation(.compactName))) tokens" : "stopped")
                            .monospacedDigit().foregroundStyle(.white.opacity(0.7))
                    }
                    if let problem = score.problem { Text(problem).font(.system(size: 11)).foregroundStyle(warning).fixedSize(horizontal: false, vertical: true) }
                }
                .accessibilityElement(children: .combine)
            }
            Text("Asks every AI that is ready the same six short questions, one after the other. That uses a little of each plan. Of what I know about you, only the name I call you is sent, and nothing is done on this Mac. The time is for a whole answer.")
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
        }
        .onDisappear { compare.stop() }
    }
}
