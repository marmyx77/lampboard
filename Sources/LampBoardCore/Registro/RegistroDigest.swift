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
        let lines = lines(entries(state, project: project, since: since, now: now, director: director))
        let text = lines.joined(separator: "\n")
        let fingerprint = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        return Digest(lines: lines, fingerprint: fingerprint)
    }

    public static func lines(_ entries: [Entry]) -> [String] {
        let blocked = entries.filter { $0.reason == .itemBlocked }.count
        return (blocked == 0 ? [] : ["Blocked, waiting for you (\(blocked)):"]) + entries.map(\.line)
    }

    /// One thing of class in a project, with the key that makes it one wake.
    public struct Entry: Sendable, Equatable {
        public var reason: WakeReason
        public var item: String
        public var key: String
        public var line: String
        /// When it became so.
        public var at: Date
        /// What the executor said of the reader's own runs: read with the rest, and no
        /// reason to start another. One that fails would wake itself for ever.
        public var own = false
        /// Of a card lampd wrote itself, whatever author it names: an absence, a failure, a cap,
        /// what its capture took from a turn (D329). It names who asks for the wake.
        public var lampds = false
        /// Its wake waits while nothing starts by itself (D242, D329): a card lampd wrote,
        /// whatever author it names. The person's answer and gift are never held.
        public var automatic = false
        /// The person's own act: their answer, or what they gave.
        public var persons = false
        /// Who wrote the card: a role's own card never wakes that role (D329).
        public var author = ""
    }

    /// The roads by which lampd itself writes a card: what the executor and its caps say, an
    /// absence, recovery, the director's silence, a cap's budget, what cannot be read, and
    /// what the capture takes from a turn. Decided by the road, never by the author's word.
    public static let lampdsRoads: Set<String> = [ItemSource.executor, "invariant", "recovery", "lampd", "budget", "registro", RegistroUnreadable.unreadable, "block", "net"]

    /// A card of lampd's runs (a failed run, a role in error): its going is no news to any role.
    static func goesQuietly(_ item: RegistroItem) -> Bool {
        guard item.source.via == ItemSource.executor, let key = item.identityKey else { return false }
        return key.hasPrefix(AttentionInbox.failed) || key.hasPrefix(RegistroInbox.roleErrorPrefix)
    }

    /// Whether lampd wrote it, by its road or by its name.
    public static func isLampds(_ item: RegistroItem) -> Bool { item.author == "lampd" || lampdsRoads.contains(item.source.via) }

    /// What a digest says, one by one. A thing that happens again has another key;
    /// one that only stands has the same.
    public static func entries(_ state: RegistroState, project: String, since: Date?, now: Date, director: String? = nil) -> [Entry] {
        var out: [Entry] = []
        func add(_ reason: WakeReason, _ entry: RegistroState.Entry, _ line: String, at: Date, occurrence: String? = nil) {
            let key = occurrence.map { WakeKey.item(reason, entry.item.id, $0) } ?? WakeKey.item(reason, entry.item.id, at: at)
            let own = entry.item.source.via == ItemSource.executor && entry.item.owner.role != nil && entry.item.owner.role == director
            let persons = reason == .personAnswered || reason == .itemGiven
            out.append(Entry(reason: reason, item: entry.item.id, key: key, line: line, at: at, own: own && !persons,
                             lampds: isLampds(entry.item) && !persons, automatic: isLampds(entry.item) && !persons, persons: persons, author: entry.item.author))
        }
        func after(_ date: Date) -> Bool { since.map { Self.after(date, $0) } ?? true }
        let mine = state.all.filter { $0.item.owner.project == project }

        for entry in mine where entry.isOpen && entry.item.kind == .blocked && entry.directorNote == nil {
            let who = entry.item.owner.role.map { "\($0): " } ?? ""
            let why = entry.item.waiting.map { " [\($0.rawValue)]" } ?? ""
            let gesture = entry.item.gesture ? " — only the person can do it; theirs after 30 minutes" : ""
            add(.itemBlocked, entry, "- \(entry.item.id) \(who)\(Untrusted.line(entry.item.title))\(why)\(gesture)", at: entry.askedAt, occurrence: "v\(entry.version)#\(entry.count)")
        }
        // A problem broken now is in every digest, like a blocked role: it turns
        // broken after its grace, maybe after the last digest, and its key keeps
        // an unchanged one from waking anybody twice.
        for entry in mine where entry.item.kind == .problem {
            let phase = entry.probe.phase(now: now, every: entry.item.probeEvery, closed: !entry.isOpen)
            switch phase {
            case .broken, .cantTell:
                add(.problemBroken, entry, "Broken: \(Untrusted.line(entry.item.title))\(entry.count > 1 ? " (×\(entry.count))" : "")", at: entry.openedAt, occurrence: "#\(entry.count)")
            // A failed run's card and a role's error card are the person's to look at; one that goes wakes nobody,
            // as theirs: each run that came after a failure woke the director about it (red 3, 11 an hour).
            // theirs: server/src/services/attention.ts (failed_run, agent_error_alert) at dadbc495
            case .history where entry.closed?.reason == .recovered && after(entry.closed!.at) && !Self.goesQuietly(entry.item):
                add(.problemBack, entry, "Back: \(Untrusted.line(entry.item.title))", at: entry.closed!.at)
            default: break
            }
        }
        for entry in mine where entry.isOpen && entry.ownerGoneTo != nil && entry.ownerGoneTo != "you" {
            add(.itemPassedOn, entry, "Passed to you, its owner gone: \(entry.item.id) \(Untrusted.line(entry.item.title))", at: entry.openedAt, occurrence: entry.ownerGoneTo!)
        }
        // Given by the person to the director, not carried into its conversation yet.
        for entry in mine where RegistroDigest.givenToDirector(entry, director: director) {
            add(.itemGiven, entry, "The person gave you \(entry.item.id): \(Untrusted.line(entry.item.title))\(entry.item.detail.map { " — \(Untrusted.line(String($0.prefix(400))))" } ?? "")",
                at: entry.givenAt ?? entry.openedAt)
        }
        for entry in mine where entry.item.kind == .delivered && after(entry.openedAt) {
            add(.itemDelivered, entry, "Delivered\(entry.item.verified ? "" : ", not verified"): \(Untrusted.line(entry.item.title))", at: entry.openedAt)
        }
        for entry in mine where entry.deadlineOutcome != nil && entry.item.deadline.map(after) == true {
            add(.deadlineFell, entry, "Deadline fell (\(entry.deadlineOutcome!.rawValue)): \(Untrusted.line(entry.item.title))", at: entry.item.deadline!,
                occurrence: "\(entry.deadlineOutcome!.rawValue)@\(WakeKey.stamp(entry.item.deadline!))")
        }
        for entry in answered(state, project: project, since: since) {
            add(.personAnswered, entry, "The person answered: \(Untrusted.line(entry.item.title)) → \(Untrusted.line(entry.agentAnswer ?? ""))", at: entry.closed?.at ?? entry.openedAt)
        }
        return out
    }

    /// The Registro keeps its moments to the second, a look's to the millisecond: what was written in the
    /// second of the last look is after it (red 9's rule). An answer given in the second a role's look
    /// read nothing was never said to it. Said twice, its wake's key is the same: one wake.
    public static func after(_ registro: Date, _ since: Date) -> Bool {
        registro >= Date(timeIntervalSince1970: since.timeIntervalSince1970.rounded(.down))
    }

    /// The person's answers a digest since then says.
    public static func answered(_ state: RegistroState, project: String, since: Date?) -> [RegistroState.Entry] {
        state.all.filter { entry in
            guard entry.item.owner.project == project, let closed = entry.closed, closed.reason == .answered else { return false }
            return since.map { after(closed.at, $0) } ?? true
        }
    }

    /// Open, given by the person to this role, and carried to it by nothing yet.
    public static func givenToDirector(_ entry: RegistroState.Entry, director: String?) -> Bool {
        guard let director, entry.isOpen, let to = entry.givenTo, !entry.gift.delivered, !entry.gift.unknown else { return false }
        return to == "\(entry.item.owner.project)/\(director)" || to == director
    }
}
