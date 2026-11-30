import Foundation
@testable import LampBoardCore

private func templates(_ x: Any?) -> [String?] { x is NSNull ? [nil] : (x as? String).map { [$0] } ?? (x as? [Any])?.map { $0 as? String } ?? [] }
func ours(_ fn: String, _ a: [Any], _ now: Date) throws -> Any? {
    let name = String(fn.split(separator: "#")[1])
    switch name {
    case "extractRoutineVariableNames": return RoutineVariables.names(in: templates(a[0]))
    case "isBuiltinRoutineVariable": return RoutineVariables.builtins.contains(str(a[0]) ?? "")
    case "isValidRoutineVariableName": return RoutineVariables.isName(str(a[0]) ?? "")
    case "isRoutineDateVariableName": return RoutineVariables.isDateName(str(a[0]) ?? "")
    case "isValidRoutineDateString": return RoutineVariables.isDate(str(a[0]) ?? "")
    case "interpolateRoutineTemplate":
        var v: [String: RoutineValue] = [:]
        for (k, x) in (a.count > 1 ? a[1] as? J ?? [:] : [:]) {
            if let s = x as? String { v[k] = .text(s) } else if let n = x as? NSNumber { v[k] = CFBooleanLike(n) ? .bool(n.boolValue) : .number(n.doubleValue) } else { throw Skip("a value that is no text, number or yes") }
        }
        return opt(RoutineVariables.filled(a[0] as? String, v))
    case "syncRoutineVariablesWithTemplate":
        let have = try (a.count > 1 ? a[1] as? [J] ?? [] : []).map { try JSONDecoder().decode(RoutineVariable.self, from: JSONSerialization.data(withJSONObject: $0)) }
        return RoutineVariables.synced(templates(a[0]), existing: have).map { ["name": $0.name, "type": $0.type.rawValue, "required": $0.required] as J }
    case "validateCron", "parseCron": return (Cron.problem(str(a[0]) ?? "") == nil)
    case "nextCronTickFromExpression", "nextCronTickInTimeZone":
        let zone = name == "nextCronTickInTimeZone" ? str(a[1]) ?? "UTC" : "UTC", after = date(a.last)
        guard let after else { throw Skip("no moment") }
        do { return out(try CronClock(try Cron(str(a[0]) ?? ""), zone: zone).next(after: after)) } catch { return "refused" }
    default: return nil
    }
}
func CFBooleanLike(_ n: NSNumber) -> Bool { String(cString: n.objCType) == "c" || String(cString: n.objCType) == "B" }
