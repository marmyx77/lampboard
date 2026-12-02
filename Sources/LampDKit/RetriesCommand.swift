import Foundation
import LampBoardCore

/// `lampd retries [on|off]`: the person's word that lampd tries work again by itself (D410,
/// proposed; it takes up D242). The word is the person's alone (`PersonOnly`); it acts only
/// where every brake is built (`RetrySwitch.built`), and says which are not.
public enum RetriesCommand {

    /// `lampd retries …`; nil for any other verb.
    public static func output(_ arguments: [String], paths: LampDPaths, now: Date = Date()) -> TeamCommand.Output? {
        guard arguments.first == "retries" else { return nil }
        let r = run(paths: paths, verb: arguments.dropFirst().first, now: now)
        return TeamCommand.Output(text: r.text, code: r.code)
    }

    public static func run(paths: LampDPaths, verb: String?, now: Date) -> (text: String, code: Int32) {
        let missing = RetrySwitch.Brake.allCases.filter { !RetrySwitch.built.contains($0) }.map(\.rawValue)
        do {
            switch verb {
            case "on"?, "off"?:
                // Said again, it is the same word, at the moment it was first said: what was held after it, a
                // retry lane spent while retries were on, is not taken up as what waited for the word (E-T10, D410).
                let word = verb == "on" ? RetrySwitch.on : "off"
                try Store.open(paths, now: { now }).write { tx in
                    if try tx.setting(RetrySwitch.name) != word { try tx.set(RetrySwitch.name, to: word, by: "you") }
                }
            case nil, "status"?: break
            default: return ("retries [on|off]", 2)
            }
            let word = Store.exists(paths) ? (try Store.open(paths).read { try $0.setting(RetrySwitch.name) }) : nil
            return ((lines(word: word, missing: missing, waiting: waiting(paths, now: now)) + taken(paths, now: now)).joined(separator: "\n"), 0)
        } catch {
            return ("not kept: \(error)", 1)
        }
    }

    /// What it says: the word, whether it acts, and what waits for it.
    static func lines(word: String?, missing: [String], waiting: [String]) -> [String] {
        var out: [String] = []
        if word != RetrySwitch.on {
            out.append("Retries are off: a failed run, a lost one and a run cut short wait for you. lampd retries on lets lampd go on by itself, within its brakes.")
        } else if !missing.isEmpty {
            out.append("Retries are on by your word, and wait for their brakes: \(missing.joined(separator: ", ")) \(missing.count == 1 ? "is" : "are") not built in this lampd. Nothing is tried again by itself until they are.")
        } else {
            out.append("Retries are on: lampd tries a failed run again by its lane, takes up work left without anybody, and wakes what monitors ask, within its brakes (six starts an hour for a piece of work, the machine's, how many at once, the budget, STOP).")
        }
        out += waiting
        return out
    }

    /// What the sweep took up by itself in the hour (E-R4…R7): how many, then each, the last
    /// twenty, with why, which try and how it went. Paperclip reports its invariant sweep the
    /// same way: counts, and up to twenty issues (assigned-work-sweep.ts, its report, at dadbc495).
    static func taken(_ paths: LampDPaths, now: Date) -> [String] {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return [] }
        let since = EngineRowCodec.stamp(now.addingTimeInterval(-RetryAllowance.window))
        let rows = (try? store.read { try $0.query("SELECT item, role, violation, attempt, outcome, message FROM recoveryClaims WHERE at > ? ORDER BY at DESC LIMIT 20", [.text(since)]) }) ?? []
        let count = (try? store.read { try $0.query("SELECT count(*) AS n FROM recoveryClaims WHERE at > ?", [.text(since)]).first?["n"]?.int }) ?? nil
        guard let count, count > 0 else { return [] }
        return ["Taken up by itself in the last hour: \(count)"] + rows.map { row in
            let message = row["message"]?.text ?? ""
            return "- \(row["item"]?.text ?? "?") (\(row["role"]?.text ?? "?")): \(row["violation"]?.text ?? "?"), try \(row["attempt"]?.int ?? 0), \(row["outcome"]?.text ?? "?") — \(message.count > 160 ? String(message.prefix(157)) + "..." : message)"
        }
    }

    /// The runs that count down to their retry, with their time.
    static func waiting(_ paths: LampDPaths, now: Date) -> [String] {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return [] }
        let runs = (try? store.read { try $0.all(Engine.Run.self, where: "state = 'scheduled'", order: "notBefore, id") }) ?? []
        let stamp = ISO8601DateFormatter()
        return runs.map { run in
            "- \(run.id)\(run.role.map { " (\($0))" } ?? ""): \(run.lane?.rawValue ?? "retry") \(run.attempt) at \(run.notBefore.map(stamp.string) ?? "?") — lampd task retry --id \(run.execution) starts it now"
        }
    }
}
