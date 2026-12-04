import Foundation
import LampBoardCore
import TestKit

/// Skills, ready-made teams and New project's four ways (parity mock 7), on an
/// instance of its own under a fake home whose machine «test» is a file. What the
/// real `lampd` does with each question is `SkillLinkSuite`'s.
enum HubCraftE2ESuite {

    static func payload() -> Any {
        func skill(_ id: String, _ source: String, mine: Bool = false, used: [String] = []) -> SkillWire {
            SkillWire(id: id, slug: id, name: id, description: "What it does", source: source, mine: mine, versions: [.init(n: 1, why: "made", at: Date())], usedBy: used)
        }
        let can = SkillAsk.Verb.allCases.filter { $0 != .try }.map(\.rawValue)
        let wire = SkillsWire(at: Date(), can: can, skills: [skill("task-planning", "carried", used: ["shop/director"]), skill("price-talk", "made", mine: true)],
                              carried: [.init(key: "lampboard/wireframe", slug: "wireframe", description: "Draws")])
        return (try? JSONSerialization.jsonObject(with: Data((MacNodeLink.encode(wire) ?? "{}").utf8))) ?? [:]
    }

    static func suite(binaryURL: URL, port: UInt16) -> TestSuite {
        let app = AppUnderTest(binaryURL: binaryURL, port: port)
        app.headless = false
        let home = app.home.path
        app.beforeLaunch = { _ in
            try? FileManager.default.createDirectory(atPath: home + "/.lampboard", withIntermediateDirectories: true)
            try? FileManager.default.createDirectory(atPath: home + "/Development", withIntermediateDirectories: true)
            if let data = try? JSONSerialization.data(withJSONObject: payload()) { try? data.write(to: URL(fileURLWithPath: home + "/.lampboard/test-skills.json")) }
        }
        func ready() -> Bool {
            if app.isRunning { return true }
            guard (try? app.start()) != nil else { return false }
            return wait(10) { app.raw(method: "POST", path: AppConfig.hubOpenPath, body: #"{"session":"inbox"}"#).status == 204 }
        }
        func wish(_ object: [String: Any]) -> Int {
            let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
            return app.raw(method: "POST", path: AppConfig.hubFilesPath, body: String(decoding: data, as: UTF8.self)).status
        }
        func skills(_ object: [String: Any]) -> Int { wish(["skills": object]) }
        func hub() -> [String: Any] {
            let body = app.raw(method: "GET", path: AppConfig.hubPath).body
            return (try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]) ?? [:]
        }
        func shown() -> [String: Any] { hub()["skills"] as? [String: Any] ?? [:] }
        func rows() -> [String] { shown()["skills"] as? [String] ?? [] }
        func page() -> String? { (hub()["teams"] as? [String: Any])?["page"] as? String }

        return TestSuite("E2E · skills and ready-made teams in the Hub", [

            TestCase("the skills a machine keeps, searched; one added from LampBoard's is in the list") { a in
                guard ready() else { return a.fail("the instance did not come up") }
                a.expectEqual(skills(["page": "skills"]), 204)
                a.expect(wait(6) { rows().count == 2 }, "\(shown())")
                a.expectEqual(page(), "skills:test")
                a.expectEqual(rows().first, "test | task-planning | What it does · used by director | version 1")
                _ = skills(["query": "price"])
                a.expect(wait(3) { rows().count == 1 }, "\(rows())")
                _ = skills(["query": "", "ask": ["verb": "add", "source": "lampboard/wireframe"]])
                a.expect(wait(4) { rows().contains { $0.contains("| wireframe |") } }, "\(rows())")
            },
            TestCase("what a look stops cannot be added; a word that is an option is refused and nothing is asked twice") { a in
                guard ready() else { return a.fail("no instance") }
                _ = skills(["adding": "link", "address": "https://github.com/example/skills/bad", "look": true])
                a.expect(wait(4) { (shown()["looked"] as? [String])?.first == "! Takes and runs a program from outside" }, "\(shown())")
                _ = skills(["ask": ["verb": "add", "source": "--conflict"]])
                a.expect(wait(4) { (shown()["refused"] as? String)?.contains("a word that is none") == true }, "\(shown())")
            },
            TestCase("a text saved is a new version; somebody's change meanwhile is a conflict and mine is not lost") { a in
                guard ready() else { return a.fail("no instance") }
                _ = skills(["page": "skill", "id": "price-talk"])
                a.expect(wait(4) { (shown()["text"] as? String)?.isEmpty == false }, "\(shown())")
                _ = skills(["text": "Say the price first.", "save": "price-talk"])
                a.expect(wait(4) { shown()["toast"] as? String == "Saved as a new version" }, "\(shown())")
                a.expect(rows().contains { $0.contains("| price-talk |") && $0.hasSuffix("version 2") }, "\(rows())")
                _ = skills(["refuse": "price-talk is at version 3", "text": "Mine.", "save": "price-talk"])
                a.expect(wait(4) { shown()["conflict"] as? Bool == true }, "\(shown())")
                a.expectEqual(shown()["text"] as? String, "Mine.")
            },
            TestCase("ticked for a role; not saved is said and not tried again; one a role has is not deleted") { a in
                guard ready() else { return a.fail("no instance") }
                _ = skills(["page": "skill", "id": "price-talk", "tab": "who"])
                _ = skills(["refuse": "lab did not answer.", "assign": ["skill": "price-talk", "role": "shop/writer", "on": true]])
                a.expect(wait(4) { (shown()["notSaved"] as? String)?.hasPrefix("Not saved:") == true }, "\(shown())")
                let before = (shown()["asked"] as? [String])?.count
                Thread.sleep(forTimeInterval: 1)
                a.expectEqual((shown()["asked"] as? [String])?.count, before, "not tried again by itself")
                _ = skills(["assign": ["skill": "price-talk", "role": "shop/writer", "on": true]])
                a.expect(wait(4) { rows().contains { $0.contains("used by") && $0.contains("price-talk") } }, "\(rows())")
                _ = skills(["ask": ["verb": "remove", "skill": "task-planning"]])
                a.expect(wait(4) { (shown()["refused"] as? String)?.contains("a role has it") == true }, "\(shown())")
                a.expect(rows().contains { $0.contains("task-planning") }, "\(rows())")
            },
            TestCase("an old version restored as a new one; a role kept on one version, then on the newest again") { a in
                guard ready() else { return a.fail("no instance") }
                _ = skills(["page": "skill", "id": "price-talk", "tab": "versions"])
                _ = skills(["restore": ["skill": "price-talk", "version": 1]])
                a.expect(wait(4) { (shown()["toast"] as? String)?.hasPrefix("Version 1 restored") == true }, "\(shown())")
                _ = skills(["pin": ["skill": "task-planning", "role": "shop/director", "version": 1]])
                a.expect(wait(4) { shown()["toast"] as? String == "director stays on version 1" }, "\(shown())")
                _ = skills(["pin": ["skill": "task-planning", "role": "shop/director"]])
                a.expect(wait(4) { shown()["toast"] as? String == "director follows the newest" }, "\(shown())")
                a.expect((shown()["asked"] as? [String] ?? []).filter { $0.hasPrefix("pin ") }.count == 2, "\(shown())")
            },
            TestCase("a machine that does not answer keeps its list and is asked nothing") { a in
                guard ready() else { return a.fail("no instance") }
                _ = skills(["offline": true])
                let n = rows().count
                _ = skills(["ask": ["verb": "add", "source": "lampboard/other"]])
                a.expect(wait(4) { (shown()["refused"] as? String)?.contains("does not answer now") == true }, "\(shown())")
                a.expectEqual(rows().count, n)
                _ = skills(["offline": false])
            },
            TestCase("New project, the gallery, one team, what joins: each page opens, and looking writes nothing") { a in
                guard ready() else { return a.fail("no instance") }
                _ = wish(["teamPage": "newProject"])
                a.expect(wait(4) { page() == "newProject" }, page() ?? "none")
                for (p, id, word) in [("gallery", "", "gallery"), ("team", "core-exec-team", "team:core-exec-team"), ("plan", "core-exec-team", "plan:core-exec-team")] {
                    _ = skills(["page": p, "id": id])
                    a.expect(wait(4) { page() == word }, page() ?? "none")
                }
                Thread.sleep(forTimeInterval: 1)
                a.expectEqual((try? FileManager.default.contentsOfDirectory(atPath: home + "/Development")) ?? [], [])
                a.expect(!FileManager.default.fileExists(atPath: home + "/.lampboard/catalog"), "nothing was written")
            },
            TestCase("a first conversation: questions answered, a proposal changed into version 2, a yes with one row unticked") { a in
                guard ready() else { return a.fail("no instance") }
                func iv() -> [String: Any] { hub()["interview"] as? [String: Any] ?? [:] }
                _ = wish(["interview": ["start": ["project": "bakery", "way": "ask"]]])
                a.expect(wait(4) { page() == "interview:first-bakery-0001" && iv()["stage"] as? String == "questions" }, "\(iv())")
                _ = wish(["interview": ["answers": ["q1": 0, "q2": 2, "q3": 0], "press": "answer"]])
                a.expect(wait(4) { iv()["stage"] as? String == "proposal" && iv()["version"] as? Int == 1 }, "\(iv())")
                // After Send the answers are the person's message in the chat (real use, 4 December 2026).
                a.expectEqual(iv()["answered"] as? String, "Who sells today? The shops, by phone\nWhat must never happen? Both\nHow much do you want to see? Only decisions")
                _ = wish(["interview": ["change": "Somebody for the bakeries", "press": "change"]])
                a.expect(wait(4) { iv()["version"] as? Int == 2 }, "\(iv())")
                a.expectEqual(iv()["said"] as? [String], ["Somebody for the bakeries"])
                _ = wish(["interview": ["untick": "k1", "press": "choose"]])
                a.expect(wait(4) { iv()["stage"] as? String == "making" }, "\(iv())")
                a.expectEqual((iv()["asked"] as? [String])?.filter { $0 != "state" }, ["start", "answer", "change", "choose"])
                _ = wish(["interview": ["refuse": "the proposal is version 3 now: answer that one", "press": "no"]])
                a.expect(wait(4) { (iv()["why"] as? String)?.hasPrefix("the proposal is version 3") == true }, "\(iv())")
            },
            TestCase("the instance ends") { a in
                app.stop()
                a.expect(!app.isRunning, "it stopped")
            },
        ])
    }

    private static func wait(_ seconds: TimeInterval, until condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return condition()
    }
}
