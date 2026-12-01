import Foundation
import LampBoardCore

/// A run's token budget held against what its stream does not say (the rehearsal's R3: 910,026
/// against 400,000). Claude Code writes its sub-agents' calls beside the conversation, in
/// `<session>/subagents/`, and not on its standard output: a run that works through them is
/// past its budget with its stream far under it. Looked at while it runs, every few seconds and
/// at once when the stream is quiet, with what the stream said: the two together, as the run's
/// end counts them (`RegistroCollect.tokens`).
final class RunBudgetProbe: @unchecked Sendable, Equatable {
    static func == (a: RunBudgetProbe, b: RunBudgetProbe) -> Bool { a === b }

    let budget: Int
    /// Where its account keeps its conversations: `<config>/projects`.
    let projects: String
    /// The stream's tokens so far and its session, from the thread that reads it.
    let stream: () -> (tokens: Int, session: String?)
    static let every: TimeInterval = 2

    private let lock = NSLock()
    private var lookedAt = Date.distantPast
    private var over = false
    private var sizes: [String: (size: Int, tokens: TranscriptTokens)] = [:]

    init(budget: Int, projects: String, stream: @escaping () -> (tokens: Int, session: String?)) {
        self.budget = budget
        self.projects = projects
        self.stream = stream
    }

    /// The projects folder of the account a spec runs on.
    static func projects(configDir: String?, environment: [String: String]) -> String {
        (configDir ?? environment["CLAUDE_CONFIG_DIR"] ?? (environment["HOME"] ?? NSHomeDirectory()) + "/.claude") + "/projects"
    }

    /// Past its budget, the stream's and its sub-agents' together.
    func isOver(now: Date = Date()) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if over { return true }
        guard now.timeIntervalSince(lookedAt) >= Self.every else { return false }
        lookedAt = now
        let (said, session) = stream()
        guard let session else { return false }
        over = said + side(session) > budget
        return over
    }

    /// What its sub-agents spent: each file read again only when it grew.
    func side(_ session: String) -> Int {
        let fm = FileManager.default
        guard let folders = try? fm.contentsOfDirectory(atPath: projects) else { return 0 }
        var total = 0
        for folder in folders {
            let agents = "\(projects)/\(folder)/\(session)/subagents"
            guard let files = try? fm.contentsOfDirectory(atPath: agents) else { continue }
            for file in files.sorted() where file.hasSuffix(".jsonl") {
                let path = "\(agents)/\(file)"
                let size = (try? fm.attributesOfItem(atPath: path)[.size] as? NSNumber)?.intValue ?? 0
                if let known = sizes[path], known.size == size { total += TaskTokens(known.tokens).total; continue }
                guard let data = fm.contents(atPath: path) else { continue }
                let tokens = TranscriptTokens.read(lines: String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init), since: nil)
                sizes[path] = (size, tokens)
                total += TaskTokens(tokens).total
            }
        }
        return total
    }
}
