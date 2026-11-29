// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/run-cancellation.ts at dadbc495: `requestedRunCancellation`,
// `cancellationResultJson`, `isUnexpectedRunCancellation`, `recordedUserStop`,
// `userStopBoundaryAt`, `controllerLeaseLossCancellation`. MIT, Copyright (c) 2025
// Paperclip AI. Changed: a value with a closed source in place of a run's result JSON;
// no chat inventory (its one consumer is their native runner). See Ported/PAPERCLIP.md.
import Foundation

/// Who stopped a run and why (E-X3). A person's stop outranks whatever is learned
/// later; a run a person stopped is not taken up again by anything else.
public struct RunCancellation: Codable, Equatable, Sendable {
    public enum Source: String, Codable, Sendable, CaseIterable {
        /// The person, from a screen or a terminal.
        case `operator`
        /// A message of the person's that interrupts what runs.
        case queuedMessage = "queued_message"
        /// The machine is shutting down.
        case shutdown
        case provider, transport
        /// lampd's own rules: a dependency, a cap, a queue.
        case controlPlane = "control_plane"
        /// The service lost what it held of the run.
        case controllerLease = "controller_lease"
        case unknown
    }

    public enum Initiator: String, Codable, Sendable, CaseIterable { case user, agent, system, provider }

    public var source: Source
    /// Somebody asked for it, and it was written before it happened.
    public var expected: Bool
    public var initiator: Initiator
    public var by: String?
    public var reason: String
    public var at: Date

    public static let reasonMax = 512

    public init(source: Source, expected: Bool, initiator: Initiator, by: String? = nil, reason: String, at: Date) {
        self.source = source
        self.expected = expected
        self.initiator = initiator
        self.by = by
        self.reason = String(reason.prefix(Self.reasonMax))
        self.at = at
    }

    /// A stop somebody asked for. `message`: the queue of words it makes room for.
    // theirs: server/src/services/run-cancellation.ts#requestedRunCancellation at dadbc495
    public static func requested(by actor: Initiator?, id: String? = nil, message: Bool = false, reason: String, at: Date) -> RunCancellation {
        let initiator = actor ?? .system
        return RunCancellation(source: message ? .queuedMessage : initiator == .user ? .operator : .controlPlane,
                               expected: true, initiator: initiator, by: id, reason: reason, at: at)
    }

    public static let leaseLostPrefix = "The service lost the run"
    // theirs: server/src/services/run-cancellation.ts#controllerLeaseLossCancellation at dadbc495
    public static func leaseLost(_ cause: String, at: Date) -> RunCancellation {
        RunCancellation(source: .controllerLease, expected: false, initiator: .system, reason: "\(leaseLostPrefix) (\(cause))", at: at)
    }

    /// What the end learned: the codes a run ended with.
    public struct Evidence: Sendable {
        public var errorCode: String?
        public var detail: String?
        /// The run started: one that never did is a wait, not a stop.
        public var started: Bool
        /// The provider's own word that it cancelled.
        public var providerCancelled: Bool
        /// The queue's own gate ended it before its start.
        public var queueGate: Bool
        public init(errorCode: String? = nil, detail: String? = nil, started: Bool = true, providerCancelled: Bool = false, queueGate: Bool = false) {
            self.errorCode = errorCode
            self.detail = detail
            self.started = started
            self.providerCancelled = providerCancelled
            self.queueGate = queueGate
        }
    }

    public static let dependencyCode = "issue_dependencies_blocked"
    public static let shutdownCode = "server_shutdown_interrupted"
    public static let transportCode = "duplex_channel_lost"

    /// What is kept of a cancelled or interrupted run: the stop that was asked for,
    /// whatever came after it; else what the end brought; else what the codes say.
    // theirs: server/src/services/run-cancellation.ts#cancellationResultJson at dadbc495
    public static func settle(previous: RunCancellation?, brought: RunCancellation? = nil, _ evidence: Evidence, at: Date) -> RunCancellation {
        if let previous, previous.expected { return previous }
        if let said = brought ?? previous { return said }
        if evidence.errorCode == dependencyCode, evidence.queueGate, !evidence.started {
            return requested(by: nil, reason: "Waiting for what it depends on", at: at)
        }
        if evidence.errorCode == shutdownCode {
            return RunCancellation(source: .shutdown, expected: true, initiator: .system, reason: "The machine's shutdown interrupted it", at: at)
        }
        let source: Source = evidence.errorCode == transportCode ? .transport : evidence.providerCancelled ? .provider : .unknown
        let description = source == .provider ? "The provider cancelled it"
            : source == .transport ? "The connection to the provider was lost" : "It stopped and no stop had been asked for"
        let bare = evidence.detail.map { $0.trimmed.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) == "cancelled" } ?? true
        return RunCancellation(source: source, expected: false, initiator: source == .provider ? .provider : .system,
                               reason: bare ? description : "\(description): \(evidence.detail ?? "")", at: at)
    }

    /// The person's own stop: nothing takes the run up again until they say so.
    public var isPersonStop: Bool { initiator == .user && (source == .operator || source == .queuedMessage) }

    /// A cancelled run that started and that nobody asked to stop.
    // theirs: server/src/services/run-cancellation.ts#isUnexpectedRunCancellation at dadbc495
    public static func unexpected(_ cancellation: RunCancellation?, started: Bool, workNeverStarted: Bool = false) -> Bool {
        started && !workNeverStarted && cancellation?.expected != true
    }

    /// When a stop took effect for the order of messages: the moment it was asked
    /// for, when that came before the end; otherwise the end.
    // theirs: server/src/services/run-cancellation.ts#userStopBoundaryAt at dadbc495
    public static func boundary(_ cancellation: RunCancellation?, endedAt: Date?) -> Date? {
        guard let endedAt else { return nil }
        guard let cancellation, cancellation.isPersonStop, cancellation.at < endedAt else { return endedAt }
        return cancellation.at
    }
}
