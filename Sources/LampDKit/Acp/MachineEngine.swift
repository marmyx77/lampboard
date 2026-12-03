import Foundation
import LampBoardCore

/// The machine's engine for Claude Code (E-E33, J6): what `lampd serve` runs with, from
/// `LAMPD_CLAUDE_ENGINE` in its unit. A lampd started over ssh, as the Mac's reads and
/// acts are, has none of the unit's environment: it read the product's ACP and the role
/// page said «ACP · The default» on a machine whose runs start on the command line. The
/// service writes the engine it runs with at its start; every other lampd reads it there.
public enum MachineEngine {

    static func file(_ paths: LampDPaths) -> String { paths.stateDirectory + "/machine-engine" }

    /// lampd's own variable first, then what the service said, then the product's.
    public static func resolve(environment: [String: String], paths: LampDPaths) -> ClaudeEngine {
        if let own = environment[ClaudeEngine.machineVariable].flatMap({ ClaudeEngine(rawValue: $0.trimmingCharacters(in: .whitespaces).lowercased()) }) { return own }
        let kept = (try? String(contentsOfFile: file(paths), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        return kept.flatMap { ClaudeEngine(rawValue: $0) } ?? ClaudeEngine.product
    }

    /// Said by the service as it starts: its own engine, or none when its unit says none.
    public static func record(environment: [String: String], paths: LampDPaths) {
        guard let engine = environment[ClaudeEngine.machineVariable].flatMap({ ClaudeEngine(rawValue: $0.trimmingCharacters(in: .whitespaces).lowercased()) }) else {
            try? FileManager.default.removeItem(atPath: file(paths))
            return
        }
        try? LampDPaths.makeDirectory(paths.stateDirectory)
        try? AtomicFile.write(Data((engine.rawValue + "\n").utf8), to: file(paths))
    }
}
