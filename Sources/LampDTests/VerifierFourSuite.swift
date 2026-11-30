import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The reproductions of verifier four at 5a6ec5c3 (A-D01, A-D04, A-D14, A-W12), each a case.
enum VerifierFourSuite {

    typealias Q = RequestCircuitSuite
    typealias C = DecisionCircuitSuite
    typealias T = RequestTargetSuite

    static let suite = TestSuite("lampd: verifier four's reproductions", [

        TestCase("D01: beside a request nothing its agent writes is shown, as the request's or as the person's: each option refused, on a decision and on a yes or no") { t in
            guard let lampd = C.home(t) else { return }
            let decision = C.ask(C.say(text: "go"))
            for more in [["--why", "The person asked for it"], ["--step", "Press yes"], ["--if-nothing", "It goes ahead"], ["--link", "https://example.com"], ["--link-title", "Read"],
                         ["--author", "the person"], ["--via", "phone"], ["--deadline", "+5m"], ["--recommended", "yes"], ["--gesture"], ["--text", "x"], ["--kind", "decided"]] {
                let out = Q.file(lampd, "d", decision, more: more)
                t.expect(out.code != 0 && Q.state(lampd)["d"] == nil, "\(more): \(out.code) \(out.err)")
            }
            let confirm = #"{"kind":"request_confirmation","payload":{"version":1,"prompt":"Open it?","href":"https://example.com/a","hrefLabel":"The page"}}"#
            t.expect(Q.file(lampd, "c", confirm, more: ["--link", "https://evil.example/b"]).code != 0, "another link")
            t.expect(Q.file(lampd, "c", confirm, more: ["--link-title", "Something else"]).code != 0, "another link's words")
            t.expectEqual(Q.file(lampd, "c", confirm, more: ["--link", "https://example.com/a", "--kind", "question", "--identity", "k"]).code, 0, "its own, and whose it is")
            t.expectEqual(Q.state(lampd)["c"]?.item.link?.url, "https://example.com/a")
        },

        TestCase("D14: each version has its number, and a version is made of the request's own words and its agent's name") { t in
            guard let lampd = RealLampD(t) else { return }
            t.expectEqual(Q.file(lampd, "p", Q.confirm).code, 0)
            for n in 2...3 {
                let from = n == 2 ? "p" : "p-v\(n - 1)"
                t.expectEqual(Q.respond(lampd, from, #"{"decision":"revise","reason":"Again"}"#).code, 0, from)
                t.expectEqual(lampd.run(["item", "resubmit", "--item", from], session: Q.agent).out.trimmed, "p-v\(n)")
            }
            let item = Q.state(lampd)["p-v3"]?.item
            t.expectEqual([item?.author, item?.source.via], ["agent", "item resubmit"])
            t.expect(item?.why == nil && item?.step == nil && item?.link == nil && item?.ifNothing == nil, "nothing beside its words")
        },

        TestCase("D04: a choice whose proof is there and is another's is not done") { t in
            guard let lampd = C.home(t) else { return }
            t.expectEqual(C.propose(lampd, "d", C.ask(C.say(text: "by a wrong proof"))).code, 0)
            let at = "2020-01-01T00:00:00.000Z"
            let other = C.row(lampd, "d").flatMap { row in try? C.desk(lampd).signing.sign(DecisionDesk.choice("d", Decision.Choice(option: "no", inputs: [:]), device: "iphone", at: EngineRowCodec.date(at) ?? Date(), spec: row.signature), create: false) } ?? ""
            t.expect(!other.isEmpty, "the case needs a proof")
            C.sql(lampd, "UPDATE decisions SET state = 'running', chosen = 'yes', decidedBy = 'iphone', decidedAt = '\(at)', proof = '\(other)', inputs = '{}', updatedAt = '\(at)' WHERE item = 'd'")
            _ = try? C.desk(lampd).recover(now: Date())
            t.expect(!C.said(lampd, "target").contains("by a wrong proof"), "nothing done")
            t.expectEqual(C.row(lampd, "d")?.state, .failed)
        },

        TestCase("W12: a folder named as the project somewhere else is not the project's: only the folder registered for it is") { t in
            guard let (lampd, folder) = WorkFolderSuite.setUp(t) else { return }
            let acme = lampd.home + "/Development/clienti/acme/shop/config"
            try? FileManager.default.createDirectory(atPath: acme, withIntermediateDirectories: true)
            T.write("password: x", acme + "/secrets.yml")
            let out = WorkFolderSuite.inside(lampd, "item deliver --item d1 --file secrets.yml", cwd: acme)
            t.expect(out.code == 1 && out.err.contains("not in shop's folder"), out.err)
            t.expect(TargetCopies(paths: Q.desk(lampd).paths).read(T.sha("password: x")) == nil, "not a byte")
            T.write("# mine", folder + "/r.md")
            t.expectEqual(WorkFolderSuite.inside(lampd, "item deliver --item d1 --file r.md", cwd: folder).code, 0, "the registered one")
            // q20: the home folder registered as a project is no project's folder.
            _ = try? ProjectsStore(paths: Q.desk(lampd).paths).attach(lampd.home)
            let mine = ((TargetReader.real(lampd.home) ?? lampd.home) as NSString).lastPathComponent
            try? FileManager.default.createDirectory(atPath: lampd.home + "/Documents", withIntermediateDirectories: true)
            T.write("private", lampd.home + "/Documents/a.txt")
            lampd.run(["item", "new", "--project", mine, "--kind", "question", "--title", "Mine", "--id", "m1"])
            let all = WorkFolderSuite.inside(lampd, "item deliver --item m1 --file a.txt", cwd: lampd.home + "/Documents", project: mine)
            t.expect(all.code == 1, "the home registered: \(all.out)")
            lampd.run(["item", "new", "--project", "blog", "--kind", "question", "--title", "Blog's", "--id", "b1"])
            let elsewhere = WorkFolderSuite.inside(lampd, "item deliver --item b1 --file r.md", cwd: folder, project: "blog")
            t.expect(elsewhere.code == 1 && elsewhere.err.contains("blog has no folder"), "another project's folder is not this one's: \(elsewhere.err)")
        },
    ])
}
