import Citadel
import Crypto
import Foundation
import LampBoardCore
import NIOCore
import NIOSSH

/// One ssh connection to one machine (§2.4 of the mobile plan).
///
/// It is opened with `SSHClient.connect(host:port:)`; the variant that takes a
/// channel crashes in Debug (S-C). The host key is checked against what was
/// pinned before a single byte of ours is sent, and the key decides which kind
/// of connection comes back: a read key gets a `ReadConnection`, which can only
/// open `v1`; an action key gets an `ActionConnection`, which can also run a
/// command, open a terminal (`NodeTerminal`, D176) and write a new file by SFTP
/// (W3: attachments), every step of it under a deadline of ours — Citadel's
/// `openSFTP` has none that holds (E12).
///
/// Citadel's streaming exec needs macOS 15; the Mac app does not use NodeLink,
/// and iOS 17 and Linux have it.
@available(macOS 15.0, *)
public enum NodeLink {

    /// A connection that only reads.
    public static func read(_ endpoint: NodeEndpoint, trust: HostKeyTrust, key: ReadKey,
                            deadlines: NodeDeadlines = .standard) async throws -> ReadConnection {
        ReadConnection(try await SSHLink.open(endpoint, trust: trust, key: NIOSSHPrivateKey(p256Key: key.key), deadlines: deadlines))
    }

    /// A connection that can act.
    public static func act(_ endpoint: NodeEndpoint, trust: HostKeyTrust, key: ActionKey,
                           deadlines: NodeDeadlines = .standard) async throws -> ActionConnection {
        ActionConnection(try await SSHLink.open(endpoint, trust: trust, key: key.signer, deadlines: deadlines))
    }

    /// The host key a machine presents, and nothing else: the connection stops
    /// at the host key's verdict, before any key of ours is offered, so nothing
    /// is signed and no Face ID is asked. What the app shows the person to
    /// confirm before pinning (TOFU, made explicit).
    public static func presentedHostKey(_ endpoint: NodeEndpoint, deadlines: NodeDeadlines = .standard) async throws -> NodeHostKey {
        let scout = HostKeyScout()
        do {
            let client = try await NodeDeadline.run(
                deadlines.connect, "connecting to \(endpoint)",
                late: { (late: SSHClient) in Task { try? await late.close() } }
            ) {
                try await SSHClient.connect(
                    host: endpoint.host, port: endpoint.port,
                    authenticationMethod: .custom(NoKeyOffer()),
                    hostKeyValidator: .custom(scout), reconnect: .never,
                    connectTimeout: .milliseconds(Int64(deadlines.connect * 1000))
                )
            }
            try? await client.close()
        } catch {
            if let seen = scout.seen { return seen }
            throw SSHLink.describe(error, "connecting to \(endpoint)")
        }
        if let seen = scout.seen { return seen }
        throw NodeLinkError.failed("connected to \(endpoint) without seeing a host key")
    }
}

/// Records the presented host key and refuses it, so that the handshake stops there.
final class HostKeyScout: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var key: NodeHostKey?

    var seen: NodeHostKey? {
        lock.lock()
        defer { lock.unlock() }
        return key
    }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        lock.lock()
        key = NodeHostKey(hostKey)
        lock.unlock()
        validationCompletePromise.fail(NodeLinkError.refused("host key only looked at"))
    }
}

/// Offers nothing: never reached, the scout stops the handshake before.
final class NoKeyOffer: NIOSSHClientUserAuthenticationDelegate, @unchecked Sendable {
    func nextAuthenticationType(availableMethods: NIOSSHAvailableUserAuthenticationMethods,
                                nextChallengePromise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>) {
        nextChallengePromise.succeed(nil)
    }
}

/// What the read key can do: open `v1`.
@available(macOS 15.0, *)
public final class ReadConnection: @unchecked Sendable {
    let link: SSHLink

    init(_ link: SSHLink) { self.link = link }

    /// The host key the machine presented: the one to pin after `firstUse`.
    public var hostKey: NodeHostKey { link.hostKey }

    /// The `v1` channel. On a node the key's forced command serves it whatever
    /// the name; on the Mac the server answers this name only (S-R, S-C v2).
    public func openV1() async throws -> NodeByteChannel { try await link.exec("v1") }

    public func close() async { await link.close() }

    /// Probes only: an exec of anything with the read key, to prove the
    /// machine refuses it. The app never calls this.
    @_spi(Probe) public func openAnything(_ command: String) async throws -> NodeByteChannel {
        try await link.exec(command)
    }

    /// Probes only: a terminal asked for with the read key, to prove the
    /// machine refuses it. The app has no way to ask (D176).
    @_spi(Probe) public func openTerminalAnyway(command: String, size: TerminalSize) async throws -> NodeTerminal {
        try await NodeTerminal.open(link.endpoint, hostKey: link.hostKey, key: link.key, command: command,
                                    size: size, term: "xterm-256color", deadlines: link.deadlines)
    }
}

/// What the action key can do: `v1`, and commands.
@available(macOS 15.0, *)
public final class ActionConnection: @unchecked Sendable {
    let link: SSHLink

    init(_ link: SSHLink) { self.link = link }

    public var hostKey: NodeHostKey { link.hostKey }

    public func openV1() async throws -> NodeByteChannel { try await link.exec("v1") }

    /// Runs `command` and returns what it printed and how it ended. Output past
    /// `limit` bytes is an error, not a truncation nobody sees.
    public func run(_ command: String, limit: Int = 1 << 20) async throws -> NodeCommandResult {
        try await link.run(command, limit: limit)
    }

    /// A terminal: `pty-req` with `size`, then `exec` of `command` — `ssh -t
    /// host command`, not Citadel's `withPTY`, which asks for a shell (S-C). It
    /// runs on a connection of its own to the same machine, held to the host
    /// key this one accepted, and ends with it.
    public func openTerminal(command: String, size: TerminalSize, term: String = "xterm-256color") async throws -> NodeTerminal {
        try await NodeTerminal.open(link.endpoint, hostKey: link.hostKey, key: link.key, command: command,
                                    size: size, term: term, deadlines: link.deadlines)
    }

    /// Writes `bytes` as a new file at `path` by SFTP, creating it and refusing
    /// one that is there already (`SSH_FXF_EXCL`: a link at that name is not
    /// followed either). The folder is the caller's to have made and checked
    /// first; nothing here makes or resolves one.
    public func upload(_ bytes: [UInt8], toNewFile path: String) async throws {
        try await link.upload(bytes, toNewFile: path)
    }

    public func close() async { await link.close() }
}

/// How a command ended.
public struct NodeCommandResult: Equatable, Sendable {
    public let output: String
    public let exitCode: Int

    public init(output: String, exitCode: Int) {
        self.output = output
        self.exitCode = exitCode
    }
}

// MARK: - The connection under both

@available(macOS 15.0, *)
final class SSHLink: @unchecked Sendable {
    let client: SSHClient
    let hostKey: NodeHostKey
    let deadlines: NodeDeadlines
    let endpoint: NodeEndpoint
    let key: NIOSSHPrivateKey

    private init(client: SSHClient, hostKey: NodeHostKey, deadlines: NodeDeadlines,
                 endpoint: NodeEndpoint, key: NIOSSHPrivateKey) {
        self.client = client
        self.hostKey = hostKey
        self.deadlines = deadlines
        self.endpoint = endpoint
        self.key = key
    }

    static func open(_ endpoint: NodeEndpoint, trust: HostKeyTrust, key: NIOSSHPrivateKey,
                     deadlines: NodeDeadlines) async throws -> SSHLink {
        let judge = HostKeyJudge(trust: trust)
        do {
            let client = try await NodeDeadline.run(
                deadlines.connect, "connecting to \(endpoint)",
                late: { (late: SSHClient) in Task { try? await late.close() } }
            ) {
                try await SSHClient.connect(
                    host: endpoint.host, port: endpoint.port,
                    // One key, offered once, whether it is in software or in the
                    // Secure Enclave: Citadel's `.p256` takes only the former.
                    authenticationMethod: .custom(OneKeyOffer(user: endpoint.user, key: key)),
                    hostKeyValidator: .custom(judge), reconnect: .never,
                    connectTimeout: .milliseconds(Int64(deadlines.connect * 1000))
                )
            }
            guard case .accepted(let accepted)? = judge.verdict else {
                try? await client.close()
                throw NodeLinkError.failed("connected to \(endpoint) without a host key verdict")
            }
            return SSHLink(client: client, hostKey: accepted, deadlines: deadlines, endpoint: endpoint, key: key)
        } catch {
            // A refused host key closes the connection under the handshake: say
            // what happened, not what it looked like from above.
            if case .refused(let presented, let expected)? = judge.verdict {
                throw NodeLinkError.hostKeyMismatch(presented: presented.openSSH, expected: expected.openSSH)
            }
            throw Self.describe(error, "connecting to \(endpoint)")
        }
    }

    func exec(_ command: String) async throws -> NodeByteChannel {
        try await ExecChannel.open(client, command: command, deadlines: deadlines)
    }

    func run(_ command: String, limit: Int) async throws -> NodeCommandResult {
        let client = self.client
        return try await NodeDeadline.run(deadlines.command, "running a command", expired: {
            Task { try? await client.close() }
        }) {
            var output: [UInt8] = []
            var exitCode = 0
            do {
                for try await chunk in try await client.executeCommandStream(command) {
                    if case .stdout(let buffer) = chunk { output += buffer.readableBytesView }
                    if output.count > limit { throw NodeLinkError.failed("a command printed more than \(limit) bytes") }
                }
            } catch let failed as SSHClient.CommandFailed {
                exitCode = failed.exitCode
            }
            return NodeCommandResult(output: String(decoding: output, as: UTF8.self), exitCode: exitCode)
        }
    }

    func upload(_ bytes: [UInt8], toNewFile path: String) async throws {
        guard path.hasPrefix("/"), !path.contains("\0") else { throw NodeLinkError.failed("not an absolute path: \(path)") }
        let client = self.client
        let deadlines = self.deadlines
        let sftp: SFTPClient
        do {
            sftp = try await NodeDeadline.run(deadlines.open, "opening SFTP",
                                              late: { (late: SFTPClient) in Task { try? await late.close() } }) {
                try await client.openSFTP()
            }
        } catch {
            throw Self.describe(error, "opening SFTP")
        }
        var created = false
        do {
            let file = try await NodeDeadline.run(deadlines.open, "creating the file") {
                try await sftp.openFile(filePath: path, flags: [.write, .create, .forceCreate])
            }
            created = true
            // A deadline that grows with the file: ten seconds, and one more for every 256 KiB.
            let seconds = deadlines.write + Double(bytes.count) / 262_144
            try await NodeDeadline.run(seconds, "writing the file") {
                try await file.write(ByteBuffer(bytes: bytes))
            }
            try await NodeDeadline.run(deadlines.close, "closing the file") { try await file.close() }
        } catch {
            // Half a file is no attachment: the one this call made goes (never one it did not make).
            if created { _ = try? await NodeDeadline.run(deadlines.close, "removing the half file") { try await sftp.remove(at: path) } }
            _ = try? await NodeDeadline.run(deadlines.close, "closing SFTP") { try await sftp.close() }
            if let sftpError = error as? SFTPError, case .errorStatus(let status) = sftpError {
                throw NodeLinkError.refused("the machine refused the file: \(status.message)")
            }
            throw Self.describe(error, "writing the file")
        }
        _ = try? await NodeDeadline.run(deadlines.close, "closing SFTP") { try await sftp.close() }
    }

    func close() async {
        let client = self.client
        _ = try? await NodeDeadline.run(deadlines.close, "closing the connection") {
            do { try await client.close() } catch where NodeLinkError.isNormalEnd(error) {}
        }
    }

    static func describe(_ error: Error, _ what: String) -> Error { NodeErrorWords.describe(error, what) }
}

/// An error from below, said as a `NodeLinkError`. Outside `SSHLink`, which
/// needs macOS 15, so that the terminal's own connection can use it too.
enum NodeErrorWords {
    static func describe(_ error: Error, _ what: String) -> Error {
        if error is NodeLinkError { return error }
        // Citadel's errors are compared by name: some of its enums carry values
        // and are not Equatable.
        let text = String(describing: error)
        if text.contains("channelFailure") || text.contains("channelCreationFailed") {
            return NodeLinkError.refused("\(what): the machine refused the channel")
        }
        if text.contains("allAuthenticationOptionsFailed") {
            return NodeLinkError.refused("\(what): the machine refused the key")
        }
        return NodeLinkError.failed("\(what): \(text)")
    }
}

/// Citadel's host key hook, judging with `HostKeyVerdict` and remembering the
/// verdict so that a refusal can be told from a network failure.
final class HostKeyJudge: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    private let trust: HostKeyTrust
    private let lock = NSLock()
    private var judged: HostKeyVerdict?

    init(trust: HostKeyTrust) { self.trust = trust }

    var verdict: HostKeyVerdict? {
        lock.lock()
        defer { lock.unlock() }
        return judged
    }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let verdict = HostKeyVerdict(trust: trust, presented: NodeHostKey(hostKey))
        lock.lock()
        judged = verdict
        lock.unlock()
        switch verdict {
        case .accepted: validationCompletePromise.succeed(())
        case .refused: validationCompletePromise.fail(NodeLinkError.refused("host key"))
        }
    }
}

// MARK: - An exec channel, held open

/// An exec channel kept open for as long as its user wants it, over Citadel's
/// `withExec`, which only lends the channel for the length of a closure: the
/// closure is kept running in a task of its own until the channel ends or is
/// closed, and the bytes it receives are passed on.
@available(macOS 15.0, *)
final class ExecChannel: NodeByteChannel, @unchecked Sendable {
    let inbound: AsyncStream<[UInt8]>
    private let feed: AsyncStream<[UInt8]>.Continuation
    private let deadlines: NodeDeadlines
    private let lock = NSLock()
    private var writer: TTYStdinWriter?
    private var task: Task<Void, Never>?
    private var cancelled = false
    private var ended = false

    private init(deadlines: NodeDeadlines) {
        self.deadlines = deadlines
        (inbound, feed) = AsyncStream.makeStream(of: [UInt8].self)
    }

    static func open(_ client: SSHClient, command: String, deadlines: NodeDeadlines) async throws -> ExecChannel {
        let channel = ExecChannel(deadlines: deadlines)
        try await NodeDeadline.run(deadlines.open, "opening the channel", expired: {
            channel.cancel()
        }) {
            try await withCheckedThrowingContinuation { (ready: CheckedContinuation<Void, Error>) in
                let gate = NodeDeadline.Gate()
                channel.hold(Task {
                    do {
                        try await client.withExec(command) { output, input in
                            channel.lend(input)
                            if gate.claim() { ready.resume() }
                            do {
                                for try await chunk in output {
                                    if case .stdout(let buffer) = chunk { channel.feed.yield(Array(buffer.readableBytesView)) }
                                }
                            } catch {
                                // The command ended badly or the channel was
                                // refused: either way, this channel is over.
                            }
                        }
                    } catch {
                        if gate.claim() {
                            ready.resume(throwing: SSHLink.describe(error, "opening the channel"))
                        }
                        // After the channel was open: the machine closed it
                        // first (`alreadyClosed`), or it went with the connection.
                    }
                    channel.end()
                })
            }
        }
        return channel
    }

    func write(_ bytes: [UInt8]) async throws {
        guard let writer = current() else { throw NodeLinkError.closed }
        let seconds = deadlines.write
        try await NodeWrites.inPieces(bytes) { piece in
            try await NodeDeadline.run(seconds, "writing to the channel") {
                do {
                    try await writer.write(ByteBuffer(bytes: piece))
                } catch {
                    if error is ChannelError { throw NodeLinkError.closed }
                    throw error
                }
            }
        }
    }

    func close() async {
        cancel()
        end()
    }

    /// The task that holds the channel open. Set on the task that opens it and
    /// cancelled from the deadline's own, so it is kept under the lock.
    /// A deadline can expire before the task is even made: then it is made cancelled.
    private func hold(_ task: Task<Void, Never>) {
        lock.lock()
        self.task = task
        let late = cancelled
        lock.unlock()
        if late { task.cancel() }
    }

    private func cancel() {
        lock.lock()
        cancelled = true
        let task = self.task
        lock.unlock()
        task?.cancel()
    }

    private func lend(_ writer: TTYStdinWriter) {
        lock.lock()
        self.writer = writer
        lock.unlock()
    }

    private func current() -> TTYStdinWriter? {
        lock.lock()
        defer { lock.unlock() }
        return ended ? nil : writer
    }

    private func end() {
        lock.lock()
        let first = !ended
        ended = true
        writer = nil
        lock.unlock()
        if first { feed.finish() }
    }
}
