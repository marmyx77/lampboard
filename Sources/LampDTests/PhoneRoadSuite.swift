import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// The phone's road to a team's pages (mock 8, D311), with the binary itself: `lampd
/// v1-stdio` as a paired phone reaches it, its reads; `lampd ask` as the phone's action
/// key runs it, its acts; the engine moved or not.
enum PhoneRoadSuite {

    /// A v1 channel to the binary, as the phone's read key opens it.
    final class Channel {
        let process = Process()
        private let input = Pipe(), output = Pipe()
        private var reader = V1FrameReader()
        private var next = 1

        init(_ c: CostCircuit, role: String = "read") {
            process.executableURL = URL(fileURLWithPath: c.binary)
            process.arguments = ["v1-stdio", "--device", "phone", "--role", role]
            process.environment = ["HOME": c.home, "LAMPBOARD_HOME": c.home, "PATH": "\(c.home)/bin:/usr/bin:/bin", "LAMPD_CLAUDE_ENGINE": "cli", "LAMPD_SYSTEMD_RUN": c.home + "/bin/systemd-run", "LAMPD_SYSTEMCTL": c.home + "/bin/systemctl", "TZ": "UTC"]
            process.standardInput = input
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            try? process.run()
            _ = ask(.hello(protocol: V1Protocol.version, client: "test"))
        }

        deinit {
            try? input.fileHandleForWriting.close()
            if process.isRunning { process.terminate() }
        }

        func ask(_ request: V1Request, within: TimeInterval = 20) -> V1Reply? {
            let id = next
            next += 1
            guard let json = try? V1Codec.encode(V1ClientMessage(id: id, request)) else { return nil }
            try? input.fileHandleForWriting.write(contentsOf: Data(V1Frame.encode(json)))
            let end = Date().addingTimeInterval(within)
            while Date() < end {
                if let frame = try? reader.next() {
                    if let message = try? V1Codec.decodeReply(frame), message.re == id { return message.reply }
                    continue
                }
                var bytes = [UInt8](repeating: 0, count: 1 << 16)
                let count = read(output.fileHandleForReading.fileDescriptor, &bytes, bytes.count)
                if count <= 0 { return nil }
                reader.push(Array(bytes.prefix(count)))
            }
            return nil
        }

        func team(_ ask: TeamAsk) -> TeamAnswer? {
            if case .team(let answer)? = self.ask(.team(ask)) { return answer }
            return nil
        }
    }

    /// `lampd ask` with one ask on its input, as the phone's action key runs it.
    static func act(_ c: CostCircuit, _ ask: TeamAsk, environment: [String: String] = [:]) -> (code: Int32, answer: TeamAnswer?) {
        guard let data = TeamWire.data(ask) else { return (-1, nil) }
        var args: [String: String] = [:]
        args.merge(environment) { _, new in new }
        guard let said = try? fedWith(c, ["ask"], data, environment: args) else { return (-1, nil) }
        return (said.code, TeamWire.read(TeamAnswer.self, Data(said.out.utf8)))
    }

    static func fedWith(_ c: CostCircuit, _ args: [String], _ data: Data, environment: [String: String]) throws -> (code: Int32, out: String) {
        let file = c.home + "/fed-\(UUID().uuidString)"
        try data.write(to: URL(fileURLWithPath: file))
        let process = Process(), out = Pipe()
        process.executableURL = URL(fileURLWithPath: c.binary)
        process.arguments = args
        process.environment = ["HOME": c.home, "LAMPBOARD_HOME": c.home, "PATH": "\(c.home)/bin:/usr/bin:/bin", "LAMPD_CLAUDE_ENGINE": "cli", "LAMPD_SYSTEMD_RUN": c.home + "/bin/systemd-run", "LAMPD_SYSTEMCTL": c.home + "/bin/systemctl", "TZ": "UTC"].merging(environment) { _, new in new }
        process.standardInput = FileHandle(forReadingAtPath: file)
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        try process.run()
        let said = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: said, as: UTF8.self))
    }

    static func with(_ name: String, _ body: @escaping (Assertions, CostCircuit) throws -> Void) -> TestCase { CrewSuite.with(name, body) }

    /// The phone's reads of a team's pages, answered as the service answers them, on a
    /// thread of lampd's (`LampDThread`): what each said, or nil when the thread never ended.
    static func readsOnLampdsThread(_ c: CostCircuit) -> [Bool]? {
        let asks: [TeamAsk] = [.goal(GoalAsk(.list)), .crew(CrewAsk(.team, project: "shop")), .crew(CrewAsk(.role, project: "shop", role: "cto")),
                               .spend(SpendAsk(.usage, period: "7d", by: .role, zone: "UTC")), .spend(SpendAsk(.caps))]
        final class Said: @unchecked Sendable { var oks: [Bool] = []; let done = DispatchSemaphore(value: 0) }
        let said = Said()
        let paths = c.paths
        LampDThread.start {
            for ask in asks {
                let answer = TeamAskDesk(paths: paths, caller: .person).answer(ask)
                // As the service sends it: the answer in a v1 reply.
                said.oks.append(answer.ok && (try? V1Codec.encode(V1ServerMessage(re: 1, .team(answer)))) != nil)
            }
            said.done.signal()
        }
        return said.done.wait(timeout: .now() + 60) == .success ? said.oks : nil
    }

    static let suite = TestSuite("lampd: a team's pages from a phone, with the binary", [
        with("the phone's reads are answered on a thread of lampd's: musl's 128 KB of stack died of them, the service and all (pk node, 30 November)") { t, c in
            CostLedgerSuite.transcript(c.paths, [CostLedgerSuite.line("m1", at: Date(), input: 150, cwd: c.folder)], folder: c.folder)
            _ = c.lampd(["round"])
            guard let oks = readsOnLampdsThread(c) else { return t.fail("the thread never ended") }
            t.expectEqual(oks, [true, true, true, true, true])
            t.expect(LampDThread.stackSize >= 8 << 20, "glibc's own size, not musl's")
        },
        with("the read key reads the team, a role, the goals and the caps, and the projects with how each role answers to another") { t, c in
            signal(SIGPIPE, SIG_IGN)
            let channel = Channel(c)
            guard case .crew(let team)? = channel.team(.crew(CrewAsk(.team, project: "shop"))) else { return t.fail("no team over v1") }
            t.expectEqual(team.team?.roles.map(\.slug).sorted(), ["ceo", "cfo", "cto"])
            guard case .crew(let page)? = channel.team(.crew(CrewAsk(.role, project: "shop", role: "cto"))) else { return t.fail("no role page over v1") }
            t.expectEqual(page.role?.role.slug, "cto")
            guard case .goal(let list)? = channel.team(.goal(GoalAsk(.list))) else { return t.fail("no projects over v1") }
            t.expectEqual(list.projects?.map(\.name), ["shop"])
            t.expectEqual(list.projects?.first?.bosses, ["cto": "ceo", "cfo": "cto"])
            t.expectEqual(list.projects?.first?.folder, c.folder)
            guard case .spend(let caps)? = channel.team(.spend(SpendAsk(.caps))) else { return t.fail("no caps over v1") }
            t.expectEqual(caps.ok, true)
        },
        with("the read key does nothing: a pause over it is refused before any desk, and the role is not held") { t, c in
            signal(SIGPIPE, SIG_IGN)
            let reply = Channel(c).ask(.team(.crew(CrewAsk(.pause, project: "shop", role: "cto"))))
            guard case .error(let failure)? = reply else { return t.fail("not refused: \(String(describing: reply))") }
            t.expectEqual(failure.code, .forbidden)
            t.expectEqual(CrewSuite.standing(c, "cto")?.holds.contains(.manual) == true, false)
        },
        with("the action key's ask pauses and resumes a role, and the read key then sees it") { t, c in
            signal(SIGPIPE, SIG_IGN)
            let paused = act(c, .crew(CrewAsk(.pause, project: "shop", role: "cto")))
            t.expectEqual(paused.code, 0, paused.answer?.words ?? "no answer")
            t.expectEqual(CrewSuite.standing(c, "cto")?.holds, [.manual])
            guard case .crew(let page)? = Channel(c).team(.crew(CrewAsk(.role, project: "shop", role: "cto"))) else { return t.fail("no page") }
            t.expectEqual(page.role?.role.holds, [.manual])
            t.expectEqual(act(c, .crew(CrewAsk(.resume, project: "shop", role: "cto"))).code, 0)
            t.expectEqual(CrewSuite.standing(c, "cto")?.holds, [])
        },
        with("from an agent's shell the same ask is refused and moves nothing; a goal set is refused, its measure is not") { t, c in
            signal(SIGPIPE, SIG_IGN)
            let refused = act(c, .crew(CrewAsk(.pause, project: "shop", role: "cto")), environment: CrewSuite.agent)
            t.expectEqual(refused.answer?.ok, false)
            t.expect(refused.answer?.words?.contains("only the person") == true, refused.answer?.words ?? "no words")
            t.expectEqual(CrewSuite.standing(c, "cto")?.holds.contains(.manual) == true, false)
            let set = act(c, .goal(GoalAsk(.set, project: "shop", edit: .init(text: "Sell more", measure: "orders", target: "200"))))
            t.expectEqual(set.answer?.ok, true, set.answer?.words ?? "")
            let agent = act(c, .goal(GoalAsk(.set, project: "shop", edit: .init(text: "Sell less"))), environment: CrewSuite.agent)
            t.expectEqual(agent.answer?.ok, false)
            let measured = act(c, .goal(GoalAsk(.set, project: "shop", edit: .init(current: "143"))), environment: CrewSuite.agent)
            t.expectEqual(measured.answer?.ok, true, measured.answer?.words ?? "")
            guard case .goal(let shown)? = Channel(c).team(.goal(GoalAsk(.show, project: "shop"))) else { return t.fail("no goal") }
            t.expectEqual(shown.goal?.text, "Sell more")
            t.expectEqual(shown.goal?.current, 143)
        },
        with("an ask lampd cannot read is refused with exit 2, and nothing is done") { t, c in
            let said = try fedWith(c, ["ask"], Data(#"{"crew":{"id":"x","verb":"pause","project":"shop","role":"cto","until":"never"}}"#.utf8), environment: [:])
            t.expectEqual(said.code, 2)
            t.expectEqual(CrewSuite.standing(c, "cto")?.holds.contains(.manual) == true, false)
        },
    ])
}
