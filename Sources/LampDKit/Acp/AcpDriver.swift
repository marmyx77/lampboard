import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// One ACP session, from the handshake to its last turn (`AcpRun`). The events — what
/// lampd writes, what the bridge answers — are taken one at a time on one thread.
final class AcpDriver: @unchecked Sendable {
    typealias Message = AcpChannel.Message

    enum Event {
        case message(id: String?, text: String)
        case interrupt(id: String)
        case end
        case turnDone(Message)
        case closed
        case violation(String)
    }

    struct Mail { var id: String?; var text: String }

    let channel: AcpChannel
    let plan: AcpPlan
    let servers: [String: Any]?
    let out: AcpOutput
    let folder: String

    private let lock = NSLock()
    private let ready = DispatchSemaphore(value: 0)
    private var events: [Event] = []
    /// From the moment the asked mode is set, a mode said otherwise ends the run.
    private var enforcing = false
    private var resultThisTurn = false
    /// Its run was ended by lampd: nothing the bridge says after counts.
    private var over = false
    private(set) var session: String?
    private var steering = false

    init(channel: AcpChannel, plan: AcpPlan, servers: [String: Any]?, out: AcpOutput, folder: String) {
        self.channel = channel
        self.plan = plan
        self.servers = servers
        self.out = out
        self.folder = folder
    }

    func push(_ event: Event) {
        lock.lock()
        events.append(event)
        lock.unlock()
        ready.signal()
    }

    private func next() -> Event {
        ready.wait()
        lock.lock()
        defer { lock.unlock() }
        return events.removeFirst()
    }

    private func with<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    // MARK: the run

    func run(_ child: RunSpawn) -> Int32 {
        channel.onRequest = { [unowned self] in self.asked($0) }
        channel.onNotification = { [unowned self] in self.told($0) }
        channel.onClose = { [unowned self] in self.push(.closed) }
        thread { self.channel.read(child.output, lineLimit: RunLimits().lineLimit) }
        thread { Self.pass(child.errors) }
        var code: Int32 = 0
        if let failure = start() {
            out.line(failure.record)
            code = failure.code
        } else {
            thread { self.readInput() }
            code = loop()
        }
        close(child.input)
        Self.settle(child)
        return code
    }

    struct Failure { var record: [String: Any]; var code: Int32 }

    /// The handshake: nil when the session is open in the asked mode.
    func start() -> Failure? {
        func startup(_ why: String) -> Failure { Failure(record: AcpRecord.startupFailure(why), code: 2) }
        let initialize: Message = ["protocolVersion": 1, "clientInfo": ["name": "lampd", "version": LampDVersion.current],
                                   "clientCapabilities": ["fs": ["readTextFile": false, "writeTextFile": false], "terminal": false]]
        guard let hello = channel.call("initialize", initialize, timeout: AcpRun.handshake) else {
            return startup("the ACP agent did not answer in \(Int(AcpRun.handshake)) s")
        }
        guard let agent = hello["result"] as? Message else { return startup("the ACP agent refused to start: \(Self.words(hello))") }
        steering = ((agent["_meta"] as? Message)?["steering"] as? Message)?["supported"] as? Bool == true
        let capabilities = (agent["agentCapabilities"] as? Message)?["sessionCapabilities"] as? Message
        var params: Message = ["cwd": folder, "mcpServers": [Any](), "_meta": plan.meta(mcpServers: servers)]
        let method: String
        if let resume = plan.resume {
            params["sessionId"] = resume
            method = capabilities?["resume"] != nil ? "session/resume" : "session/load"
        } else { method = "session/new" }
        guard let opened = channel.call(method, params, timeout: AcpRun.handshake) else {
            return startup("the ACP agent did not open a session in \(Int(AcpRun.handshake)) s")
        }
        guard let result = opened["result"] as? Message else {
            let error = opened["error"] as? Message
            let kind = AcpFailure.kind(code: (error?["code"] as? NSNumber)?.intValue, message: Self.words(opened), resuming: plan.resume != nil)
            // A sign-in and a lost conversation are the run's to say, as on the command line.
            guard kind != .other else { return startup("the ACP agent did not open a session: \(Self.words(opened))") }
            return Failure(record: AcpRecord.failedResult(AcpFailure.words(kind, message: Self.words(opened), session: plan.resume), session: plan.resume), code: 1)
        }
        session = result["sessionId"] as? String ?? plan.resume
        guard let session else { return startup("the ACP agent named no session") }
        let set = channel.call("session/set_mode", ["sessionId": session, "modeId": plan.mode.rawValue], timeout: AcpRun.handshake)
        guard set?["result"] != nil else {
            return startup("the session could not be put in mode \(plan.mode.rawValue): \(set.map(Self.words) ?? "no answer")")
        }
        with { enforcing = true }
        return nil
    }

    /// Takes the events until the last turn is over and nothing more will come.
    func loop() -> Int32 {
        var queue: [Mail] = [], turn = false, ended = false, code: Int32 = 0
        // What was given its own turn: an interrupt that follows it says «now», not «cancel».
        var prompted: Set<String> = []
        func prompt(_ mail: Mail) {
            turn = true
            if let id = mail.id { prompted.insert(id) }
            with { resultThisTurn = false }
            if let id = mail.id { out.line(AcpRecord.taken(id, text: mail.text, session: session)) }
            channel.request("session/prompt", ["sessionId": session ?? "", "prompt": [["type": "text", "text": mail.text]]]) { [unowned self] in
                self.push(.turnDone($0))
            }
        }
        while true {
            switch next() {
            case .message(let id, let text):
                if turn { queue.append(Mail(id: id, text: text)) } else { prompt(Mail(id: id, text: text)) }
            case .interrupt(let id):
                if let at = queue.firstIndex(where: { $0.id == id }) {
                    // Said now: into the turn that runs.
                    let mail = queue.remove(at: at)
                    if turn, steer(mail) {} else { queue.insert(mail, at: 0) }
                } else if prompted.contains(id) {
                    // Its turn came before its interrupt did: it is said now already.
                    out.line(AcpRecord.controlResponse(id))
                } else {
                    if turn { channel.notify("session/cancel", ["sessionId": session ?? ""]) }
                    out.line(AcpRecord.controlResponse(id))
                }
            case .end: ended = true
            case .turnDone(let answer):
                turn = false
                if let failure = failed(answer) { out.line(failure); code = 1 }
            case .closed:
                if turn || !queue.isEmpty {
                    out.line(AcpRecord.failedResult("The ACP agent ended before its turn did.", session: session))
                    code = 1
                }
                return code
            case .violation(let why):
                // Its last word is this, whatever the bridge says after.
                with { over = true }
                if turn { channel.notify("session/cancel", ["sessionId": session ?? ""]) }
                out.line(AcpRecord.failedResult(why, session: session))
                return 1
            }
            if !turn {
                if !queue.isEmpty { prompt(queue.removeFirst()) } else if ended { return code }
            }
        }
    }

    /// Into the running turn; false when it must wait for the next.
    private func steer(_ mail: Mail) -> Bool {
        guard steering else { return false }
        let answer = channel.call("_session/steering", ["sessionId": session ?? "", "prompt": [["type": "text", "text": mail.text]],
                                                         "_meta": ["steering": ["idleBehavior": "promptRequired"]]], timeout: AcpRun.steerWait)
        guard (answer?["result"] as? Message)?["outcome"] as? String == "injected" else { return false }
        if let id = mail.id { out.line(AcpRecord.taken(id, text: mail.text, session: session)) }
        return true
    }

    /// A turn that failed with no result of Claude Code's: its result, in words the
    /// command line's rules read.
    private func failed(_ answer: Message) -> [String: Any]? {
        guard answer["error"] != nil else { return nil }
        let words = Self.words(answer)
        let kind = AcpFailure.kind(code: ((answer["error"] as? Message)?["code"] as? NSNumber)?.intValue, message: words, resuming: false)
        // Claude Code said it already: its words stand.
        if with({ resultThisTurn }), kind == .other { return nil }
        return AcpRecord.failedResult(AcpFailure.words(kind, message: words, session: session), session: session)
    }

    // MARK: what the bridge asks and tells

    private func asked(_ request: Message) {
        guard let id = request["id"], let method = request["method"] as? String else { return }
        let params = request["params"] ?? [String: Any]()
        if method == "session/request_permission" {
            let refusal = AcpPermission.refusal(params as? Message ?? [:])
            channel.answer(id, result: refusal)
            out.line(AcpRecord.protocolLine(method, params, answer: refusal))
            return
        }
        // Its files and its terminal are its own: lampd offers neither.
        channel.answer(id, code: -32601, message: "lampd does not offer \(method)")
        out.line(AcpRecord.protocolLine(method, params, answer: "refused"))
    }

    private func told(_ note: Message) {
        guard let method = note["method"] as? String, !with({ over }) else { return }
        let params = note["params"] as? Message ?? [:]
        switch method {
        case "_claude/sdkMessage":
            guard let message = params["message"] as? Message else { return }
            if message["type"] as? String == "result" { with { resultThisTurn = true } }
            out.line(message)
            if let mode = message["permissionMode"] as? String { check(mode) }
        case "session/update":
            let update = params["update"] as? Message ?? [:]
            switch update["sessionUpdate"] as? String {
            case "current_mode_update": (update["currentModeId"] as? String).map(check)
            case "config_option_update":
                for case let option as Message in update["configOptions"] as? [Any] ?? [] where option["id"] as? String == "mode" {
                    (option["currentValue"] as? String).map(check)
                }
            default: break
            }
            out.line(AcpRecord.protocolLine(method, params))
        case "auth/status_update", "_auth/status_update":
            // Who is signed in is the account's; that it is, is the run's.
            out.line(AcpRecord.protocolLine(method, ["state": params["state"] ?? (params["authStatus"] as? Message)?["kind"] ?? "unknown"]))
        default:
            out.line(AcpRecord.protocolLine(method, params))
        }
    }

    private func check(_ mode: String) {
        guard with({ enforcing }), !plan.holds(mode: mode) else { return }
        push(.violation("The session's mode became «\(mode)», and its run was given «\(plan.mode.rawValue)»: it was stopped."))
    }

    // MARK: lampd's input

    /// Stream-json lines, or the whole of it as one message.
    func readInput() {
        var splitter = LineSplitter(limit: RunMail.maxBytes * 4)
        var all = Data()
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        while true {
            let count = buffer.withUnsafeMutableBytes { AcpIO.read(0, $0.baseAddress!, $0.count) }
            if count < 0, errno == EINTR { continue }
            if count <= 0 { break }
            if plan.streamInput { splitter.feed(buffer[0..<count]) { self.take($0) } } else { all.append(contentsOf: buffer[0..<count]) }
        }
        if plan.streamInput { splitter.finish { self.take($0) } } else { push(.message(id: nil, text: String(decoding: all, as: UTF8.self))) }
        push(.end)
    }

    private func take(_ line: String) {
        guard let record = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? Message else { return }
        switch record["type"] as? String {
        case "user":
            let content = (record["message"] as? Message)?["content"]
            let text = content as? String ?? (content as? [Any] ?? []).compactMap { ($0 as? Message)?["text"] as? String }.joined(separator: "\n")
            push(.message(id: record["uuid"] as? String, text: text))
        case "control_request":
            guard (record["request"] as? Message)?["subtype"] as? String == "interrupt", let id = record["request_id"] as? String else { return }
            push(.interrupt(id: id))
        default: break
        }
    }

    // MARK: around

    static func words(_ answer: Message) -> String {
        let error = answer["error"] as? Message
        let data = (error?["data"] as? Message).flatMap { ($0["message"] ?? $0["details"]) as? String }
        return [error?["message"] as? String, data].compactMap { $0 }.joined(separator: ": ")
    }

    /// The bridge's own words, to lampd's standard error.
    static func pass(_ fd: Int32) {
        var buffer = [UInt8](repeating: 0, count: 1 << 14)
        while true {
            let count = buffer.withUnsafeMutableBytes { AcpIO.read(fd, $0.baseAddress!, $0.count) }
            if count < 0, errno == EINTR { continue }
            if count <= 0 { return }
            _ = buffer.withUnsafeBytes { posixWrite(2, $0.baseAddress!, count) }
        }
    }

    /// Its input closed: it ends by itself, or is stopped.
    static func settle(_ child: RunSpawn) {
        let until = Date().addingTimeInterval(AcpRun.closing)
        while !child.hasEnded(), Date() < until { usleep(50_000) }
        if !child.hasEnded() {
            kill(child.pid, SIGTERM)
            let grace = Date().addingTimeInterval(2)
            while !child.hasEnded(), Date() < grace { usleep(50_000) }
            if !child.hasEnded() { kill(child.pid, SIGKILL) }
        }
        _ = child.reap()
    }

    private func thread(_ body: @escaping () -> Void) {
        let thread = Thread { body() }
        thread.stackSize = 1 << 20
        thread.start()
    }
}
