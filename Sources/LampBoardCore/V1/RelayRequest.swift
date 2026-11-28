#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

/// What the push relay gave one device's token (§2.8): proof that whoever asked
/// held the token, which the relay checks again by recomputing it. A source can
/// write to that token and to no other.
public struct RelayCapability: Codable, Equatable, Sendable {
    /// The relay's HMAC over token, environment and version, base64.
    public let cap: String
    public let token: String
    public let environment: APNsEnvironment
    public let version: Int

    public init(cap: String, token: String, environment: APNsEnvironment, version: Int = 1) {
        self.cap = cap
        self.token = token
        self.environment = environment
        self.version = version
    }
}

/// The kinds of push a source sends (§2.8).
public enum PushKind: String, Codable, Sendable {
    /// A notification, with `mutable-content` so the extension can open it.
    case alert
    /// State for the widgets, shown to nobody.
    case background
    /// An update of the Live Activity.
    case liveactivity
    /// A silent push that takes a delivered alert away: the one of its
    /// `collapseId` (relay 1.1.0). It carries counts too, so an app that
    /// predates it reads it as a background push.
    case withdraw
}

/// The `apns-collapse-id` of one Registro item (§4.5): the same for every
/// alert about the item, so a newer one replaces the older in place, and the
/// name a withdraw gives to take it away.
///
/// Never the item's id itself: an id can carry a project's name
/// (`shop-1764…`), and the relay and APNs read nothing a person wrote. It is a
/// keyed hash of the id, with a secret only this machine holds: `r` and 32 hex
/// digits, the same on every device, different on every machine.
public enum PushCollapse {
    public static func id(item: String, secret: Data) -> String {
        let mac = HMAC<SHA256>.authenticationCode(for: Data("lampboard.collapse.v1\u{1F}\(item)".utf8),
                                                  using: SymmetricKey(data: secret))
        return "r" + Data(mac).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// What the relay takes as a collapse id (`relay/lib/validate.js`): 1 to
    /// 64 letters, digits or `._:-`. A header can carry nothing else.
    public static func isValid(_ value: String) -> Bool {
        (1...64).contains(value.utf8.count) && value.utf8.allSatisfy { byte in
            (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
                || byte == 0x2E || byte == 0x5F || byte == 0x3A || byte == 0x2D
        }
    }
}

/// What a Live Activity push does to the activity.
public enum LiveActivityEvent: String, Codable, Sendable {
    case update
    case end
}

/// One push as a source hands it to the relay: the capability, the kind, the
/// priority and the envelope — and nothing a person wrote.
public struct RelayPushRequest: Codable, Equatable, Sendable {
    public let cap: String
    public let token: String
    public let environment: APNsEnvironment
    public let kind: PushKind
    /// 10 sends at once and wakes the screen; 5 lets APNs choose. Ten only for
    /// what cannot wait: a new permission question (§2.8, point 4).
    public let priority: Int
    public let envelope: String
    /// For a Live Activity only: when the activity reads as stale if no newer
    /// push came (§2.11, point 3). Always set by `make` for that kind, so a
    /// source that falls silent shows grey rather than calm.
    public let staleDate: Date?
    /// For a Live Activity only: `update`, or `end` to close it.
    public let event: LiveActivityEvent?
    /// For an `end` only: when the ended activity leaves the Lock Screen.
    public let dismissalDate: Date?
    /// For an alert, optional: the alert it replaces in place on the phone.
    /// For a withdraw, required: the alert it takes away (`PushCollapse`).
    /// Absent from the JSON when `nil`, so a relay before 1.1.0 reads an
    /// alert as it always did.
    public let collapseId: String?

    /// How long a Live Activity stays fresh without news when the source
    /// names nothing else: the relay's own default.
    public static let defaultStaleAfter: TimeInterval = 15 * 60

    public enum Refusal: Error, Equatable, Sendable {
        /// Over `PushEnvelope.maxBytes`: the relay would refuse it anyway.
        case tooLarge
        /// The request's bytes contain what the envelope was meant to hide.
        case readable
        /// APNs takes a background push only at priority 5.
        case badPriority
        /// A Live Activity's fields on a push of another kind.
        case notALiveActivity
        /// A collapse id the relay would refuse, one on a kind that takes none,
        /// or a withdraw without one.
        case badCollapseId
    }

    /// The request for `sealed`, checked before it leaves: the source refuses to
    /// send a push the relay could read. `content` is what was sealed, here only
    /// so the check has something to look for.
    /// For a Live Activity, `staleDate` defaults to `now` plus
    /// `defaultStaleAfter`: never a Live Activity push without one.
    public static func make(
        capability: RelayCapability, kind: PushKind, urgent: Bool, sealed: String, content: PushContent,
        staleDate: Date? = nil, event: LiveActivityEvent? = nil, dismissalDate: Date? = nil, collapseId: String? = nil,
        now: Date = Date()
    ) throws -> RelayPushRequest {
        let priority = urgent ? 10 : 5
        if (kind == .background || kind == .withdraw) && urgent { throw Refusal.badPriority }
        if kind != .liveactivity && (staleDate != nil || event != nil || dismissalDate != nil) {
            throw Refusal.notALiveActivity
        }
        switch (kind, collapseId) {
        case (.withdraw, nil): throw Refusal.badCollapseId
        case (.alert, let id?), (.withdraw, let id?): if !PushCollapse.isValid(id) { throw Refusal.badCollapseId }
        case (.background, _?), (.liveactivity, _?): throw Refusal.badCollapseId
        default: break
        }
        guard sealed.utf8.count <= PushEnvelope.maxBytes else { throw Refusal.tooLarge }
        // A sealed box is base64 of a nonce, the ciphertext and a tag. What the
        // person would read, or the row it is about, anywhere in its bytes is a
        // seal that did not happen. (Four random bytes match a given four with a
        // chance of one in four billion per position: no false alarm in practice.)
        guard let bytes = Data(base64Encoded: sealed), bytes.count >= 12 + 16 else { throw Refusal.readable }
        let secrets = [content.title, content.body, content.session ?? ""].filter { $0.utf8.count >= 4 }
        if secrets.contains(where: { Self.contains(Array(bytes), Array($0.utf8)) }) { throw Refusal.readable }
        let live = kind == .liveactivity
        return RelayPushRequest(
            cap: capability.cap, token: capability.token, environment: capability.environment,
            kind: kind, priority: priority, envelope: sealed,
            staleDate: live ? (staleDate ?? now.addingTimeInterval(defaultStaleAfter)) : nil,
            event: live ? (event ?? .update) : nil,
            dismissalDate: live && event == .end ? dismissalDate : nil,
            collapseId: collapseId
        )
    }

    private static func contains(_ haystack: [UInt8], _ needle: [UInt8]) -> Bool {
        guard !needle.isEmpty, haystack.count >= needle.count else { return false }
        return (0...(haystack.count - needle.count)).contains { start in
            haystack[start..<(start + needle.count)].elementsEqual(needle)
        }
    }
}
