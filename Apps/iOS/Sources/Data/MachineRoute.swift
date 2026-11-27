import Foundation
import LampBoardNodeLink

/// The addresses of one machine, and which to try first (§2.5 of the mobile plan).
///
/// Both of the machine's connections go through it: the read key's and the
/// action key's. Each address is tried in `MachineAddressing.order`, all but the
/// last with a short connect deadline, so that the LAN address away from home
/// costs seconds, not the full deadline. Another host key at any address stops
/// everything at once: it is said, never stepped around.
actor MachineRoute {
    typealias Networks = @Sendable () -> [IPv4Network]

    typealias Extra = @Sendable () async -> [NodeEndpoint]

    let endpoints: [NodeEndpoint]
    private let networks: Networks
    /// Addresses found now rather than saved: a Mac's, as Bonjour resolves it
    /// (§2.5). Tried after the last good one, before the rest.
    private let extra: Extra?
    private let quickConnect: TimeInterval
    /// The address the last connection was made on.
    private(set) var lastGood: NodeEndpoint?

    init(endpoints: [NodeEndpoint], quickConnect: TimeInterval = 4,
         networks: @escaping Networks = { PhoneNetworks.current() }, extra: Extra? = nil) {
        self.endpoints = endpoints
        self.extra = extra
        self.quickConnect = quickConnect
        self.networks = networks
    }

    /// `open` on each address in turn until one connects.
    func connect<T: Sendable>(_ open: @Sendable (NodeEndpoint, NodeDeadlines) async throws -> T) async throws -> T {
        let found = await extra?() ?? []
        let ordered = Self.withFound(MachineAddressing.order(endpoints, phone: networks(), lastGood: lastGood),
                                     found: found, lastGood: lastGood)
        var failures: [Error] = []
        for (index, endpoint) in ordered.enumerated() {
            let deadlines = index < ordered.count - 1 ? NodeDeadlines(connect: quickConnect) : .standard
            do {
                let opened = try await open(endpoint, deadlines)
                lastGood = endpoint
                return opened
            } catch {
                if case NodeLinkError.hostKeyMismatch = error { throw error }
                if Task.isCancelled { throw error }
                failures.append(error)
            }
        }
        throw Self.mostTelling(failures)
    }

    /// The saved order with the addresses found now: after the last good one
    /// (which keeps its place first), before the others; no address twice.
    static func withFound(_ ordered: [NodeEndpoint], found: [NodeEndpoint], lastGood: NodeEndpoint?) -> [NodeEndpoint] {
        guard !found.isEmpty else { return ordered }
        let head = ordered.first.flatMap { $0 == lastGood ? [$0] : nil } ?? []
        var out = head
        for one in found + ordered where !out.contains(one) { out.append(one) }
        return out
    }

    /// Of the reasons no address worked, the one that says most: a key refused
    /// is an answer from the machine; a timeout is only silence.
    static func mostTelling(_ failures: [Error]) -> Error {
        if let refused = failures.first(where: { if case NodeLinkError.refused = $0 { return true } else { return false } }) {
            return refused
        }
        return failures.first ?? NodeLinkError.failed("the machine has no address")
    }
}

/// One machine's connection with the read key (§2.4): opened when first needed,
/// held to the pinned host key, dropped at the first failure so that the next
/// `v1` channel starts over on a fresh one. It never asks for Face ID: the read
/// key is in the Keychain without biometry, and it opens `v1` and nothing else.
actor ReadLink {
    typealias Key = @MainActor @Sendable () throws -> ReadKey

    let route: MachineRoute
    let hostKey: NodeHostKey
    private let key: Key
    private var connection: ReadConnection?

    init(route: MachineRoute, hostKey: NodeHostKey, key: @escaping Key) {
        self.route = route
        self.hostKey = hostKey
        self.key = key
    }

    /// The connection, opened now if there is none.
    func current() async throws -> ReadConnection {
        if let connection { return connection }
        let readKey = try await key()
        let hostKey = hostKey
        let opened = try await route.connect { endpoint, deadlines in
            try await NodeLink.read(endpoint, trust: .pinned(hostKey), key: readKey, deadlines: deadlines)
        }
        connection = opened
        return opened
    }

    /// A `v1` channel; a connection that died while the phone slept is dropped
    /// and the channel asked for once more on a fresh one.
    func openV1() async throws -> NodeByteChannel {
        let wasOpen = connection != nil
        let first = try await current()
        do {
            return try await first.openV1()
        } catch {
            await drop()
            guard wasOpen, MachineLink.isLinkFailure(error) else { throw error }
        }
        return try await current().openV1()
    }

    func drop() async {
        let old = connection
        connection = nil
        await old?.close()
    }
}
