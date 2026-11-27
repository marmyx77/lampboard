import CryptoKit
import Foundation
import LampBoardCore

/// What the app, the Notification Service Extension and the widgets share about
/// notifications (§2.8): this device's half of every envelope key, the key of
/// each source it registered with, the memory of what was shown, and each
/// source's last counts.
///
/// It lives in the App Group's container, two files so that the app and the
/// extensions rarely write the same one: `push-pairs.json`, written by the app
/// when a source accepts a registration, and `push-seen.json`, written by
/// whoever opens an envelope. Both are protected until the first unlock
/// (`completeUntilFirstUserAuthentication`): the extension runs with the phone
/// locked, and the plan puts the widgets' cache there (§2.10).
///
/// Writes go through `NSFileCoordinator`, so a write by the extension and one by
/// the app never interleave.
struct PushVault: Sendable {

    static let group = "group.com.lampboard.ios"

    /// One source this device registered with.
    struct Pair: Codable, Equatable, Sendable {
        /// The app's id for the source (`machine-<uuid>`).
        let sourceId: String
        /// The machine's name, as the app shows it.
        let name: String
        /// The names the key is bound to, as the source said them.
        let source: String
        let device: String
        /// The source's X25519 public key, base64.
        let sourceKey: String
        let at: Date
    }

    struct Pairs: Codable, Equatable, Sendable {
        /// This device's X25519 private key, base64 of its raw bytes.
        var deviceKey: String
        var pairs: [String: Pair] = [:]
    }

    /// What was shown, and each source's last counts.
    struct Seen: Codable, Equatable, Sendable {
        var guardian = PushReplayGuard()
        var counts: [String: Counted] = [:]
    }

    struct Counted: Codable, Equatable, Sendable {
        let counts: PushCounts
        let at: Date
    }

    let directory: URL

    /// The App Group's container; a folder of its own under the temporary one
    /// where there is none (unit tests, a build without the entitlement).
    static func shared() -> PushVault {
        let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("lampboard-push", isDirectory: true)
        return PushVault(directory: url)
    }

    /// Whether the App Group's container is there: without it the extension
    /// and the widgets cannot read the keys the app keeps.
    static var isShared: Bool {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) != nil
    }

    var pairsURL: URL { directory.appendingPathComponent("push-pairs.json") }
    var seenURL: URL { directory.appendingPathComponent("push-seen.json") }

    // MARK: - The device's key and the pairs

    func pairs() -> Pairs? { read(Pairs.self, pairsURL) }

    /// This device's private key, made the first time it is asked for.
    func deviceKey() throws -> Curve25519.KeyAgreement.PrivateKey {
        var made: Curve25519.KeyAgreement.PrivateKey?
        try update(Pairs.self, pairsURL, initial: { Pairs(deviceKey: Curve25519.KeyAgreement.PrivateKey().rawRepresentation.base64EncodedString()) }) { _ in }
        if let text = pairs()?.deviceKey, let raw = Data(base64Encoded: text) {
            made = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: raw)
        }
        guard let made else { throw VaultError.unreadable }
        return made
    }

    func devicePublicKey() throws -> String { try deviceKey().publicKey.rawRepresentation.base64EncodedString() }

    /// A source accepted this device's registration: its half of the key.
    func accept(_ accepted: V1PushAccepted, sourceId: String, name: String, at now: Date) throws {
        _ = try deviceKey()
        try update(Pairs.self, pairsURL, initial: nil) { pairs in
            pairs.pairs[sourceId] = Pair(sourceId: sourceId, name: name, source: accepted.source, device: accepted.device,
                                         sourceKey: accepted.envelopeKey, at: now)
        }
    }

    /// A machine removed: its envelopes no longer open, its counts go.
    func forget(sourceId: String) throws {
        try update(Pairs.self, pairsURL, initial: nil) { $0.pairs[sourceId] = nil }
        try update(Seen.self, seenURL, initial: { Seen() }) { $0.counts[sourceId] = nil }
    }

    /// The symmetric key of one pair, or `nil` for one that does not derive.
    func key(for pair: Pair, deviceKey: Curve25519.KeyAgreement.PrivateKey) -> SymmetricKey? {
        guard let raw = Data(base64Encoded: pair.sourceKey),
              let theirs = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: raw)
        else { return nil }
        return try? PushEnvelope.key(mine: deviceKey, theirs: theirs, source: pair.source, device: pair.device)
    }

    // MARK: - Opening

    /// An envelope, opened with the key of the pair it belongs to, or `nil`
    /// when no pair's key opens it.
    func open(_ sealed: String) -> (pair: Pair, content: PushContent)? {
        guard let pairs = pairs(), let raw = Data(base64Encoded: pairs.deviceKey),
              let mine = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: raw) else { return nil }
        for pair in pairs.pairs.values.sorted(by: { $0.sourceId < $1.sourceId }) {
            guard let key = key(for: pair, deviceKey: mine), let content = PushEnvelope.open(sealed, with: key) else { continue }
            return (pair, content)
        }
        return nil
    }

    /// The guard's verdict on an opened envelope, kept; its counts kept when it
    /// is fresh. Returns the verdict and the sum of the counts afterwards.
    func admit(_ content: PushContent, from pair: Pair, at now: Date) -> (PushReplayGuard.Verdict, PushCounts) {
        var verdict = PushReplayGuard.Verdict.stale
        var total = PushCounts.zero
        try? update(Seen.self, seenURL, initial: { Seen() }) { seen in
            verdict = seen.guardian.admit(content, from: pair.sourceId, at: now)
            if verdict == .fresh, let counts = content.counts {
                seen.counts[pair.sourceId] = Counted(counts: counts, at: content.at)
            }
            total = Self.sum(seen.counts, now: now)
        }
        return (verdict, total)
    }

    /// Counts that arrived without the guard: a Live Activity's state, which
    /// APNs hands the widget whole and may hand it again.
    func record(_ counts: PushCounts, from pair: Pair, at time: Date) {
        try? update(Seen.self, seenURL, initial: { Seen() }) { seen in
            if let known = seen.counts[pair.sourceId], known.at >= time { return }
            seen.counts[pair.sourceId] = Counted(counts: counts, at: time)
        }
    }

    func seen() -> Seen { read(Seen.self, seenURL) ?? Seen() }

    /// Every source's counts, summed: what the badge, the widget and the Live
    /// Activity show. A source silent for longer than `countsLast` counts for
    /// nothing, rather than for what it said an hour ago.
    static func sum(_ counts: [String: Counted], now: Date) -> PushCounts {
        counts.values.filter { now.timeIntervalSince($0.at) < countsLast }.map(\.counts).reduce(.zero, +)
    }

    static let countsLast: TimeInterval = 8 * 3600

    // MARK: - Files

    enum VaultError: Error { case unreadable }

    private func read<T: Decodable>(_ type: T.Type, _ url: URL) -> T? {
        var result: T?
        var error: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { url in
            result = (try? Data(contentsOf: url)).flatMap { try? V1Codec.decoder().decode(T.self, from: $0) }
        }
        return result
    }

    private func update<T: Codable>(_ type: T.Type, _ url: URL, initial: (() -> T)?, _ change: (inout T) -> Void) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var failure: Error?
        var error: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forMerging, error: &error) { url in
            let existing = (try? Data(contentsOf: url)).flatMap { try? V1Codec.decoder().decode(T.self, from: $0) }
            guard var value = existing ?? initial?() else { failure = VaultError.unreadable; return }
            change(&value)
            do {
                try V1Codec.encoder().encode(value).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            } catch { failure = error }
        }
        if let error { throw error }
        if let failure { throw failure }
    }
}
