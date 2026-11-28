import Foundation
import LampBoardCore

/// The Today tab (D4): every machine's readings as one, with the Inbox the
/// phone already holds and its sessions, made into the Core's `Today`.
extension LightsStore {

    /// Asks every machine for its readings. A machine that keeps none, or whose
    /// `lampd` predates them, adds nothing: no readings is no section, never an error.
    func loadToday() async {
        var found: [String: TodayJSON.Payload] = [:]
        for source in sources {
            if let today = await source.today() { found[source.id] = today }
        }
        todayReadings = TodayJSON.merge(found)
        todayLoadedOnce = true
    }

    /// The page at `now`: the readings, the merged Inbox, the sessions.
    func todayPage(at now: Date, timeZone: TimeZone = .current) -> Today {
        Today(.init(now: now, timeZone: timeZone, readings: todayReadings?.readings ?? [], inbox: inboxBoard.payload,
                    sessions: allSessions.map { session in
                        Today.Session(id: session.id, name: session.displayName, status: session.status.rawValue,
                                      lastWords: session.lastMessage, at: session.updatedAt)
                    }))
    }
}
