import Foundation
import LampBoardCore

/// `lampd places` and `lampd answers` (D401, D402): read by anybody, changed by the person
/// alone. Who calls is `Caller`'s to say, never a variable.
public enum AgentRulesCommand {

    /// What agents may do beside their own work, read or changed by the person; nil for another verb.
    public static func output(_ arguments: [String], paths: LampDPaths, caller: () -> Caller) -> TeamCommand.Output? {
        guard ["places", "answers"].contains(arguments.first ?? "") else { return nil }
        switch run(arguments, file: AgentRulesFile(paths: paths), home: paths.home, caller: caller) {
        case .success(let text): return .init(text: text, code: 0)
        case .failure(let error): return .init(text: "\(error)", code: 1)
        }
    }

    /// - Parameter caller: asked only for a change.
    public static func run(_ arguments: [String], file: AgentRulesFile, home: String, caller: () -> Caller) -> Result<String, LampDError> {
        guard let noun = arguments.first, let verb = arguments.dropFirst().first else { return .failure(.invalid("places list | answers list")) }
        let reads = verb == "list"
        if !reads, case .agent(let why) = caller() {
            return .failure(.invalid("\(noun) \(verb) is the person's: an agent does not change what agents may do (\(why)); nothing was done"))
        }
        do {
            switch (noun, verb) {
            case ("places", "list"): return .success(words(file.load(), home: home))
            case ("places", "on"), ("places", "off"):
                return .success(words(try file.update { $0.places.on = verb == "on" }, home: home))
            case ("places", "add"), ("places", "remove"):
                guard let folder = folder(arguments) else { return .failure(.invalid("places \(verb) -- <folder>")) }
                if verb == "add", let why = addRefusal(folder, home: home) { return .failure(.invalid(why)) }
                return .success(words(try file.update { rules in
                    rules.places.folders.removeAll { $0 == folder }
                    if verb == "add" { rules.places.folders.append(folder) }
                }, home: home))
            case ("answers", "list"): return .success(caps(file.load()))
            case ("answers", "cap"):
                let rest = Array(arguments.dropFirst(2)), o = Options(rest)
                let word = rest.enumerated().first { $0.offset == 0 || rest[$0.offset - 1] != "--project" ? !$0.element.hasPrefix("--") : false }?.element
                guard let project = o.value("project"), let word else { return .failure(.invalid("answers cap --project <p|*> anyone|not_creator|human_only|none")) }
                let policy = ResolverPolicy(rawValue: word)
                guard policy != nil || word == "none" else { return .failure(.invalid("answers cap: anyone, not_creator, human_only or none")) }
                return .success(caps(try file.update { $0.answerCaps[project] = policy }))
            default: return .failure(.invalid("places list|add|remove|on|off, answers list|cap"))
            }
        } catch {
            return .failure(.invalid("not written: \(error)"))
        }
    }

    static func folder(_ arguments: [String]) -> String? {
        arguments.firstIndex(of: "--").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
    }

    /// The home folder, or one above it, or one a program keeps for itself, is every file: never a place.
    static func addRefusal(_ folder: String, home: String) -> String? {
        guard folder.hasPrefix("/") || folder.hasPrefix("~/") else { return "\(folder): a place is a whole path, or one that starts with ~/" }
        let path = folder.hasPrefix("~/") ? home + folder.dropFirst() : folder
        let standard = (path as NSString).standardizingPath
        if standard == "/" || home == standard || home.hasPrefix(standard + "/") { return "\(folder) is the home folder, or holds it: it is not a place" }
        if standard.hasPrefix(home + "/"), WorkFolder.isHidden(String(standard.dropFirst(home.count + 1))) { return "\(folder) is a folder a program keeps for itself: it is not a place" }
        return nil
    }

    static func words(_ rules: AgentRules, home: String) -> String {
        let here = Set(rules.folders(home: home))
        var lines = [rules.places.on ? "on: an agent's file comes from its run's folder, its project's, or one of these"
                                     : "off: an agent's file comes from any folder but the home folder and the ones programs keep for themselves"]
        for folder in rules.places.folders {
            let path = folder.hasPrefix("~/") ? home + folder.dropFirst() : folder
            lines.append("  \(folder)" + (TargetReader.real(path).map { here.contains($0) } == true ? "" : "   (not on this machine)"))
        }
        return lines.joined(separator: "\n")
    }

    static func caps(_ rules: AgentRules) -> String {
        guard !rules.answerCaps.isEmpty else { return "no cap: each request says who may answer it, and is the person's when it does not" }
        return rules.answerCaps.sorted { $0.key < $1.key }.map { "\($0.key == AgentRules.wildcard ? "every project" : $0.key): \($0.value.rawValue) at the most" }.joined(separator: "\n")
    }
}
