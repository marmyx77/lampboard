import Foundation
import LampBoardCore

/// `lampd item monitor`: «look at this again at T» on an item (E-M4, E-M5). An agent's verb:
/// a role's run sets it on its own role's items, the person on any. The engine's look sweeps
/// them (`TaskExecutor.watch`): its role is woken then, as by anything lampd asks by itself.
public enum MonitorCommand {

    /// Whose run asks: the role its unit's task is, from lampd's own store; nil for none.
    public static func role(paths: LampDPaths, cgroup: String) -> TaskRecord.TeamRef? {
        guard let leaf = cgroup.split(whereSeparator: { $0 == "/" || $0 == "\n" }).first(where: { $0.hasPrefix(TaskExecutor.unitPrefix) && $0.hasSuffix(".service") }) else { return nil }
        let id = String(leaf.dropFirst(TaskExecutor.unitPrefix.count).dropLast(".service".count))
        return ((try? Store.open(paths).read { try $0.record(id) }) ?? nil)?.team
    }

    /// - Parameters:
    ///   - person: who asks is the person (the one `Caller`).
    ///   - role: the role whose run asks, when one does.
    public static func run(paths: LampDPaths, option: (String) -> String?, clear: Bool, person: Bool, role: TaskRecord.TeamRef?, now: Date) -> (text: String, code: Int32) {
        guard let item = option("item"), !item.isEmpty else { return ("item monitor --item <id> (--at <when> | --in <seconds>) [--note <words>] [--service <name>] [--max <n>] | --clear", 2) }
        guard let entry = RegistroStore(paths: paths).state()[item] else { return ("no such item: \(item)", 1) }
        if !person {
            guard let role else { return ("only a role's run, or the person, sets a monitor: this is neither", 1) }
            guard entry.item.owner.project == role.project, entry.item.owner.role == role.role else { return ("\(item) is not \(role.role)'s: a role watches its own items", 1) }
        }
        let desk = MonitorDesk(paths: paths)
        // The person's is the person's: a role neither replaces it nor takes it away.
        if !person, desk.of(item)?.setBy == "you" { return ("\(item) is watched by the person: theirs to change", 1) }
        do {
            if clear { return try desk.clear(item) ? ("\(item): no monitor", 0) : ("\(item) had no monitor", 1) }
            if let said = option("in"), !(Int(said).map { $0 >= Int(ItemMonitor.soonest) } ?? false) { return ("--in is a whole number of seconds, a minute at least", 2) }
            if let said = option("max"), Int(said) == nil { return ("--max is a whole number from 1 to 100", 2) }
            let at = option("at").flatMap { RegistroCommand.parseDate($0, now: now) } ?? option("in").flatMap(Int.init).map { now + TimeInterval($0) }
            guard let at else { return ("--at <when> or --in <seconds>", 2) }
            let monitor = ItemMonitor(item: item, project: entry.item.owner.project, role: entry.item.owner.role, nextAt: at, note: option("note") ?? "",
                                      service: option("service"), maxAttempts: option("max").flatMap(Int.init), setBy: person ? "you" : role.map { "\($0.project)/\($0.role)" } ?? "?")
            if let problem = try desk.set(monitor, now: now) { return (problem, 2) }
            let held = ((try? Store.open(paths).read { RetrySwitch.isOn(word: try $0.setting(RetrySwitch.name)) }) ?? false) ? "" : "; its wake is kept, held, unless its team's work starts by itself"
            // Whoever has the work then is woken (red 15); now, whoever has it now.
            let holder = ((try? Store.open(paths).read { try $0.get(Engine.Work.self, item)?.role }) ?? nil) ?? entry.item.owner.role
            return ("\(item): \(holder ?? "its role") is woken about it at \(ISO8601DateFormatter().string(from: at))\(held)", 0)
        } catch {
            return ("not kept: \(error)", 1)
        }
    }
}
