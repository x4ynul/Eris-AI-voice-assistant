import SwiftUI

/// The quiet line in the command centre: what Eris wanted to say, but not now.
struct HeldChip: View {
    enum Choice { case seen, notNow, stop }
    let held: [Moments.Remark]
    let choose: (Moments.Remark, Choice) -> Void
    @State private var isOpen = false

    var body: some View {
        Chip(title: held.count == 1 ? "1 thing waits" : "\(held.count) things wait", symbol: "bell") { isOpen = true }
            .help("What I wanted to tell you, but not aloud now")
            .popover(isPresented: $isOpen, arrowEdge: .bottom) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(held) { one in
                            VStack(alignment: .leading, spacing: 7) {
                                Text(one.text).font(.system(size: 12.5)).textSelection(.enabled)
                                Text(Moments.why(one.kind)).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                                HStack(spacing: 6) {
                                    Chip(title: "Seen") { choose(one, .seen) }
                                    if one.kind.canStop {
                                        Chip(title: "Not today") { choose(one, .notNow) }
                                        Chip(title: "Switch this off") { choose(one, .stop) }
                                    }
                                }
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(16).frame(width: 320, alignment: .leading)
                }
                .frame(maxHeight: 360)
            }
    }
}

/// In the settings: how much Eris may say by itself, and when.
struct MomentsSettings: View {
    @AppStorage("proactive") private var level = Moments.Level.off
    @AppStorage("quietFrom") private var from = ""
    @AppStorage("quietTo") private var to = ""
    @AppStorage("readCalendar") private var readsCalendar = false
    @AppStorage("briefMorning") private var briefs = false
    @AppStorage("briefMail") private var countsMail = false
    @AppStorage("readMail") private var readsMail = false
    @State private var isBefore = !Moments.isMuted(.meeting)
    @State private var suggests = !Moments.isMuted(.routine)
    private var hasQuiet: Bool { !from.isEmpty || !to.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Speak up by itself").accessibilityHidden(true)
            Segments(title: "Speak up by itself", options: [("Off", .off), ("Important", .important), ("More", .more)], selection: $level)
        }
        .id("Speak up by itself")
        switch level {
        case .off: note("By itself, \(Settings.assistantName) only tells you about timers, reminders and schedules that you set.")
        case .important: note("At most one thing in half an hour, and never aloud in a call, in quiet hours, in silent mode, in a private session or while the screen is locked.")
        case .more: note("Also suggestions. At most one thing in half an hour, and never aloud in a call, in quiet hours, in silent mode, in a private session or while the screen is locked.")
        }
        if level != .off {
            row("Before an event") { Toggle("Before an event", isOn: $isBefore).onChange(of: isBefore) { Moments.set(.meeting, isOn: $1) } }
            if isBefore { note(readsCalendar ? "Ten minutes before, with its place. Aloud it doesn't name the event." : "For this, switch on “Read my calendar” under AI.") }
            if level == .more {
                row("Suggest routines") { Toggle("Suggest routines", isOn: $suggests).onChange(of: suggests) { Moments.set(.routine, isOn: $1) } }
                if suggests { note("When you start the same skill at about the same time on three days.") }
            }
            row("Briefing in the morning") { Toggle("Briefing in the morning", isOn: $briefs) }
            if briefs { note("Once, when you first use Eris in a day. Aloud it only says how much there is.") }
        }
        if readsMail {
            row("Count email in a briefing") { Toggle("Count email in a briefing", isOn: $countsMail) }
            note("Only how many are unread. Say “brief me” for a briefing at any time.")
        } else { note("Say “brief me” for your events, what is due and what was left open.") }
        row("Quiet hours") { Toggle("Quiet hours", isOn: Binding { hasQuiet } set: { (from, to) = $0 ? ("22:00", "07:00") : ("", "") }) }
        if hasQuiet {
            row("From, to") {
                HStack(spacing: 6) {
                    SoftField("Quiet hours begin", "22:00", $from, alignment: .trailing).frame(width: 62)
                    SoftField("Quiet hours end", "07:00", $to, alignment: .trailing).frame(width: 62)
                }
            }
            if Moments.minutes(from) == nil || Moments.minutes(to) == nil { note("Write the times like 22:00 and 07:00. Until then there are no quiet hours.", color: warning) }
            else { note("Then Eris doesn't speak by itself. Timers still ring, and what can't wait comes as a line on the screen. It can't see the Focus of your Mac.") }
        }
    }

    private func row(_ title: String, @ViewBuilder control: () -> some View) -> some View {
        HStack {
            Text(title).lineLimit(1).accessibilityHidden(true)
            Spacer(minLength: 8)
            control().labelsHidden().fixedSize()
        }
        .id(title)
    }
    private func note(_ text: String, color: Color = .white.opacity(0.6)) -> some View { Text(text).font(.system(size: 11)).foregroundStyle(color).fixedSize(horizontal: false, vertical: true) }
}
