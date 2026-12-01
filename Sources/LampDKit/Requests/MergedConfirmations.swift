// Follows Paperclip (github.com/paperclipai/paperclip) at dadbc495: `sweepMergedPullRequestConfirmations`
// of server/src/services/issue-thread-interactions.ts and the reconcile cadence of
// server/src/services/merged-pr-confirmation-work.ts. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: no webhook hints; the round looks, and a state is kept five minutes in a file. See
// Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// The confirmations that ask only to merge pull requests, said yes to by lampd once every one of
/// them is merged (A-I29): answered as `system:pr-merged`, and the role that asked woken as its
/// continuation says. A state nobody can tell is no merge.
public struct MergedConfirmations {

    public let paths: LampDPaths
    /// A pull request's state: `merged`, `open`, `closed`, `draft`; nil when it cannot be told.
    let state: (LiveProduct.PullRequest) -> String?

    // theirs: server/src/services/merged-pr-confirmation-work.ts#MERGE_CONFIRMATION_RECONCILE_MS at dadbc495
    /// How long a state is taken as it was read.
    public static let fresh: TimeInterval = 5 * 60
    /// At most this many pull requests asked in a round: a round is not held up by GitHub.
    static let perRound = 10

    public init(paths: LampDPaths, state: @escaping (LiveProduct.PullRequest) -> String?) {
        self.paths = paths
        self.state = state
    }

    /// `gh pr view`, as the products' live states are read.
    public static func live(paths: LampDPaths) -> MergedConfirmations {
        let reader = LiveProductReader()
        return MergedConfirmations(paths: paths) { reader.details($0)?.state }
    }

    var cacheFile: String { paths.stateDirectory + "/pull-request-states.json" }

    struct Seen: Codable { var state: String; var at: Date }

    /// - Returns: the requests said yes to.
    @discardableResult
    public func sweep(now: Date) throws -> [String] {
        guard Store.exists(paths) else { return [] }
        let rows = try Store.open(paths).read { try $0.all(Engine.Request.self, where: "state = 'pending' AND kind = 'request_confirmation'", order: "createdAt, item") }
        let candidates = rows.compactMap { row -> (Engine.Request, [LiveProduct.PullRequest])? in
            guard let request = RequestDesk.request(row) else { return nil }
            let named = MergeConfirmation.references(request)
            return named.isEmpty ? nil : (row, named)
        }
        guard !candidates.isEmpty else { return [] }
        var seen = (try? JSONDecoder.iso.decode([String: Seen].self, from: Data(contentsOf: URL(fileURLWithPath: cacheFile)))) ?? [:]
        var asked = 0
        for (_, named) in candidates {
            for pull in named where !Self.isFresh(seen[Self.key(pull)], now: now) && asked < Self.perRound {
                asked += 1
                seen[Self.key(pull)] = Seen(state: state(pull) ?? "unknown", at: now)
            }
        }
        if asked > 0 {
            try LampDPaths.makeDirectory(paths.stateDirectory)
            try AtomicFile.write(try JSONEncoder.iso.encode(seen.filter { now.timeIntervalSince($0.value.at) < Self.fresh * 12 }), to: cacheFile)
        }
        var accepted: [String] = []
        let desk = RequestDesk(paths: paths)
        for (row, named) in candidates where named.allSatisfy({ seen[Self.key($0)]?.state == "merged" }) {
            if case .taken = try desk.respond(row.item, .object(["decision": .string("accept")]), device: MergeConfirmation.actor, now: now) { accepted.append(row.item) }
        }
        return accepted
    }

    static func key(_ pull: LiveProduct.PullRequest) -> String { "\(pull.host)/\(pull.owner.lowercased())/\(pull.repo.lowercased())#\(pull.number)" }

    static func isFresh(_ seen: Seen?, now: Date) -> Bool { seen.map { now.timeIntervalSince($0.at) < fresh } ?? false }
}
