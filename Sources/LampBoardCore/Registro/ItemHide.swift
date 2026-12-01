// The change fingerprint, the archive and the snooze that end when it changes, the stale
// reasons and the idle clock are ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/attention.ts (resolveAttentionStale) and
// packages/shared/src/attention-audience.ts (attentionStaleReasonText) at dadbc495. MIT,
// Copyright (c) 2025 Paperclip AI. Changed: one person; the fingerprint is worked out from
// the events when they are read, and stored nowhere. See Ported/PAPERCLIP.md.
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

/// Put away by the person until it changes: not answered, not closed.
public struct ItemArchive: Codable, Sendable, Hashable {
    public var at: Date
    /// The device that put it away, or the rule of time.
    public var by: String
    /// What it asked then: anything else brings it back.
    public var print: String
    /// Put away by an agent, or on its proposal (D420): the run, why, and by which road.
    public var run: String?
    public var why: String?
    public var how: String?

    public init(at: Date, by: String, print: String, run: String? = nil, why: String? = nil, how: String? = nil) {
        self.at = at
        self.by = by
        self.print = print
        self.run = run
        self.why = why
        self.how = how
    }

    /// The road of a card put away on an agent's proposal: `proposal <role>`.
    public static let proposal = "proposal "

    /// An agent put it away, not the person nor the rule of time.
    public var byAgent: Bool { by.hasPrefix(ItemActor.agentPrefix) }

    /// The device named by the rule of time.
    public static let rule = "lampd"
    /// With nothing new for this long it is put away by itself; and how long before
    /// that it is said.
    public static let idleLife: TimeInterval = 90 * 86400
    public static let agingAfter: TimeInterval = 30 * 86400
}

extension RegistroState.Entry {

    /// What matters of it, as one word: its question and options, its steps, whether its
    /// problem is there, what its deadline did, what its agent wrote. Never how often it
    /// was said again, who has it, whether it was seen, or what the person wrote.
    public var fingerprint: String {
        func join(_ parts: [String]) -> String { parts.joined(separator: "\u{1F}") }
        var parts = [item.kind.rawValue, asked.question, ItemAsked.words(item.detail ?? ""), join(asked.options ?? []), join(asked.steps ?? []),
                     join(asked.slots ?? []), "\(version)", item.act?.hash ?? "", deadlineOutcome?.rawValue ?? "", item.verified ? "verified" : ""]
        parts.append(item.deadline.map { "\($0.timeIntervalSince1970)" } ?? "")
        if item.kind == .problem { parts.append(probe.downSince == nil ? "back" : "down") }
        // An agent that writes to the person comes to them again.
        parts.append("\(thread.filter { $0.message.by == "agent" && $0.message.read != true && $0.message.what == nil }.count)")
        return SHA256.hash(data: Data(join(parts).utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    mutating func putOff(_ until: Date) {
        snoozedUntil = until
        snoozePrint = fingerprint
        archive = nil
    }

    /// A new episode: nothing done to the last one carries over.
    mutating func askedFresh() {
        (snoozedUntil, snoozePrint, archive, keptAt, cameBackAt) = (nil, nil, nil, nil, nil)
        triage = []
        markedUnread = false
    }

    /// Away no longer: what it asks is not what it asked when it was put away or put
    /// off, or it is done. Read after every event that touches it.
    mutating func comeBack(at: Date) {
        guard isOpen else {
            archive = nil
            snoozePrint = nil
            return
        }
        let print = self.fingerprint
        if let away = archive, away.print != print {
            archive = nil
            cameBackAt = at
        }
        if let away = snoozePrint, away != print {
            snoozePrint = nil
            snoozedUntil = nil
            cameBackAt = at
        }
    }

    /// When anything that matters last happened to it.
    public var changedAt: Date { [openedAt, askedAt, wroteBackAt, wordAt, cameBackAt, keptAt, triage.last?.at].compactMap { $0 }.max() ?? openedAt }

    /// The moment it goes to Archived by itself, or nil: kept, with a deadline, a problem,
    /// or anything that is not the person's to answer.
    public var archivesAt: Date? {
        guard isOpen, archive == nil, keptAt == nil, item.deadline == nil, item.kind != .problem, item.kind != .blocked, item.kind != .roleProposal,
              ![.decided, .delivered, .readyToTry].contains(item.kind), !isWithAgent, snoozedUntil == nil else { return nil }
        return changedAt.addingTimeInterval(ItemArchive.idleLife)
    }

    /// Why a withdrawal is not taken, in words that say what to do instead; nil when it is.
    public var withdrawRefusal: String? {
        switch item.kind {
        case .roleProposal: return "A proposed role is answered, not withdrawn. Choose No."
        case .problem, .quotaExhausted: return "It leaves when it is fixed. Archive it, or give it to an agent."
        case .decided, .delivered, .readyToTry: return "It asks nothing. Clear it instead."
        case .onlyYou: return "Only you can do it. Do it, or close it on your word."
        case .question, .blocked:
            if item.options.contains(where: \.onlyYou) || item.act?.actClass.onlyYou == true { return "It needs your answer. Choose one above." }
            return nil
        }
    }
}

extension RegistroState {

    mutating func hide(_ event: RegistroEvent) {
        let at = event.at
        switch event.change {
        case .archived(let item, let by):
            update(item) { entry in
                guard entry.isOpen, entry.archive == nil else { return }
                entry.archive = ItemArchive(at: at, by: by, print: entry.fingerprint)
                entry.snoozedUntil = nil
                entry.snoozePrint = nil
                entry.markedUnread = false
            }
        case .tidied(let item, let by, let run, let why, let how):
            update(item) { entry in
                guard entry.isOpen, entry.archive == nil else { return }
                entry.archive = ItemArchive(at: at, by: by, print: entry.fingerprint, run: run, why: why, how: how)
                entry.snoozedUntil = nil
                entry.snoozePrint = nil
                entry.markedUnread = false
            }
        case .restored(let item, _):
            update(item) { entry in
                guard entry.archive != nil else { return }
                entry.archive = nil
                entry.cameBackAt = at
            }
        case .kept(let item, _): update(item) { if $0.isOpen { $0.keptAt = at } }
        case .triaged(let item, let decideBy, let by):
            update(item) { entry in
                let said = ItemTriage(by: decideBy, at: at, who: by)
                // The person's stands: an agent's after it is in the history, under it.
                if !said.isPersons, let last = entry.triage.last, last.isPersons { entry.triage.insert(said, at: entry.triage.count - 1) }
                else { entry.triage.append(said) }
                entry.triage = Array(entry.triage.suffix(ItemTriage.kept))
            }
        case .unread(let item, _): update(item) { $0.markedUnread = true }
        default: break
        }
    }
}

/// Why nothing new is in it (A-A05): it only names and groups, and closes nothing.
public enum ItemStale: String, Codable, Sendable, CaseIterable {
    case taskClosed = "task_closed"
    case expiring = "expiring"
    case aged = "aged"
    case unowned = "unowned"

    public static let agedAfter: TimeInterval = 30 * 86400
    public static let unownedAfter: TimeInterval = 7 * 86400
    /// How much of a choice's own time is gone.
    public static let expiringShare = 0.8

    /// The first that holds, in their order.
    public static func of(taskClosed: Bool = false, createdAt: Date, expires: Date? = nil, changedAt: Date, owned: Bool, now: Date) -> ItemStale? {
        if taskClosed { return .taskClosed }
        if let expires, expires > createdAt, now.timeIntervalSince(createdAt) >= expires.timeIntervalSince(createdAt) * expiringShare { return .expiring }
        let idle = now.timeIntervalSince(changedAt)
        if idle >= agedAfter { return .aged }
        return !owned && idle >= unownedAfter ? .unowned : nil
    }
}

/// Set by an agent or by the person: by when the person wants to decide it (A-A28).
public struct ItemTriage: Codable, Sendable, Hashable {
    /// `today`, `this_week`, `whenever`, or a day as `yyyy-MM-dd`.
    public var by: String
    public var at: Date
    /// The device of the person's that said it, or `agent: <name>`.
    public var who: String
    /// Said with the day it was said on, so that «today» of yesterday is yesterday's.
    public init(by: String, at: Date, who: String) {
        self.by = by
        self.at = at
        self.who = who
    }

    public static let kept = 10
    public static let words = ["today", "this_week", "whenever"]

    public static func isWhen(_ text: String) -> Bool { words.contains(text) || day(text, calendar: .current) != nil }

    static func day(_ text: String, calendar: Calendar) -> Date? {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2, let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              let date = calendar.date(from: DateComponents(year: y, month: m, day: d)),
              calendar.dateComponents([.year, .month, .day], from: date) == DateComponents(year: y, month: m, day: d) else { return nil }
        return date
    }

    /// «Today», «This week», «Whenever», «4 December».
    public static func label(_ by: String, calendar: Calendar = .current) -> String {
        switch by {
        case "today": return "Today"
        case "this_week": return "This week"
        case "whenever": return "Whenever"
        default: return day(by, calendar: calendar).map { ItemWords(now: $0, calendar: calendar).date($0) } ?? by
        }
    }

    public var isPersons: Bool { !who.hasPrefix(ItemActor.agentPrefix) }

    /// The last moment of it, in the person's own zone; nil for «whenever».
    public func due(calendar: Calendar) -> Date? {
        func end(_ day: Date) -> Date? { calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: day))?.addingTimeInterval(-0.001) }
        switch by {
        case "today": return end(at)
        case "this_week":
            // To Sunday's end, as theirs.
            let weekday = calendar.component(.weekday, from: at)
            return calendar.date(byAdding: .day, value: weekday == 1 ? 0 : 8 - weekday, to: at).flatMap(end)
        case "whenever": return nil
        default: return Self.day(by, calendar: calendar).flatMap(end)
        }
    }
}
