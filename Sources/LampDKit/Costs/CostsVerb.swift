import Foundation

/// The words of `lampd costs` and `lampd budget`, read off the command line
/// (`LampDArguments` has checked them) and given to who answers.
public enum CostsVerb {

    static let costs = ["by", "project", "role", "account", "run", "item", "from", "to", "period"]
    static let accounts = ["set", "billing", "plan", "price", "currency", "closed", "revision"]
    static let budget = ["scope", "metric", "window", "zone", "amount", "warn", "hard", "notify", "unpriced", "reserve", "active", "incident", "note"]

    public static func run(_ arguments: [String], paths: LampDPaths, environment: [String: String], now: Date = Date()) -> CostsCommand.Output {
        func values(_ names: [String]) -> [String: String] {
            names.reduce(into: [String: String]()) { out, name in
                if let at = arguments.firstIndex(of: "--\(name)"), at + 1 < arguments.count { out[name] = arguments[at + 1] }
            }
        }
        func flags(_ names: [String]) -> Set<String> { Set(names.filter { arguments.contains("--\($0)") }) }
        let notPerson: (String) -> String? = { PersonOnly.refusal(.current(environment: environment), to: $0) }
        let words = Array(arguments.dropFirst())
        if arguments.first == "budget" {
            return BudgetCommand.run(words, values(budget), flags: flags(["json"]), paths: paths, zone: .current, notPerson: notPerson)
        }
        if words.first == "accounts" {
            return CostAccounts.run(values(accounts), flags: flags(["json", "yearly"]), paths: paths, zone: .current, notPerson: notPerson)
        }
        return CostsCommand.run(values(costs), flags: flags(["json", "gaps", "system", "count-again"]), paths: paths, zone: .current, now: now)
    }
}
