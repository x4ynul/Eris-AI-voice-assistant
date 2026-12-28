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
    struct Total: Codable, Equatable { var requests = 0, tokens = 0 }
    var days: [String: Total] = [:]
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

    mutating func add(requests: Int = 0, tokens: Int = 0) {
        days[Self.day(Date()), default: Total()].requests += requests
        days[Self.day(Date()), default: Total()].tokens += tokens
        days = days.filter { $0.key >= Self.daysAgo(6) } // a week is all that is shown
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
        days.filter { $0.key >= Self.daysAgo(today ? 0 : 6) }.values.reduce(into: Total()) { $0.requests += $1.requests; $0.tokens += $1.tokens }
    }
}

struct UsageMeter: View {
    let provider: Provider

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { context in
            VStack(alignment: .leading, spacing: 11) {
                let usage = Usage.now, plan = provider == .claude ? usage.recentPlan : []
                ForEach(plan, id: \.name) { bar($0, now: context.date) }
                if !plan.isEmpty {
                    Text("Your whole Claude plan, not only \(Settings.assistantName). As of \(when(usage.time)).")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
                }
                if plan.isEmpty, provider == .claude {
                    Text("With a Claude plan, its limits show up here after the next answer.").font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
                }
                line("Asked today", usage.total(today: true))
                line("Last 7 days", usage.total(today: false))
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

    private func line(_ title: String, _ total: Usage.Total) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text("\(total.requests) request\(total.requests == 1 ? "" : "s") · \(total.tokens.formatted(.number.notation(.compactName))) tokens").monospacedDigit().foregroundStyle(.white.opacity(0.7))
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
