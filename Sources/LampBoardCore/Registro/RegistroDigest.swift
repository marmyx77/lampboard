#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

/// The director's digest (§9, ADR-69 point 7): what changed *of class* in a
/// project since the last one — a role blocked, a problem broken or back, work
/// delivered, a deadline that fell — and a fingerprint of it. The fingerprint
/// is taken before any model is called: a wake that would read the same digest
/// as the last one is skipped (the status card engine of Paperclip, ported as a
/// rule: `status-card-update-engine.ts`, fingerprint before the call).
///
/// Progress lines never wake the director; only these classes do.
public enum RegistroDigest {

    public struct Digest: Sendable, Equatable {
        public var lines: [String]
        /// Hex SHA-256 of the lines: the same digest twice is one wake.
        public var fingerprint: String
        public var isEmpty: Bool { lines.isEmpty }
        public init(lines: [String], fingerprint: String) {
            self.lines = lines
            self.fingerprint = fingerprint
        }
    }

    /// - Parameters:
    ///   - since: the last digest's moment; items whose class changed after it.
    ///   - now: the moment of this one.
    ///   - director: the role whose digest it is, to read what the person gave it.
    public static func make(_ state: RegistroState, project: String, since: Date?, now: Date, director: String? = nil) -> Digest {
        var lines: [String] = []
        func after(_ date: Date) -> Bool { since.map { date > $0 } ?? true }
        let mine = state.all.filter { $0.item.owner.project == project }

        let blocked = mine.filter { $0.isOpen && $0.item.kind == .blocked && $0.directorNote == nil }
        if !blocked.isEmpty {
            lines.append("Blocked, waiting for you (\(blocked.count)):")
            for entry in blocked {
                let who = entry.item.owner.role.map { "\($0): " } ?? ""
                let why = entry.item.waiting.map { " [\($0.rawValue)]" } ?? ""
                let gesture = entry.item.gesture ? " — only the person can do it; theirs after 30 minutes" : ""
                lines.append("- \(entry.item.id) \(who)\(Untrusted.line(entry.item.title))\(why)\(gesture)")
            }
        }
        // A problem broken now is in every digest, like a blocked role: it turns
        // broken after its grace, maybe after the last digest, and the
        // fingerprint keeps an unchanged one from waking anybody twice.
        for entry in mine where entry.item.kind == .problem {
            let phase = entry.probe.phase(now: now, every: entry.item.probeEvery, closed: !entry.isOpen)
            switch phase {
            case .broken, .cantTell: lines.append("Broken: \(Untrusted.line(entry.item.title))\(entry.count > 1 ? " (×\(entry.count))" : "")")
            case .history where entry.closed?.reason == .recovered && after(entry.closed!.at): lines.append("Back: \(Untrusted.line(entry.item.title))")
            default: break
            }
        }
        for entry in mine where entry.isOpen && entry.ownerGoneTo != nil && entry.ownerGoneTo != "you" {
            lines.append("Passed to you, its owner gone: \(entry.item.id) \(Untrusted.line(entry.item.title))")
        }
        // Given by the person to the director, not carried into its conversation yet.
        for entry in mine where RegistroDigest.givenToDirector(entry, director: director) {
            lines.append("The person gave you \(entry.item.id): \(Untrusted.line(entry.item.title))\(entry.item.detail.map { " — \(Untrusted.line(String($0.prefix(400))))" } ?? "")")
        }
        for entry in mine where entry.item.kind == .delivered && after(entry.openedAt) {
            lines.append("Delivered\(entry.item.verified ? "" : ", not verified"): \(Untrusted.line(entry.item.title))")
        }
        for entry in mine where entry.deadlineOutcome != nil && entry.item.deadline.map(after) == true {
            lines.append("Deadline fell (\(entry.deadlineOutcome!.rawValue)): \(Untrusted.line(entry.item.title))")
        }
        for entry in answered(state, project: project, since: since) {
            lines.append("The person answered: \(Untrusted.line(entry.item.title)) → \(Untrusted.line(entry.agentAnswer ?? ""))")
        }
        let text = lines.joined(separator: "\n")
        let fingerprint = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        return Digest(lines: lines, fingerprint: fingerprint)
    }

    /// The person's answers a digest since then says.
    public static func answered(_ state: RegistroState, project: String, since: Date?) -> [RegistroState.Entry] {
        state.all.filter { entry in
            guard entry.item.owner.project == project, let closed = entry.closed, closed.reason == .answered else { return false }
            return since.map { closed.at > $0 } ?? true
        }
    }

    /// Open, given by the person to this role, and carried to it by nothing yet.
    public static func givenToDirector(_ entry: RegistroState.Entry, director: String?) -> Bool {
        guard let director, entry.isOpen, let to = entry.givenTo, !entry.gift.delivered, !entry.gift.unknown else { return false }
        return to == "\(entry.item.owner.project)/\(director)" || to == director
    }
}
