import AppKit
import Combine
import Foundation
import LampBoardCore
import SwiftUI

/// The machine «test» as the team pages ask it (fake home only): it answers what the
/// tests said it knows, and keeps what it was asked for them to read. It runs nothing.
@MainActor
final class HubCrewTestMachine {
    static let shared = HubCrewTestMachine()
    let answers = PassthroughSubject<CrewAnswer, Never>()
    let spendAnswers = PassthroughSubject<SpendAnswer, Never>()
    var isOnline = true
    /// Whether the tests gave it caps: else the usage page has no machine.
    var keepsCaps: Bool { caps != nil }
    var caps: SpendCaps?
    var usage: SpendUsage?
    var split: [CostReport.Row] = []
    var accounts: [SpendAccount] = []
    var gaps: CostQuality?
    private(set) var spent: [SpendAsk] = []
    var refuses: String?
    var team: CrewTeam?
    var pages: [String: CrewRolePage] = [:]
    var log: RunLogPage?
    /// Other tries' logs, and the whole of one, served as lampd pages them.
    var logs: [RunLogPage] = []
    var files: [String: String] = [:]
    var history: [CrewRevision] = []
    var test: EnvironmentTest?
    /// Asked and not answered: a page that waits.
    var silent: Set<String> = []
    private(set) var asked: [CrewAsk] = []

    /// A log's ask as the report says it: what it shows, which try, before what.
    func logWords(_ q: RunLogQuery?) -> String {
        guard let q else { return "" }
        return " \(q.run) show=\((q.show ?? .all).rawValue)" + (q.attempt.map { " try=\($0)" } ?? "") + (q.before.map { " before=\($0)" } ?? "") + (q.from.map { " from=\($0)" } ?? "")
    }

    /// The item and team lines taken, whole, as they would go down `lampd mac-link`.
    private(set) var sent: [String] = []

    func take(_ line: MacToNode) -> Bool {
        guard AppConfig.isUsingHomeOverride, isOnline else { return false }
        if let ask = line.spend { return take(ask) }
        if line.item != nil || line.team != nil {
            if let text = MacNodeLink.encode(line) { sent.append(text) }
            return true
        }
        guard let ask = line.crew else { return false }
        asked.append(ask)
        guard !silent.contains(ask.verb.rawValue) else { return true }
        var answer = CrewAnswer(id: ask.id, ok: true)
        switch ask.verb {
        case .team: answer.team = team; answer.ok = team != nil
        case .role: answer.role = pages[ask.role ?? ""]; answer.ok = answer.role != nil
        case .log:
            // Paged, filtered and per try as lampd does it, so the tab's controls show what they do.
            answer.log = ask.log.flatMap { CrewLogServe.page(logs + (log.map { [$0] } ?? []), $0) } ?? log
            answer.ok = answer.log != nil
        case .files: answer.files = files.keys.sorted { ($0 == RoleBundle.entry ? "" : $0) < ($1 == RoleBundle.entry ? "" : $1) }.map { RoleBundle.File(path: $0, size: files[$0]?.count ?? 0, binary: $0.hasSuffix(".png")) }
        case .file: answer.text = files[ask.path ?? ""]; answer.token = "t"; answer.ok = answer.text != nil
        case .history: answer.history = history
        case .test, .draftTest: answer.test = test; answer.ok = test != nil
        default: break
        }
        if !ask.verb.isRead, let refuses { answer.ok = false; answer.words = refuses }
        if !answer.ok, answer.words == nil { answer.words = "nothing is known of it" }
        DispatchQueue.main.async { MainActor.assumeIsolated { self.answers.send(answer) } }
        return true
    }

    private func take(_ ask: SpendAsk) -> Bool {
        spent.append(ask)
        guard !silent.contains(ask.verb.rawValue) else { return true }
        var answer = SpendAnswer(id: ask.id, ok: true)
        switch ask.verb {
        case .caps: answer.caps = caps; answer.ok = caps != nil
        case .usage: answer.usage = usage; answer.ok = usage != nil
        case .split: answer.split = split
        case .accounts: answer.accounts = accounts
        case .gaps: answer.gaps = gaps ?? CostQuality(events: [], runs: [], moreEvents: false, moreRuns: false)
        case .set, .raise, .keep, .fee, .countAgain, .lampmaster: if let refuses { answer.ok = false; answer.words = refuses }
        }
        DispatchQueue.main.async { MainActor.assumeIsolated { self.spendAnswers.send(answer) } }
        return true
    }

    // MARK: - The tests' hands

    static func decode<T: Decodable>(_ type: T.Type, _ object: Any?) -> T? {
        guard let object, let data = try? JSONSerialization.data(withJSONObject: object) else { return nil }
        return try? V1Codec.decoder().decode(type, from: data)
    }

    /// `{"crew": {"team", "pages", "log", "files", "history", "test", "offline", "refuse", "silent"}}`,
    /// `{"rolePage": {"root", "host", "id", "tab", "open": […], "summary", "revision"}}`.
    static func apply(_ wish: [String: Any], teams: HubTeams, ref: ([String: Any]) -> HubProjectRef?, window: NSWindow?) {
        let machine = shared
        if let at = wish["clock"] as? String { HubClock.set(ISO8601DateFormatter().date(from: at)) }
        // The window drawn by itself, where nobody may photograph the screen (over ssh).
        if let o = wish["picture"] as? [String: Any], let path = o["path"] as? String, let view = window?.contentView?.superview ?? window?.contentView {
            if let w = o["width"] as? Double, let h = o["height"] as? Double { window?.setContentSize(NSSize(width: w, height: h)); window?.layoutIfNeeded() }
            view.display()
            if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
        }
        if let o = wish["crew"] as? [String: Any] {
            if let team = decode(CrewTeam.self, o["team"]) { machine.team = team }
            if let pages = decode([CrewRolePage].self, o["pages"]) { machine.pages = Dictionary(pages.map { ($0.role.slug, $0) }, uniquingKeysWith: { _, b in b }) }
            if o["log"] is NSNull { machine.log = nil } else if let log = decode(RunLogPage.self, o["log"]) { machine.log = log }
            if let logs = decode([RunLogPage].self, o["logs"]) { machine.logs = logs }
            if let files = o["files"] as? [String: String] { machine.files = files }
            if let history = decode([CrewRevision].self, o["history"]) { machine.history = history }
            if let test = decode(EnvironmentTest.self, o["test"]) { machine.test = test }
            if let offline = o["offline"] as? Bool { machine.isOnline = !offline }
            if let refuse = o["refuse"] as? String { machine.refuses = refuse.isEmpty ? nil : refuse }
            if let silent = o["silent"] as? [String] { machine.silent = Set(silent) }
        }
        if let o = wish["spend"] as? [String: Any] {
            if let caps = decode(SpendCaps.self, o["caps"]) { machine.caps = caps }
            if let usage = decode(SpendUsage.self, o["usage"]) { machine.usage = usage }
            if let split = decode([CostReport.Row].self, o["split"]) { machine.split = split }
            if let accounts = decode([SpendAccount].self, o["accounts"]) { machine.accounts = accounts }
            if let gaps = decode(CostQuality.self, o["gaps"]) { machine.gaps = gaps }
            if let spend = teams.spend { Task { await spend.reloadCaps() } }
        }
        if let o = wish["usagePage"] as? [String: Any], let spend = teams.spend {
            teams.page = .usage
            if let tab = (o["tab"] as? String).flatMap(SpendPage.Tab.init(rawValue:)) { spend.wish.tab = tab }
            if let by = (o["by"] as? String).flatMap(CostGrouping.init(rawValue:)) { spend.wish.by = by }
            if let period = (o["period"] as? String).flatMap(SpendPage.Period.init(rawValue:)) { spend.wish.period = period }
            spend.editing = o["editing"] as? String
            spend.adding = o["adding"] as? Bool ?? false
            spend.fee = o["fee"] as? String
            spend.table = o["table"] as? Bool ?? false
            spend.day = o["day"] as? String
            if let raise = o["raise"] as? [String: String] { spend.raise = raise }
            if let open = o["open"] as? Int {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    MainActor.assumeIsolated {
                        guard let usage = spend.total else { return }
                        let lines = SpendPage.lines(usage, by: spend.wish.by)
                        if lines.indices.contains(open) { Task { await spend.open(lines[open]) } }
                    }
                }
            }
        }
        if let o = wish["teamPicture"] as? [String: Any], let r = ref(o), let found = teams.team(r) {
            HubCrewPicture.save(found.live, crew: teams.crew?.teams[HubCrew.Key(host: found.host ?? "", project: r.name, role: nil)], you: "", name: r.name)
        }
        if let o = wish["capAct"] as? [String: Any], let spend = teams.spend, let verb = (o["verb"] as? String).flatMap(SpendAsk.Verb.init(rawValue:)) {
            Task { await spend.act(.init(verb, cap: o["cap"] as? [String: String], incident: o["incident"] as? String, amount: o["amount"] as? String), host: "test") }
        }
        if let o = wish["rolePage"] as? [String: Any], let r = ref(o), let id = o["id"] as? String {
            teams.page = .role(r, id)
            let open = o["open"] as? [String] ?? []
            // After the page has begun: it starts with nothing of the last one's.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                MainActor.assumeIsolated {
                    let look = teams.look
                    if let tab = (o["tab"] as? String).flatMap(CrewPage.Tab.init(rawValue:)) { look.tab = tab }
                    look.asksPause = open.contains("pause")
                    look.asksRetire = open.contains("retire")
                    look.giving = open.contains("give")
                    look.whyOpen = open.contains("why")
                    look.asksChanges = open.contains("changes")
                    look.summary = o["summary"] as? String
                    look.revision = o["revision"] as? Int
                }
            }
        }
        if let o = wish["roleAct"] as? [String: Any], let r = ref(o), let role = o["role"] as? String, let verb = (o["verb"] as? String).flatMap(CrewAsk.Verb.init(rawValue:)),
           let crew = teams.crew, let host = teams.team(r)?.host {
            Task { await crew.act(.init(verb, project: r.name, role: role, task: o["task"] as? String, run: o["run"] as? String, wake: o["wake"] as? String,
                                        text: o["text"] as? String, on: o["on"] as? Bool, minutes: o["minutes"] as? Int), host: host) }
        }
    }

    /// What the team pages show and asked.
    static func report(_ teams: HubTeams) -> [String: Any] {
        var out: [String: Any] = ["sent": Array(shared.sent.suffix(20)), "asked": shared.asked.suffix(40).map { "\($0.verb.rawValue) \($0.project)" + ($0.role.map { "/" + $0 } ?? "") + ($0.task.map { " " + $0 } ?? "") + (shared.logWords($0.log)) }]
        if let spend = teams.spend {
            out["usage"] = ["tab": spend.wish.tab.rawValue, "link": SpendPage.link(spend.cards.map(\.card)).text,
                            "cards": SpendPage.ordered(spend.cards.map(\.card)).map { card -> String in
                                let c = SpendPage.card(card, now: HubClock.now())
                                return "\(c.name) | \(c.tag) | \(c.spent) \(c.of)"
                            },
                            "lines": spend.total.map { SpendPage.lines($0, by: spend.wish.by).map { "\($0.name) | \($0.tokens)" } } ?? [],
                            "gaps": spend.gapCount, "refused": spend.refused ?? NSNull(), "toast": spend.toast?.text ?? NSNull(),
                            "asked": shared.spent.suffix(20).map(\.verb.rawValue)] as [String: Any]
        }
        guard let crew = teams.crew else { return out }
        out["refused"] = crew.refused ?? NSNull()
        out["toast"] = crew.toast?.text ?? NSNull()
        out["tab"] = teams.look.tab.rawValue
        guard case .role(let ref, let id)? = teams.page, let (host, live) = teams.team(ref) else { return out }
        let key = HubCrew.Key(host: host ?? "", project: ref.name, role: id)
        out["problem"] = crew.problems[key] ?? NSNull()
        if let page = crew.pages[key], let role = live.roles.first(where: { $0.slug == id }) {
            let state = CrewWords.state(page.role, agent: role.agentLabel, machine: host ?? "this Mac")
            out["state"] = ["lamp": state.lamp.rawValue, "text": state.text]
            out["holds"] = CrewWords.holds(page.role).map(\.text)
            if let run = page.role.run { out["card"] = CrewPage.card(run, now: page.at, machine: host ?? "", reachable: crew.reaches(host ?? "")).lines }
            out["line"] = page.line.map { "\($0.title) | \($0.why)" }
            out["messages"] = page.messages.map { "\($0.by): \($0.text)" }
            out["runs"] = CrewPage.past(page).map { "\($0.title) | \($0.tag)" }
            out["why"] = page.skips.map(\.why)
            // What wakes it, as the page draws it (E-W21, D404).
            out["wakes"] = ["clock": HubRoleWakes.clockLine(page.clock), "today": page.clock.map(HubRoleWakes.today) ?? "", "startsBy": page.startsBy ?? ""]
        }
        if let team = crew.teams[HubCrew.Key(host: host ?? "", project: ref.name, role: nil)] {
            out["rolesRun"] = team.rolesRun.map { HubRolesRun.words(on: $0, engineOn: team.engineOn ?? false) } ?? NSNull()
        }
        return out
    }
}

/// «Save as picture»: the team's chart, as it is, on its own.
@MainActor
enum HubCrewPicture {
    static func image(_ live: TeamLive, crew: CrewTeam?, you: String) -> Data? {
        let renderer = ImageRenderer(content: Chart(you: you, nodes: CrewChart.nodes(live, crew: crew), name: live.name).frame(width: 760))
        renderer.scale = 2
        guard let image = renderer.cgImage else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    static func save(_ live: TeamLive, crew: CrewTeam?, you: String, name: String) {
        guard let data = image(live, crew: crew, you: you) else { return Alerts.tell(title: "The picture was not made", message: "The team could not be drawn.") }
        if AppConfig.isUsingHomeOverride {
            try? data.write(to: AppConfig.homeDirectory.appendingPathComponent(".lampboard/test-team.png"))
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(name)-team.png"
        panel.allowedContentTypes = [.png]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try data.write(to: url, options: .atomic) } catch { Alerts.tell(title: "The picture was not saved", message: error.localizedDescription) }
    }

    private struct Chart: View {
        let you: String
        let nodes: [CrewChart.Node]
        let name: String
        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                Text(name).css(20, .bold).padding(.bottom, 8)
                CrewNodeFrame(level: 0, fill: HubPalette.accentSoft, stroke: CrewInk.accentLine) { CrewLamp(lamp: .waiting).padding(.top, 3) } content: {
                    Text("You").css(13, .semibold)
                    Text(you).css(12).foregroundStyle(HubPalette.muted)
                }
                ForEach(nodes) { node in
                    CrewNodeFrame(level: node.level, frame: node.frame == .working ? .plain : node.frame) { CrewLamp(lamp: node.lamp).padding(.top, 3) } content: {
                        Text(node.name + "  " + node.badge).css(13, .semibold)
                        Text(node.text).crewWords(12).foregroundStyle(CrewInk.tone(node.tone))
                        Text(node.how).crewWords(11.5).foregroundStyle(CrewInk.faint)
                        if let cost = node.cost { Text(cost).crewWords(11.5, .medium).foregroundStyle(CrewInk.heat(node.heat)) }
                    }
                }
            }
            .padding(24).background(HubPalette.window).foregroundStyle(HubPalette.ink)
        }
    }
}
