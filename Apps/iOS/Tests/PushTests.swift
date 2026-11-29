import ActivityKit
import CryptoKit
import LampBoardCore
import UserNotifications
import XCTest
@testable import LampBoardMobile

/// What the phone does with notifications (W4): the extension's rule, the
/// vault shared with it, the registrar's path through the relay, the strip.
final class PushTests: XCTestCase {

    private var folder: URL!
    private var vault: PushVault!
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let sourceKey = Curve25519.KeyAgreement.PrivateKey()
    private let otherKey = Curve25519.KeyAgreement.PrivateKey()
    private let session = "30000000-0000-4000-8000-000000000001"

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("push-tests-\(UUID().uuidString)")
        vault = PushVault(directory: folder)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    /// A machine that accepted this device: what lampd answers to push.register.
    private func pair(_ id: String, key: Curve25519.KeyAgreement.PrivateKey, name: String = "build") throws {
        try vault.accept(V1PushAccepted(envelopeKey: key.publicKey.rawRepresentation.base64EncodedString(),
                                        source: name, device: "test-phone"),
                         sourceId: id, name: name, at: t0)
    }

    /// What lampd seals for this device.
    private func sealed(_ content: PushContent, by key: Curve25519.KeyAgreement.PrivateKey, source: String = "build") throws -> String {
        let device = try vault.deviceKey().publicKey
        let symmetric = try PushEnvelope.key(mine: key, theirs: device, source: source, device: "test-phone")
        return try PushEnvelope.seal(content, with: symmetric)
    }

    private func content(seq: Int, event: PushEvent = .waiting, counts: PushCounts? = PushCounts(waiting: 1, failed: 0, ready: 0, working: 2),
                         quiet: Bool? = nil, at: Date? = nil) -> PushContent {
        PushContent(source: "build", journal: "j1", seq: seq, at: at ?? Date(), title: "project-alpha",
                    body: "Waiting for your answer: Fix the build", session: session, event: event, counts: counts, quiet: quiet)
    }

    // MARK: - The extension's rule

    func testAVerifiedAmberIsTimeSensitiveWithItsRealTextAndActions() throws {
        try pair("machine-a", key: sourceKey)
        let dressing = PushDressing.dress(sealed: try sealed(content(seq: 1), by: sourceKey), vault: vault, at: Date())
        XCTAssertEqual(dressing.verdict, "fresh")
        XCTAssertEqual(dressing.title, "project-alpha · build")
        XCTAssertEqual(dressing.body, "Waiting for your answer: Fix the build")
        XCTAssertEqual(dressing.category, PushCategories.waiting, "Open and Don't alert me")
        XCTAssertEqual(dressing.level, .timeSensitive, "a session waiting breaks through Focus")
        XCTAssertTrue(dressing.sound)
        XCTAssertEqual(dressing.session, session)
        XCTAssertEqual(dressing.badge, 1)
    }

    func testWhatDoesNotVerifyIsThePlaceholderWithNoActionAndNoSound() throws {
        try pair("machine-a", key: sourceKey)
        let foreign = try sealed(content(seq: 1), by: otherKey)
        for dressing in [PushDressing.dress(sealed: foreign, vault: vault, at: Date()),
                         PushDressing.dress(sealed: "not an envelope", vault: vault, at: Date()),
                         PushDressing.dress(sealed: nil, vault: vault, at: Date())] {
            XCTAssertEqual(dressing.title, PushDressing.placeholderTitle)
            XCTAssertEqual(dressing.body, PushDressing.placeholderBody)
            XCTAssertEqual(dressing.category, "", "no category, no action: \(dressing.verdict)")
            XCTAssertFalse(dressing.sound)
            XCTAssertNil(dressing.session, "a tap trusts nothing in it")
        }
    }

    func testARepeatedOrOldEnvelopeIsNotShownAgain() throws {
        try pair("machine-a", key: sourceKey)
        let once = try sealed(content(seq: 4), by: sourceKey)
        XCTAssertEqual(PushDressing.dress(sealed: once, vault: vault, at: Date()).verdict, "fresh")
        XCTAssertEqual(PushDressing.dress(sealed: once, vault: vault, at: Date()).verdict, "replayed", "the relay repeated it")
        let late = try sealed(content(seq: 9, at: Date().addingTimeInterval(-3600)), by: sourceKey)
        XCTAssertEqual(PushDressing.dress(sealed: late, vault: vault, at: Date()).verdict, "stale", "an hour late")
    }

    func testTheBadgeIsTheSumOfEverySourceNotTheLastOne() throws {
        try pair("machine-a", key: sourceKey)
        try pair("machine-b", key: otherKey, name: "mini")
        _ = PushDressing.dress(sealed: try sealed(content(seq: 1, counts: PushCounts(waiting: 1, failed: 0, ready: 0, working: 0)), by: sourceKey),
                               vault: vault, at: Date())
        let second = PushDressing.dress(
            sealed: try sealed(PushContent(source: "mini", journal: "k", seq: 1, at: Date(), title: "docs", body: "The turn ended with an error.",
                                           session: session, event: .failed, counts: PushCounts(waiting: 0, failed: 2, ready: 1, working: 0)),
                               by: otherKey, source: "mini"),
            vault: vault, at: Date())
        XCTAssertEqual(second.badge, 4, "1 waiting on one machine, 2 stopped and 1 done on the other")
        XCTAssertEqual(second.level, .active, "a stopped turn rings, without breaking through Focus")
        XCTAssertEqual(LightCounts.current(vault: vault, now: Date()).counts, PushCounts(waiting: 1, failed: 2, ready: 1, working: 0))
    }

    func testTheOtherDevicesCopyIsQuiet() throws {
        try pair("machine-a", key: sourceKey)
        let dressing = PushDressing.dress(sealed: try sealed(content(seq: 1, quiet: true), by: sourceKey), vault: vault, at: Date())
        XCTAssertEqual(dressing.level, .passive)
        XCTAssertFalse(dressing.sound)
        XCTAssertEqual(dressing.category, PushCategories.waiting, "still verified, still actionable")
    }

    /// A reply, or an answer that did not arrive: its tap opens the item (D203). One
    /// from a machine that does not name it opens the Inbox; what does not open, nothing.
    func testAnItemsNotificationOpensTheItem() throws {
        try pair("machine-a", key: sourceKey)
        func dressed(_ seq: Int, _ item: String?, by key: Curve25519.KeyAgreement.PrivateKey) throws -> PushDressing {
            let content = PushContent(source: "build", journal: "j1", seq: seq, at: Date(), title: "Ship the docs today?", body: "On Monday.", session: nil,
                                      event: .summary, about: .inbox, item: item)
            return PushDressing.dress(sealed: try sealed(content, by: key), vault: vault, at: Date())
        }
        func link(_ dressing: PushDressing) -> String? {
            let content = UNMutableNotificationContent()
            NotificationDressingWriter.apply(dressing, to: content)
            let info = content.userInfo
            guard info["verified"] as? Bool == true else { return nil }
            return PushLink.url(sourceId: info["source"] as? String, session: info["session"] as? String, event: info["event"] as? String,
                                about: info["about"] as? String, item: info["item"] as? String)?.absoluteString
        }
        let reply = try dressed(1, "docs-7", by: sourceKey)
        XCTAssertEqual(reply.title, "Ship the docs today? · build")
        XCTAssertEqual(reply.body, "On Monday.")
        XCTAssertEqual(link(reply), "lampboard://inbox/machine-a/docs-7")
        XCTAssertEqual(link(try dressed(2, nil, by: sourceKey)), "lampboard://inbox")
        XCTAssertEqual(link(try dressed(3, "../docs", by: sourceKey)), "lampboard://inbox")
        XCTAssertNil(link(try dressed(4, "docs-7", by: otherKey)))
    }

    func testTheExtensionWritesTheDressingOntoTheNotification() {
        let content = UNMutableNotificationContent()
        content.title = "LampBoard"
        content.userInfo = ["lb": ["e": "sealed"]]
        var dressing = PushDressing.placeholder("x")
        dressing.title = "api · build"
        dressing.body = "Waiting for you"
        dressing.category = PushCategories.waiting
        dressing.level = .timeSensitive
        dressing.sound = true
        dressing.badge = 3
        dressing.sourceId = "machine-a"
        dressing.session = session
        dressing.event = "waiting"
        dressing.verdict = "fresh"
        // The extension's own function, compiled into the app for this test.
        NotificationDressingWriter.apply(dressing, to: content)
        XCTAssertEqual(content.title, "api · build")
        XCTAssertEqual(content.interruptionLevel, .timeSensitive)
        XCTAssertEqual(content.badge, 3)
        XCTAssertNil(content.userInfo["lb"], "the envelope is not handed on")
        XCTAssertEqual(content.userInfo["session"] as? String, session)
    }

    // MARK: - A withdraw

    func testAWithdrawRemovesTheAlertOfItsCollapseIdOnlyWhenItsEnvelopeOpens() throws {
        try pair("machine-a", key: sourceKey)
        let id = PushCollapse.id(item: "shop-1764000000-7", secret: Data(repeating: 3, count: 32))
        let counts = PushContent(source: "build", journal: "j1", seq: 1, at: Date(), title: "counts", body: "", session: nil,
                                 event: .counts, counts: PushCounts(waiting: 0, failed: 0, ready: 0, working: 1))
        var removed: [[String]] = []
        let push: [AnyHashable: Any] = ["aps": ["content-available": 1], "lb": ["e": try sealed(counts, by: sourceKey), "w": id]]
        XCTAssertTrue(PushWithdrawal.apply(push, vault: vault) { removed.append($0) })
        XCTAssertEqual(removed, [[id]], "the alert iOS keeps under its apns-collapse-id")

        let foreign: [AnyHashable: Any] = ["lb": ["e": try sealed(counts, by: otherKey), "w": id]]
        XCTAssertFalse(PushWithdrawal.apply(foreign, vault: vault) { removed.append($0) }, "an unpaired machine takes nothing away")
        let bare: [AnyHashable: Any] = ["lb": ["w": id]]
        XCTAssertFalse(PushWithdrawal.apply(bare, vault: vault) { removed.append($0) }, "no envelope, nobody vouches")
        let countsOnly: [AnyHashable: Any] = ["lb": ["e": try sealed(counts, by: sourceKey)]]
        XCTAssertFalse(PushWithdrawal.apply(countsOnly, vault: vault) { removed.append($0) }, "a background push is not a withdraw")
        XCTAssertEqual(removed.count, 1)
    }

    // MARK: - What a tap opens

    func testATapOpensTheTerminalOfAnAmberAndTheReadingOfAFinishedTurn() {
        XCTAssertEqual(PushLink.url(sourceId: "m", session: session, event: "waiting")?.absoluteString,
                       "lampboard://session/\(session)?view=terminal")
        XCTAssertEqual(PushLink.url(sourceId: "m", session: session, event: "finished")?.absoluteString,
                       "lampboard://session/\(session)?view=reading")
        XCTAssertNil(PushLink.url(sourceId: "m", session: "../etc", event: "waiting"), "not a session id")
        XCTAssertEqual(DeepLink.destination(of: PushLink.url(sourceId: "m", session: session, event: nil)!)?.sessionId, session,
                       "the app's own link reads it")
    }

    // MARK: - The strip

    func testTheStripSaysWhenTheRelayHoldsAMachinesAlertsBack() {
        let quota = V1RelayHealth(outcome: "quota", at: t0, retryAfter: 1800)
        let issue = SourceHealth.pushIssue(sourceId: "m", name: "build", relay: quota, enabled: true, now: t0.addingTimeInterval(60))
        XCTAssertEqual(issue?.kind, .notifications)
        XCTAssertTrue(issue?.text.hasPrefix("Notifications from build paused by the relay until") == true, issue?.text ?? "")
        XCTAssertNil(SourceHealth.pushIssue(sourceId: "m", name: "build", relay: quota, enabled: false, now: t0), "off: nothing to say")
        XCTAssertNil(SourceHealth.pushIssue(sourceId: "m", name: "build", relay: V1RelayHealth(outcome: "ok", at: t0), enabled: true, now: t0))
        let down = SourceHealth.pushIssue(sourceId: "m", name: "build", relay: V1RelayHealth(outcome: "unreachable", at: t0),
                                          enabled: true, now: t0)
        XCTAssertTrue(down?.text.contains("cannot be reached") == true, "never silence")
        XCTAssertFalse(down?.dims ?? true, "the rows stay at full strength: only alerts are held")
    }

    func testOneBadAnswerFollowedByAVerifiedPushIsNotAnAlarm() {
        let down = V1RelayHealth(outcome: "unreachable", at: t0)
        XCTAssertNil(SourceHealth.pushIssue(sourceId: "m", name: "build", relay: down, enabled: true,
                                            lastVerified: t0.addingTimeInterval(150), now: t0.addingTimeInterval(200)),
                     "a push verified after the timeout: the relay works again")
        XCTAssertNotNil(SourceHealth.pushIssue(sourceId: "m", name: "build", relay: down, enabled: true,
                                               lastVerified: t0.addingTimeInterval(-150), now: t0.addingTimeInterval(200)),
                        "nothing verified since: still never silence")
        let gone = V1RelayHealth(outcome: "refused", at: t0, reason: "ExpiredToken")
        XCTAssertNil(SourceHealth.pushIssue(sourceId: "m", name: "build", relay: gone, enabled: true,
                                            lastVerified: t0.addingTimeInterval(1), now: t0.addingTimeInterval(60)))
        let quota = V1RelayHealth(outcome: "quota", at: t0, retryAfter: 1800)
        XCTAssertNotNil(SourceHealth.pushIssue(sourceId: "m", name: "build", relay: quota, enabled: true,
                                               lastVerified: t0.addingTimeInterval(1), now: t0.addingTimeInterval(60)),
                        "a hold the relay asked for stays said until it ends")
    }

    func testAnEndedOrDismissedLiveActivityIsNotKept() {
        XCTAssertTrue(LiveActivityKeeper.isAlive(.active))
        XCTAssertTrue(LiveActivityKeeper.isAlive(.stale), "a stale activity still takes updates")
        XCTAssertFalse(LiveActivityKeeper.isAlive(.ended), "its token is refused by APNs (ExpiredToken)")
        XCTAssertFalse(LiveActivityKeeper.isAlive(.dismissed))
    }

    // MARK: - Presence and settings

    @MainActor
    func testPresenceNamesTheSessionOnlyWhenTheMachineHasIt() {
        let row = V1Row(session: SessionSnapshot(id: session, status: "working", workspace: "api", path: "/w/api",
                                                 updatedAt: t0, statusSince: t0),
                        source: V1SourceIdentity(kind: .node, name: "build"))
        XCTAssertEqual(MachineSource.commands(.presence(sessionId: session), rows: [row], sourceId: "m"),
                       [V1Command(action: .focus, session: session)])
        XCTAssertEqual(MachineSource.commands(.presence(sessionId: "elsewhere"), rows: [row], sourceId: "m"),
                       [V1Command(action: .focus)], "in front, in another machine's session")
    }

    func testSettingsReachTheSourcesAsTheirPreferences() throws {
        var settings = PushSettings()
        settings.enabled = true
        settings.finished = true
        settings.mutedProjects = ["/w/b", "/w/a"]
        XCTAssertEqual(settings.forSources, V1PushPreferences(enabled: true, finished: true, mutedProjects: ["/w/a", "/w/b"]))
        let old = try JSONDecoder().decode(PushSettings.self, from: Data(#"{"enabled":true}"#.utf8))
        XCTAssertTrue(old.liveActivity, "a setting added later defaults to on")
    }

    // MARK: - The registrar's path

    @MainActor
    func testTheChallengeEarnsTheCapabilityAndAWrongOneSaysWhy() async throws {
        let relay = ScriptedRelay([
            RelayHTTPResponse(status: 202, body: Data(#"{"outcome":"ok"}"#.utf8)),
            RelayHTTPResponse(status: 200, body: Data(#"{"cap":"Y2Fw","token":"\#(String(repeating: "ab", count: 32))","environment":"sandbox","version":1}"#.utf8)),
        ])
        let defaults = UserDefaults(suiteName: "push-tests-\(UUID().uuidString)")!
        defaults.set(try JSONEncoder().encode({ var s = PushSettings(); s.enabled = true; return s }()), forKey: PushRegistrar.settingsKey)
        let enabled = PushRegistrar(defaults: defaults, relay: RelayClient(base: URL(string: "https://relay.example.com")!, transport: relay))
        await enabled.didRegister(token: String(repeating: "ab", count: 32))
        XCTAssertEqual(enabled.stage, .challenged)
        let handled = await enabled.didReceiveRemote(["lb": ["challenge": ["nonce": "n1", "issuedAt": 1_800_000_000]]])
        XCTAssertTrue(handled)
        XCTAssertEqual(enabled.stage, .ready)
        XCTAssertEqual(enabled.registration?.capability?.cap, "Y2Fw")
        XCTAssertEqual(relay.paths(), ["/v1/challenge", "/v1/capability"])
        XCTAssertEqual(relay.bodies().last?["nonce"] as? String, "n1", "the nonce given back")
    }
}

/// The relay as the test scripts it.
final class ScriptedRelay: RelayTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [RelayHTTPResponse]
    private var sent: [(String, [String: Any])] = []

    init(_ answers: [RelayHTTPResponse]) { self.answers = answers }

    func exchange(method: String, url: URL, body: Data?) async throws -> RelayHTTPResponse { take(url, body) }

    private func take(_ url: URL, _ body: Data?) -> RelayHTTPResponse {
        lock.lock()
        defer { lock.unlock() }
        sent.append((url.path, body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]))
        return answers.isEmpty ? RelayHTTPResponse(status: 503) : answers.removeFirst()
    }

    func paths() -> [String] { lock.lock(); defer { lock.unlock() }; return sent.map(\.0) }
    func bodies() -> [[String: Any]] { lock.lock(); defer { lock.unlock() }; return sent.map(\.1) }
}
