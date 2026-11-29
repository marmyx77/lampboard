import Foundation
import LampBoardCore

/// What the Notification Service Extension makes of a push (§2.8, point 3): the
/// real text when the envelope opens, is fresh and is this device's; the
/// placeholder without any action when it is not.
///
/// Pure, so the rule is tested without an extension: `NotificationService`
/// only copies these fields onto the notification.
struct PushDressing: Equatable, Sendable {

    enum Level: String, Equatable, Sendable {
        /// Breaks through Focus: a session waiting for the person (§2.9).
        case timeSensitive
        case active
        /// No sound, no light: the copy for the other devices (Q9), or a push
        /// the extension could not vouch for.
        case passive
    }

    var title: String
    var body: String
    /// Empty: no actions, and nothing a tap would trust beyond opening the app.
    var category: String
    var level: Level
    var sound: Bool
    /// The source's name: one thread per machine in Notification Centre.
    var thread: String
    /// The badge: every source's rows that want the person, summed.
    var badge: Int?
    /// What a tap opens: the source and the row, only for a verified one.
    var sourceId: String?
    var session: String?
    /// The news, for the tap: a finished turn opens its reading view.
    var event: String? = nil
    /// For a news with no session: what its tap opens, «inbox» or «sessions».
    var about: String? = nil
    /// The Registro's item it is about, when its machine named it (D203).
    var item: String? = nil
    /// Why it is the placeholder, for the extension's log (never shown).
    var verdict: String

    static let placeholderTitle = "LampBoard"
    static let placeholderBody = "A session is waiting"

    /// The placeholder, bare: what the relay sent, minus anything that acts.
    static func placeholder(_ why: String) -> PushDressing {
        PushDressing(title: placeholderTitle, body: placeholderBody, category: "", level: .passive, sound: false,
                     thread: "lampboard", badge: nil, sourceId: nil, session: nil, verdict: why)
    }

    /// The push whose `lb.e` is `sealed`, as the vault opens and admits it.
    static func dress(sealed: String?, vault: PushVault, at now: Date) -> PushDressing {
        guard let sealed, !sealed.isEmpty else { return placeholder("no envelope") }
        guard let (pair, content) = vault.open(sealed) else { return placeholder("does not open") }
        let (verdict, total) = vault.admit(content, from: pair, at: now)
        switch verdict {
        case .replayed: return placeholder("replayed")
        case .stale: return placeholder("stale")
        case .fresh: return dress(content, pair: pair, total: total)
        }
    }

    /// A fresh, verified envelope's notification.
    static func dress(_ content: PushContent, pair: PushVault.Pair, total: PushCounts) -> PushDressing {
        let event = content.event ?? .waiting
        let quiet = content.quiet == true
        let level: Level = quiet ? .passive : (event.timeSensitive ? .timeSensitive : .active)
        return PushDressing(
            title: content.title.isEmpty ? pair.name : "\(content.title) · \(pair.name)",
            body: content.body.isEmpty ? placeholderBody : content.body,
            category: event.category ?? "",
            level: level,
            sound: !quiet,
            thread: pair.sourceId,
            badge: total.wanting,
            sourceId: pair.sourceId,
            session: content.session.flatMap { V1Validation.isSessionId($0) ? $0 : nil },
            event: event.rawValue,
            about: content.subject?.rawValue,
            item: content.subject == .inbox ? content.item.flatMap { V1Validation.isSessionId($0) ? $0 : nil } : nil,
            verdict: "fresh"
        )
    }
}

/// The link a verified notification opens (Q4: amber opens the terminal). A
/// summary that names no session opens what it is about: the Registro's item,
/// the Inbox; what waits among the sessions (a Mac going to sleep, what waited
/// while the person was in one session), the Sessions.
enum PushLink {
    static let inbox = URL(string: "lampboard://inbox")!
    static let sessions = URL(string: "lampboard://sessions")!

    static func url(sourceId: String?, session: String?, event: String?, about: String? = nil, item: String? = nil) -> URL? {
        if session == nil, event == PushEvent.summary.rawValue {
            guard about == PushAbout.inbox.rawValue else { return sessions }
            // The item itself, when its machine named it; the Inbox when not.
            guard let sourceId, let item, V1Validation.isSessionId(sourceId), V1Validation.isSessionId(item) else { return inbox }
            return inbox.appendingPathComponent(sourceId).appendingPathComponent(item)
        }
        guard let session, V1Validation.isSessionId(session) else { return nil }
        var components = URLComponents()
        components.scheme = "lampboard"
        components.host = "session"
        components.path = "/" + session
        let view = event == PushEvent.finished.rawValue ? "reading" : "terminal"
        components.queryItems = [URLQueryItem(name: "view", value: view)]
        return components.url
    }
}
