import LampBoardCore
import Foundation
import TestKit

/// The team's writes and the brake: the director as the filter (Q8, Q8b) and
/// the guard of the steps only the person can take (P10, in the domain).
enum RegistroTeamSuite {

    typealias R = RegistroSuite

    static func roleItem(_ id: String, _ kind: ItemKind, role: String, act: FrozenAct? = nil,
                         deadline: Date? = nil, gesture: Bool = false) -> RegistroItem {
        R.item(id, kind, project: "tr", role: role, deadline: deadline, act: act, author: role, gesture: gesture)
    }

    static let away = OnlyYouGuard.Situation(stopped: false, away: true)
    static let here = OnlyYouGuard.Situation(stopped: false, away: false)

    static func denied(_ v: OnlyYouGuard.Verdict) -> OnlyYouGuard.Category? {
        if case .deny(let c, _) = v { return c }
        return nil
    }

    static let suite = TestSuite("RegistroTeam", [

        TestCase("Q8: in Org chart a role's «only you» goes to the director as blocked; in Flat it reaches the person") { t in
            let ask = roleItem("pay", .onlyYou, role: "outreach")
            guard case .toDirector(let blocked) = RegistroRouting.admit(ask, mode: .org, director: "director") else {
                return t.fail("an org chart role wrote to the person")
            }
            t.expectEqual(blocked.kind, .blocked)
            t.expectEqual(blocked.waiting, .approval)
            t.expectEqual(RegistroRouting.admit(ask, mode: .flat, director: nil), .accepted(ask))
            let own = R.item("own", .onlyYou, project: "tr", role: "director", author: "director")
            t.expectEqual(RegistroRouting.admit(own, mode: .org, director: "director"), .accepted(own))
            let done = roleItem("shipped", .delivered, role: "outreach")
            t.expectEqual(RegistroRouting.admit(done, mode: .org, director: "director"), .accepted(done))
        },

        TestCase("Q8: a blocked item never reaches the Inbox while the director can deal with it") { t in
            guard case .toDirector(let blocked) = RegistroRouting.admit(roleItem("q", .question, role: "live"), mode: .org, director: "director") else {
                return t.fail("not routed")
            }
            let box = R.inbox([R.ev(0, .created(blocked))], now: 300)
            t.expect(box.rows.isEmpty, "box.rows.isEmpty")
        },

        TestCase("Q8b: a step only the person can take waits the director's window, then arrives with its note") { t in
            let push = FrozenAct(parts: [ActPart(type: .message, summary: "Reply to the press office")])
            guard case .toDirector(let blocked) = RegistroRouting.admit(roleItem("press", .question, role: "outreach", act: push),
                                                                         mode: .org, director: "director") else { return t.fail("not routed") }
            t.expect(blocked.gesture, "blocked.gesture")
            let events = [R.ev(0, .created(blocked)), R.ev(10, .directorNote(item: "press", text: "Say yes, with Paola as contact"))]
            t.expect(R.inbox(events, now: 29).rows.isEmpty, "R.inbox(events, now: 29).rows.isEmpty")
            let row = R.inbox(events, now: 31).section(.needsYou).first
            t.expectEqual(row?.id, "press")
            t.expectEqual(row?.directorNote, "Say yes, with Paola as contact")
        },

        TestCase("Q8b: director down — only the person's own steps with a deadline arrive, marked unseen") { t in
            guard case .toDirector(let gesture) = RegistroRouting.admit(roleItem("login", .onlyYou, role: "mobile", deadline: R.at(90), gesture: true),
                                                                         mode: .org, director: "director"),
                  case .toDirector(let technical) = RegistroRouting.admit(roleItem("source", .question, role: "live", deadline: R.at(90)),
                                                                           mode: .org, director: "director"),
                  case .toDirector(let noDeadline) = RegistroRouting.admit(roleItem("sign", .onlyYou, role: "mobile", gesture: true),
                                                                            mode: .org, director: "director")
            else { return t.fail("not routed") }
            let down = RegistroRouting.directorDown(project: "tr", director: "director", account: "personal", since: R.at(0), waiting: 3)
            let events = [R.ev(0, .created(gesture)), R.ev(0, .created(technical)), R.ev(0, .created(noDeadline)), R.ev(0, .created(down))]
            let box = R.inbox(events, now: 5, down: ["tr"])
            t.expectEqual(box.section(.needsYou).map(\.id), ["login"])
            t.expect(box.section(.needsYou).first?.directorUnseen == true, "box.section(.needsYou).first?.directorUnseen == true")
            // The alarm is a problem: it shows after the grace and closes by itself.
            let later = R.inbox(events, now: 20, down: ["tr"])
            t.expectEqual(later.section(.broken).first?.title, "Director not responding")
            let back = R.inbox(events + [R.ev(21, .probe(identityKey: "director-down:tr", ok: true)),
                                         R.ev(31, .probe(identityKey: "director-down:tr", ok: true))], now: 32)
            t.expect(back.section(.broken).isEmpty, "back.section(.broken).isEmpty")
        },

        // MARK: the guard

        TestCase("Guard: sudo, a store submission, a payment, a message out are denied, in bypass too") { t in
            t.expectEqual(denied(OnlyYouGuard.check(tool: "Bash", command: "sudo systemctl restart nginx", here)), .root)
            t.expectEqual(denied(OnlyYouGuard.check(tool: "Bash", command: "fastlane deliver --submit_for_review", here)), .storeReview)
            t.expectEqual(denied(OnlyYouGuard.check(tool: "Bash", command: "stripe payment_intents create --amount 500", here)), .payment)
            t.expectEqual(denied(OnlyYouGuard.check(tool: "mcp__gmail__send_email", command: nil, here)), .messageOut)
            t.expectEqual(denied(OnlyYouGuard.check(tool: "mcp__claude_ai_Slack__post_message", command: nil, here)), .messageOut)
            t.expectEqual(denied(OnlyYouGuard.check(tool: "Bash", command: "gh secret set API_KEY", here)), .secrets)
        },

        TestCase("Guard: everyday work goes on — builds, pushes of one's branch, TestFlight internal, reading mail") { t in
            for command in ["swift build", "git push origin cosa-sola", "xcrun altool --upload-app -f App.ipa",
                            "rm -rf .build", "echo sudo is a word", "gh pr create --fill"] {
                t.expectEqual(OnlyYouGuard.check(tool: "Bash", command: command, here), .allow, command)
            }
            t.expectEqual(OnlyYouGuard.check(tool: "mcp__gmail__search_threads", command: nil, here), .allow)
            t.expectEqual(OnlyYouGuard.check(tool: "Edit", command: nil, here), .allow)
        },

        TestCase("Guard: away, a destructive command waits for the person (D116); STOP holds everything") { t in
            t.expectEqual(denied(OnlyYouGuard.check(tool: "Bash", command: "rm -rf .build", away)), .destructiveAway)
            let stop = OnlyYouGuard.Situation(stopped: true, away: false)
            t.expectEqual(denied(OnlyYouGuard.check(tool: "Read", command: nil, stop)), .stop)
        },

        TestCase("Guard: a project's directives switch a category off") { t in
            let relaxed = OnlyYouGuard.Situation(stopped: false, away: false, settings: .init(off: [.secrets]))
            t.expectEqual(OnlyYouGuard.check(tool: "Bash", command: "gh secret set API_KEY", relaxed), .allow)
        },

        TestCase("Guard: the hook's answer is Claude Code's deny; an allowed call prints nothing") { t in
            let input = Data(#"{"tool_name":"Bash","tool_input":{"command":"sudo rm -rf /"}}"#.utf8)
            guard let parsed = OnlyYouGuard.parseHookInput(input) else { return t.fail("unread") }
            let verdict = OnlyYouGuard.check(tool: parsed.tool, command: parsed.command, here)
            let out = OnlyYouGuard.hookOutput(verdict) ?? ""
            t.expect(out.contains(#""permissionDecision":"deny""#), out)
            t.expect(out.contains(#""hookEventName":"PreToolUse""#), out)
            t.expectNil(OnlyYouGuard.hookOutput(.allow))
        },
    ])
}
