import Foundation
import LampBoardCore

/// A run with the manual in it (D236): `claude` is given the skill's folder, may call
/// what the skill says, and starts a fresh conversation with the contract after its
/// instructions; another agent is told where the folder is. A manual that cannot be
/// written is said, and the run goes on without.
public struct SkilledProcess: TappedTaskProcess {
    private(set) var inner: TaskProcess
    let skill: AgentSkill
    /// Where `lampd` is, so that a run finds the one it was started by.
    let selfPath: String?
    /// Whose the run is, when it is not its folder's project (`RunScope`).
    let scope: RunScope?
    let report: (String) -> Void

    public init(_ inner: TaskProcess, paths: LampDPaths, selfPath: String? = nil, scope: RunScope? = nil,
                report: @escaping (String) -> Void = { FileHandle.standardError.write(Data("lampd: \($0)\n".utf8)) }) {
        self.init(inner, skill: AgentSkill(paths: paths), selfPath: selfPath, scope: scope, report: report)
    }

    init(_ inner: TaskProcess, skill: AgentSkill, selfPath: String?, scope: RunScope? = nil, report: @escaping (String) -> Void) {
        self.inner = inner
        self.skill = skill
        self.selfPath = selfPath
        self.scope = scope
        self.report = report
    }

    /// The run's log, told by the process within.
    public var tap: RunOutputTap? {
        get { (inner as? TappedTaskProcess)?.tap }
        set {
            guard var process = inner as? TappedTaskProcess else { return }
            process.tap = newValue
            inner = process
        }
    }

    public func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
        let resuming = Self.session(invocation.arguments)
        let folder: String
        do { folder = try skill.folder(resuming: resuming) } catch {
            report("the agents' manual is not in this run: \(error)")
            return try inner.run(scoped(invocation), deadline: deadline, line: line)
        }
        let version = (folder as NSString).lastPathComponent
        var seen = false
        return try inner.run(equipped(invocation, folder: folder), deadline: deadline) { text in
            if !seen, let session = Self.started(text) {
                seen = true
                do { try SkillSessions(paths: skill.paths).keep(session, version: version, at: Date()) } catch {
                    report("the manual's version is not kept for this conversation: \(error)")
                }
            }
            return line(text)
        }
    }

    /// The invocation with the manual: pure, so that what changes in a run is one look.
    func equipped(_ invocation: TaskInvocation, folder: String) -> TaskInvocation {
        var out = scoped(invocation)
        out.environment["LAMPBOARD_SKILL"] = AgentSkill.inside(folder)
        if let path = searchPath(invocation.environment["PATH"] ?? nil) { out.environment["PATH"] = path }
        guard Self.isClaude(invocation) else { return out }
        if let at = out.arguments.firstIndex(of: "--allowedTools"), at + 1 < out.arguments.count {
            out.arguments[at + 1] = ([out.arguments[at + 1]] + AgentCommands.allowed).joined(separator: ",")
        }
        out.arguments += ["--add-dir", folder]
        // A conversation taken up again has read it: not a second time (M04).
        if Self.session(invocation.arguments) == nil {
            out.input += Data(("\n\n---\n" + AgentManual.contract.trimmed + "\n\nYour skill `\(AgentManual.name)` has the rest.\n").utf8)
        }
        return out
    }

    /// Told whose it is, with the manual or without.
    func scoped(_ invocation: TaskInvocation) -> TaskInvocation {
        var out = invocation
        for (name, value) in (scope ?? RunScope(project: ProjectName.of(invocation.directory))).variables { out.environment[name] = value }
        return out
    }

    static func isClaude(_ invocation: TaskInvocation) -> Bool { invocation.arguments.contains("stream-json") }

    static func session(_ arguments: [String]) -> String? {
        guard let at = arguments.firstIndex(of: "--resume"), at + 1 < arguments.count else { return nil }
        return arguments[at + 1]
    }

    /// The conversation a line of Claude Code's stream is of.
    static func started(_ line: String) -> String? {
        guard line.contains("\"session_id\""),
              let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              let session = object["session_id"] as? String, V1Validation.isSessionId(session) else { return nil }
        return session
    }

    private func searchPath(_ given: String?) -> String? {
        guard let selfPath, (selfPath as NSString).lastPathComponent == "lampd" else { return nil }
        let folder = (selfPath as NSString).deletingLastPathComponent
        let now = given ?? ProcessInfo.processInfo.environment["PATH"] ?? "/usr/local/bin:/usr/bin:/bin"
        return now.split(separator: ":").contains(Substring(folder)) ? nil : folder + ":" + now
    }
}
