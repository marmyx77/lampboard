// Follows Paperclip (github.com/paperclipai/paperclip) at dadbc495: the respond, accept and reject
// routes of server/src/routes/issues.ts over `assertIssueThreadInteractionResolverAudience`, and
// `observeCrossIssueInfluence` of server/src/services/cross-issue-influence-limit.ts. MIT, Copyright
// (c) 2025 Paperclip AI. Changed: an agent is a run's role of this machine, read by `RunScope` and
// never from its words; one lock holds the cap and the answer. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// An agent's answer to another's request (A-I20, A-I21, A-I37): only what the request lets it,
/// from a run of its own, within the cap of its run; anything it cannot show is refused.
extension RequestDesk {

    public enum Replied: Equatable {
        case taken(words: String)
        /// A code of Paperclip's, and the words that say what to do instead.
        case refused(code: String, words: String)
    }

    /// Who a run is: its project and its role, or its task when it has none.
    public static func agent(_ scope: RunScope) -> String? {
        guard !scope.project.isEmpty else { return nil }
        if let role = scope.role { return "\(scope.project)/\(role)" }
        return scope.run.map { "\(scope.project)/\(Self.task(ofRun: $0))" }
    }

    /// Who asked: its role, else the task of the run it was asked from.
    static func agent(of item: RegistroItem, run: String?) -> String? {
        if let role = item.owner.role { return "\(item.owner.project)/\(role)" }
        return run.map { "\(item.owner.project)/\(Self.task(ofRun: $0))" }
    }

    static func task(ofRun run: String) -> String { run.lastIndex(of: "#").map { String(run[..<$0]) } ?? run }

    /// The roles a request may be addressed to, and how they stand now.
    public func standing(_ name: String) -> ResolverPolicy.Standing {
        let parts = name.split(separator: "/").map(String.init)
        guard parts.count == 2 else { return .unknown }
        let eligibility = RoleEligibility.of(parts[1], among: RoleMembers.live(parts[0], paths: paths))
        switch eligibility.waking {
        case .eligible: return .active
        case .paused: return .paused
        case .missing, .terminated: return .gone
        default: return .unknown
        }
    }

    /// The row's `resolver` for a request about to be filed, or why it is not filed.
    func resolverColumn(_ request: ItemRequest, item: RegistroItem, by asker: RequestAsker) -> Result<String, LampDError> {
        let governed = ResolverPolicy.isGoverned(request)
        if let addressee = request.addressee {
            let me = asker.scope.flatMap(Self.agent) ?? Self.agent(of: item, run: request.sourceRun)
            if let why = ResolverPolicy.addressRefusal(addressee, asker: me, governed: governed, standing: standing(addressee)) { return .failure(.invalid(why)) }
        }
        let cap = AgentRulesFile(paths: paths).load().cap(of: item.owner.project)
        // Addressed to an agent, it is for that agent unless it says otherwise.
        let snapshot = ResolverPolicy.snapshot(requested: request.resolverPolicy, standard: request.addressee != nil ? .anyone : nil, cap: cap, governed: governed)
        return .success(ResolverPolicy.column(snapshot))
    }

    /// - Parameter scope: the run's, as `RunScope` and its token say; nil when it is no run.
    public func reply(_ item: String, _ response: Engine.JSON, by scope: RunScope?, now: Date) throws -> Replied {
        let lock = RegistroStore(paths: paths).path + ".desk.lock"
        try LampDPaths.makeDirectory((lock as NSString).deletingLastPathComponent)
        return try FileLock.with(lock) { try replyHeld(item, response, by: scope, now: now) }
    }

    private func replyHeld(_ item: String, _ response: Engine.JSON, by scope: RunScope?, now: Date) throws -> Replied {
        func no(_ code: ResolverPolicy.Denial, _ words: String) -> Replied { .refused(code: code.rawValue, words: words) }
        guard let (_, row, request) = try load(item), let entry = RegistroStore(paths: paths).state()[item] else {
            return no(.notFound, "\(item) asks nothing with a form")
        }
        guard let scope, let agent = Self.agent(scope), let run = scope.run, !run.trimmed.isEmpty else {
            return no(.runNeeded, "An agent answers from a run of its own, which is written beside the answer: this is no run lampd started.")
        }
        guard row.state == .pending else { return no(.resolved, "\(item) is \(row.state.rawValue) already") }
        guard entry.isOpen else { return no(.closed, "\(item) is closed already") }
        if let refused = audience(row, request, entry, agent: agent, run: run) { return refused }
        // Another task's request takes a place of the run's cap; its own task's, none.
        let cross = row.sourceRun.map { Self.task(ofRun: $0) != Self.task(ofRun: run) } ?? true
        let counter = AnswerCounter(paths: paths)
        if cross {
            let cap = ResolverPolicy.cap(prior: try counter.count(run: run))
            guard cap.allowed else {
                return .refused(code: ResolverPolicy.capCode, words: ResolverPolicy.capWords(cap, agent: agent, owner: Self.agent(of: entry.item, run: row.sourceRun) ?? "the one that asked"))
            }
        }
        switch try respond(item, response, device: ItemActor.agentPrefix + agent, now: now) {
        case .refused(let why): return .refused(code: "invalid", words: why)
        case .already: return .refused(code: ResolverPolicy.Denial.resolved.rawValue, words: "\(item) is answered already")
        case .taken(let words, _, _):
            if cross { try counter.charge(run: run, item: item, at: now) }
            return .taken(words: words)
        }
    }
}

extension RequestDesk {

    /// Why this agent may not answer it, by the request's own rule; nil when it may.
    func audience(_ row: Engine.Request, _ request: ItemRequest, _ entry: RegistroState.Entry, agent: String, run: String) -> Replied? {
        if let addressee = row.addressee, standing(addressee) != .active {
            return .refused(code: ResolverPolicy.Denial.addressee.rawValue, words: "\(addressee) cannot be woken now: the request is the person's until it can")
        }
        let asked = ResolverPolicy.Asked(agent: Self.agent(of: entry.item, run: row.sourceRun), run: row.sourceRun, toAgent: row.addressee,
                                         policy: ResolverPolicy.snapshot(column: row.resolver))
        // A verdict on work in review: the work's own rule narrows it (A-I27).
        let review = (try? Store.open(paths).read { tx in try WorkReviewDesk.verdict(on: row, tx, entry: entry)?.standing }) ?? nil
        let verdict = ResolverPolicy.evaluate(.agent(agent, run: run), asked, restriction: review.flatMap(WorkReviewRule.restriction), governed: ResolverPolicy.isGoverned(request))
        if case .denied(_, let code, let words) = verdict { return .refused(code: code.rawValue, words: words) }
        return nil
    }

    /// Whether this run may answer this request, by its rule.
    public func mayAnswer(_ item: String, by scope: RunScope?) -> Bool { answerable(by: scope).contains { $0.item == item } }

    /// The pending requests of every project this run may answer, by the rule of each: what
    /// `item list --answerable` prints, and what a run may read of another project.
    public func answerable(by scope: RunScope?) -> [Engine.Request] {
        guard let scope, let agent = Self.agent(scope), let run = scope.run, Store.exists(paths),
              let store = try? Store.open(paths),
              let rows = try? store.read({ try $0.all(Engine.Request.self, where: "state = 'pending'", order: "createdAt, item") }) else { return [] }
        let state = RegistroStore(paths: paths).state()
        return rows.filter { row in
            guard let entry = state[row.item], entry.isOpen, let request = Self.request(row) else { return false }
            return audience(row, request, entry, agent: agent, run: run) == nil
        }
    }
}

extension RequestDesk {

    static let goneOutcome = "addressee_deleted"

    // theirs: server/src/services/issue-thread-interactions.ts#cancelPendingForDeletedAddressee at dadbc495
    /// The pending requests addressed to a role that is no more: cancelled, each in a write of its
    /// own, and told to who asked. A paused one keeps them: the person answers them meanwhile.
    @discardableResult
    public func cancelForGone(now: Date) throws -> [String] {
        guard Store.exists(paths) else { return [] }
        let store = try Store.open(paths)
        let pending = try store.read { try $0.all(Engine.Request.self, where: "state = 'pending' AND addressee IS NOT NULL", order: "createdAt, item") }
        var cancelled: [String] = []
        // Only a team this machine reads says that one of its roles is gone: a file not read says nothing.
        let teams = TeamsConfig.load(paths.teamsFile).projects
        let state = RegistroStore(paths: paths).state()
        for row in pending {
            guard let addressee = row.addressee, let project = addressee.split(separator: "/").first, teams[String(project)] != nil,
                  standing(addressee) == .gone else { continue }
            let result = Self.closing(over: row.result, ["outcome": .string(Self.goneOutcome), "reason": .string("Cancelled because the addressed agent was removed")])
            let won = try store.write { tx -> Bool in
                guard let moved = try tx.move(Engine.Request.self, row.item, seen: .pending, version: row.version, event: .cancel, by: "addressee gone", change: {
                    $0.result = result
                    $0.resolvedBy = "lampd"
                    $0.resolvedAt = now
                }).won else { return false }
                try tx.post(RegistroEvent(at: now, .withdrawn(item: row.item, by: "lampd")))
                try RequestWakes.settled(tx, moved, entry: state[row.item], by: "lampd")
                return true
            }
            if won { cancelled.append(row.item) }
        }
        _ = try? store.flush([.registro])
        return cancelled
    }
}

/// The requests of other tasks a run has answered: one line each, written under the desk's lock.
struct AnswerCounter {
    let file: String

    init(paths: LampDPaths) { file = paths.stateDirectory + "/answers-by-run.jsonl" }

    struct Line: Codable { var run: String; var item: String; var at: Date }

    /// What cannot be read is a cap reached: nothing is answered on a count nobody knows.
    func count(run: String) throws -> Int {
        guard let data = FileManager.default.contents(atPath: file) else {
            if FileManager.default.fileExists(atPath: file) { return Int.max - 1 }
            return 0
        }
        var seen: Set<String> = []
        for line in data.split(separator: UInt8(ascii: "\n")) where !line.isEmpty {
            guard let read = try? JSONDecoder.iso.decode(Line.self, from: Data(line)) else { return Int.max - 1 }
            if read.run == run { seen.insert(read.item) }
        }
        return seen.count
    }

    /// Once for a request: the same answered again takes no second place.
    func charge(run: String, item: String, at: Date) throws {
        try LampDPaths.makeDirectory((file as NSString).deletingLastPathComponent)
        var data = FileManager.default.contents(atPath: file) ?? Data()
        data.append(try JSONEncoder.iso.encode(Line(run: run, item: item, at: at)))
        data.append(UInt8(ascii: "\n"))
        try AtomicFile.write(data, to: file)
    }
}

extension JSONDecoder {
    static var iso: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
}

extension JSONEncoder {
    static var iso: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = .sortedKeys; return e }
}
