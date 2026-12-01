import LampBoardCore
import SwiftUI

/// What wakes a role, as lampd runs it (E-W21, D404): whether it starts by itself, its clock's
/// next and last ring, its caps of the day, its last wake. Every line is the machine's own.
struct HubRoleWakes: View {
    let page: CrewRolePage

    var body: some View {
        let clock = page.clock
        CrewBox {
            CrewBoxHead(title: "Wakes") { EmptyView() }
            if let why = page.startsBy {
                CrewRow(title: "Does not start by itself", small: why) { EmptyView() }.accessibilityIdentifier("hub.role.wakes.startsBy")
            }
            CrewRow(title: "Clock", small: Self.clockLine(clock), first: page.startsBy == nil) { EmptyView() }
                .accessibilityIdentifier("hub.role.wakes.clock")
            if let clock, clock.setting.dailyRuns != nil || clock.setting.dailyCents != nil {
                CrewRow(title: "Today, UTC", small: Self.today(clock), first: false) { EmptyView() }.accessibilityIdentifier("hub.role.wakes.today")
            }
            CrewRow(title: "Last woken", small: page.lastWakeAt.map { "\(CrewWords.Clock().hm($0)), \(page.lastWakeWhy ?? "")" } ?? "Never", first: false) { EmptyView() }
                .accessibilityIdentifier("hub.role.wakes.last")
        }
        .padding(.top, 10)
    }

    static func clockLine(_ clock: CrewClock?) -> String {
        guard let clock, let every = clock.setting.every else { return clock?.quiet ?? "None: it is woken by its work, a comment or an answer" }
        var parts = [CrewClock.every(every).capitalizedFirst]
        if clock.setting.onlyWithWork { parts.append("only with work of its own") }
        if let next = clock.next { parts.append("next \(CrewWords.Clock().next(next, now: HubClock.now()))") }
        if let last = clock.last { parts.append("last \(CrewWords.Clock().hm(last))") }
        var line = parts.joined(separator: " · ")
        if let quiet = clock.quiet { line += ". " + quiet }
        return line
    }

    static func today(_ clock: CrewClock) -> String {
        var parts: [String] = []
        if let runs = clock.setting.dailyRuns { parts.append("\(clock.runsToday) of \(runs) runs") }
        if let cents = clock.setting.dailyCents { parts.append("\(clock.centsToday) of \(cents) cents") }
        var line = parts.joined(separator: ", ")
        if let until = clock.cappedUntil, until < .distantFuture { line += ": nothing starts it before \(CrewWords.Clock().next(until, now: HubClock.now()))" }
        return line
    }
}

/// A role's clock and caps, set by the person and kept by lampd, never in the team's folder:
/// no role gives itself more (T-R28). Each knob is one lampd acts on.
struct HubRoleClockEditor: View {
    @ObservedObject var crew: HubCrew
    let context: HubRoleContext
    @State private var every = ""
    @State private var onlyWithWork = false
    @State private var onDemand = true
    @State private var runs = ""
    @State private var cents = ""
    @State private var loaded: String?
    @State private var problem: String?
    @State private var saving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("WAKES").tracking(0.66).css(11, .semibold).foregroundStyle(CrewInk.faint).padding(.top, 22).padding(.bottom, 6)
            Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    CrewLabelled(label: "Clock, minutes (empty: none)") { CrewField(label: "every", text: $every, width: 120, wrong: minutes(every) == .wrong) }
                    CrewLabelled(label: "Runs a day, UTC (empty: no cap)") { CrewField(label: "runs", text: $runs, width: 120, wrong: minutes(runs) == .wrong) }
                    CrewLabelled(label: "Cents a day, UTC (empty: no cap)") { CrewField(label: "cents", text: $cents, width: 120, wrong: minutes(cents) == .wrong) }
                }
            }
            .frame(maxWidth: 640)
            CrewBox {
                CrewRow(title: "Only when it has work of its own", small: "Otherwise its clock is skipped, and the skip is written") {
                    CrewSwitch(label: "Only when it has work of its own", on: onlyWithWork) { onlyWithWork.toggle() }
                }
                CrewRow(title: "Woken by anything else", small: "Work given to it, a comment, an answer, Run now", first: false) {
                    CrewSwitch(label: "Woken by anything else", on: onDemand) { onDemand.toggle() }
                }
            }
            .frame(maxWidth: 640).padding(.top, 10)
            if let problem { Text(problem).crewWords(12.5).foregroundStyle(CrewInk.redInk).padding(.top, 8).accessibilityIdentifier("hub.role.clock.problem") }
            HStack(spacing: 6) {
                Button("Save wakes") { save() }.crew(.primary, .acts).disabled(saving || !context.canAct || setting == nil || setting?.text == loaded)
                    .accessibilityIdentifier("hub.role.clock.save")
                if let page = context.page { Text(HubRoleWakes.clockLine(page.clock)).crewWords(12).foregroundStyle(HubPalette.muted) }
            }
            .padding(.top, 10)
        }
        .task(id: context.page?.clock) { fill(context.page?.clock) }
    }

    private enum Number: Equatable { case none, some(Int), wrong }
    private func minutes(_ text: String) -> Number {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return .none }
        guard let n = Int(t), n >= 0 else { return .wrong }
        return .some(n)
    }

    private var setting: CrewClock.Setting? {
        func value(_ n: Number) -> Int?? { switch n { case .none: return .some(nil); case .some(let v): return .some(v); case .wrong: return nil } }
        guard let e = value(minutes(every)), let r = value(minutes(runs)), let c = value(minutes(cents)) else { return nil }
        let one = CrewClock.Setting(every: e, onlyWithWork: onlyWithWork, onDemand: onDemand, dailyRuns: r, dailyCents: c)
        return one.problem == nil ? one : nil
    }

    private func fill(_ clock: CrewClock?) {
        let s = clock?.setting ?? CrewClock.Setting()
        every = s.every.map(String.init) ?? ""
        onlyWithWork = s.onlyWithWork
        onDemand = s.onDemand
        runs = s.dailyRuns.map(String.init) ?? ""
        cents = s.dailyCents.map(String.init) ?? ""
        loaded = s.text
    }

    private func save() {
        guard let host = context.host, let setting else { problem = "A clock is 1 minute to a week; caps are whole numbers."; return }
        saving = true
        problem = nil
        Task {
            defer { saving = false }
            let answer = await crew.act(.init(.clock, project: context.ref.name, role: context.slug, text: setting.text), host: host, said: "Saved")
            if answer?.ok == true { loaded = setting.text; await crew.reload(role: context.slug, project: context.ref.name, host: host) } else { problem = answer?.words; crew.refused = nil }
        }
    }
}
