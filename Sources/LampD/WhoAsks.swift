import Foundation
import LampBoardCore
import LampDKit

/// Which run asks, and so which role, is proved by its processes (D381), never by a name it can
/// choose: given once, before any verb.
func proveRuns() {
    RoleAssignDesk.provedRun = { RunScope.proved(environment: environment, paths: paths).map { ($0.project, $0.role) } }
}

/// A role that only checks says and asks, before anything else of the item is looked at (D381).
func refuseWhatACheckerMayNot() {
    let verb = arguments.dropFirst().first.map { $0.hasPrefix("--") ? "new" : $0 } ?? ""
    let actor = RoleAssignDesk.current(paths: paths, environment: environment, scope: bound?.scope)
    if let why = RoleAssignDesk(paths: paths).checkRefusal(verb, Array(arguments.dropFirst()), by: actor) { fail(why, code: 1) }
}

/// `lampd mac-link`: the Mac's own road, over ssh. An agent's hands on it are not the Mac's.
func macLinkVerb() -> Never {
    if let why = PersonOnly.refusal(.current(environment: environment), to: "speak for their Mac") { fail(why, code: 1) }
    let client = MacLinkClient(paths: paths, readingsFolder: NodeToday.folder(paths: paths, config: config)) { line in
        UnixSocket.sendAll(1, Array((line + "\n").utf8))
    }
    exit(client.run(lines: MacLinkClient.standardInputLines()))
}
