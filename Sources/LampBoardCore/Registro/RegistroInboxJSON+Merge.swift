import Foundation

/// The Inbox of several machines as one (Q9), and the Inbox that cannot check.
extension RegistroInboxJSON {

    /// An Inbox that says only that it cannot check: the machines that keep a
    /// Registro did not answer. Never an empty green (second review, finding 10).
    public static func cantCheck() -> Payload {
        Payload(headline: "Can't check", needsYou: 0, broken: 0, cantCheck: true, heartbeat: nil, rows: [])
    }

    /// One Inbox from several machines' (the person sees everything, Q9): the
    /// rows together, each id prefixed with its machine so two machines' items
    /// never collide, the counts added, and the beat the oldest of them — one
    /// machine that stopped checking makes the whole page say it can't.
    public static func merge(_ inboxes: [String: Payload]) -> Payload? {
        guard !inboxes.isEmpty else { return nil }
        var rows: [RowPayload] = []
        var needsYou = 0, broken = 0
        var cantCheck = false
        var beat: Date?
        var checking = 0, pending = 0, stopped = false
        func hosted(_ row: RowPayload, _ host: String) -> RowPayload {
            var row = row
            row.id = "\(host)/\(row.id)"
            let related = row.facts?.related
            row.facts?.related = related?.map { "\(host)/\($0)" }
            let visit = row.facts?.visit
            row.facts?.visit = visit.map { Dictionary($0.map { ("\(host)/\($0.key)", $0.value) }) { first, _ in first } }
            // One obligation's ids are the machine's too (A-A22).
            if var obligation = row.facts?.obligation {
                obligation.lead = "\(host)/\(obligation.lead)"
                obligation.evidence = obligation.evidence.map { var one = $0; one.id = "\(host)/\(one.id)"; return one }
                row.facts?.obligation = obligation
            }
            return row
        }
        var more: [RowPayload] = []
        var counts: Counts?
        var cans: [Set<String>] = []
        var languages: Set<String> = []
        var tidies: [InboxTidy.Policy] = []
        for host in inboxes.keys.sorted() {
            let inbox = inboxes[host]!
            needsYou += inbox.needsYou
            broken += inbox.broken
            cantCheck = cantCheck || inbox.cantCheck
            checking += inbox.checking ?? 0
            pending += inbox.pending ?? 0
            stopped = stopped || inbox.stopped == true
            more += (inbox.more ?? []).map { hosted($0, host) }
            if let own = inbox.counts { counts = (counts ?? Counts()) + own }
            cans.append(Set(inbox.can ?? []))
            if let language = inbox.language { languages.insert(language) }
            if let tidy = inbox.tidy, !tidies.contains(tidy) { tidies.append(tidy) }
            if let at = inbox.heartbeat { beat = beat.map { min($0, at) } ?? at } else { cantCheck = true }
            rows += inbox.rows.map { hosted($0, host) }
        }
        let order = ["broken", "needsYou", "fyi", "history"]
        rows.sort { a, b in
            let i = order.firstIndex(of: a.section) ?? 9, j = order.firstIndex(of: b.section) ?? 9
            if i != j { return i < j }
            if a.section == "broken" {
                // Red, then can't tell, then back: as one machine's Inbox sorts.
                let rank = ["broken": 0, "cant_tell": 1, "back": 2]
                let x = rank[a.phase ?? ""] ?? 3, y = rank[b.phase ?? ""] ?? 3
                if x != y { return x < y }
            }
            if a.section == "needsYou" {
                switch (a.deadline, b.deadline) {
                case let (x?, y?): return x < y
                case (_?, nil): return true
                case (nil, _?): return false
                default: break
                }
            }
            return a.section == "history" || a.section == "fyi" ? a.time > b.time : a.time < b.time
        }
        var parts: [String] = []
        if needsYou > 0 { parts.append("\(needsYou) need\(needsYou == 1 ? "s" : "") you") }
        if broken > 0 { parts.append("\(broken) broken") }
        return Payload(headline: parts.isEmpty ? "Nothing waits for you" : parts.joined(separator: " · "),
                       needsYou: needsYou, broken: broken, cantCheck: cantCheck, heartbeat: beat, rows: rows,
                       checking: checking, pending: pending, stopped: stopped ? true : nil,
                       more: more.isEmpty ? nil : more, counts: counts,
                       // Only what every machine takes.
                       can: cans.dropFirst().reduce(cans.first ?? []) { $0.intersection($1) }.sorted(),
                       // Said only where the machines agree.
                       language: languages.count == 1 ? languages.first : nil, tidy: tidies.count == 1 ? tidies.first : nil)
    }
}

/// How a machine's `lampd` is heard on its link, as the Inbox says it (Mac round, 04/12, item 45):
/// a link that has not spoken yet since launch, or went quiet a moment ago, is connecting — not an
/// Inbox that cannot check. Only one quiet past `grace` says it can't.
///
/// A link already heard that goes quiet for less than `blip` is still heard (items 80, 99): the
/// link calls `lampd` unhealthy two seconds after its last beat, and a `lampd` busy with a Close
/// or a loaded machine misses that often. One late reply is not a lost link.
public struct LinkHearing: Equatable, Sendable {

    public enum State: Equatable, Sendable { case heard, connecting, silent }

    /// How long a link is given to speak, or to speak again: a tunnel that moves to its port at
    /// launch, or comes back from a moment off the network, answers well within it.
    public static let grace: TimeInterval = 60

    /// How long a link once heard may be quiet before anything says so.
    public static let blip: TimeInterval = 10

    /// Since when nothing healthy was heard; nil while it is.
    public private(set) var quietSince: Date?
    /// Heard healthy at least once since the link started: only then is a short quiet a blip.
    public private(set) var everHeard = false

    /// The link was started: nothing heard yet.
    public init(startedAt: Date) { quietSince = startedAt }

    public mutating func heard(_ healthy: Bool, at: Date) {
        if healthy { quietSince = nil; everHeard = true } else if quietSince == nil { quietSince = at }
    }

    public func state(now: Date) -> State {
        guard let quietSince else { return .heard }
        let quiet = now.timeIntervalSince(quietSince)
        if everHeard, quiet < Self.blip { return .heard }
        return quiet < Self.grace ? .connecting : .silent
    }

    /// When it stops connecting and turns silent, unless it is heard first.
    public var silentAt: Date? { quietSince.map { $0.addingTimeInterval(Self.grace) } }

    /// The next moment the state changes by itself, if nothing is heard: the end of a blip, then
    /// the end of the minute. Nil while heard, or once silent.
    public func nextChange(now: Date) -> Date? {
        guard let quietSince else { return nil }
        if everHeard, now < quietSince.addingTimeInterval(Self.blip) { return quietSince.addingTimeInterval(Self.blip) }
        guard let silentAt, now < silentAt else { return nil }
        return silentAt
    }
}
