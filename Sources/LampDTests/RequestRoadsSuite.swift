import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// A request read and answered from the phone and the Mac (docs/10): the same step as the
/// terminal's, the same refusals, and an app that knows no forms keeps its plain choices.
enum RequestRoadsSuite {

    typealias Q = RequestCircuitSuite
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    final class Lines: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [String] = []
        func add(_ line: String) -> Bool { lock.lock(); kept.append(line); lock.unlock(); return true }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return kept }
    }

    static func source(_ lampd: RealLampD) -> NodeSource {
        NodeSource(identity: F.node, mode: .files, paths: Q.desk(lampd).paths, version: "test", startedAt: t0)
    }

    static func ask(_ source: NodeSource, _ request: V1Request, _ role: V1Role = .action) -> V1Reply? {
        guard let bytes = try? V1Codec.encode(V1ClientMessage(id: 1, request)) else { return nil }
        var service = V1Service(source: source, peer: V1Peer(device: "phone", role: role))
        _ = service.receive(V1Frame.encode((try? V1Codec.encode(V1ClientMessage(id: 0, .hello(protocol: V1Protocol.version, client: "test")))) ?? []), at: t0)
        var reader = V1FrameReader()
        reader.push(service.receive(V1Frame.encode(bytes), at: Date()))
        return (try? reader.next()).flatMap { $0 }.flatMap { try? V1Codec.decodeReply($0).reply }
    }

    static func act(_ source: NodeSource, _ item: String, _ response: String, role: V1Role = .action) -> V1Failure? {
        if case .error(let failure)? = ask(source, .item(RegistroAction(item: item, verb: .respond, response: Q.json(response))), role) { return failure }
        return nil
    }

    /// As the phone reads the row, at a moment fixed by what is there: the last line of the Registro or
    /// the rows' file, whichever is later, so that no clock of a loaded machine moves it.
    static func facts(_ source: NodeSource, _ item: String, now: Date? = nil) -> RequestFacts? {
        let rows = (try? FileManager.default.attributesOfItem(atPath: source.paths.rowsFile)[.modificationDate]) as? Date
        let last = RegistroStore(paths: source.paths).load().events.last?.at
        let at = now ?? [rows, last].compactMap { $0 }.max() ?? t0
        let payload = source.inbox(at: at)
        return ((payload?.rows ?? []) + (payload?.more ?? [])).first { $0.id == item }?.facts?.request
    }

    static func whole(_ source: NodeSource, _ item: String) -> RequestFacts? {
        var data = Data()
        for _ in 0..<40 {
            guard case .piece(let piece)? = ask(source, .request(ItemRequestFetch(item: item, offset: data.count)), .read),
                  let part = piece.data.flatMap({ Data(base64Encoded: $0) }) else { return nil }
            data += part
            if piece.last == true { return try? JSONDecoder().decode(RequestFacts.self, from: data) }
        }
        return nil
    }

    static let suite = TestSuite("lampd: requests, from the phone and the Mac", [

        TestCase("the phone reads a form beside its row, answers it, and the row says it is answered; the read key reads and does not answer") { t in
            guard let lampd = RealLampD(t) else { return }
            t.expectEqual(Q.file(lampd, "q", Q.form).code, 0)
            let source = source(lampd)
            let read = facts(source, "q")
            t.expectEqual([read?.v.description, read?.kind, read?.state, read?.title], ["1", "ask_user_questions", "pending", "Before the launch"])
            t.expectEqual(source.inbox(at: Date())?.can?.contains("request"), true)
            let row = source.inbox(at: Date())?.rows.first { $0.id == "q" }
            t.expectEqual(Set(row?.facts?.verbs ?? []).isSuperset(of: ["respond", "skip", "dismiss"]), true)
            t.expectEqual(act(source, "q", "{}", role: .read)?.code, .forbidden)
            // A-I04: an option or a question that is not there, from a phone that has an older form.
            for (answer, sentence) in [(#"{"questionId":"scope","optionIds":["gone"]}"#, "Unknown optionId for question scope: gone"), (#"{"questionId":"gone","otherText":"x"}"#, "Unknown questionId: gone"),
                                       (#"{"questionId":"scope","optionIds":["all","some"]}"#, "Question scope only allows one answer")] {
                let no = act(source, "q", #"{"answers":[{"questionId":"price","otherText":"20"},\#(answer)]}"#)
                t.expect(no?.message.contains(sentence) == true && no?.refusal?.code == .invalid, "\(sentence): \(String(describing: no))")
            }
            let bad = act(source, "q", #"{"answers":[{"questionId":"price","otherText":"120"}]}"#)
            t.expect(bad?.message.contains("Question price takes 99 or less") == true && bad?.refusal?.code == .invalid, "\(String(describing: bad))")
            t.expectNil(act(source, "q", #"{"answers":[{"questionId":"price","otherText":"20"},{"questionId":"scope","optionIds":["all"]}]}"#))
            t.expectEqual(Q.row(lampd, "q")?.state, .answered)
            t.expectEqual(Q.row(lampd, "q")?.resolvedBy, "phone")
            t.expectEqual(Q.state(lampd)["q"]?.closedBy, "phone")
            t.expectEqual(facts(source, "q")?.state, "answered")
        },

        TestCase("the Mac answers over its link; what is refused comes back with its code, and the page is not told it was sent") { t in
            guard let lampd = RealLampD(t) else { return }
            t.expectEqual(Q.file(lampd, "c", Q.confirm).code, 0)
            let said = Lines()
            let link = MacLinkClient(paths: Q.desk(lampd).paths, write: { said.add($0) })
            func send(_ verb: RegistroAction.Verb, _ response: String? = nil, text: String? = nil) -> NodeToMac? {
                let before = said.all.count
                link.take(MacNodeLink.encode(MacToNode(item: RegistroAction(item: "c", verb: verb, text: text, response: response.map(Q.json)), at: Date())) ?? "")
                return said.all.count > before ? said.all.last.flatMap { MacNodeLink.decode(NodeToMac.self, $0) } : nil
            }
            t.expect(send(.respond, #"{"decision":"reject"}"#)?.refused?.why.contains("a reason is needed") == true, "said back")
            t.expectNil(send(.respond, #"{"decision":"reject","reason":"Two typos"}"#))
            t.expectEqual(Q.row(lampd, "c")?.state, .rejected)
            t.expectEqual(Q.row(lampd, "c")?.resolvedBy, "mac")
            t.expectNil(send(.respond, #"{"decision":"reject","reason":"Two typos"}"#), "the same again, on a link that broke: taken")
            let other = send(.respond, #"{"decision":"accept"}"#)?.refused
            t.expectEqual(other?.code, .alreadyAnswered)
            t.expectEqual(other?.by, ItemWords.device("mac"))
            t.expect(send(.respond)?.refused?.why.contains("carries its response") == true || said.all.isEmpty == false, "a line without its response is none")
        },

        TestCase("skip and set aside, from a device: told to the agent, the second set aside no harm, and the plain facts say so") { t in
            guard let lampd = RealLampD(t) else { return }
            for id in ["a", "b"] { t.expectEqual(Q.file(lampd, id, Q.boxes.replacingOccurrences(of: "Which", with: id)).code, 0) }
            let source = source(lampd)
            func action(_ id: String, _ verb: RegistroAction.Verb, cancel: Bool? = nil) -> V1Failure? {
                if case .error(let failure)? = ask(source, .item(RegistroAction(item: id, verb: verb, text: "Later", cancel: cancel))) { return failure }
                return nil
            }
            t.expectNil(action("a", .dismiss))
            t.expectNil(action("a", .dismiss))
            t.expectEqual(facts(source, "a")?.dismissed, true)
            t.expectEqual(Q.state(lampd)["a"]?.thread.count, 1)
            t.expect(action("b", .skip, cancel: true)?.message.contains("only questions are cancelled") == true, "cancel is for questions")
            t.expectNil(action("b", .skip))
            t.expectEqual(facts(source, "b")?.state, "cancelled")
            t.expect(Q.state(lampd)["b"].flatMap { AnswerCourier.message($0) }?.contains("Reason: Later") == true, "with the reason")
        },

        TestCase("an app that knows no forms: the same row, its plain choices and its words; a press there answers the form") { t in
            guard let lampd = RealLampD(t) else { return }
            t.expectEqual(Q.file(lampd, "q", Q.question("q", "Which?")).code, 0)
            let source = source(lampd)
            guard let row = source.inbox(at: Date())?.rows.first(where: { $0.id == "q" }), let data = try? JSONEncoder().encode(row) else { return t.fail("no row") }
            var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            t.expectEqual((object["options"] as? [[String: Any]])?.compactMap { $0["id"] as? String }, ["a", "b"])
            t.expect((object["facts"] as? [String: Any])?["request"] != nil, "a key beside the others")
            // As 2.6 reads it: the key is not there for it, and nothing else changed.
            var facts = object["facts"] as? [String: Any] ?? [:]
            facts["request"] = nil
            object["facts"] = facts
            let old = (try? JSONSerialization.data(withJSONObject: object)).flatMap { try? JSONDecoder().decode(RegistroInboxJSON.RowPayload.self, from: $0) }
            t.expectEqual(old?.title, "Which?")
            t.expectEqual(old?.facts?.request, nil)
            if case .error(let failure)? = ask(source, .item(RegistroAction(item: "q", verb: .answer, option: "b"))) { t.fail("\(failure)") }
            _ = try? desk(lampd).reconcile(Q.state(lampd), now: Date())
            t.expectEqual(Q.row(lampd, "q")?.state, .answered)
        },

        TestCase("a long form travels cut and says so; whole, it is asked for in pieces; many forms never pass a line of the Mac's link") { t in
            guard let lampd = RealLampD(t) else { return }
            let preview = String(repeating: "A line of the preview. ", count: 800)
            let things = (0..<60).map { #"{"id":"i\#($0)","label":"Image \#($0)","previewMarkdown":"\#(preview)"}"# }.joined(separator: ",")
            t.expectEqual(Q.file(lampd, "big", #"{"kind":"request_item_verdicts","payload":{"version":1,"prompt":"Judge.","items":[\#(things)]}}"#).code, 0)
            let source = source(lampd)
            let carried = facts(source, "big")
            t.expectEqual(carried?.cut, true)
            t.expect((carried?.size ?? 0) <= RequestFacts.rowBudget, "\(carried?.size ?? -1)")
            let all = whole(source, "big")
            t.expectEqual(all?.cut, nil)
            guard case .object(let fields)? = all?.payload, case .array(let items)? = fields["items"], case .object(let last)? = items.last else { return t.fail("not whole") }
            t.expectEqual(items.count, 60)
            t.expectEqual(last["previewMarkdown"], .string(preview))
            for n in 0..<12 { t.expectEqual(Q.file(lampd, "v\(n)", #"{"kind":"request_item_verdicts","payload":{"version":1,"prompt":"Judge \#(n).","items":[\#((0..<40).map { #"{"id":"i\#($0)","label":"Image \#($0)","previewMarkdown":"\#(String(preview.prefix(400)))"}"# }.joined(separator: ","))]}}"#).code, 0) }
            let payload = source.inbox(at: Date())
            let line = MacNodeLink.encode(NodeToMac(inbox: payload, at: Date()))
            t.expect(line != nil, "it fits a line")
            let forms = (payload?.rows ?? []).compactMap { $0.facts?.request }
            t.expectEqual(forms.count, 13, "every row says it has a form")
            t.expect(forms.reduce(0) { $0 + ($1.payload == nil ? 0 : $1.size) } <= RequestFacts.payloadBudget, "within the budget")
            t.expect(forms.contains { $0.payload != nil } && forms.contains { $0.payload == nil && $0.cut == true }, "the first whole, the rest asked for")
            if case .piece(let piece)? = ask(source, .request(ItemRequestFetch(item: "nope"))) { t.expect(piece.why != nil, "no such form") } else { t.fail("no answer") }
            if case .error(let failure)? = ask(source, .request(ItemRequestFetch(item: "big", offset: -1))) { t.expectEqual(failure.code, .badRequest) } else { t.fail("an offset is checked") }
        },

        TestCase("the Mac asks for a request whole on its link, in the pieces a picture comes in") { t in
            guard let lampd = RealLampD(t) else { return }
            t.expectEqual(Q.file(lampd, "q", Q.form).code, 0)
            let said = Lines()
            MacLinkClient(paths: Q.desk(lampd).paths, write: { said.add($0) }).take(MacNodeLink.encode(MacToNode(request: ItemRequestFetch(item: "q"), at: Date())) ?? "")
            let piece = said.all.last.flatMap { MacNodeLink.decode(NodeToMac.self, $0) }?.piece
            t.expectEqual(piece?.last, true)
            t.expectEqual(piece?.data.flatMap { Data(base64Encoded: $0) }.flatMap { try? JSONDecoder().decode(RequestFacts.self, from: $0) }?.title, "Before the launch")
            t.expectEqual(MacToNode(item: RegistroAction(item: "q", verb: .seen), request: ItemRequestFetch(item: "q"), at: Date()).problem, "a line from the Mac carries exactly one thing")
        },

        TestCase("the phone's words over ssh are the terminal's, quoted; a response past its size is refused before it is sent") { t in
            let words = NodeAction.itemArguments(RegistroAction(item: "q", verb: .respond, response: .object(["decision": .string("it's a no"), "x": .null])))
            t.expect(words.hasPrefix("respond --item ") && words.contains("--response ") && words.contains(NewSession.shellQuoted(#"{"decision":"it's a no","x":null}"#)) && words.hasSuffix("--device phone"), words)
            t.expect(NodeAction.itemArguments(RegistroAction(item: "q", verb: .skip, text: "Later", cancel: true)).hasSuffix("--reason 'Later' --cancel"), "skip")
            let big = Engine.JSON.string(String(repeating: "x", count: RegistroAction.maxResponse))
            t.expect(RegistroAction(item: "q", verb: .respond, response: big).problem?.contains("at most 512 KB") == true, "its size")
            t.expect(RegistroAction(item: "q", verb: .respond).problem != nil, "with none")
        },

        TestCase("two devices at once, one on the link and one on v1: one is first, the other is told who and what") { t in
            guard let lampd = RealLampD(t) else { return }
            t.expectEqual(Q.file(lampd, "c", Q.confirm).code, 0)
            let paths = Q.desk(lampd).paths, said = Q.Said(), done = DispatchGroup()
            for n in 0..<6 {
                done.enter()
                Thread.detachNewThread {
                    let action = RegistroAction(item: "c", verb: .respond, response: Q.json(n % 2 == 0 ? #"{"decision":"accept"}"# : #"{"decision":"reject","reason":"No"}"#))
                    let refused = (try? ItemDesk(paths: paths).take(action, device: "d\(n)", now: Date())) ?? nil
                    said.add(refused.map { "\($0.code?.rawValue ?? "-")" } ?? "taken")
                    done.leave()
                }
            }
            done.wait()
            let answers = RegistroStore(paths: paths).load().events.filter { if case .answered = $0.change { return true }; return false }
            t.expectEqual(answers.count, 1)
            t.expect(said.all.filter { $0 == "already_answered" }.count >= 3, "the other answer: \(said.all)")
            t.expectEqual(said.all.filter { !["taken", "already_answered"].contains($0) }, [])
        },

        TestCase("a pattern that never ends does not hold the desk: another answer goes through while it is stopped") { t in
            guard let lampd = RealLampD(t) else { return }
            let text = #"{"kind":"ask_user_questions","payload":{"version":1,"questionSet":{"schema":"lampboard.question_set.v1","questions":[{"id":"value","prompt":"V?","required":true,"answerMode":"text","textValidation":{"pattern":"(x+x+)+y"}}]}}}"#
            t.expectEqual(Q.file(lampd, "slow", text).code, 0)
            t.expectEqual(Q.file(lampd, "c", Q.confirm).code, 0)
            let done = DispatchGroup(), said = Q.Said()
            done.enter()
            let over = Q.Said()
            Thread.detachNewThread {
                said.add(Q.respond(lampd, "slow", #"{"answers":[{"questionId":"value","otherText":"\#(String(repeating: "x", count: 40))"}]}"#).err)
                over.add("over")
                done.leave()
            }
            // The desk's lock, looked at while the pattern runs: never held for as long as a pattern
            // may take. Not a time of a loaded machine's: the lock itself.
            let lock = RegistroStore(paths: Q.desk(lampd).paths).path + ".desk.lock"
            var heldSince: Date?, longest: TimeInterval = 0
            while over.all.isEmpty {
                let fd = open(lock, O_RDWR | O_CREAT, 0o600)
                let free = fd >= 0 && flock(fd, LOCK_EX | LOCK_NB) == 0
                if fd >= 0 {
                    flock(fd, LOCK_UN)
                    #if canImport(Glibc)
                    Glibc.close(fd)
                    #else
                    Darwin.close(fd)
                    #endif
                }
                if free { heldSince = nil } else { heldSince = heldSince ?? Date(); longest = max(longest, Date().timeIntervalSince(heldSince!)) }
                usleep(20_000)
            }
            t.expect(longest < 0.5, "the desk was held \(longest) s while a pattern ran")
            t.expectNil((try? ItemDesk(paths: Q.desk(lampd).paths).take(RegistroAction(item: "c", verb: .respond, response: Q.json(#"{"decision":"accept"}"#)), device: "mac", now: Date())) ?? nil)
            done.wait()
            t.expect(said.all.first?.contains("time limit") == true, "\(said.all)")
        },
    ])

    static func desk(_ lampd: RealLampD) -> RequestDesk { Q.desk(lampd) }
}
