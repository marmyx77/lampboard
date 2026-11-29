import Foundation
import LampBoardCore

/// The demo's shared world: its clock and what the person did to it.
///
/// One world, three sources (one per invented machine), so reading an answer on
/// one machine and the clock that moves every row agree.
@MainActor
final class DemoWorld {
    let start: Date
    /// When set, the demo stands still at this second: screenshots and UI tests repeat.
    let frozenElapsed: TimeInterval?
    private(set) var marks = DemoMarks()
    /// How long a pull-to-refresh takes (`-demo-look-takes`): none, unless a test asks.
    var lookTakes: TimeInterval = 0
    private var seq: UInt64 = 0

    init(start: Date = Date(), frozenElapsed: TimeInterval? = nil) {
        self.start = start
        self.frozenElapsed = frozenElapsed
    }

    /// A frozen demo starts at 09:40:30 today, so its clock agrees with a status bar at 9:41.
    static func frozen(at elapsed: TimeInterval, calendar: Calendar = .current) -> DemoWorld {
        let morning = calendar.date(bySettingHour: 9, minute: 41, second: 0, of: Date()) ?? Date()
        return DemoWorld(start: morning.addingTimeInterval(-elapsed), frozenElapsed: elapsed)
    }

    var isFrozen: Bool { frozenElapsed != nil }

    func now() -> Date { frozenElapsed.map { start.addingTimeInterval($0) } ?? Date() }

    var elapsed: TimeInterval { now().timeIntervalSince(start) }

    func nextSeq() -> UInt64 {
        seq += 1
        return seq
    }

    func sessions(on machine: DemoMachine) -> [LightSession] {
        DemoTimeline.sessions(elapsed: elapsed, start: start, marks: marks).filter { $0.sourceId == machine.rawValue }
    }

    func session(_ id: String) -> LightSession? {
        DemoTimeline.sessions(elapsed: elapsed, start: start, marks: marks).first { $0.id == id }
    }

    func markSeen(_ ids: [String]) {
        for id in ids { marks.seen[id] = elapsed }
    }

    func markUnread(_ id: String) {
        marks.unread[id] = elapsed
    }

    /// The demo Inbox's rows the person answered, cleared or put off (DemoInbox).
    private(set) var inboxGone: [String: DemoInbox.Gone] = [:]
    private(set) var inboxAsked = false

    func act(onInboxItem action: RegistroAction) {
        guard inboxGone[action.item] == nil, action.verb != .seen else { return }
        // The broken backup's check still fails: it stays, saying so.
        if action.verb == .did, action.item == "backup" { inboxAsked = true; return }
        // Given, a broken item stays until its check passes.
        if action.verb == .give, action.item == "backup" { return }
        inboxGone[action.item] = DemoInbox.Gone(at: elapsed, toHistory: action.verb != .snooze)
    }

    /// The fake Claude in the terminal answered the permission.
    func answerPermission(_ id: String, allowed: Bool) {
        guard marks.answered[id] == nil else { return }
        marks.answered[id] = (elapsed, allowed)
    }
}

/// A demo machine as a source. No network, ever (the gate «the demo does not use
/// the network»): every answer is computed from `DemoTimeline`.
@MainActor
final class DemoLightsSource: LightsSource {
    let machine: DemoMachine
    let world: DemoWorld

    init(machine: DemoMachine, world: DemoWorld) {
        self.machine = machine
        self.world = world
    }

    var id: String { machine.rawValue }
    var displayName: String { machine.displayName }
    var kind: SourceKind { machine.kind }
    var terminal: TerminalAvailability { machine.terminal }
    private var reachable: Bool { machine != .lab }

    func hello() async throws -> SourceHello {
        guard reachable else { throw LightsSourceError.unreachable(displayName) }
        return SourceHello(protocolVersion: 1, minClient: 1, serverVersion: "demo", stateAge: 0)
    }

    func snapshot() async throws -> LightsSnapshot {
        let silentSince = world.start.addingTimeInterval(-DemoTimeline.labSilentFor)
        return LightsSnapshot(
            seq: world.nextSeq(), sessions: world.sessions(on: machine),
            stateAt: reachable ? world.now() : silentSince, reachable: reachable,
            unreachableSince: reachable ? nil : silentSince
        )
    }

    /// Once a second while the demo runs, the machine's rows as they stand; a frozen
    /// demo and the silent machine say nothing.
    func events(since seq: UInt64) -> AsyncThrowingStream<LightsEvent, Error> {
        let world = world
        let machine = machine
        let live = reachable && !world.isFrozen
        return AsyncThrowingStream { continuation in
            guard live else { return }
            let task = Task { @MainActor in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    guard !Task.isCancelled else { break }
                    continuation.yield(.upsert(seq: world.nextSeq(), sessions: world.sessions(on: machine), at: world.now()))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func transcript(_ sessionId: String, last: Int) async throws -> TranscriptSlice {
        guard let session = world.session(sessionId), session.sourceId == id else {
            throw LightsSourceError.unknownSession(sessionId)
        }
        return DemoTranscripts.slice(DemoTranscripts.messages(for: sessionId, lastMessage: session.lastMessage), last: last)
    }

    func send(_ command: LightsCommand) async throws {
        switch command {
        case .markSeen(let ids): world.markSeen(ids)
        case .markUnread(let id): world.markUnread(id)
        // The demo's names, order, hidden rows and quiet settings live in the
        // phone's own preferences; a real source keeps them too (v1 `cmd`).
        case .rename, .hide, .mute, .calmBlink, .focus, .presence, .order, .dismiss: break
        }
    }

    /// The demo's Inbox lives on its Linux machine, as `lampd`'s does.
    func inbox() async -> RegistroInboxJSON.Payload? {
        guard machine == DemoInbox.machine else { return nil }
        return DemoInbox.payload(start: world.start, elapsed: world.elapsed, gone: world.inboxGone, asked: world.inboxAsked)
    }

    var takesItemActions: Bool { machine == DemoInbox.machine }

    /// The demo's readings for the Today tab, kept by the same machine as its Inbox.
    func today() async -> TodayJSON.Payload? {
        guard machine == DemoInbox.machine else { return nil }
        let now = world.start.addingTimeInterval(world.elapsed)
        return TodayJSON.Payload(day: TodayReadings.day(now, timeZone: .current), readings: DemoInbox.readings)
    }

    func act(onItem action: RegistroAction) async throws {
        guard machine == DemoInbox.machine else { throw ActionFailure("\(displayName) keeps no Inbox.") }
        world.act(onInboxItem: action)
    }

    /// Pull-to-refresh: nothing to fetch, only the wait a test asked for.
    func lookNow() async {
        guard world.lookTakes > 0 else { return }
        try? await Task.sleep(nanoseconds: UInt64(world.lookTakes * 1_000_000_000))
    }

    func makeTerminal(for sessionId: String) -> TerminalTransport? {
        guard terminal == .available, let session = world.session(sessionId) else { return nil }
        return DemoTerminalTransport(session: session, world: world)
    }
}
