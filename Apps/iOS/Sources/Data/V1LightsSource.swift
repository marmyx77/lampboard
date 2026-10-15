import Foundation

/// The place for a real machine's source.
///
/// W1: replace with the v1 client over NodeLink (Citadel): `withExec("v1")` for
/// hello / state / events since <seq> / transcript / cmd, `SSHClient.connect(host:port:)`
/// (never `connect(on:)`, which crashes in Debug), `alreadyClosed` read as a normal end,
/// a stale state declared at 2 × ping + 5 s and resumed with `since`, and a PTY for
/// `makeTerminal` opened on the `NIOSSHHandler` (`tmux -u attach`).
///
/// Until then it says plainly that it is not connected: a saved machine shows in the
/// problem strip, it never pretends to have no sessions.
@MainActor
final class V1LightsSource: LightsSource {
    let machine: Machine
    private let since = Date()

    init(machine: Machine) {
        self.machine = machine
    }

    var id: String { "machine-" + machine.id.uuidString }
    var displayName: String { machine.name }
    var kind: SourceKind { .node }
    var terminal: TerminalAvailability { .unavailable }

    func hello() async throws -> SourceHello {
        throw LightsSourceError.notConnected(displayName)
    }

    func snapshot() async throws -> LightsSnapshot {
        LightsSnapshot(seq: 0, sessions: [], stateAt: since, reachable: false, unreachableSince: since)
    }

    func events(since seq: UInt64) -> AsyncThrowingStream<LightsEvent, Error> {
        AsyncThrowingStream { $0.finish() }
    }

    func transcript(_ sessionId: String, last: Int) async throws -> TranscriptSlice {
        throw LightsSourceError.notConnected(displayName)
    }

    func send(_ command: LightsCommand) async throws {
        throw LightsSourceError.notConnected(displayName)
    }

    func makeTerminal(for sessionId: String) -> TerminalTransport? { nil }
}
