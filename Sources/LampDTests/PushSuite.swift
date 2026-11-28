#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif
import Foundation
import LampBoardCore
import LampDKit
import TestKit

/// `lampd` as the relay's client (W4): registrations kept on disk, alerts on
/// transitions from the files, sealed for the device, the relay's answers in
/// `hello`, a gone token dropped, a quota respected.
enum PushSuite {

    /// The relay as the test wants it to answer; keeps what it was sent.
    final class FakeRelay: RelayTransport, @unchecked Sendable {
        private let lock = NSLock()
        var answer: RelayHTTPResponse
        /// A kind answered otherwise than `answer`: the relay's quotas are per kind.
        var answers: [PushKind: RelayHTTPResponse] = [:]
        private(set) var pushes: [RelayPushRequest] = []
        private(set) var healthChecks = 0
        /// What its /health says it runs: 1.1.0 takes collapse ids and withdraws.
        var version: String? = "1.1.0"

        init(_ answer: RelayHTTPResponse = RelayHTTPResponse(status: 200, body: Data(#"{"outcome":"ok","status":"ok"}"#.utf8))) {
            self.answer = answer
        }

        /// How many of the next pushes find no relay (the transport throws).
        var unanswered = 0
        private(set) var attempts = 0

        struct NoAnswer: Error {}

        func exchange(method: String, url: URL, body: Data?) async throws -> RelayHTTPResponse {
            if url.path == "/v1/push", takeUnanswered() { throw NoAnswer() }
            return record(url, body)
        }

        private func takeUnanswered() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            attempts += 1
            guard unanswered > 0 else { return false }
            unanswered -= 1
            return true
        }

        private func record(_ url: URL, _ body: Data?) -> RelayHTTPResponse {
            lock.lock()
            defer { lock.unlock() }
            if url.path == "/health" {
                healthChecks += 1
                // The relay's own /health body, at the version the test names.
                if answer.status == 200 {
                    let said = version.map { #","version":"\#($0)""# } ?? ""
                    return RelayHTTPResponse(status: 200, body: Data(#"{"status":"ok","service":"lampboard-relay"\#(said)}"#.utf8))
                }
            }
            if url.path == "/v1/push", let body, let request = try? V1Codec.decoder().decode(RelayPushRequest.self, from: body) {
                pushes.append(request)
                return answers[request.kind] ?? answer
            }
            return answer
        }

        func alerts() -> [RelayPushRequest] {
            lock.lock()
            defer { lock.unlock() }
            return pushes.filter { $0.kind == .alert }
        }
    }

    static let token = String(repeating: "ab", count: 32)
    static let phoneKey = Curve25519.KeyAgreement.PrivateKey()

    static func registration(finished: Bool = false) -> V1PushRegistration {
        V1PushRegistration(capability: "Y2FwYWJpbGl0eQ==", token: token, environment: .sandbox,
                           envelopeKey: phoneKey.publicKey.rawRepresentation.base64EncodedString(),
                           preferences: V1PushPreferences(finished: finished))
    }

    static func live(_ paths: LampDPaths, _ relay: FakeRelay) -> NodeSource {
        NodeSource(identity: F.node, mode: .live, paths: paths, version: "test", startedAt: F.t0,
                   relay: RelayClient(base: URL(string: "http://127.0.0.1:9")!, transport: relay))
    }

    static let device = V1Peer(device: "test-phone", role: .read)

    /// What the phone reads in a push, with the key the machine gave it.
    static func open(_ request: RelayPushRequest, _ accepted: V1PushAccepted) -> PushContent? {
        guard let theirs = Data(base64Encoded: accepted.envelopeKey).flatMap({ try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: $0) }),
              let key = try? PushEnvelope.key(mine: phoneKey, theirs: theirs, source: accepted.source, device: accepted.device)
        else { return nil }
        return PushEnvelope.open(request.envelope, with: key)
    }

    /// Looks: busy at 0, amber from 10 on.
    static func withActivity() -> V1PushRegistration {
        let r = registration()
        return V1PushRegistration(capability: r.capability, token: r.token, environment: r.environment,
                                  envelopeKey: r.envelopeKey, liveActivityToken: String(repeating: "cd", count: 40),
                                  liveActivityCapability: "bGl2ZQ==", preferences: r.preferences)
    }

    static func amberLooks(_ source: NodeSource) {
        source.absorb(F.look([F.record(F.a, pid: 10, status: "busy")], at: F.t0))
        for seconds in [10.0, 15, 20] {
            source.absorb(F.look([F.record(F.a, pid: 10, status: "waiting")], at: F.t0 + seconds))
        }
        _ = source.pushes.drain()
    }

    static let suite = TestSuite("lampd: notifications through the relay", [

        TestCase("A registration taken by a forced command is kept 0600 and sent to by the service only") { t in
            let paths = F.home("push-files")
            defer { F.remove(paths) }
            let relay = FakeRelay()
            let reading = NodeSource(identity: F.node, mode: .files, paths: paths, version: "test", startedAt: F.t0,
                                     relay: RelayClient(base: URL(string: "http://127.0.0.1:9")!, transport: relay))
            guard case .success(let accepted) = reading.register(registration(), by: device, at: F.t0) else {
                t.expect(false, "refused"); return
            }
            t.expectEqual(accepted.device, "test-phone", "the device by the name its key was added with")
            t.expectEqual(accepted.source, "example-node", "the machine by its name")
            var info = stat()
            t.expect(stat(paths.pushDevicesFile, &info) == 0 && info.st_mode & 0o777 == 0o600, "the registrations are 0600")
            t.expect(stat(paths.pushKeyFile, &info) == 0 && info.st_mode & 0o777 == 0o600, "the key is 0600")
            amberLooks(reading)
            t.expectEqual(relay.alerts().count, 0, "a forced command never sends")
            let service = live(paths, relay)
            for seconds in [22.0, 25] { service.absorb(F.look([F.record(F.a, pid: 10, status: "waiting")], at: F.t0 + seconds)) }
            _ = service.pushes.drain()
            t.expectEqual(relay.alerts().count, 0, "amber already at the service's first look is not news")
            service.absorb(F.look([F.record(F.a, pid: 10, status: "busy")], at: F.t0 + 30))
            for seconds in [40.0, 45, 50] {
                service.absorb(F.look([F.record(F.a, pid: 10, status: "waiting")], at: F.t0 + seconds))
            }
            _ = service.pushes.drain()
            t.expectEqual(relay.alerts().count, 1, "a new amber spell: one alert, from the service")
        },

        TestCase("The alert is sealed for the device: the relay sees no word of it, the phone opens it") { t in
            let paths = F.home("push-seal")
            defer { F.remove(paths) }
            let relay = FakeRelay()
            let service = live(paths, relay)
            guard case .success(let accepted) = service.register(registration(), by: device, at: F.t0) else { t.expect(false, "refused"); return }
            amberLooks(service)
            guard let alert = relay.alerts().first else { t.expect(false, "no alert: \(relay.pushes.map(\.kind))"); return }
            t.expectEqual(alert.priority, 10, "a question is urgent")
            let wire = (try? V1Codec.encoder().encode(alert)).map { String(decoding: $0, as: UTF8.self) } ?? ""
            t.expect(!wire.contains("project") && !wire.contains(F.a), "no project and no session id on the wire")
            guard let theirs = Data(base64Encoded: accepted.envelopeKey).flatMap({ try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: $0) }),
                  let key = try? PushEnvelope.key(mine: phoneKey, theirs: theirs, source: accepted.source, device: accepted.device),
                  let content = PushEnvelope.open(alert.envelope, with: key)
            else { t.expect(false, "the phone cannot open it"); return }
            t.expectEqual(content.event, .waiting, "waiting")
            t.expectEqual(content.session, F.a, "the row, for the tap")
            t.expectEqual(content.counts?.waiting, 1, "the counts for the badge")
            t.expectEqual(relay.pushes.filter { $0.kind == .background }.count, 1, "and the counts for the widget, once")
        },

        TestCase("A push the relay did not answer is tried once more, and only once") { t in
            let paths = F.home("push-retry")
            defer { F.remove(paths) }
            let relay = FakeRelay()
            relay.unanswered = 1
            let service = live(paths, relay)
            _ = service.register(registration(), by: device, at: F.t0)
            amberLooks(service)
            t.expectEqual(relay.alerts().count, 1, "the alert arrived on the second try")
            t.expectEqual(service.pushes.sent.first { $0.kind == .alert }?.outcome, .ok, "and its outcome is the second try's")

            let paths2 = F.home("push-retry-twice")
            defer { F.remove(paths2) }
            let silent = FakeRelay()
            silent.unanswered = 100
            let again = live(paths2, silent)
            _ = again.register(registration(), by: device, at: F.t0)
            amberLooks(again)
            let pushes = again.pushes.sent.count
            t.expectEqual(silent.attempts, pushes * 2, "two tries for each push, never a third")
            guard case .unreachable? = again.pushes.sent.first(where: { $0.kind == .alert })?.outcome else {
                t.expect(false, "a relay that never answers stays unreachable"); return
            }
        },

        TestCase("A gone token is the device's news: hello still says the relay is fine") { t in
            let paths = F.home("push-gone-health")
            defer { F.remove(paths) }
            let relay = FakeRelay(RelayHTTPResponse(status: 410, body: Data(#"{"outcome":"refused","reason":"ExpiredToken"}"#.utf8)))
            let service = live(paths, relay)
            _ = service.register(registration(), by: device, at: F.t0)
            amberLooks(service)
            t.expect(relay.pushes.count > 0, "something was sent")
            t.expect(service.status(at: F.t0 + 20).relay?.outcome != "refused", "not «the relay refused» for a token APNs dropped")
        },

        TestCase("A gone token is dropped; a quota holds the next alerts back and hello says until when") { t in
            let paths = F.home("push-gone")
            defer { F.remove(paths) }
            let relay = FakeRelay(RelayHTTPResponse(status: 429, headers: ["Retry-After": "900"], body: Data(#"{"outcome":"quota"}"#.utf8)))
            let service = live(paths, relay)
            _ = service.register(registration(), by: device, at: F.t0)
            amberLooks(service)
            let health = service.status(at: F.t0 + 20).relay
            t.expectEqual(health?.outcome, "quota", "hello says quota")
            t.expectEqual(health?.retryAfter, 900, "and how long")
            let before = relay.pushes.count
            service.absorb(F.look([F.record(F.a, pid: 10, status: "busy")], at: F.t0 + 30))
            for seconds in [40.0, 45] { service.absorb(F.look([F.record(F.a, pid: 10, status: "waiting")], at: F.t0 + seconds)) }
            _ = service.pushes.drain()
            t.expectEqual(relay.pushes.count, before, "nothing sent while the relay asked to wait")
            relay.answer = RelayHTTPResponse(status: 410, body: Data(#"{"outcome":"refused","reason":"Unregistered"}"#.utf8))
            let later = live(paths, relay)
            later.absorb(F.look([F.record(F.b, pid: 11, status: "busy")], at: F.t0 + 2000))
            for seconds in [2010.0, 2015, 2020] { later.absorb(F.look([F.record(F.b, pid: 11, status: "waiting")], at: F.t0 + seconds)) }
            _ = later.pushes.drain()
            t.expectEqual(later.pushes.registeredDevices, [], "410: the token is dropped")
            let file = FileManager.default.contents(atPath: paths.pushDevicesFile).map { String(decoding: $0, as: UTF8.self) } ?? ""
            t.expect(!file.contains(token), "and gone from the file")
        },

        TestCase("A spent Live Activity quota holds back the Live Activity only: a question still rings") { t in
            // 24 October 2026: the lock screen spent the relay's 120 an hour, the
            // relay asked for 32 minutes, and lampd held its alerts back as well.
            let paths = F.home("push-live-quota")
            defer { F.remove(paths) }
            let relay = FakeRelay()
            relay.answers[.liveactivity] = RelayHTTPResponse(status: 429, headers: ["Retry-After": "1919"],
                                                             body: Data(#"{"outcome":"quota"}"#.utf8))
            let service = live(paths, relay)
            _ = service.register(withActivity(), by: device, at: F.t0)
            amberLooks(service)
            let lives = relay.pushes.filter { $0.kind == .liveactivity }.count
            t.expect(lives > 0, "the Live Activity was tried, and refused")
            let alerts = relay.alerts().count
            service.absorb(F.look([F.record(F.a, pid: 10, status: "busy"), F.record(F.b, pid: 11, status: "busy")], at: F.t0 + 30))
            for seconds in [40.0, 45, 50] {
                service.absorb(F.look([F.record(F.a, pid: 10, status: "busy"), F.record(F.b, pid: 11, status: "waiting")],
                                      at: F.t0 + seconds))
            }
            _ = service.pushes.drain()
            t.expect(relay.alerts().count > alerts, "a new wait still rings while the Live Activity waits")
            t.expectEqual(relay.pushes.filter { $0.kind == .liveactivity }.count, lives, "the Live Activity is not tried again meanwhile")
        },

        TestCase("An hour of sessions waiting and working by turns stays under the relay's 120 Live Activity updates") { t in
            let paths = F.home("push-live-hour")
            defer { F.remove(paths) }
            let relay = FakeRelay()
            let service = live(paths, relay)
            _ = service.register(withActivity(), by: device, at: F.t0)
            for step in 0..<720 {
                service.absorb(F.look([F.record(F.a, pid: 10, status: step % 2 == 0 ? "waiting" : "busy")],
                                      at: F.t0 + Double(step) * 5))
            }
            _ = service.pushes.drain()
            let sent = relay.pushes.filter { $0.kind == .liveactivity }.count
            t.expect(sent < 120, "under the relay's quota: \(sent) in an hour")
            t.expect(sent >= 60, "and still following the waits: \(sent) in an hour")
        },

        TestCase("The Live Activity follows the wait for the person at once, the work at most once a minute") { t in
            let paths = F.home("push-live")
            defer { F.remove(paths) }
            let relay = FakeRelay()
            let service = live(paths, relay)
            let r = registration()
            let withActivity = V1PushRegistration(capability: r.capability, token: r.token, environment: r.environment,
                                                  envelopeKey: r.envelopeKey, liveActivityToken: String(repeating: "cd", count: 40),
                                                  liveActivityCapability: "bGl2ZQ==", preferences: r.preferences)
            _ = service.register(withActivity, by: device, at: F.t0)
            // Work that comes and goes every five seconds, for a minute and a half.
            for step in 0..<18 {
                service.absorb(F.look([F.record(F.a, pid: 10, status: step % 2 == 0 ? "busy" : "idle")], at: F.t0 + Double(step) * 5))
            }
            _ = service.pushes.drain()
            let quiet = relay.pushes.filter { $0.kind == .liveactivity }.count
            t.expect(quiet <= 3, "work alone: at most once a minute, not every look (\(quiet) in 90 s)")
            service.absorb(F.look([F.record(F.a, pid: 10, status: "waiting")], at: F.t0 + 91))
            _ = service.pushes.drain()
            t.expectEqual(relay.pushes.filter { $0.kind == .liveactivity }.count, quiet + 1, "a session waiting for you: at once")
            t.expect(relay.pushes.filter { $0.kind == .liveactivity }.allSatisfy { $0.staleDate != nil }, "every one with a stale date")
        },

        TestCase("The envelope key is made once, whichever process makes it") { t in
            let paths = F.home("push-key")
            defer { F.remove(paths) }
            let a = F.source(paths, mode: .files), b = live(paths, FakeRelay())
            guard case .success(let one) = a.register(registration(), by: device, at: F.t0),
                  case .success(let two) = b.register(registration(), by: device, at: F.t0)
            else { t.expect(false, "refused"); return }
            t.expectEqual(one.envelopeKey, two.envelopeKey, "one key for the machine")
        },

        TestCase("With nothing sent, hello still says how the relay is (/health)") { t in
            let paths = F.home("push-health")
            defer { F.remove(paths) }
            let relay = FakeRelay()
            let service = live(paths, relay)
            service.absorb(F.look([F.record(F.a, pid: 10, status: "idle")], at: F.t0))
            _ = service.pushes.drain()
            t.expectEqual(relay.healthChecks, 1, "asked once")
            t.expectEqual(service.status(at: F.t0).relay?.outcome, "ok", "and said in hello")
        },

        TestCase("While you were away is said once, to the device that was away") { t in
            let paths = F.home("push-away")
            defer { F.remove(paths) }
            let service = live(paths, FakeRelay())
            _ = service.register(registration(), by: device, at: F.t0)
            service.absorb(F.look([F.record(F.a, pid: 10, status: "busy")], at: F.t0))
            service.absorb(F.look([F.record(F.a, pid: 10, status: "idle", tail: F.ended)], at: F.t0 + 600))
            let line = service.away(for: device, at: F.t0 + 900)
            t.expect(line?.hasPrefix("While you were away (15m): 1 turn finished") == true, "the line: \(line ?? "nil")")
            t.expectNil(service.away(for: device, at: F.t0 + 901), "once")
        },

        TestCase("The machine is named once, and every other setting stays as it was") { t in
            let paths = F.home("name")
            defer { F.remove(paths) }
            t.expectEqual(LampDConfig.load(paths.configFile).config.name, "Linux", "no name: never the host name")
            try? LampDPaths.makeDirectory(paths.configDirectory)
            try? AtomicFile.write(Data(#"{"probeInterval": 7, "notifications": false}"#.utf8), to: paths.configFile)
            t.expectEqual(try? LampDConfig.setName("  Studio ", at: paths.configFile), "Studio", "trimmed")
            let config = LampDConfig.load(paths.configFile).config
            t.expectEqual(config.name, "Studio", "named")
            t.expectEqual(config.identity.name, "Studio", "and so it says in hello")
            t.expectEqual(config.probeInterval, 7, "the rest kept")
            t.expectEqual(config.notifications, false, "the rest kept")
            t.expectThrows(LampDError.invalid("a name is 1 to 40 characters, with no control characters"), "a bad name") {
                _ = try LampDConfig.setName(String(repeating: "x", count: 41), at: paths.configFile)
            }
            t.expectEqual(LampDConfig.load(paths.configFile).config.name, "Studio", "and a bad name changes nothing")
        },

        TestCase("The relay's address: https, or http only to a private network") { t in
            t.expectNotNil(LampDConfig.validRelay("https://push.lampboard.site"), "the public one")
            t.expectNotNil(LampDConfig.validRelay("http://172.17.0.1:18080"), "a check's own, on a private network")
            t.expectNotNil(LampDConfig.validRelay("http://100." + "101.102.103:18080"), "or on the tailnet")
            t.expectNil(LampDConfig.validRelay("http://100.20.0.1:18080"), "but not the rest of 100/8")
            t.expectNil(LampDConfig.validRelay("http://push.example.com"), "never http to the Internet")
            t.expectNil(LampDConfig.validRelay("https://push.example.com/v1/push?x=1"), "never a path or a query")
            t.expectNil(LampDConfig.validRelay("file:///etc/passwd"), "never a file")
        },

        TestCase("A Registro item is one alert: rung once by its collapse id, replaced in place quietly, withdrawn when it leaves") { t in
            let paths = F.home("push-registro")
            defer { F.remove(paths) }
            let relay = FakeRelay()
            let service = live(paths, relay)
            guard case .success(let accepted) = service.register(registration(), by: device, at: F.t0) else { return t.fail("refused") }
            let q = RegistroPushLine(id: "shop-1764000000-7", title: "Needs you · shop", body: "Pause the newsletter?")
            service.pushes.registro([q], fresh: [q.id], at: F.t0, macHere: false)
            _ = service.pushes.drain()
            guard let first = relay.pushes.last, relay.pushes.count == 1 else { return t.fail("not one push: \(relay.pushes.map(\.kind))") }
            t.expectEqual(first.kind, .alert)
            t.expectEqual(first.priority, 5, "a Registro item waits for APNs")
            guard let collapse = first.collapseId else { return t.fail("no collapse id") }
            t.expect(PushCollapse.isValid(collapse) && !collapse.contains("shop"), "opaque, never the item's id: \(collapse)")
            t.expectEqual(open(first, accepted)?.title, "Needs you · shop")
            t.expectNil(open(first, accepted)?.quiet, "the first one rings")

            service.pushes.registro([q], fresh: [], at: F.t0 + 120, macHere: false)
            _ = service.pushes.drain()
            t.expectEqual(relay.pushes.count, 1, "nothing changed: nothing sent")

            let changed = RegistroPushLine(id: q.id, title: "Broken · shop", body: "Pause the newsletter?")
            service.pushes.registro([changed], fresh: [], at: F.t0 + 240, macHere: false)
            _ = service.pushes.drain()
            guard relay.pushes.count == 2, let update = relay.pushes.last else { return t.fail("no update") }
            t.expectEqual(update.kind, .alert)
            t.expectEqual(update.collapseId, collapse, "the same item, the same alert: replaced in place")
            t.expectEqual(open(update, accepted)?.title, "Broken · shop")
            t.expectEqual(open(update, accepted)?.quiet, true, "a change does not ring again")

            service.pushes.registro([], fresh: [], at: F.t0 + 360, macHere: false)
            _ = service.pushes.drain()
            guard relay.pushes.count == 3, let withdraw = relay.pushes.last else { return t.fail("no withdraw") }
            t.expectEqual(withdraw.kind, .withdraw)
            t.expectEqual(withdraw.collapseId, collapse, "it names the alert it takes away")
            t.expectEqual(withdraw.priority, 5)
            t.expectEqual(open(withdraw, accepted)?.event, .counts, "an old app reads it as counts")
            t.expectEqual(service.pushes.registroShown, [:], "nothing held any more")

            service.pushes.registro([], fresh: [], at: F.t0 + 480, macHere: false)
            _ = service.pushes.drain()
            t.expectEqual(relay.pushes.count, 3, "withdrawn once")
            t.expectEqual(service.pushes.sent.map(\.outcome), [.ok, .ok, .ok])
        },

        TestCase("At the Mac no Registro alert rings, not even later; a withdraw still goes, and only for what was shown") { t in
            let paths = F.home("push-registro-mac")
            defer { F.remove(paths) }
            let relay = FakeRelay()
            let service = live(paths, relay)
            guard case .success = service.register(registration(), by: device, at: F.t0) else { return t.fail("refused") }
            let atDesk = RegistroPushLine(id: "q-desk", title: "Needs you · shop", body: "Ship it?")
            service.pushes.registro([atDesk], fresh: [atDesk.id], at: F.t0, macHere: true)
            let edited = RegistroPushLine(id: atDesk.id, title: "Needs you · shop", body: "Ship it today?")
            service.pushes.registro([edited], fresh: [], at: F.t0 + 120, macHere: false)
            _ = service.pushes.drain()
            t.expectEqual(relay.pushes.count, 0, "born at the Mac: the phone never rings for it")

            let away = RegistroPushLine(id: "p-away", title: "Broken · blog", body: "The feed is down")
            service.pushes.registro([edited, away], fresh: [away.id], at: F.t0 + 240, macHere: false)
            _ = service.pushes.drain()
            t.expectEqual(relay.pushes.map(\.kind), [.alert], "born while away: rung")
            service.pushes.registro([], fresh: [], at: F.t0 + 360, macHere: true)
            _ = service.pushes.drain()
            t.expectEqual(relay.pushes.map(\.kind), [.alert, .withdraw], "at the Mac again: what is no longer true is taken away")
            t.expectEqual(relay.pushes.last?.collapseId, relay.pushes.first?.collapseId)
        },

        TestCase("A phone in use hears of no Registro item, and two machines name one item differently") { t in
            let paths = F.home("push-registro-used")
            defer { F.remove(paths) }
            let relay = FakeRelay()
            let service = live(paths, relay)
            guard case .success = service.register(registration(), by: device, at: F.t0) else { return t.fail("refused") }
            service.pushes.used(by: device.device, session: nil, at: F.t0)
            let q = RegistroPushLine(id: "q1", title: "Needs you · shop", body: "Ship it?")
            service.pushes.registro([q], fresh: [q.id], at: F.t0 + 1, macHere: false)
            _ = service.pushes.drain()
            t.expectEqual(relay.pushes.count, 0, "in front of the person already")
            let other = Curve25519.KeyAgreement.PrivateKey()
            let mine = PushCollapse.id(item: "q1", secret: Data(repeating: 1, count: 32))
            t.expect(PushCollapse.id(item: "q1", secret: Data(SHA256.hash(data: other.rawRepresentation))) != mine,
                     "the secret is the machine's")
        },

        TestCase("Against relay 1.0.0 the Registro rings as before, with nothing it would refuse; at 1.1.0 it switches on by itself") { t in
            let paths = F.home("push-registro-old")
            defer { F.remove(paths) }
            let relay = FakeRelay()
            relay.version = "1.0.0"
            let service = live(paths, relay)
            guard case .success = service.register(registration(), by: device, at: F.t0) else { return t.fail("refused") }
            let q = RegistroPushLine(id: "q1", title: "Needs you · shop", body: "Ship it?")
            service.pushes.registro([q], fresh: [q.id], at: F.t0, macHere: false)
            _ = service.pushes.drain()
            t.expectEqual(relay.pushes.map(\.kind), [.alert], "the new item rings, once")
            t.expectNil(relay.pushes.first?.collapseId, "no collapse id for a relay that does not know it")
            let edited = RegistroPushLine(id: q.id, title: "Needs you · shop · ×2", body: "Ship it?")
            service.pushes.registro([edited], fresh: [], at: F.t0 + 120, macHere: false)
            service.pushes.registro([], fresh: [], at: F.t0 + 240, macHere: false)
            _ = service.pushes.drain()
            t.expectEqual(relay.pushes.count, 1, "no update and no withdraw")
            t.expect(service.pushes.relayHealth?.outcome != "refused", "never «the relay refused»")
            t.expectEqual(service.pushes.registroShown, [:])
            t.expectEqual(relay.healthChecks, 1, "its version asked once, then believed for the hour")

            relay.version = "1.1.0"
            let p = RegistroPushLine(id: "p1", title: "Broken · blog", body: "The feed is down")
            service.pushes.registro([p], fresh: [p.id], at: F.t0 + 600, macHere: false)
            _ = service.pushes.drain()
            t.expectNil(relay.pushes.last?.collapseId, "within the hour: still the old path")
            let r = RegistroPushLine(id: "r1", title: "Needs you · shop", body: "Pause it?")
            service.pushes.registro([p, r], fresh: [r.id], at: F.t0 + 3700, macHere: false)
            _ = service.pushes.drain()
            t.expectEqual(relay.healthChecks, 2, "asked again after the hour")
            t.expectNotNil(relay.pushes.last?.collapseId, "1.1.0: one alert per item")
            service.pushes.registro([p], fresh: [], at: F.t0 + 3820, macHere: false)
            _ = service.pushes.drain()
            t.expectEqual(relay.pushes.last?.kind, .withdraw, "and withdrawn when it leaves")
            t.expectEqual(relay.pushes.last?.collapseId, relay.pushes[relay.pushes.count - 2].collapseId)
        },

        TestCase("A relay that names no version, or does not answer, is the one before; a withdraw it refuses is not the phone's news") { t in
            let paths = F.home("push-registro-noversion")
            defer { F.remove(paths) }
            let relay = FakeRelay()
            relay.version = nil
            let service = live(paths, relay)
            guard case .success = service.register(registration(), by: device, at: F.t0) else { return t.fail("refused") }
            let q = RegistroPushLine(id: "q1", title: "Needs you · shop", body: "Ship it?")
            service.pushes.registro([q], fresh: [q.id], at: F.t0, macHere: false)
            _ = service.pushes.drain()
            t.expectNil(relay.pushes.last?.collapseId, "no version said: none assumed")

            relay.version = "1.1.0"
            let r = RegistroPushLine(id: "r1", title: "Needs you · shop", body: "Pause it?")
            service.pushes.registro([r], fresh: [r.id], at: F.t0 + 3700, macHere: false)
            _ = service.pushes.drain()
            t.expectNotNil(relay.pushes.last?.collapseId)
            // Rolled back within the hour: the withdraw is refused.
            relay.answers[.withdraw] = RelayHTTPResponse(status: 400, body: Data(#"{"outcome":"refused","reason":"kind is not alert, background or liveactivity"}"#.utf8))
            relay.version = "1.0.0"
            service.pushes.registro([], fresh: [], at: F.t0 + 3820, macHere: false)
            _ = service.pushes.drain()
            t.expectEqual(relay.pushes.last?.kind, .withdraw)
            t.expect(service.pushes.relayHealth?.outcome != "refused", "the strip does not say the relay refused")
            let checks = relay.healthChecks
            let s = RegistroPushLine(id: "s1", title: "Needs you · shop", body: "Again?")
            service.pushes.registro([s], fresh: [s.id], at: F.t0 + 3940, macHere: false)
            _ = service.pushes.drain()
            t.expectEqual(relay.healthChecks, checks + 1, "the version asked again at once")
            t.expectNil(relay.pushes.last?.collapseId, "and the old path taken")
        },
    ])
}
