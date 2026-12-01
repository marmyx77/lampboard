// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/adapters/http/execute.ts, remote-fetch.ts and
// server/src/services/remote-http-fetch.ts at dadbc495 (a name resolved once and
// its approved address dialled, no redirect followed, no proxy). MIT, Copyright (c)
// 2025 Paperclip AI. Changed: the request is the system's `curl`, a process of the
// run like any other: its stop, its deadline and its log are the runner's. See
// Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// An agent reached by its address (E-P2).
struct HTTPAgent: AgentAdapter {
    var curl: String? = CurlRelayTransport.find()
    var resolve: (String) -> [String] = HTTPAgent.resolve

    var descriptor: AgentDescriptor { AgentRegistry.builtIn.first { $0.type == .http }! }

    static let connectTimeout = 10
    static let answerLimit = 4 << 20
    /// What curl says last on standard error: the status and the address it spoke to.
    static let mark = "lampd-http "

    // theirs: server/src/adapters/http/execute.ts#execute at dadbc495
    // theirs: server/src/services/remote-http-fetch.ts#guardedRemoteHttpFetch at dadbc495
    func run(_ call: AgentCall) -> TaskResult {
        let spec = call.spec
        let address: String
        func fault(_ fault: HTTPTaskRun.Fault, _ address: String) -> TaskResult {
            HTTPTaskRun.result(spec: spec, answer: nil, fault: fault, address: address, startedAt: call.started, endedAt: call.now(),
                               account: TaskRunner.account(spec), known: call.secrets())
        }
        let endpoint: AgentAddress.Endpoint
        switch AgentAddress.endpoint(spec.text("url")) {
        case .success(let e): endpoint = e
        case .failure(let refusal): return fault(.refused(refusal), spec.text("url") ?? "")
        }
        address = endpoint.origin + (endpoint.path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? "")
        let approved: [String]
        switch AgentAddress.approved(endpoint, allowed: call.origins, resolve: resolve) {
        case .success(let all): approved = all
        case .failure(let refusal): return fault(.refused(refusal), address)
        }
        guard let curl else { return unrun(call, "no curl on this machine") }
        let headers: (lines: [String], secrets: [String])
        do { headers = try Self.headers(spec) } catch { return unrun(call, "\(error)", cause: "http_header_file") }
        guard let scratch = Self.scratch(headers.lines) else { return unrun(call, "the request's headers could not be written") }
        defer { try? FileManager.default.removeItem(atPath: scratch) }
        let timeout = HTTPTaskRun.timeout(spec)
        let invocation = TaskInvocation(tool: curl, arguments: Self.arguments(endpoint, approved: approved, method: HTTPTaskRun.method(spec),
                                                                              headers: scratch, timeout: timeout),
                                        directory: spec.folder, environment: [:],
                                        input: HTTPTaskRun.body(spec, run: call.run, role: call.role), limits: call.limits, adapter: .http)
        let output: TaskProcessOutput
        do { output = try call.process.run(invocation, deadline: call.deadline) { _ in false } } catch {
            return unrun(call, "\(error)", cause: RunFailureCause.of(error))
        }
        let known = call.secrets() + headers.secrets
        func end(_ answer: HTTPTaskRun.Answer?, _ fault: HTTPTaskRun.Fault?, _ interruption: ClaudeTaskRun.Interruption? = nil) -> TaskResult {
            HTTPTaskRun.result(spec: spec, answer: answer, fault: fault, address: address, startedAt: call.started, endedAt: call.now(),
                               interruption: interruption, account: TaskRunner.account(spec), known: known)
        }
        if let stopped = TaskRunner.interruption(output, deadline: call.deadline, limits: call.limits) { return end(nil, nil, stopped) }
        return Self.read(output, approved: approved, timeout: timeout ?? Int(call.deadline * 1000)).map { end($0, nil) } onFault: { end(nil, $0) }
    }

    // MARK: the request

    /// - Parameters:
    ///   - method: nil asks only whether somebody is there.
    ///   - headers: the file they are in.
    static func arguments(_ endpoint: AgentAddress.Endpoint, approved: [String], method: String?, headers: String?, timeout: Int?) -> [String] {
        var out = ["--disable", "--silent", "--show-error", "--globoff", "--proto", "=http,https", "--max-redirs", "0", "--noproxy", "*",
                   "--connect-timeout", String(connectTimeout), "--max-filesize", String(answerLimit)]
        if let method { out += ["--request", method] } else { out.append("--head") }
        if let headers { out += ["--header", "@" + headers, "--data-binary", "@-"] }
        out += ["--write-out", "%{stderr}\n\(mark)%{http_code} %{remote_ip}\n"]
        if let timeout { out += ["--max-time", String(format: "%.3f", Double(timeout) / 1000)] }
        // The name is not resolved a second time: the addresses approved are the ones dialled.
        if AgentAddress.isName(endpoint.host) {
            out += ["--resolve", "\(endpoint.host):\(endpoint.port):" + approved.map { $0.contains(":") ? "[\($0)]" : $0 }.joined(separator: ",")]
        }
        return out + ["--url", endpoint.url]
    }

    struct Unreadable: Error, CustomStringConvertible {
        let description: String
    }

    /// The header lines, and the values that are nobody's to read again.
    static func headers(_ spec: TaskSpec) throws -> (lines: [String], secrets: [String]) {
        var all = ["content-type": "application/json"]
        // curl's own: a large body would wait for a word from the endpoint.
        all["expect"] = ""
        for (name, value) in spec.map("headers") { all[name.lowercased()] = value }
        var secrets: [String] = []
        for (name, path) in spec.map("headerFiles").sorted(by: { $0.key < $1.key }) {
            guard let data = FileManager.default.contents(atPath: path) else { throw Unreadable(description: "the file of the header \(name) cannot be read") }
            let value = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, HTTPTaskRun.isValue(value) else { throw Unreadable(description: "the file of the header \(name) holds no header's value") }
            all[name.lowercased()] = value
            secrets.append(value)
            // `Bearer <token>`: the token alone is as secret.
            if let token = value.split(separator: " ").last, token.count >= 8 { secrets.append(String(token)) }
        }
        return (all.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)".trimmingCharacters(in: .whitespaces) }, secrets)
    }

    /// A file only this account reads: what is on a command line everybody reads.
    static func scratch(_ lines: [String]) -> String? {
        let path = NSTemporaryDirectory() + "lampd-http-\(UUID().uuidString)"
        let fd = open(path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        let bytes = Array((lines.joined(separator: "\n") + "\n").utf8)
        return bytes.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) } == bytes.count ? path : nil
    }

    // MARK: the answer

    enum Read {
        case answer(HTTPTaskRun.Answer), fault(HTTPTaskRun.Fault)
        func map(_ answer: (HTTPTaskRun.Answer) -> TaskResult, onFault: (HTTPTaskRun.Fault) -> TaskResult) -> TaskResult {
            switch self {
            case .answer(let a): return answer(a)
            case .fault(let f): return onFault(f)
            }
        }
    }

    static func read(_ output: TaskProcessOutput, approved: [String], timeout: Int) -> Read {
        let lines = output.stderr.components(separatedBy: "\n")
        let said = lines.last { $0.hasPrefix(mark) }?.dropFirst(mark.count).split(separator: " ").map(String.init) ?? []
        let why = lines.first { $0.hasPrefix("curl: ") }.map { String($0.dropFirst(6).prefix(200)) } ?? "curl exited \(output.status)"
        switch output.status {
        case 0: break
        case 28: return .fault(.timedOut(milliseconds: timeout))
        // Not resolved, not connected, no TLS agreed: nothing was sent.
        case 5, 6, 7, 35, 51, 58, 60, 77: return .fault(.unreachable(why))
        default: return .fault(.broken(why))
        }
        guard let status = said.first.flatMap(Int.init), status > 0 else { return .fault(.broken("no status came back")) }
        // Whoever answered is one of the addresses looked at, or nothing it says is taken.
        guard let peer = said.dropFirst().first, approved.contains(where: { AgentAddress.same($0, peer) }) else {
            return .fault(.refused(.privateNetwork))
        }
        return .answer(.init(status: status, body: output.stdout))
    }

    /// Every address of a name, once, in the order they came.
    static func resolve(_ host: String) -> [String] {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        #if canImport(Darwin)
        hints.ai_socktype = SOCK_STREAM
        #elseif canImport(Musl)
        hints.ai_socktype = Int32(SOCK_STREAM)
        #else
        hints.ai_socktype = Int32(SOCK_STREAM.rawValue)
        #endif
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &list) == 0 else { return [] }
        defer { freeaddrinfo(list) }
        var out: [String] = []
        var at = list
        while let entry = at {
            var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(entry.pointee.ai_addr, entry.pointee.ai_addrlen, &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST) == 0 {
                let address = text.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
                if !out.contains(address) { out.append(address) }
            }
            at = entry.pointee.ai_next
        }
        return out
    }
}
