import Foundation

/// What kind of machine a source is.
enum SourceKind: String, Sendable, Equatable {
    /// A Mac running LampBoard: a first-class source (decision Q14).
    case mac
    /// A node running `lampd`.
    case node
    /// The demo: invented data, no network.
    case demo
}

/// What a source says first: who it is and how old its state is (E13).
struct SourceHello: Sendable, Equatable {
    let protocolVersion: Int
    let minClient: Int
    let serverVersion: String
    /// How old the source's own state is, in seconds.
    let stateAge: TimeInterval
}

/// The whole state of a source at one moment.
struct LightsSnapshot: Sendable, Equatable {
    /// The number the source gives this state: events after it resume from here.
    let seq: UInt64
    let sessions: [LightSession]
    /// When the state was true on the source.
    let stateAt: Date
    let reachable: Bool
    /// Since when the source has not answered, when it does not.
    let unreachableSince: Date?
}

/// What changes after a snapshot.
enum LightsEvent: Sendable, Equatable {
    case ping(seq: UInt64, at: Date)
    case upsert(seq: UInt64, sessions: [LightSession], at: Date)
    case remove(seq: UInt64, ids: [String], at: Date)
}

/// The commands a phone may send: the v1 `cmd` list, nothing else.
enum LightsCommand: Sendable, Equatable {
    case markSeen([String])
    case markUnread(String)
    case rename(projectKey: String, name: String?)
    case hide(projectKey: String, hidden: Bool)
    case mute(projectKey: String, muted: Bool)
    case calmBlink(projectKey: String, calm: Bool)
    case focus(projectKey: String?)
    case order([String])
}

/// One message of a conversation, for the reading view.
struct TranscriptMessage: Identifiable, Sendable, Equatable {
    enum Role: String, Sendable { case user, assistant, tool }
    let id: Int
    let role: Role
    let text: String
    let at: Date?
}

/// The last messages of a conversation, and how many earlier ones were left out.
struct TranscriptSlice: Sendable, Equatable {
    let messages: [TranscriptMessage]
    let omitted: Int
}

enum LightsSourceError: Error, Equatable, LocalizedError {
    case unreachable(String)
    case notConnected(String)
    case unknownSession(String)

    var errorDescription: String? {
        switch self {
        case .unreachable(let name): return "\(name) cannot be reached."
        case .notConnected(let name): return "\(name) is not connected yet: this version plays the demo only."
        case .unknownSession(let id): return "No session \(id) on this machine."
        }
    }
}

/// The seam the v1 client fills (NodeLink over ssh, after W1): one source per
/// paired machine. The demo implements it with no network at all.
@MainActor
protocol LightsSource: AnyObject {
    /// Stable: the pairing id, never a host name.
    var id: String { get }
    /// What the pairing calls the machine.
    var displayName: String { get }
    var kind: SourceKind { get }
    var terminal: TerminalAvailability { get }

    func hello() async throws -> SourceHello
    func snapshot() async throws -> LightsSnapshot
    func events(since seq: UInt64) -> AsyncThrowingStream<LightsEvent, Error>
    func transcript(_ sessionId: String, last: Int) async throws -> TranscriptSlice
    func send(_ command: LightsCommand) async throws
    /// A terminal for one of its sessions, when `terminal` is `.available`.
    func makeTerminal(for sessionId: String) -> TerminalTransport?
}
