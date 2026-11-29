import Foundation
import LampBoardCore

/// A director's wake (§9).
extension TeamWaker {

    // MARK: the director

    public func wake(project: String, team: TeamsConfig.Team, director: String, now: Date) -> Wake {
        guard let folder = team.folder else { return .none("\(project) names no folder in teams.json") }
        if executor.latest(project: project, role: director)?.status == .unknown {
            return .none("the director's last start or run was cut short: lampd task resume")
        }
        let agent: AgentDescriptor
        switch TeamSpec.agent(team, role: director, registry: executor.agents.registry) {
        case .success(let found): agent = found
        case .failure(let error):
            Self.notAllowed(paths: paths, project: project, role: director, why: error.message, now: now)
            return .none(error.message)
        }
        if let why = AgentGrants(paths: paths).refusal(TeamSpec.make(team, agent: agent, id: "x", folder: folder, instructions: "x", session: nil, wake: nil), project: project, role: director) {
            Self.notAllowed(paths: paths, project: project, role: director, why: why, now: now)
            return .none(why)
        }
        let key = "\(project)/\(director)"
        let ledger = TeamCommand.Ledgers(paths: paths).load()[key] ?? WakeBrake.Ledger()
        let digest = TeamCommand.digest(RegistroStore(paths: paths).state(), project: project, ledger: ledger, now: now, role: director)
        let trigger: WakeBrake.Trigger?
        if !ledger.pending.isEmpty {
            // Wakes already waiting: looked at again, none added.
            trigger = nil
        } else if digest.isEmpty {
            return .none("no digest")
        } else if digest.fingerprint != ledger.lastFingerprint || Self.endedSinceLastLook(ledger) {
            // A new digest; or the one a run just ended on, asked once, which
            // the brake skips when it is the digest the run already read.
            trigger = .digest
        } else {
            return .none("the same digest, already looked at")
        }
        let verdict = TeamCommand.wake(paths: paths, project: project, role: director, trigger: trigger, now: now)
        guard verdict.code == 0 else { return .verdict(verdict.text) }
        let digestLines = verdict.text.split(separator: "\n", omittingEmptySubsequences: false).dropFirst(2).map(String.init)

        let rotates = agent.sessionManagement?.rotates == true
        var session: String?
        var instructionsAtStart: String?
        var rotatedFrom: String?
        var note: String?
        if let last = executor.lastSession(project: project, role: director, adapter: agent.type) {
            session = last.session
            instructionsAtStart = last.instructionsAtStart
            // The last run left its session behind: a fresh one, from its handoff.
            if rotates, session == nil, let dropped = last.dropped,
               let handoff = RegistroCollect(paths: paths).handoff(session: dropped), SessionHandoff.hasHistory(handoff) {
                note = handoff
                rotatedFrom = dropped
            }
        }
        // Rotation between turns, from the handoff (§9): Claude Code's transcript says when.
        if rotates, let old = session {
            let collect = RegistroCollect(paths: paths)
            let current = RegistroCollect.instructionsFingerprint(folder) ?? "none"
            if let tokens = collect.tokens(session: old, since: nil),
               SessionRotation.decide(tokens, now: now, instructionsAtStart: instructionsAtStart, instructionsNow: current) != nil,
               let handoff = collect.handoff(session: old), SessionHandoff.hasHistory(handoff) {
                note = handoff
                rotatedFrom = old
                session = nil
            }
        }
        if session == nil { instructionsAtStart = RegistroCollect.instructionsFingerprint(folder) ?? "none" }

        // Claude's own run says of an id it does not resume.
        if agent.type != .claude, agent.resumable(session) == nil { session = nil }
        let wake = WakePayload.of(RegistroStore(paths: paths).state(), project: project, role: director,
                                  since: ledger.running?.startedAt ?? ledger.runs.first?.startedAt, digest: digestLines)
        let spec = TeamSpec.make(team, agent: agent, id: Self.taskId(project: project, role: director, now: now), folder: folder,
                                 instructions: Self.instructions(project: project, director: director, digest: digestLines, handoff: note),
                                 session: session, wake: wake)
        let outcome = executor.start(spec, origin: .auto, team: .init(project: project, role: director),
                                     rotatedFrom: rotatedFrom, instructionsAtStart: instructionsAtStart, now: now)
        if case .launched = outcome {
            executor.supersedeDeferred(project: project, role: director, by: spec.id, now: now)
            // What the person gave the director went with this wake's digest:
            // it has it, and nothing carries it a second time.
            let store = RegistroStore(paths: paths)
            let carried = store.state().all.filter { RegistroDigest.givenToDirector($0, director: director) && $0.item.owner.project == project }
            try? store.append(carried.map { RegistroEvent(at: now, .handed(item: $0.item.id, session: "wake", outcome: .delivered, detail: nil)) })
            // And the answers its digest says, that nothing had carried to it.
            let reach = ItemReach(paths: paths, state: store.state())
            let told = RegistroDigest.answered(store.state(), project: project, since: ledger.running?.startedAt ?? ledger.runs.first?.startedAt)
                .filter { !$0.delivery.delivered && reach.answers(director, for: $0) }
            try? store.append(told.map { RegistroEvent(at: now, .delivery(item: $0.item.id, session: "wake", outcome: .delivered, detail: nil)) })
        }
        switch outcome {
        case .launched, .launchTimedOut:
            // A timed-out start may be running: the brake keeps it as running.
            break
        case .refused, .parked, .launchFailed:
            _ = TeamCommand.done(paths: paths, project: project, role: director, failed: true, progress: false, now: now)
        }
        return .started(outcome)
    }

    /// A run ended after the brake last wrote anything down.
    static func endedSinceLastLook(_ ledger: WakeBrake.Ledger) -> Bool {
        guard ledger.running == nil, let ended = ledger.runs.first?.finishedAt else { return false }
        return ended > (ledger.skips.first?.at ?? .distantPast)
    }

    static func taskId(project: String, role: String, now: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd-HHmmss"
        func clean(_ s: String) -> String { String(s.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }) }
        return String("\(clean(project))-\(clean(role))-\(f.string(from: now))".prefix(80))
    }
}
