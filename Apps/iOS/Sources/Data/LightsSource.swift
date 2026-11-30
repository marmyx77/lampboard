import Foundation
import LampBoardCore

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

/// How a paired machine stands, beyond its rows: what the problem strip says.
enum MachineCondition: Sendable, Equatable {
    /// The first connection has not answered yet.
    case connecting
    /// It serves `v1`: every state is heard.
    case live
    /// `lampd` answers the read key with its service stopped (`hello.mode ==
    /// files`): the lights are read from the files by `lampd v1-stdio` itself, for
    /// as long as the connection lasts. Still the read key, still no Face ID (§2.2).
    case readingFiles
    /// It does not serve `v1` to the read key: the lights are read over ssh with
    /// the action key from the sessions' own files (D176), and green and red
    /// cannot show. Why the read key did not serve them, when it is known.
    case limited(ReadFallback?)
    /// It does not answer, with the reason.
    case unreachable(String)
    /// It answered, but not to this phone's key.
    case keyRefused
    /// It presented another host key than the one pinned: nothing was sent.
    case hostKeyChanged(presented: String)
}

/// Why a machine is read over ssh with the action key instead of through `lampd`
/// with the read key: said in the strip, never silent.
enum ReadFallback: Sendable, Equatable {
    /// The machine refused the read key: `lampd devices add` was not run there
    /// for this device (gesture 17), or not with this key.
    case readKeyRefused
    /// The read key got in, but nothing answered `v1`: no `lampd` there, or the
    /// address is Tailscale SSH (port 22 over the tailnet), which runs whatever
    /// is asked instead of `lampd`.
    case noService(tailscaleSSH: Bool)
}

/// What changes after a snapshot.
enum LightsEvent: Sendable, Equatable {
    case ping(seq: UInt64, at: Date)
    case upsert(seq: UInt64, sessions: [LightSession], at: Date)
    case remove(seq: UInt64, ids: [String], at: Date)
    /// Every row the source has now, in its order; `at` is when they were true.
    case replace(sessions: [LightSession], at: Date?)
    /// The machine's condition changed; `stateAt` is the age of what it last said.
    case condition(MachineCondition, stateAt: Date?)
}

/// The commands a phone may send: the v1 `cmd` list, nothing else.
enum LightsCommand: Sendable, Equatable {
    /// «Remove this row» (L.B13): the row goes until its session speaks again.
    case dismiss(projectKey: String)
    case markSeen([String])
    case markUnread(String)
    case rename(projectKey: String, name: String?)
    case hide(projectKey: String, hidden: Bool)
    case mute(projectKey: String, muted: Bool)
    case calmBlink(projectKey: String, calm: Bool)
    case focus(projectKey: String?)
    /// The app is in front, in that session when one is open (presence, Q5):
    /// sent every so often while it is.
    case presence(sessionId: String?)
    case order([String])
    /// The language agents write to the person in: `system`, or a tag (docs/10).
    case language(String)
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
    case unknownSession(String)

    var errorDescription: String? {
        switch self {
        case .unreachable(let name): return "\(name) cannot be reached."
        case .unknownSession(let id): return "No session \(id) on this machine."
        }
    }
}

/// One source per paired machine (`MachineSource`: `v1` over NodeLink, or the
/// lights read over ssh), and the demo, with no network at all.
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
    /// Whether this session's terminal can be opened: by default the source's word.
    func terminalAvailability(for session: LightSession) -> TerminalAvailability
    /// Whether Allow and Deny can be answered from the list: only where the source
    /// knows what is being asked (a `v1` row), never on a row read over ssh.
    func canAnswerFromList(_ session: LightSession) -> Bool
    /// The store lets go of the source: its connections close.
    func stop()
    /// The app came back to the front: look now.
    func wake()
    /// Pull-to-refresh: look now, and return once the answer is in.
    func lookNow() async
    /// What can be asked of the machine with the action key (W3), where there is a machine.
    var actions: MachineActions? { get }
    /// A terminal that is not a row's: a tmux session just started, a project's shell.
    func makeTerminal(_ target: LiveTerminal.Kind) -> TerminalTransport?
    /// The machine's Registro Inbox (ADR-69). A requirement, not only an
    /// extension default: the store asks through `any LightsSource`, and a
    /// method that lives only in the extension is dispatched statically, so the
    /// machine's own answer was never asked — the Inbox read «No machine sends
    /// an inbox yet» on a phone whose node had one (28/11/2026).
    func inbox() async -> RegistroInboxJSON.Payload?
    /// The machine's readings for the Today page (D4); a requirement for the
    /// same reason as the Inbox.
    func today() async -> TodayJSON.Payload?
    /// Whether this phone may act on the machine's Inbox items: a machine with
    /// the action key paired, or the demo. A requirement, as `inbox()` is.
    var takesItemActions: Bool { get }
    /// What the person did to one of the machine's Inbox items (D191); throws
    /// with words for the person when it did not happen.
    func act(onItem action: RegistroAction) async throws
    /// Looks at the way to the machine before something is sent, and asks for Face
    /// ID if it has to be asked: at the press, with the person there.
    func prepareToAct() async throws
    /// A page of the items done, or of the waiting ones it does not carry; nil when
    /// the machine keeps none, or did not answer.
    func inboxPage(_ query: DoneQuery) async -> DonePage?
    /// A picture of an item's conversation, whole; nil when it cannot be had.
    func picture(item: String, file: ItemFile) async -> Data?
    /// A picture up, beside an item: what the machine calls it.
    func putPicture(_ data: Data, named name: String, item: String) async throws -> String
    /// A team page's read (mock 8) over the read key; nil when the machine has no such
    /// page, or did not answer. A requirement, as `inbox()` is.
    func teamRead(_ ask: TeamAsk) async -> TeamAnswer?
}

extension LightsSource {
    /// The machine's Registro Inbox (ADR-69): only a `v1` machine with `lampd` has one.
    func inbox() async -> RegistroInboxJSON.Payload? { nil }
    /// Readings come only from a `v1` machine whose `lampd` keeps a folder of them.
    func today() async -> TodayJSON.Payload? { nil }
    var takesItemActions: Bool { actions != nil }
    func act(onItem action: RegistroAction) async throws {
        guard let actions else { throw ItemFailure(.notSent, "This machine takes answers only with its action key paired.") }
        try await actions.item(action)
    }
    func prepareToAct() async throws {
        guard let actions else { throw ItemFailure(.notSent, "This machine takes answers only with its action key paired.") }
        try await actions.prepare()
    }
    func inboxPage(_ query: DoneQuery) async -> DonePage? { nil }
    func teamRead(_ ask: TeamAsk) async -> TeamAnswer? { nil }
    /// A team page's act: run by the action key's `lampd ask`, the machine's own Caller
    /// deciding; throws with words for the person when it was not done.
    func teamAct(_ ask: TeamAsk) async throws -> TeamAnswer {
        guard let actions else { throw PocketRefusal(words: "this phone has no action key for \(displayName)") }
        return try await actions.team(ask)
    }
    func picture(item: String, file: ItemFile) async -> Data? { nil }
    func putPicture(_ data: Data, named name: String, item: String) async throws -> String {
        guard let actions else { throw ItemFailure(.notSent, "This machine takes pictures only with its action key paired.") }
        return try await actions.picture([UInt8](data), named: name, item: item)
    }
    func terminalAvailability(for session: LightSession) -> TerminalAvailability { terminal }
    func canAnswerFromList(_ session: LightSession) -> Bool { true }
    func stop() {}
    func wake() {}
    func lookNow() async {}
    var actions: MachineActions? { nil }
    func makeTerminal(_ target: LiveTerminal.Kind) -> TerminalTransport? { nil }
}
