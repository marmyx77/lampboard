import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// A role closes its own work: the run that has it says it is done with `lampd item resolve`,
/// as Paperclip's assignee sets its issue done from its run; another role's run, and a run about
/// other work, are refused; what asks the person and was not handed over stays theirs.
enum WorkCloseSuite {

    typealias C = CheckoutSuite
    typealias E = EngineCircuitSuite
    static let t0 = WorkF.t0
    static let project = E.project

    static func entry(_ kind: ItemKind, _ more: [RegistroEvent.Change] = []) -> RegistroState.Entry? {
        let item = RegistroItem(id: "w", kind: kind, title: "T", owner: ItemOwner(project: "shop", role: "qa"), account: "default", author: "ceo", source: ItemSource(text: "x", via: "t"), createdAt: t0)
        return RegistroState(events: [RegistroEvent(at: t0, .created(item))] + more.map { RegistroEvent(at: t0 + 1, $0) })["w"]
    }

    static func verdict(_ p: LampDPaths, _ item: String, _ run: Engine.Run) -> WorkCloser.Verdict? {
        try? Store.open(p).read { tx in try WorkCloser.verdict(tx, item, project: run.project ?? "", role: run.role ?? "", run: run.id, paths: p) }
    }

    // MARK: the real lampd

    /// One agent for every role: it reads which work it was woken for, and does what its id says.
    static func agent(_ c: CostCircuit) {
        let l = c.binary
        _ = TaskRunnerSuite.script(in: c.home + "/bin", "claude", """
            prompt=$(cat); printf '%s\\n' "$prompt" >> "\(c.home)/told"
            id=$(printf '%s\\n' "$prompt" | sed -n 's/.*piece of work[a-z ]* is \\([a-z0-9-]*\\)[.,].*/\\1/p' | head -1)
            role=$(printf '%s\\n' "$prompt" | sed -n 's/^You are \\([a-z]*\\) of .*/\\1/p' | head -1)
            say() { said=$("$@" 2>&1); code=$?; echo "$role $id: $* => $(echo "$said" | tr '\\n' ' ')[$code]" >> "\(c.home)/heard"; }
            case "$id" in
              w-*|p-*) say \(l) item resolve --item "$id" --by "$role" --result "Done." ;;
              q-*) say \(l) item resolve --item "$id" --by "$role" --result "Done."; say \(l) work review --item "$id" ;;
              # The word refused, and review refused with nothing put to the person: it puts the page on a card, then sends it (J4).
              r-*) say \(l) item resolve --item "$id" --by "$role" --result "Done."; say \(l) work review --item "$id"; printf 'The page\\n' > page.md
                   say \(l) item new --project \(project) --request '{"kind":"request_confirmation","payload":{"version":1,"prompt":"Approve the page?","qualityReview":{"key":"page","task":"'"$id"'"},"target":{"type":"file","folder":"'"$PWD"'","path":"page.md"}}}'
                   say \(l) work review --item "$id" ;;
              b-*|c-*) say \(l) item resolve --item a-held --by "$role" --result "Mine now."; say \(l) item resolve --item "$id" --by "$role" --result "Done." ;;
              x-*) say \(l) work assign --item q-dir --to cto ;;
            esac
            \(CostCircuit.ended(1))
            """)
    }

    static func heard(_ c: CostCircuit) -> [String] {
        ((try? String(contentsOfFile: c.home + "/heard", encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    static func item(_ c: CostCircuit, _ id: String, _ kind: ItemKind) {
        TeamSuite.write(c.paths, ["new", "--kind", kind.rawValue, "--project", project, "--role", "ceo", "--title", "Work \(id)", "--id", id], at: Date().addingTimeInterval(-600))
    }

    /// Rounds until each of these is where it is wanted, or a minute and a half.
    static func until(_ c: CostCircuit, _ wanted: [String: String]) -> Bool {
        c.until(180) {
            E.round(c)
            return wanted.allSatisfy { WorkCircuitSuite.work(c, $0.key).hasPrefix($0.value) }
        }
    }

    static func with(_ t: Assertions, _ body: (CostCircuit) throws -> Void) {
        WorkCircuitSuite.with(t) { c in
            agent(c)
            t.expectEqual(c.lampd(["team", "roles", "--project", project, "on"]).code, 0)
            try body(c)
        }
    }

    static let suite = TestSuite("lampd: a role closes its own work", [

        TestCase("the rule: the run that has it settles its work; what asks the person, not handed over, stays theirs; a problem is its check's") { t in
            for kind in [ItemKind.decided, .delivered, .readyToTry, .blocked, .quotaExhausted] {
                t.expect(entry(kind)?.settleRefusal != nil, "not the holder: the person's word first (\(kind))")
                t.expectNil(entry(kind)?.settleRefusal(holder: true), "its holder (\(kind))")
            }
            for kind in [ItemKind.question, .onlyYou] {
                t.expect(entry(kind)?.settleRefusal(holder: true)?.contains("only their answer settles it") == true, kind.rawValue)
                t.expectNil(entry(kind)?.settleRefusal(holder: true, handedOver: true), "the person gave it as work (\(kind))")
                t.expectNil(entry(kind, [.answered(item: "w", option: nil, text: "yes", seq: nil, device: "phone")])?.settleRefusal(holder: true), "answered (\(kind))")
            }
            t.expectEqual(entry(.problem)?.settleRefusal(holder: true, handedOver: true), "its check closes it, not a word")
            t.expectEqual(entry(.decided, [.closed(item: "w", reason: .notNow, by: "phone")])?.settleRefusal(holder: true), "it is closed already")
            // voce, with the hold of another item, keeps the rule of any item.
            let state = RegistroState(events: [RegistroEvent(at: t0, .created(RegistroItem(id: "w", kind: .decided, title: "T", owner: ItemOwner(project: "shop", role: "qa"),
                                                                                                  account: "default", author: "ceo", source: ItemSource(text: "x", via: "t"), createdAt: t0)))])
            func voce(_ hold: WorkCloser.Hold?) -> String {
                if case .failed(let why) = RegistroCommand.voce(["resolve", "--item", "w", "--by", "qa"], now: t0 + 2, state: state, hold: hold) { return why }
                return "wrote"
            }
            t.expectEqual(voce(WorkCloser.Hold(item: "w", handedOver: false)), "wrote")
            t.expect(voce(WorkCloser.Hold(item: "other", handedOver: false)).contains("the person has said nothing"))
            t.expect(voce(nil).contains("the person has said nothing"))
        },

        // theirs (adapted): server/src/__tests__/issue-agent-mutation-ownership-routes.test.ts › agent issue mutation checkout ownership › allows the checked-out owner with the matching run id to patch and update documents
        TestCase("which run has it: its role's run that holds it or was woken for it; another role's, another of the same role's going, and a run about other work, are refused") { t in
            WorkF.with(t) { p in
                C.team(p, items: ["a", "b"])
                t.expectEqual(C.assign(p, "a", "cto"), 0)
                let one = C.going(p, "one", role: "cto", item: "a"), other = C.going(p, "two", role: "cto", item: "b"), qa = C.going(p, "three", role: "qa", item: "a")
                let director = C.going(p, "four", role: "ceo", item: "b")
                t.expectEqual(verdict(p, "a", one), .holder(.init(item: "a", handedOver: true)), "woken for it, not taken yet")
                t.expectEqual(C.work(p, ["take", "--item", "a"], as: one).code, 0)
                t.expectEqual(verdict(p, "a", one), .holder(.init(item: "a", handedOver: true)), "in its hands")
                guard case .refused(let theirs)? = verdict(p, "a", qa), case .refused(let elsewhere)? = verdict(p, "a", other) else { return t.fail("not refused") }
                t.expect(theirs.contains("cto's work"), theirs)
                t.expect(elsewhere.contains("in the hands of one#1"), elsewhere)
                t.expectEqual(verdict(p, "a", director), .unknown, "the director keeps the rule of any item")
                try Store.open(p).write { tx in
                    _ = try tx.move(Engine.Run.self, "one#1", seen: .running, event: .exited, by: "check")
                    _ = try tx.move(Engine.Run.self, "one#1", seen: .settling, event: .succeed, by: "check")
                }
                guard case .refused(let notHers)? = verdict(p, "a", other) else { return t.fail("a run about b") }
                t.expect(notHers.contains("lampd work take --item a"), notHers)
                t.expectEqual(C.work(p, ["take", "--item", "a"], as: other).code, 0)
                t.expectEqual(verdict(p, "a", other), .holder(.init(item: "a", handedOver: true)), "taken as a switch, it is its own")
                t.expectEqual(verdict(p, "b", other), .unknown, "b is nobody's work yet")
                t.expectEqual(C.work(p, ["review", "--item", "a"], as: other).code, 3, "a question the person handed over is no review path")
            }
        },

        TestCase("the real lampd: work of each kind the person gives a role, its run says it is done, and the work is done at once") { t in
            with(t) { c in
                let kinds: [ItemKind] = [.decided, .delivered, .readyToTry, .blocked, .question, .onlyYou]
                for kind in kinds {
                    let id = "w-" + kind.rawValue.replacingOccurrences(of: "_", with: "")
                    item(c, id, kind)
                    t.expectEqual(c.lampd(["work", "assign", "--item", id, "--to", "cto"]).code, 0, id)
                }
                let ids = kinds.map { "w-" + $0.rawValue.replacingOccurrences(of: "_", with: "") }
                t.expect(until(c, Dictionary(uniqueKeysWithValues: ids.map { ($0, "done") })), "\(ids.map { WorkCircuitSuite.work(c, $0) }) \(heard(c)) \(WorkCircuitSuite.wakes(c))")
                // The agent writes what it heard after its word returned: the work can be done a moment before that line.
                t.expect(c.until(30) { ids.allSatisfy { id in heard(c).contains { $0.hasPrefix("cto \(id): ") } } }, "\(heard(c))")
                let state = RegistroStore(paths: c.paths).state()
                for id in ids {
                    t.expect(heard(c).contains { $0.hasPrefix("cto \(id): ") && $0.hasSuffix("[0]") }, "\(id): \(heard(c))")
                    t.expectEqual([state[id]?.closed?.reason.rawValue, state[id]?.settledBy, state[id]?.result], ["resolved", "cto", "Done."], id)
                    t.expectNil(state[id]?.answer, "nobody answered for the person")
                }
                t.expect(E.told(c).contains("lampd item resolve --item w-decided --by cto --result"), "it is taught the verb that works")
            }
        },

        // The live box's case on p-alpha: the person could not settle a decision they wrote themselves.
        TestCase("the real lampd: the person settles their own item, a decision or one given as work; an agent outside a run still waits for their word") { t in
            with(t) { c in
                for id in ["b19", "b20"] {
                    let made = c.lampd(["item", "new", "--kind", "decided", "--project", project, "--title", "Work \(id)", "--id", id])
                    t.expectEqual(made.code, 0, made.out + made.err)
                }
                let agent = c.lampd(["item", "resolve", "--item", "b20", "--result", "Mine."], environment: ["CLAUDECODE": "1"])
                t.expect(agent.code != 0 && agent.err.contains("the person has said nothing"), agent.out + agent.err)
                let own = c.lampd(["item", "resolve", "--item", "b19", "--result", "Done."])
                t.expectEqual(own.code, 0, own.out + own.err)
                t.expectEqual(RegistroStore(paths: c.paths).state()["b19"]?.closed?.reason, .resolved)
                t.expectEqual(c.lampd(["work", "assign", "--item", "b20", "--to", "qa", "--backlog"]).code, 0)
                let given = c.lampd(["item", "resolve", "--item", "b20", "--result", "Done."])
                t.expectEqual(given.code, 0, given.out + given.err)
                t.expectEqual(WorkCircuitSuite.work(c, "b20"), "done qa -", "its work follows at once")
            }
        },

        // The collaudo box's case on p-alpha: work the person wrote with no role, given to the director.
        TestCase("the real lampd: the person writes work with no role, or a decision, and gives it to the director; the director's run says it is done") { t in
            with(t) { c in
                for (id, kind) in [("p-norole", "question"), ("p-decided", "decided")] {
                    let made = c.lampd(["item", "new", "--kind", kind, "--project", project, "--title", "Work \(id)", "--id", id])
                    t.expectEqual(made.code, 0, made.out + made.err)
                    t.expectNil(RegistroStore(paths: c.paths).state()[id]?.item.owner.role, "no role")
                    t.expectEqual(c.lampd(["work", "assign", "--item", id, "--to", "ceo"]).code, 0, id)
                }
                t.expect(until(c, ["p-norole": "done", "p-decided": "done"]), "\(WorkCircuitSuite.work(c, "p-norole")) \(WorkCircuitSuite.work(c, "p-decided")) \(heard(c))")
                t.expect(c.until(30) { ["p-norole", "p-decided"].allSatisfy { id in heard(c).contains { $0.hasPrefix("ceo \(id): ") } } }, "\(heard(c))")
                for id in ["p-norole", "p-decided"] {
                    let said = heard(c).first { $0.hasPrefix("ceo \(id): ") } ?? "nothing heard"
                    t.expect(said.hasSuffix("[0]"), said)
                    t.expectEqual(RegistroStore(paths: c.paths).state()[id]?.settledBy, "ceo", id)
                }
            }
        },

        TestCase("the real lampd: the person's question the director gave a role stays theirs; a review wanting refuses the word; both wait in review, and the answer ends the first") { t in
            with(t) { c in
                item(c, "q-dir", .question)
                item(c, "x-start", .decided)
                item(c, "r-page", .decided)
                t.expectEqual(c.lampd(["work", "assign", "--item", "x-start", "--to", "ceo"]).code, 0)
                t.expect(until(c, ["q-dir": "in_review cto"]), "\(WorkCircuitSuite.work(c, "q-dir")) \(heard(c))")
                let refused = heard(c).first { $0.hasPrefix("cto q-dir: ") && $0.contains("item resolve") } ?? "nothing heard"
                t.expect(refused.contains("only their answer settles it") && !refused.hasSuffix("[0]"), refused)
                t.expect(E.told(c).contains("It asks the person: only their answer settles it."), "its run is told so")
                t.expect(RegistroStore(paths: c.paths).state()["q-dir"]?.isOpen == true, "still the person's")
                WorkF.answer(c.paths, "q-dir", at: Date())
                t.expect(until(c, ["q-dir": "done"]), WorkCircuitSuite.work(c, "q-dir"))
                // A review the person must give: the word is refused, the hand-over is taken.
                let required = c.lampd(["item", "require", "--item", "r-page", "--deliverable", "page=Page"])
                t.expectEqual(required.code, 0, required.out + required.err)
                t.expectEqual(c.lampd(["work", "assign", "--item", "r-page", "--to", "cto"]).code, 0)
                t.expect(until(c, ["r-page": "in_review cto"]), "\(WorkCircuitSuite.work(c, "r-page")) \(heard(c))")
                let wanting = heard(c).first { $0.hasPrefix("cto r-page: ") && $0.contains("item resolve") } ?? "nothing heard"
                t.expect(wanting.contains("review is wanting") && !wanting.hasSuffix("[0]"), wanting)
                // Nothing put to the person, review is refused too; with the page on a card, it is taken (J4).
                let sends = heard(c).filter { $0.hasPrefix("cto r-page: ") && $0.contains(" work review --item r-page =>") }
                t.expect(sends.first.map { $0.contains("invalid_issue_disposition") && $0.contains("qualityReview") && !$0.hasSuffix("[0]") } == true, "\(sends)")
                let card = heard(c).first { $0.hasPrefix("cto r-page: ") && $0.contains(" item new --project ") } ?? "no card"
                t.expect(card.hasSuffix("[0]"), card)
                t.expect(sends.count >= 2 && sends[1].hasSuffix("[0]"), "\(sends)")
                // Carried into cto's conversation, known by now, it left the person's list (G3): it is not done for that (E-R16).
                let page = RegistroStore(paths: c.paths).state()["r-page"]
                t.expect(page?.settledAt == nil && [nil, .given].contains(page?.closed?.reason), "\(String(describing: page?.closed)) \(page?.log.map(\.text) ?? [])")
                E.round(c, 2)
                t.expect(WorkCircuitSuite.work(c, "r-page").hasPrefix("in_review cto"), WorkCircuitSuite.work(c, "r-page"))
            }
        },

        TestCase("the real lampd: another role's run, and a run about other work, are refused on work the person gave and spoke on; each closes its own") { t in
            with(t) { c in
                for id in ["a-held", "b-qa", "c-cto"] { item(c, id, .decided) }
                t.expectEqual(c.lampd(["work", "assign", "--item", "a-held", "--to", "cto", "--backlog"]).code, 0)
                // The person's word on it: by the rule of any item, any agent could settle it now.
                try RegistroStore(paths: c.paths).append([RegistroEvent(at: Date(), .given(item: "a-held", to: "\(project)/cto"))])
                t.expectEqual(c.lampd(["work", "assign", "--item", "b-qa", "--to", "qa"]).code, 0)
                t.expect(until(c, ["b-qa": "done"]), "\(WorkCircuitSuite.work(c, "b-qa")) \(heard(c))")
                t.expectEqual(c.lampd(["work", "assign", "--item", "c-cto", "--to", "cto"]).code, 0)
                t.expect(until(c, ["c-cto": "done"]), "\(WorkCircuitSuite.work(c, "c-cto")) \(heard(c))")
                let qa = heard(c).first { $0.hasPrefix("qa b-qa: ") && $0.contains("a-held") } ?? "nothing heard"
                let cto = heard(c).first { $0.hasPrefix("cto c-cto: ") && $0.contains("a-held") } ?? "nothing heard"
                t.expect(qa.contains("it is cto's work") && !qa.hasSuffix("[0]"), qa)
                let rows = (try? Store.open(c.paths).read { tx in try tx.all(Engine.Run.self, order: "createdAt").map { r in "\(r.id) \(r.role ?? "-") exec-item \(try tx.get(Engine.Execution.self, r.execution)?.item ?? "-")" } }) ?? []
                t.expect(cto.contains("it is not this run's work") && !cto.hasSuffix("[0]"), cto + " \(rows) \(WorkCircuitSuite.wakes(c))")
                t.expectNil(RegistroStore(paths: c.paths).state()["a-held"]?.settledAt, "nobody settled it")
                t.expect(!WorkCircuitSuite.work(c, "a-held").hasPrefix("done"), "its run left no word: it is not done (E-R16) \(WorkCircuitSuite.work(c, "a-held"))")
            }
        },
    ])
}
