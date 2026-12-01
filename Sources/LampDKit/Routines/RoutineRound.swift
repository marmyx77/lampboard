import Foundation
import LampBoardCore

/// What lampd's round does about the routines, when the person turned them on:
/// the clocks that are due are received, carried out by whoever carries out, and
/// the runs whose item is over are over. With the switch off no clock is looked
/// at: only the person's own Run now is carried out.
public struct RoutineRound {

    public struct Out: Equatable, Sendable {
        public var isOn = false
        public var ticked = RoutineDesk.Ticked()
        public var dispatched: [Engine.RoutineRun] = []
        public var settled: [Engine.RoutineRun] = []
        public var woken: [RoutineDesk.Timer] = []
        public init(isOn: Bool = false) { self.isOn = isOn }
    }

    public let paths: LampDPaths
    /// Who carries a run out; nil until lane 2's admission is here: runs are
    /// received and wait.
    public var dispatch: RoutineDesk.Dispatch?
    /// Who wakes a role for its timer, with the words of its standing checks; nil
    /// until lane 2's admission is here: no timer is claimed.
    public var wake: ((_ project: String, _ role: String, _ words: String?) throws -> Void)?
    public var zone: TimeZone

    public init(paths: LampDPaths, dispatch: RoutineDesk.Dispatch? = nil, wake: ((String, String, String?) throws -> Void)? = nil, zone: TimeZone = .current) {
        self.zone = zone
        self.paths = paths
        self.dispatch = dispatch
        self.wake = wake
    }

    public func run(now: @escaping () -> Date = Date.init) throws -> Out {
        guard Store.exists(paths) else { return Out() }
        let desk = try RoutineDesk(paths: paths, now: now)
        guard try desk.switchState().isOn else {
            // The person's own Run now starts nothing by itself (D300): it is carried
            // out with the clock off, and followed to its end like any other.
            var out = Out()
            guard let dispatch else { return out }
            out.dispatched = try desk.dispatchAll(dispatch, sources: [.manual])
            out.settled = try settle(desk)
            return out
        }
        var out = Out(isOn: true)
        out.ticked = try desk.tick(activity: RoutineSources(paths: paths).entries)
        if let dispatch { out.dispatched = try desk.dispatchAll(dispatch) }
        if let wake { out.woken = try timers(desk, wake) }
        out.settled = try settle(desk)
        return out
    }

    /// The runs whose item is over, a page at a time (R30); and an offer to repeat a
    /// task that was cancelled is withdrawn (R19).
    private func settle(_ desk: RoutineDesk) throws -> [Engine.RoutineRun] {
        for id in try desk.openOffers() where desk.task(id)?.end == .cancelled { try desk.withdraw(id) }
        var out: [Engine.RoutineRun] = [], after: String?
        repeat {
            let page = try desk.reconcile(after: after)
            out += page.changed
            after = page.next
        } while after != nil
        return out
    }

    private func timers(_ desk: RoutineDesk, _ wake: (String, String, String?) throws -> Void) throws -> [RoutineDesk.Timer] {
        let state = RegistroStore(paths: paths).state()
        let due = try desk.claimTimers(zone: zone, workToDo: { project, role in
            state.all.contains { $0.isOpen && $0.item.owner.project == project && $0.item.owner.role == role }
        })
        return try due.filter { t in
            let words = StandingCheck.guidance(try desk.standing(project: t.project, role: t.role), stamp: EngineRowCodec.stamp)
            return (try? wake(t.project, t.role, words)) != nil
        }
    }
}

/// What happened, for the routines that fire only then: the Registro, and the
/// commits of the project's folder.
struct RoutineSources {
    let paths: LampDPaths
    var git: (_ folder: String, _ since: Date) -> [Date] = RoutineSources.commits

    func entries(_ routine: Engine.Routine, since: Date) -> [RoutineActivity.Entry] {
        let state = RegistroStore(paths: paths)
        let events = state.load().events
        let projects = RegistroState(events: events).all.reduce(into: [String: String]()) { $0[$1.item.id] = $1.item.owner.project }
        var out = RoutineActivity.entries(events.filter { $0.at > since }, projects: { projects[$0] })
        let own = (try? ownRuns(routine)) ?? []
        for (name, team) in TeamsConfig.load(paths.teamsFile).projects {
            guard let folder = team.folder, folder.hasPrefix("/") else { continue }
            // A commit made while its own run worked is its own.
            for at in git(folder, since) where !own.contains(where: { $0.contains(at) }) { out.append(.init(at: at, what: "commit", project: name)) }
        }
        return out
    }

    /// When the runs its items had were working.
    private func ownRuns(_ routine: Engine.Routine) throws -> [DateInterval] {
        try Store.open(paths).read { tx in
            try tx.query("SELECT r.startedAt AS a, r.endedAt AS b FROM routineRuns q JOIN wakes w ON w.id = q.item OR w.item = q.item JOIN runs r ON r.id = w.run WHERE q.routine = ? AND r.startedAt IS NOT NULL",
                         [.text(routine.id)]).compactMap { row in
                guard let start = RoutineDesk.date(row["a"]) else { return nil }
                return DateInterval(start: start, end: max(start, RoutineDesk.date(row["b"]) ?? .distantFuture))
            }
        }
    }

    static func commits(_ folder: String, _ since: Date) -> [Date] {
        guard FileManager.default.fileExists(atPath: folder + "/.git") else { return [] }
        let process = Process(), out = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["git", "-c", "core.hooksPath=/dev/null", "-c", "core.fsmonitor=false", "-C", folder, "log", "--all", "--max-count=200", "--format=%ct"]
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { Double($0).map(Date.init(timeIntervalSince1970:)) }.filter { $0 > since }
    }
}
