// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/routine-trigger-update-plan.ts, at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: the delivery is a value here. See Ported/PAPERCLIP.md.
import Foundation

/// The last call a webhook had. While it is tested, the last real one is carried along.
public struct WebhookDelivery: Codable, Sendable, Equatable {
    public enum Status: String, Codable, Sendable { case received, rejected }
    public var status: Status
    public var at: Date
    public var test: Bool
    /// Whether `previous` was written at all: one from before this was kept has none to give back.
    public var carries: Bool
    private var kept: [WebhookDelivery]
    public var previous: WebhookDelivery? { kept.first }

    public init(status: Status, at: Date, test: Bool, previous: WebhookDelivery? = nil, carries: Bool = false) {
        self.status = status
        self.at = at
        self.test = test
        self.carries = carries
        kept = previous.map { [$0] } ?? []
    }

    /// The one to write, after `last`.
    public static func next(_ status: Status, testing: Bool, after last: WebhookDelivery?, at: Date) -> WebhookDelivery {
        guard testing else { return WebhookDelivery(status: status, at: at, test: false) }
        return WebhookDelivery(status: status, at: at, test: true, previous: last.flatMap { $0.test ? $0.previous : $0 }, carries: true)
    }
}

/// What one change of a trigger does to its test, its last call and the history.
// theirs: server/src/services/routine-trigger-update-plan.ts#planTriggerUpdate at dadbc495
public struct TriggerPlan: Sendable, Equatable {
    public var startsTesting: Bool
    public var finishesTesting: Bool
    /// Set when a test ends: what the last call becomes, nil when there was no real one.
    public var restores: Bool
    public var restored: WebhookDelivery?
    public var summary: String
    public var action: String

    public init(startsTesting: Bool, finishesTesting: Bool, restores: Bool, restored: WebhookDelivery?, summary: String, action: String) {
        (self.startsTesting, self.finishesTesting, self.restores, self.restored, self.summary, self.action) = (startsTesting, finishesTesting, restores, restored, summary, action)
    }

    public static func action(archived: Bool?, testing: Bool?) -> String {
        if archived == true { return "trigger_removed" }
        if archived == false { return "trigger_restored" }
        if testing == true { return "trigger_test_started" }
        if testing == false { return "trigger_setup_finished" }
        return "trigger_updated"
    }

    public static func make(archived: Bool? = nil, testing: Bool? = nil, kind: String, isTesting: Bool, last: WebhookDelivery?) -> TriggerPlan {
        let starts = testing == true && !isTesting, ends = testing == false && isTesting
        let restores = ends && last?.test == true && last?.carries == true
        let restored = restores ? last?.previous : nil
        let summary = starts ? "Started testing webhook" : ends ? (restored != nil ? "Finished testing webhook" : "Finished webhook setup or test") : "Updated \(kind) trigger"
        return TriggerPlan(startsTesting: starts, finishesTesting: ends, restores: restores, restored: restored, summary: summary, action: action(archived: archived, testing: testing))
    }
}
