import Foundation
import LampBoardCore
import TestKit

/// Who may answer a request (A-I20). Cases of Paperclip's `issue-thread-interaction-resolution.test.ts`
/// and of `issue-thread-interactions.test.ts`, one by one.
enum ResolverPolicySuite {

    typealias P = ResolverPolicy
    static let me = P.Actor.agent("agent-1", run: "run-1")

    static func held(_ effective: P, requested: P? = nil, provenance: P.Provenance = .explicit, source: P.Source = .requested) -> P.Snapshot {
        P.Snapshot(requested: requested ?? effective, effective: effective, provenance: provenance, source: source)
    }
    static func asked(_ policy: P = .anyone, agent: String? = "agent-1", person: String? = nil, run: String? = "run-1", toAgent: String? = nil, toPerson: String? = nil,
                      provenance: P.Provenance = .inherited, source: P.Source = .requested) -> P.Asked {
        P.Asked(agent: agent, person: person, run: run, toAgent: toAgent, toPerson: toPerson, policy: held(policy, provenance: provenance, source: source))
    }

    static let suite = TestSuite("Who may answer a request", [

        // theirs: server/src/services/issue-thread-interaction-resolution.test.ts › issue-thread interaction resolver audience › allows the creator and creating run under anyone
        TestCase("resolution :23: under anyone, who asked and its run too") { t in
            t.expectEqual(P.evaluate(me, asked()), .allowed(.anyone, .anyone))
        },

        // theirs: server/src/services/issue-thread-interaction-resolution.test.ts › issue-thread interaction resolver audience › excludes the %s only when not_creator is effective
        TestCase("resolution :30: not who asked: neither the agent, nor the run") { t in
            for (agent, run) in [("agent-1", "run-other"), ("agent-other", "run-1")] {
                t.expectEqual(P.evaluate(me, asked(.notCreator, agent: agent, run: run)).denial, .creator, agent)
                t.expect(P.evaluate(me, asked(.anyone, agent: agent, run: run)).isAllowed, "only then")
            }
            t.expectEqual(P.evaluate(me, asked(.notCreator, agent: "agent-other", run: nil)), .allowed(.notCreator, .anyone), "asked by no run")
        },

        // theirs: server/src/services/issue-thread-interaction-resolution.test.ts › issue-thread interaction resolver audience › enforces an explicit addressee
        // theirs: server/src/services/issue-thread-interaction-resolution.test.ts › issue-thread interaction resolver audience › allows only the addressed user to resolve a user-addressed interaction
        TestCase("resolution :41, :49: addressed to one, it is that one's; the person may answer an agent's for it") { t in
            t.expectEqual(P.evaluate(me, asked(toAgent: "agent-2")).denial, .addressee)
            t.expectEqual(P.evaluate(me, asked(toAgent: "agent-1")), .allowed(.anyone, .addressee))
            t.expectEqual(P.evaluate(.person("alice"), asked(toAgent: "agent-2")), .allowed(.anyone, .override))
            t.expectEqual(P.evaluate(.person("alice"), asked(.humanOnly, toPerson: "alice")), .allowed(.humanOnly, .addressee))
            t.expectEqual(P.evaluate(.person("bob"), asked(.humanOnly, toPerson: "alice")).denial, .addressee)
            t.expectEqual(P.evaluate(me, asked(toPerson: "alice")).denial, .addressee, "an agent, whatever the policy")
            t.expectEqual(P.evaluate(.person("alice"), asked()), .allowed(.anyone, .human))
        },

        // theirs: server/src/services/issue-thread-interaction-resolution.test.ts › issue-thread interaction resolver audience › requires run attribution for agents
        TestCase("resolution :61: an agent answers from a run, which is written") { t in
            for actor in [P.Actor.agent("agent-1", run: nil), .agent("agent-1", run: "  "), .agent(nil, run: "run-1")] { t.expectEqual(P.evaluate(actor, asked()).denial, .runNeeded) }
            t.expectEqual(P.evaluate(.system, asked(.humanOnly)), .allowed(.humanOnly, .system))
        },

        // theirs: server/src/services/issue-thread-interaction-resolution.test.ts › issue-thread interaction resolver audience › allows a server-derived restriction to narrow but never widen the audience
        // theirs: server/src/services/issue-thread-interaction-resolution.test.ts › issue-thread interaction resolver audience › intersects human-only and creator-separation restrictions
        TestCase("resolution :73, :87: a rule of what it is bound to narrows and never widens; the person's, and not who asked, are two rules") { t in
            t.expectEqual(P.evaluate(me, asked(agent: "agent-other", run: "run-other"), restriction: .init(.humanOnly)).denial, .humanOnly)
            t.expectEqual(P.evaluate(me, asked(.humanOnly), restriction: .init(.anyone)).denial, .humanOnly)
            t.expectEqual(P.evaluate(.person("u"), asked(.notCreator, agent: nil, person: "u"), restriction: .init(.humanOnly)).denial, .creator)
            t.expectEqual(P.evaluate(.person("u"), asked(.humanOnly, agent: nil, person: "u"), restriction: .init(.notCreator)).denial, .creator)
            t.expectEqual(P.evaluate(.person("v"), asked(.humanOnly, agent: nil, person: "u"), restriction: .init(.notCreator)), .allowed(.humanOnly, .human))
        },

        // theirs: server/src/services/issue-thread-interaction-resolution.test.ts › issue-thread interaction resolver audience › excludes the review requester when a review card has null creator columns
        TestCase("resolution :109: who sent it for review gives no verdict, an agent or a person; when it is not known who did, nobody does") { t in
            func review(_ who: P.Restriction.Excluded) -> P.Restriction { .init(.notCreator, excluded: who, isReview: true) }
            let card = asked(agent: nil, run: nil)
            let no = P.evaluate(.person("requester"), card, restriction: review(.person("requester")))
            t.expectEqual(no.denial, .review)
            t.expect(no.words?.contains("does not also approve or refuse it") == true, no.words ?? "")
            t.expectEqual(P.evaluate(.person("peer"), card, restriction: review(.person("requester"))), .allowed(.notCreator, .human))
            t.expectEqual(P.evaluate(me, card, restriction: review(.agent("agent-1"))).denial, .review)
            t.expect(P.evaluate(me, card, restriction: review(.agent("agent-2"))).isAllowed, "another's")
            for actor in [me, .person("peer")] { t.expect(P.evaluate(actor, card, restriction: review(.unknown)).words?.contains("it is not known who did") == true, "\(actor)") }
            t.expect(P.evaluate(me, card, restriction: .init(.notCreator, excluded: .agent("agent-1"))).isAllowed, "a rule that is no review's")
        },

        // theirs: server/src/services/issue-thread-interaction-resolution.test.ts › issue-thread interaction resolver audience › keeps governed actions independently human-only
        TestCase("resolution :143: what lets something be done is the person's, whatever is asked") { t in
            t.expectEqual(P.evaluate(me, asked(), governed: true).denial, .governed)
            t.expectEqual(P.evaluate(.person("u"), asked(), governed: true), .allowed(.humanOnly, .human))
        },

        // theirs: server/src/services/issue-thread-interaction-resolution.test.ts › issue-thread interaction resolver audience › human-only card addressed to someone else › tells the agent only the addressee resolves it and not to send the asker to the card
        // theirs: server/src/services/issue-thread-interaction-resolution.test.ts › issue-thread interaction resolver audience › human-only card addressed to someone else › names the addressee once the route knows their display name
        // theirs: server/src/services/issue-thread-interaction-resolution.test.ts › issue-thread interaction resolver audience › human-only card addressed to someone else › keeps the advice neutral with %s
        // theirs: server/src/services/issue-thread-interaction-resolution.test.ts › issue-thread interaction resolver audience › human-only card addressed to someone else › keeps the plain human-only denial when the card has no addressee
        TestCase("resolution :181, :190, :198, :209: the person's, addressed to one: an agent is told who, and not to send another to it") { t in
            let card = asked(.humanOnly, agent: nil, person: "alex", toPerson: "riley")
            let other = P.evaluate(.agent("agent-1", run: "run-1", relayed: "alex"), card)
            t.expectEqual(other.denial, .humanOnly)
            t.expect(other.words?.contains("Only the addressee answers it") == true && other.words?.contains("do not ask them to answer it") == true, other.words ?? "")
            t.expect(P.addressed("Riley", notThem: true).contains("addressed to Riley.") && P.addressed("Riley", notThem: true).contains("it waits on Riley"), "named")
            for actor in [me, .agent("agent-1", run: "run-1", relayed: "riley")] {
                let words = P.evaluate(actor, card).words ?? ""
                t.expect(words.contains("Only the addressee answers it") && !words.contains("do not ask them"), words)
            }
            t.expectEqual(P.evaluate(me, asked(.humanOnly)).words, "Only the person answers it.")
        },

        // theirs: server/src/services/issue-thread-interaction-resolution.test.ts › issue-thread interaction resolver audience › relayed human decision › allows a verified reply on a card whose creator requested human_only
        // theirs: server/src/services/issue-thread-interaction-resolution.test.ts › issue-thread interaction resolver audience › relayed human decision › still denies %s
        // theirs: server/src/services/issue-thread-interaction-resolution.test.ts › issue-thread interaction resolver audience › relayed human decision › never widens a non-human-only card
        TestCase("resolution :222, :227, :243: the person's own verified word, on the agent's own card that it asked the person itself; and on no other") { t in
            let relay = P.Actor.agent("agent-1", run: "run-1", relayed: "u")
            func card(agent: String? = "agent-1", person: String? = nil, toPerson: String? = nil, provenance: P.Provenance = .explicit, source: P.Source = .requested) -> P.Asked {
                asked(.humanOnly, agent: agent, person: person, toPerson: toPerson, provenance: provenance, source: source)
            }
            t.expectEqual(P.evaluate(relay, card()), .allowed(.humanOnly, .relayed))
            t.expectEqual(P.evaluate(relay, card(toPerson: "u")), .allowed(.humanOnly, .relayed))
            for (name, verdict) in [("no relay", P.evaluate(me, card())), ("a cap", P.evaluate(relay, card(source: .cap))), ("a governed source", P.evaluate(relay, card(source: .governed))),
                                    ("a governed action", P.evaluate(relay, card(), governed: true)), ("a review's rule", P.evaluate(relay, card(), restriction: .init(.humanOnly))),
                                    ("another person's", P.evaluate(relay, card(toPerson: "v"))), ("a person's card", P.evaluate(relay, card(agent: nil, person: "u"))),
                                    ("another agent's", P.evaluate(relay, card(agent: "agent-2"))), ("inherited", P.evaluate(relay, card(provenance: .inherited)))] { t.expect(!verdict.isAllowed, name) }
            t.expectEqual(P.evaluate(relay, asked(.notCreator)).denial, .creator)
        },

        // theirs: server/src/services/issue-thread-interactions.test.ts › issueThreadInteractionService › resolves %s requested/default/cap policy snapshots
        // theirs: server/src/services/issue-thread-interactions.test.ts › issueThreadInteractionService › always clamps tool-action confirmations to human-only
        TestCase("unit :133: what was asked and what holds: the kind's own, what was asked, a cap that narrows and never widens, and the person's where something is let be done") { t in
            // Theirs is anyone where nobody says. Here it is the person's: agents answer nothing until the project lets them.
            t.expectEqual(P.snapshot(requested: nil), held(.humanOnly, provenance: .inherited))
            t.expectEqual(P.snapshot(requested: nil, standard: .notCreator), held(.notCreator, provenance: .inherited))
            t.expectEqual(P.snapshot(requested: .anyone), held(.anyone))
            t.expectEqual(P.snapshot(requested: .humanOnly, cap: .anyone), held(.humanOnly), "a cap does not widen")
            t.expectEqual(P.snapshot(requested: .anyone, cap: .notCreator), held(.notCreator, requested: .anyone, source: .cap))
            t.expectEqual(P.snapshot(requested: .notCreator, cap: .notCreator), held(.notCreator), "the same is not the cap's")
            t.expectEqual(P.snapshot(requested: .anyone, standard: .anyone, cap: .anyone, governed: true), held(.humanOnly, requested: .anyone, source: .governed))
            t.expectEqual(P.Denial.allCases.count, 13)
        },
    ])
}
