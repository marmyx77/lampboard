import Foundation
import LampBoardCore

/// What the service does for the Registro every two minutes, when the person
/// turned it on (`registro` in the configuration): the net over the new turns,
/// the rules of time (a role proposal left a week becomes «Not now»), and each
/// deadline that fell. A deadline runs nothing yet: the executor does not exist
/// (§13 step 6), so a fallen one is recorded as held and stays with the person.
public struct RegistroRound {

    public static let every: TimeInterval = 120

    public let paths: LampDPaths
    public init(paths: LampDPaths) { self.paths = paths }

    /// The events of one round, already appended; the collector's memory saved.
    @discardableResult
    public func run(now: Date) throws -> [RegistroEvent] {
        let store = RegistroStore(paths: paths)
        let state = store.state()
        var open: [String: [(key: String, title: String)]] = [:]
        for entry in state.all where entry.isOpen && entry.item.kind == .problem {
            if let key = entry.item.identityKey { open[entry.item.owner.project, default: []].append((key, entry.item.title)) }
        }
        let collector = RegistroCollect(paths: paths)
        let (captured, memory) = collector.scan(now: now, open: open, memory: collector.loadMemory())
        var events = captured
        events += RegistroSweep.due(state, now: now)
        events += Self.deadlines(state, now: now, stopped: RegistroSwitches(paths: paths).stopped)
        try store.append(events)
        try collector.save(memory)
        return events
    }

    /// Each fallen deadline's outcome, with no executor and no brake yet.
    static func deadlines(_ state: RegistroState, now: Date, stopped: Bool) -> [RegistroEvent] {
        let situation = RegistroDeadline.Situation(now: now, enabledProjects: [], brakeReady: false, stopped: stopped,
                                                   seqNow: nil, precondition: { _ in nil })
        return state.all.compactMap { entry in
            RegistroDeadline.decide(entry, situation).map {
                RegistroEvent(at: now, .deadline(item: entry.item.id, outcome: $0))
            }
        }
    }
}
