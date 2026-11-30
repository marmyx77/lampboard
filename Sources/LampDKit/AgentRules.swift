import Foundation
import LampBoardCore

/// Two rules about the agents that only the person changes (D401, D402), kept in one file of
/// this machine's: where an agent's files may come from besides its own work's folder, and who
/// may answer a project's requests at the most.
public struct AgentRules: Codable, Sendable, Equatable {

    public struct Places: Codable, Sendable, Equatable {
        /// The rule of the registered folder (A-W12): on, a file comes from the run's folder, the
        /// project's, or one of `folders`; off, from anywhere but the home folder itself and the
        /// folders programs keep for themselves.
        public var on: Bool
        /// Allowed besides the project's, `~/` for the home folder.
        public var folders: [String]
    }

    public var places: Places
    /// A cap by project, and `*` for every project: it narrows what a request asks, never widens it.
    public var answerCaps: [String: ResolverPolicy]

    /// Where the files this machine hands to the person's Mac go, in the place of the Mac's own
    /// `~/_input` (D401): there from the first day.
    public static let presetFolder = "~/_input"
    public static let standard = AgentRules(places: Places(on: true, folders: [presetFolder]), answerCaps: [:])

    public static let wildcard = "*"

    /// The narrower of a project's cap and the cap of every project.
    public func cap(of project: String) -> ResolverPolicy? {
        let caps = [answerCaps[project], answerCaps[Self.wildcard]].compactMap { $0 }
        return caps.max { $0.rank < $1.rank }
    }

    /// The allowed folders, as this machine has them: what is not there is left out.
    public func folders(home: String) -> [String] {
        places.folders.compactMap { folder in
            let path = folder == "~" ? home : folder.hasPrefix("~/") ? home + folder.dropFirst() : folder
            return TargetReader.real(path)
        }
    }
}

/// The file, read and written under a lock. What cannot be read is the rule at its strictest:
/// the registered folder only, and every request the person's.
public struct AgentRulesFile: Sendable {
    public let path: String

    public init(paths: LampDPaths) { path = paths.stateDirectory + "/agent-rules.json" }

    public func load() -> AgentRules {
        guard let data = FileManager.default.contents(atPath: path) else { return .standard }
        guard let rules = try? JSONDecoder().decode(AgentRules.self, from: data) else {
            return AgentRules(places: .init(on: true, folders: []), answerCaps: [AgentRules.wildcard: .humanOnly])
        }
        return rules
    }

    @discardableResult
    public func update(_ change: (inout AgentRules) throws -> Void) throws -> AgentRules {
        try LampDPaths.makeDirectory((path as NSString).deletingLastPathComponent)
        return try FileLock.with(path + ".lock") {
            var rules = FileManager.default.fileExists(atPath: path) ? load() : .standard
            try change(&rules)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try AtomicFile.write(try encoder.encode(rules), to: path)
            return rules
        }
    }
}
