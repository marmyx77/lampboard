import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// A confirmation that asks only to merge pull requests, said yes to by lampd once they are all
/// merged (A-I29): the words it must have, and the round that looks. Upstream has no unit case of
/// the text rule; these are written from `getMergeConfirmationPullRequestReferences`.
enum MergeConfirmationSuite {

    typealias Q = RequestCircuitSuite
    typealias A = AgentAnswerSuite
    typealias R = ReportLoopSuite

    static func confirm(_ prompt: String, _ more: String = "") -> String {
        #"{"kind":"request_confirmation","continuationPolicy":"wake_assignee_on_accept","payload":{"version":1,"prompt":"\#(prompt)"\#(more)}}"#
    }

    static func named(_ text: String) -> [String] {
        guard let request = ItemRequest.read(Q.json(text)).request else { return ["unread"] }
        return MergeConfirmation.references(request).map { "\($0.owner)/\($0.repo)#\($0.number)" }
    }

    /// GitHub as a list: what each pull request is, and how often it was asked.
    final class Hub: @unchecked Sendable {
        var states: [String: String] = [:]
        var asked: [String] = []
        func state(_ pull: LiveProduct.PullRequest) -> String? {
            let key = "\(pull.owner)/\(pull.repo)#\(pull.number)"
            asked.append(key)
            return states[key]
        }
    }

    static func sweep(_ lampd: RealLampD, _ hub: Hub, at now: Date = Date()) -> [String] {
        (try? MergedConfirmations(paths: Q.desk(lampd).paths, state: hub.state).sweep(now: now)) ?? ["threw"]
    }

    static let suite = TestSuite("lampd: a merge said yes to by its pull requests", words + round)

    // theirs: server/src/services/issue-thread-interactions.ts#getMergeConfirmationPullRequestReferences at dadbc495 (no unit case upstream; written from it)
    static let words: [TestCase] = [
        TestCase("a whole address and owner/repo#n are named, each once, whatever its case") { t in
            t.expectEqual(named(confirm("Merge https://github.com/acme/shop/pull/12")), ["acme/shop#12"])
            t.expectEqual(named(confirm("Merge acme/shop#12 and acme/web#3")), ["acme/shop#12", "acme/web#3"])
            // The address is read before owner/repo#n, as theirs is: the first named is the one kept.
            t.expectEqual(named(confirm("Merge acme/shop#12 and https://github.com/ACME/shop/pull/12")), ["ACME/shop#12"])
        },
        TestCase("«ready to merge» and «confirm that … is merged» say it too; PR-12 is a word of a merge") { t in
            t.expectEqual(named(confirm("Ready to merge: PR-12 (https://github.com/acme/shop/pull/12)")), ["acme/shop#12"])
            t.expectEqual(named(confirm("Confirm that the PR https://github.com/acme/shop/pull/12 is merged")), ["acme/shop#12"])
            t.expectEqual(named(confirm("Please merge these PRs: acme/shop#12, acme/web#3. CI is green.")), ["acme/shop#12", "acme/web#3"])
        },
        TestCase("one word that is no merge's, anywhere it is trusted, and it is none: no action rides on a merge") { t in
            t.expectEqual(named(confirm("Merge acme/shop#12 and delete the branch")), [])
            t.expectEqual(named(confirm("Merge acme/shop#12 when CI is green")), [])
            t.expectEqual(named(confirm("Merge acme/shop#12", #","detailsMarkdown":"Then deploy to production.""#)), [])
            t.expectEqual(named(confirm("Merge acme/shop#12", #","acceptLabel":"Merge and release""#)), [])
        },
        TestCase("no merge asked, no pull request named, or another kind: none") { t in
            t.expectEqual(named(confirm("Ship acme/shop#12?")), [])
            // Every word one a merge is said with, and still no merge asked.
            t.expectEqual(named(confirm("Are all checks passing: acme/shop#12")), [])
            t.expectEqual(named(confirm("The PR acme/shop#12 is ready", #","acceptLabel":"Merge""#)), [], "the ask begins with the merge, not ends with it")
            t.expectEqual(named(confirm("Merge it")), [])
            t.expectEqual(named(#"{"kind":"ask_user_questions","payload":{"version":1,"questionSet":{"schema":"lampboard.question_set.v1","questions":[{"id":"q","prompt":"Merge acme/shop#12?","required":true,"answerMode":"single_select","options":[{"id":"a","label":"Merge"},{"id":"b","label":"Not yet"}]}]}}}"#), [])
        },
        TestCase("a file or a commit judged, or a deliverable under review, never takes a merge's leave from its words") { t in
            t.expectEqual(named(confirm("Merge acme/shop#12", #","target":{"type":"commit","folder":"/w/shop","ref":"main"}"#)), [])
            t.expectEqual(named(confirm("Merge acme/shop#12", #","target":{"type":"custom","key":"merge","label":"acme/shop#12"}"#)), ["acme/shop#12"])
            t.expectEqual(named(confirm("Merge acme/shop#12", #","target":{"type":"custom","key":"rotate the keys"}"#)), [])
        },
    ]

    // theirs: server/src/services/issue-thread-interactions.ts#sweepMergedPullRequestConfirmations at dadbc495
    static let round: [TestCase] = [
        TestCase("every pull request merged: lampd says yes as system:pr-merged, and the role that asked is woken by its continuation") { t in
            guard let lampd = A.home(t) else { return }
            t.expectEqual(R.ask(lampd, "c", confirm("Merge acme/shop#12 and https://github.com/acme/web/pull/3")).code, 0)
            R.ended(lampd, "e1")
            let hub = Hub()
            hub.states = ["acme/shop#12": "merged", "acme/web#3": "open"]
            t.expectEqual(sweep(lampd, hub), [])
            t.expectEqual(Q.row(lampd, "c")?.state, .pending, "one still open: not yet")
            hub.states["acme/web#3"] = "merged"
            t.expectEqual(sweep(lampd, hub, at: Date() + MergedConfirmations.fresh + 1), ["c"])
            t.expectEqual(Q.row(lampd, "c")?.state, .accepted)
            t.expectEqual(Q.row(lampd, "c")?.resolvedBy, MergeConfirmation.actor)
            t.expectEqual(Q.state(lampd)["c"]?.closedBy, MergeConfirmation.actor, "written in its history as lampd's rule")
            let back = R.wakes(lampd, "engineer").filter { $0.reason == WakeReason.interactionResolved.rawValue }
            t.expectEqual(back.map(\.idempotencyKey), ["interaction:c:accepted"])
            t.expectEqual(back.first?.actorKind, RewakeThrottle.Actor.lampd.rawValue, "lampd's, not the person's")
        },
        TestCase("a state nobody can tell is no merge; a state is read once in five minutes, and asked again after") { t in
            guard let lampd = A.home(t) else { return }
            t.expectEqual(R.ask(lampd, "c", confirm("Merge acme/shop#12")).code, 0)
            R.ended(lampd, "e1")
            let hub = Hub(), t0 = Date()
            t.expectEqual(sweep(lampd, hub, at: t0), [])
            t.expectEqual(Q.row(lampd, "c")?.state, .pending, "unknown is not merged")
            hub.states["acme/shop#12"] = "merged"
            t.expectEqual(sweep(lampd, hub, at: t0 + 60), [], "within five minutes the state read stands")
            t.expectEqual(hub.asked, ["acme/shop#12"])
            t.expectEqual(sweep(lampd, hub, at: t0 + MergedConfirmations.fresh + 1), ["c"])
            t.expectEqual(hub.asked.count, 2)
        },
        TestCase("words that are not only a merge's are never looked up, and the person's own yes is the only one") { t in
            guard let lampd = A.home(t) else { return }
            t.expectEqual(R.ask(lampd, "c", confirm("Merge acme/shop#12 and deploy")).code, 0)
            R.ended(lampd, "e1")
            let hub = Hub()
            hub.states["acme/shop#12"] = "merged"
            t.expectEqual(sweep(lampd, hub), [])
            t.expectEqual(hub.asked, [])
            t.expectEqual(Q.row(lampd, "c")?.state, .pending)
        },
        TestCase("the round looks: a merge confirmation's pull request is asked of, and what it said is kept") { t in
            guard let lampd = A.home(t) else { return }
            t.expectEqual(R.ask(lampd, "c", confirm("Merge acme/shop#12")).code, 0)
            let paths = Q.desk(lampd).paths
            _ = try? RegistroRound(paths: paths).run(now: Date())
            let kept = (try? String(contentsOfFile: MergedConfirmations(paths: paths, state: { _ in nil }).cacheFile, encoding: .utf8)) ?? ""
            t.expect(kept.contains("shop#12") && kept.contains("unknown"), kept)
            t.expectEqual(Q.row(lampd, "c")?.state, .pending, "nothing here can tell it merged")
        },
    ]
}
