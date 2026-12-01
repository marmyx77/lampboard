import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// A-A06: old cards move, never vanish. Paperclip's attention.ts `escalateStaleAudience` with roles:
/// nobody's for a week goes up, a required one unanswered for a month goes up; up is the director, else the person.
enum AttentionEscalationSuite {

    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static let day: TimeInterval = 86_400

    static func item(_ id: String, _ kind: ItemKind = .question, options: [ItemOption] = []) -> RegistroEvent {
        RegistroEvent(at: t0, .created(RegistroItem(id: id, kind: kind, title: id, owner: ItemOwner(project: "shop"), account: "a", author: "agent",
                                                    source: ItemSource(text: id, via: "t"), createdAt: t0, options: options)))
    }
    static func teams(director: String?) -> TeamsConfig {
        TeamsConfig(projects: ["shop": TeamsConfig.Team(mode: director == nil ? .flat : .org, director: director, roles: ["director", "qa"])])
    }
    static func given(_ events: [RegistroEvent], director: String? = "director", live: [String] = ["director", "qa"], at days: Double) -> [String: String] {
        let moves = AttentionEscalation.moves(RegistroState(events: events), teams: teams(director: director), live: { _ in live }, now: t0.addingTimeInterval(days * day))
        let state = RegistroState(events: events + moves)
        return Dictionary(uniqueKeysWithValues: state.all.compactMap { entry in entry.givenTo.map { (entry.item.id, $0) } })
    }

    static let suite = TestSuite("lampd: old cards move up", [
        // theirs: server/src/__tests__/attention-current-cards.test.ts › attention current cards (PAP-749 task 2a) › moves an Unassigned card with no owner for 7 days to Company
        // theirs: server/src/__tests__/attention-current-cards.test.ts › attention stale and change rules (PAP-749 task 2a) › escalates an old Unassigned card to Company and an old required card to the owner or Company
        TestCase("given to a role that is gone: after 7 days the director's, with no director the person's; a role that stands keeps an ordinary one") { t in
            let events = [item("a"), RegistroEvent(at: t0, .given(item: "a", to: "shop/gone"))]
            t.expectEqual(given(events, at: 6.9)["a"], "shop/gone", "a week is not over")
            t.expectEqual(given(events, at: 7)["a"], "shop/director")
            t.expectEqual(given(events, director: nil, at: 7)["a"], "you")
            let kept = [item("b"), RegistroEvent(at: t0, .given(item: "b", to: "shop/qa"))]
            t.expectEqual(given(kept, at: 90)["b"], "shop/qa", "not required, and its role stands: it stays")
        },
        // theirs: server/src/__tests__/attention-current-cards.test.ts › attention current cards (PAP-749 task 2a) › labels 30-day-old cards stale and escalates a stale approval without withdrawing it
        // theirs: server/src/services/attention-audience.test.ts › resolveAttentionAudience — project and budget owners (PAP-749 task 1d) › escalates a required card waiting 30 days to its project owner, then the default owner
        TestCase("a required one a role holds, unanswered a month, goes up; the director's own goes to the person; the gate stays closed and the page says why") { t in
            let ask = [item("c", options: [ItemOption(id: "y", label: "Yes")]), RegistroEvent(at: t0, .given(item: "c", to: "shop/qa"))]
            t.expectEqual(given(ask, at: 29)["c"], "shop/qa")
            t.expectEqual(given(ask, at: 30)["c"], "shop/director")
            let own = [item("d", .onlyYou), RegistroEvent(at: t0, .given(item: "d", to: "shop/director"))]
            t.expectEqual(given(own, at: 30)["d"], "you")
            let moves = AttentionEscalation.moves(RegistroState(events: own), teams: teams(director: "director"), live: { _ in ["director", "qa"] }, now: t0.addingTimeInterval(30 * day))
            let state = RegistroState(events: own + moves)
            t.expect(state["d"]?.isOpen == true, "moved, not closed")
            let row = RegistroInboxJSON.payload(RegistroInbox(state: state, context: .init(now: t0.addingTimeInterval(30 * day), heartbeat: t0.addingTimeInterval(30 * day)))).rows.first { $0.id == "d" }
            t.expectEqual(row.flatMap(InboxClose.why), "Unanswered for 30 days by director, so it came to you.")
            t.expectEqual(AttentionEscalation.moves(state, teams: teams(director: "director"), live: { _ in ["director", "qa"] }, now: t0.addingTimeInterval(31 * day)).count, 0, "said once")
        },
        TestCase("the round writes them, with the real store") { t in
            let home = NSTemporaryDirectory() + "escalate-\(UUID().uuidString)"
            defer { try? FileManager.default.removeItem(atPath: home) }
            let paths = LampDPaths(home: home, stateDirectory: home + "/state", configDirectory: home + "/config", runtimeDirectory: home + "/run")
            try? FileManager.default.createDirectory(atPath: paths.stateDirectory, withIntermediateDirectories: true)
            try? RegistroStore(paths: paths).append([item("e"), RegistroEvent(at: t0, .given(item: "e", to: "shop/gone"))])
            let written = AttentionEscalation.round(paths: paths, now: t0.addingTimeInterval(8 * day))
            t.expectEqual(written.count, 2)
            t.expectEqual(RegistroStore(paths: paths).state()["e"]?.givenTo, "you", "no team here: the person")
        },
    ])
}
