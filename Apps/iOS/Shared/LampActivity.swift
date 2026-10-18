import ActivityKit
import Foundation
import LampBoardCore

/// The one Live Activity a phone shows for every source (§2.9, Q3): a traffic
/// light on the Lock Screen and in the Dynamic Island.
///
/// Its state is an envelope (`ContentState.envelope`), the same sealed bytes a
/// source sends as a notification: the relay and APNs carry it without reading
/// it, and the widget extension opens it with the pair's key from the App
/// Group. Each source updates it with its own counts; the widget adds the
/// others' last ones from the vault, so one activity shows them all.
struct LampActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// A sealed `PushContent` with `counts`; empty for the app's own local
        /// state, which it writes in `local` instead.
        var envelope: String
        /// What the app writes when it updates the activity itself, in front:
        /// counts it already holds, never anything a source sealed.
        var local: LocalCounts?
    }

    struct LocalCounts: Codable, Hashable {
        var waiting: Int
        var failed: Int
        var ready: Int
        var working: Int
        var at: Date
    }

    /// Nothing personal: the activity is the phone's, not a machine's.
    var title: String = "LampBoard"
}

/// What the Live Activity and the widget draw: the counts summed over the
/// sources, when they were last true, and whether a source fell silent.
struct LightCounts: Equatable, Sendable {
    let counts: PushCounts
    let at: Date?
    let sources: Int

    static let empty = LightCounts(counts: .zero, at: nil, sources: 0)

    /// The state of an activity, opened with the vault: the envelope's source
    /// recorded, then every source's last counts summed.
    static func of(_ state: LampActivityAttributes.ContentState, vault: PushVault, now: Date) -> LightCounts {
        if !state.envelope.isEmpty, let (pair, content) = vault.open(state.envelope), let counts = content.counts {
            vault.record(counts, from: pair, at: content.at)
        }
        if let local = state.local, vault.seen().counts.isEmpty {
            return LightCounts(counts: PushCounts(waiting: local.waiting, failed: local.failed, ready: local.ready, working: local.working),
                               at: local.at, sources: 1)
        }
        return current(vault: vault, now: now)
    }

    /// The vault's counts as they stand.
    static func current(vault: PushVault, now: Date) -> LightCounts {
        let counted = vault.seen().counts.values.filter { now.timeIntervalSince($0.at) < PushVault.countsLast }
        return LightCounts(counts: counted.map(\.counts).reduce(.zero, +), at: counted.map(\.at).max(), sources: counted.count)
    }

    /// One line for VoiceOver and for the compact presentations.
    var sentence: String {
        guard sources > 0 else { return "No machine has said anything yet" }
        var parts: [String] = []
        if counts.waiting > 0 { parts.append("\(counts.waiting) waiting for you") }
        if counts.failed > 0 { parts.append("\(counts.failed) stopped") }
        if counts.ready > 0 { parts.append("\(counts.ready) done") }
        if counts.working > 0 { parts.append("\(counts.working) working") }
        return parts.isEmpty ? "All quiet" : parts.joined(separator: ", ")
    }
}
