import ServiceManagement
import SwiftUI

/// How much of the plan is used, as Claude reports it with its answers. It covers everything the user does with Claude.
struct PlanUse: Equatable, Codable {
    let name: String
    let share: Double // 0 to 1
    let resets: Date

    /// Nothing for people who pay per use, because they have no limits.
    static func all(in info: [String: Any]) -> [PlanUse] {
        let windows = info["unifiedWindows"] as? [String: Any] ?? [:]
        return [("five_hour", "5 hours"), ("seven_day", "Week")].compactMap { key, name in
            guard let window = windows[key] as? [String: Any], let share = window["utilization"] as? Double, let resets = window["resetsAt"] as? Double else { return nil }
            return PlanUse(name: name, share: min(max(share, 0), 1), resets: Date(timeIntervalSince1970: resets))
        }
    }
}

/// What the assistant itself has used, by day, and the last word on the plan. A file, because every change to the settings makes the app look at all of them again.
struct Usage: Codable {
    struct Total: Codable, Equatable { var requests = 0, tokens = 0, cost: Double? }
    var days: [String: Total] = [:]
    var ais: [String: [String: Total]]? // the same, by day and AI. Not in files of before 1.5
    var plan: [PlanUse] = []
    var time = Date.distantPast

    private static let file = URL.applicationSupportDirectory.appending(path: "Eris/usage.json")
    static var now = (try? JSONDecoder().decode(Usage.self, from: Data(contentsOf: file))) ?? Usage() {
        didSet {
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(now).write(to: file, options: .atomic)
            } catch { Log.add("the usage was not saved", error) }
        }
    }

    /// Days begin at midnight where the user is.
    static func day(_ date: Date, in zone: TimeZone = .current) -> String { date.formatted(Date.ISO8601FormatStyle(timeZone: zone).year().month().day()) }
    private static func daysAgo(_ count: Int) -> String { day(Calendar.current.date(byAdding: .day, value: -count, to: Date()) ?? Date()) }

    mutating func add(requests: Int = 0, tokens: Int = 0, cost: Double? = nil, by provider: Provider = .claude) {
        let today = Self.day(Date()), new = Total(requests: requests, tokens: tokens, cost: cost)
        var byAI = ais ?? [:]
        Self.add(new, to: &days[today, default: Total()])
        Self.add(new, to: &byAI[today, default: [:]][provider.company, default: Total()])
        days = days.filter { $0.key >= Self.daysAgo(6) } // a week is all that is shown
        ais = byAI.filter { $0.key >= Self.daysAgo(6) }
    }
    private static func add(_ new: Total, to total: inout Total) {
        total.requests += new.requests
        total.tokens += new.tokens
        if let cost = new.cost { total.cost = (total.cost ?? 0) + cost }
    }
    /// Of the last seven days, the most used first.
    var byAI: [(name: String, total: Total)] {
        var sums: [String: Total] = [:]
        for (day, all) in ais ?? [:] where day >= Self.daysAgo(6) { for (name, total) in all { Self.add(total, to: &sums[name, default: Total()]) } }
        return sums.map { (Provider(rawValue: $0.key)?.title ?? $0.key.replacing("custom ", with: "", maxReplacements: 1), $0.value) }.sorted { ($1.total.requests, $0.name) < ($0.total.requests, $1.name) }
    }
    /// A report can leave out a limit. The last word on that one stays until it resets.
    mutating func set(_ new: [PlanUse]) {
        guard !new.isEmpty else { return }
        plan = (new + plan.filter { old in old.resets > Date() && !new.contains { $0.name == old.name } }).sorted { $0.name < $1.name }
        time = Date()
    }
    /// After a day without a report the numbers say nothing any more.
    var recentPlan: [PlanUse] { Date().timeIntervalSince(time) < 86400 ? plan : [] }
    func total(today: Bool) -> Total {
        days.filter { $0.key >= Self.daysAgo(today ? 0 : 6) }.values.reduce(into: Total()) { Self.add($1, to: &$0) }
    }
}

struct UsageMeter: View {
    let provider: Provider

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { context in
            VStack(alignment: .leading, spacing: 11) {
                let usage = Usage.now, plan = provider.reportsPlan ? usage.recentPlan : []
                ForEach(plan, id: \.name) { bar($0, now: context.date) }
                if !plan.isEmpty {
                    Text("Your whole Claude plan, not only \(Settings.assistantName). As of \(when(usage.time)).")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
                }
                if plan.isEmpty, provider.reportsPlan {
                    Text("With a Claude plan, its limits show up here after the next answer.").font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
                }
                line("Asked today", usage.total(today: true))
                line("Last 7 days", usage.total(today: false))
                let ais = usage.byAI
                if ais.count > 1 { ForEach(ais, id: \.name) { line($0.name, $0.total, isShort: true).padding(.leading, 12).foregroundStyle(.white.opacity(0.75)) } }
                if usage.total(today: false).cost != nil {
                    Text("Costs are estimates, for AIs that charge by use. Your bill counts.").font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func bar(_ use: PlanUse, now: Date) -> some View {
        let isOver = use.resets < now, share = isOver ? 0 : use.share
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(use.name)
                Spacer()
                Text(isOver ? "started afresh" : "resets \(when(use.resets))").font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                Text("\(Int((share * 100).rounded()))%").monospacedDigit().foregroundStyle(share > 0.85 ? warning : accent)
            }
            Capsule().fill(.white.opacity(0.09)).frame(height: 4)
                .overlay(alignment: .leading) {
                    GeometryReader { space in Capsule().fill(share > 0.85 ? warning : accent).frame(width: space.size.width * share) }
                }
        }
        .accessibilityElement(children: .combine)
    }

    private func line(_ title: String, _ total: Usage.Total, isShort: Bool = false) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text("\(total.requests)\(isShort ? "" : total.requests == 1 ? " request" : " requests") · \(total.tokens.formatted(.number.notation(.compactName))) tokens" + (total.cost.map { " · " + ($0 > 0 && $0 < 0.01 ? "under $0.01" : String(format: "$%.2f", $0)) } ?? "")).monospacedDigit().foregroundStyle(.white.opacity(0.7)).lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    private func when(_ date: Date) -> String {
        date.formatted(Calendar.current.isDateInToday(date) ? .dateTime.hour().minute() : .dateTime.weekday().hour().minute())
    }
}

/// Opens the app when the user logs in. macOS keeps this setting, and the user can also change it there.
struct LoginSwitch: View {
    @State private var isOn = SMAppService.mainApp.status == .enabled
    @State private var problem = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Start at login").accessibilityHidden(true)
                Spacer()
                Toggle("Start at login", isOn: Binding(get: { isOn }, set: turn)).labelsHidden()
            }
            if !problem.isEmpty {
                Text(problem).font(.system(size: 11)).foregroundStyle(warning).fixedSize(horizontal: false, vertical: true)
                Chip(title: "Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            isOn = SMAppService.mainApp.status == .enabled
            if isOn { problem = "" }
        }
    }

    private func turn(_ wanted: Bool) {
        problem = ""
        do { if wanted { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { problem = "macOS didn't allow it: \(error.localizedDescription)" }
        let status = SMAppService.mainApp.status
        if wanted, status == .requiresApproval { problem = "macOS wants you to switch it on yourself." }
        isOn = status == .enabled
    }
}
