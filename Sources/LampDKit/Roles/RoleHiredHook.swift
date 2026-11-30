// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/hire-hook.ts at dadbc495 (`notifyHireApproved`). MIT, Copyright
// (c) 2025 Paperclip AI. Changed: a program the person named in teams.json, told on its
// standard input; what came of it is said on the proposal, once. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// The person's own program told that a role of theirs is ready (T-H14). Nothing hangs on
/// it: a failure is said and the role is as ready as it was.
public struct RoleHiredHook {

    /// Seconds it may take.
    var deadline: TimeInterval = 30

    public let paths: LampDPaths
    public var now: () -> Date
    public var process: TaskProcess = LiveTaskProcess()

    public init(paths: LampDPaths, now: @escaping () -> Date = Date.init) {
        self.paths = paths
        self.now = now
    }

    struct Payload: Encodable {
        let project: String, role: String, name: String, item: String, approvedAt: Date
        let message = "The person said yes to this role, its test passed, and it is ready."
    }

    // theirs: server/src/services/hire-hook.ts#notifyHireApproved at dadbc495
    func call(_ hire: RoleHireDesk.Hire, log: (String) -> Void) {
        let team = TeamsConfig.load(paths.teamsFile).projects[hire.project]
        guard team?.roles?.contains(hire.role) == true else { return log("hired: \(hire.project)/\(hire.role) is not in the team, nothing is told") }
        guard let program = team?.onHired else { return }
        guard !isSaid(hire) else { return }
        let said: String
        // What a link names is what runs: /bin/true is a link on many machines, a folder never runs.
        let resolved = URL(fileURLWithPath: program).resolvingSymlinksInPath().path
        if !program.hasPrefix("/") || !FileManager.default.isExecutableFile(atPath: resolved)
            || (try? FileManager.default.attributesOfItem(atPath: resolved))?[.type] as? FileAttributeType != .typeRegular {
            said = "Your program for new roles is not executable: nothing was told."
        } else {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            encoder.dateEncodingStrategy = .iso8601
            let data = (try? encoder.encode(Payload(project: hire.project, role: hire.role, name: hire.proposal.name, item: hire.item, approvedAt: hire.answeredAt))) ?? Data()
            do {
                let out = try process.run(TaskInvocation(tool: program, arguments: ["hired"], directory: team?.folder ?? "/", environment: [:], input: data),
                                          deadline: deadline) { _ in false }
                // What it printed is its own: the exit code alone is said.
                said = out.timedOut ? "Your program for new roles did not end in \(Int(deadline)) seconds." : out.status == 0 ? "Your program for new roles was told."
                    : "Your program for new roles failed (exit \(out.status))."
            } catch {
                said = "Your program for new roles could not be started."
                log("hired: \(ProbeDiagnostic.errorName(error) ?? "?")")
            }
        }
        say(said, hire)
    }

    /// Cut short while it was told: whether it was is not known.
    func unknown(_ hire: RoleHireDesk.Hire) {
        guard TeamsConfig.load(paths.teamsFile).projects[hire.project]?.onHired != nil, !isSaid(hire) else { return }
        say("Your program for new roles was being told when this machine stopped: what came of it is not known, and it is not told again.", hire)
    }

    private func id(_ hire: RoleHireDesk.Hire) -> String { "hired-\(hire.item)-\(hire.tries)" }
    private func isSaid(_ hire: RoleHireDesk.Hire) -> Bool { RegistroStore(paths: paths).state()[hire.item]?.thread.contains { $0.message.id == id(hire) } != false }
    private func say(_ words: String, _ hire: RoleHireDesk.Hire) {
        let at = max(now(), hire.updatedAt)
        try? RegistroStore(paths: paths).append(RegistroEvent(at: at, .said(item: hire.item, message: ItemMessage(id: id(hire), by: "agent", name: RoleProposal.maker, text: words, at: at), back: nil)))
    }
}
