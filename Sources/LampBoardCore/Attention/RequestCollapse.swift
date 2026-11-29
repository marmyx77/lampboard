// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495,
// server/src/services/attention-source-eligibility.ts `collapsePendingConfirmationsToNewest`,
// `GOVERNED_CONFIRMATION_PAYLOAD_KEYS`, `SETTLED_CONFIRMATION_STATUSES`. MIT, Copyright (c)
// 2025 Paperclip AI. Changed: over LampBoard's requests. See Ported/PAPERCLIP.md.
import Foundation

/// Only the newest ordinary confirmation of an item, for one addressee, is shown (A-A23).
public enum RequestCollapse {

    public struct Request: Equatable, Sendable {
        public var id: String
        public var item: String
        public var kind: Engine.RequestKind
        public var createdAt: Date
        /// A quality review: independent both ways.
        public var quality = false
        /// It gates one action (a tool, a secret, a connection): independent both ways.
        public var governed = false
        public var addressee: String?
        public init(id: String, item: String, kind: Engine.RequestKind, createdAt: Date) {
            self.id = id; self.item = item; self.kind = kind; self.createdAt = createdAt
        }
        var group: String { "\(item):\(addressee ?? "")" }
        var ordinary: Bool { kind == .requestConfirmation && !quality && !governed }
    }

    /// The states that settle an ask: a cancelled or failed one does not.
    // theirs: server/src/services/attention-source-eligibility.ts#SETTLED_CONFIRMATION_STATUSES at dadbc495
    public static let settles: Set<RequestState> = [.accepted, .rejected, .answered, .expired]

    /// The newest settled ordinary confirmation of each item and addressee.
    public static func newestSettled(_ settled: [(Request, RequestState)]) -> [String: Date] {
        var out: [String: Date] = [:]
        for (request, state) in settled where request.ordinary && settles.contains(state) {
            out[request.group] = max(out[request.group] ?? .distantPast, request.createdAt)
        }
        return out
    }

    // theirs: server/src/services/attention-source-eligibility.ts#collapsePendingConfirmationsToNewest at dadbc495
    public static func pending(_ rows: [Request], settled: [String: Date] = [:]) -> [Request] {
        var newest: [String: Request] = [:]
        for row in rows where row.ordinary {
            if let known = newest[row.group], known.createdAt > row.createdAt || (known.createdAt == row.createdAt && known.id >= row.id) { continue }
            newest[row.group] = row
        }
        return rows.filter { row in
            guard row.ordinary else { return true }
            guard newest[row.group]?.id == row.id else { return false }
            return settled[row.group].map { $0 <= row.createdAt } ?? true
        }
    }
}
