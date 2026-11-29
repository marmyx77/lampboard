#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import LampBoardCore
import Foundation
import TestKit

/// The envelope a notification travels in through the relay, and what the
/// phone does with one that is late, repeated or not its own (§2.8).
enum PushEnvelopeSuite {

    private static let t0 = Date(timeIntervalSince1970: 1_760_000_000)
    private static let phone = Curve25519.KeyAgreement.PrivateKey()
    private static let mac = Curve25519.KeyAgreement.PrivateKey()

    private static func content(seq: Int = 1, at: Date = t0, journal: String = "journal-a") -> PushContent {
        PushContent(source: "Example Mac", journal: journal, seq: seq, at: at, title: "project-alpha",
                    body: "A session is asking to run a command", session: "00000000-0000-4000-8000-000000000001")
    }

    private static func keys() -> (mac: SymmetricKey, phone: SymmetricKey)? {
        guard let a = try? PushEnvelope.key(mine: mac, theirs: phone.publicKey, source: "mac-1", device: "phone-1"),
              let b = try? PushEnvelope.key(mine: phone, theirs: mac.publicKey, source: "mac-1", device: "phone-1")
        else { return nil }
        return (a, b)
    }

    private static let capability = RelayCapability(cap: "Y2Fw", token: String(repeating: "ab", count: 32), environment: .sandbox)

    static let suite = TestSuite("Push envelopes", [

        TestCase("The source seals, the phone opens: the same key on both sides") { t in
            guard let pair = keys(), case let (sending, receiving) = (pair.mac, pair.phone),
                  let sealed = try? PushEnvelope.seal(content(), with: sending) else { t.expect(false, "no key"); return }
            t.expectEqual(PushEnvelope.open(sealed, with: receiving), content(), "what was sealed")
        },

        TestCase("What a push with no session is about: as it says; from an older source, by the Registro's own titles only") { t in
            func push(_ title: String, _ about: PushAbout? = nil, session: String? = nil, event: PushEvent = .summary) -> PushContent {
                PushContent(source: "m", journal: "j", seq: 1, at: t0, title: title, body: "", session: session, event: event, about: about)
            }
            t.expectEqual(push("studio").subject, .sessions, "a Mac going to sleep, what a push with no session is about")
            t.expectEqual(push("LampBoard").subject, .sessions, "what waited while the person was in one session")
            t.expectEqual(push("Needs you · shop").subject, .inbox)
            t.expectEqual(push("Broken · shop · ×2").subject, .inbox)
            t.expectEqual(push("studio", .inbox).subject, .inbox, "what it says wins")
            t.expectNil(push("shop", event: .waiting).subject)
            // An older reader ignores the field; a newer word is not a refusal.
            let encoder = JSONEncoder()
            guard let data = try? encoder.encode(push("x", .inbox)) else { return t.fail("not encoded") }
            t.expectEqual((try? JSONDecoder().decode(PushContent.self, from: data))?.about, .inbox)
            let odd = String(decoding: data, as: UTF8.self).replacingOccurrences(of: #""about":"inbox""#, with: #""about":"tomorrow""#)
            t.expectEqual((try? JSONDecoder().decode(PushContent.self, from: Data(odd.utf8)))?.about, .sessions)
        },

        TestCase("An envelope for another pair does not open") { t in
            guard let sending = keys()?.mac,
                  let sealed = try? PushEnvelope.seal(content(), with: sending),
                  let other = try? PushEnvelope.key(mine: phone, theirs: mac.publicKey, source: "mac-2", device: "phone-1")
            else { t.expect(false, "no key"); return }
            t.expectNil(PushEnvelope.open(sealed, with: other), "the key is bound to the source and the device")
        },

        TestCase("A damaged or forged envelope does not open") { t in
            guard let pair = keys(), case let (sending, receiving) = (pair.mac, pair.phone),
                  let sealed = try? PushEnvelope.seal(content(), with: sending),
                  var bytes = Data(base64Encoded: sealed) else { t.expect(false, "no envelope"); return }
            bytes[bytes.count / 2] ^= 0x01
            t.expectNil(PushEnvelope.open(bytes.base64EncodedString(), with: receiving), "one bit")
            t.expectNil(PushEnvelope.open("not base64", with: receiving), "garbage")
        },

        TestCase("The phone shows an envelope once, and never a late one") { t in
            var guardian = PushReplayGuard(maxAge: 600)
            t.expectEqual(guardian.admit(content(seq: 4), from: "mac-1", at: t0), .fresh, "the first")
            t.expectEqual(guardian.admit(content(seq: 4), from: "mac-1", at: t0), .replayed, "the same again")
            t.expectEqual(guardian.admit(content(seq: 3), from: "mac-1", at: t0), .replayed, "an older one")
            t.expectEqual(guardian.admit(content(seq: 5, at: t0.addingTimeInterval(-601)), from: "mac-1", at: t0), .stale, "eleven minutes late")
            t.expectEqual(guardian.admit(content(seq: 6, at: t0.addingTimeInterval(120)), from: "mac-1", at: t0), .stale, "from the future")
            t.expectEqual(guardian.admit(content(seq: 5), from: "mac-1", at: t0), .fresh, "the late one's number is still free")
        },

        TestCase("A source that starts its numbers again rings again, and its old numbers do not") { t in
            // A source restarted with nothing kept starts a new journal at 1. Keyed
            // on the number alone, every notification after the restart would be a
            // "replay" until the count passed the old one: silence, which this
            // project never takes for calm.
            var guardian = PushReplayGuard(maxAge: 600)
            t.expectEqual(guardian.admit(content(seq: 40, at: t0), from: "mac-1", at: t0), .fresh, "before the restart")
            let after = t0.addingTimeInterval(30)
            t.expectEqual(guardian.admit(content(seq: 1, at: after, journal: "journal-b"), from: "mac-1", at: after), .fresh,
                          "the new journal's first")
            t.expectEqual(guardian.admit(content(seq: 41, at: t0.addingTimeInterval(10), journal: "journal-a"), from: "mac-1", at: after),
                          .replayed, "an old journal's envelope, held back and sent after")
            t.expectEqual(guardian.admit(content(seq: 2, at: after, journal: "journal-b"), from: "mac-1", at: after), .fresh,
                          "the new journal goes on")
        },

        TestCase("One source's numbers cannot silence another's") { t in
            // The guard keys on the pair the envelope opened with, never on what
            // the content says of itself.
            var guardian = PushReplayGuard(maxAge: 600)
            t.expectEqual(guardian.admit(content(seq: 1_000_000), from: "node-1", at: t0), .fresh, "a node far ahead")
            t.expectEqual(guardian.admit(content(seq: 5), from: "mac-1", at: t0), .fresh, "the Mac's own count")
        },

        TestCase("The guard is kept between launches of the extension") { t in
            var guardian = PushReplayGuard(maxAge: 600)
            _ = guardian.admit(content(seq: 7), from: "mac-1", at: t0)
            guard let data = try? JSONEncoder().encode(guardian),
                  var again = try? JSONDecoder().decode(PushReplayGuard.self, from: data) else {
                t.expect(false, "it does not round-trip"); return
            }
            t.expectEqual(again.admit(content(seq: 7), from: "mac-1", at: t0), .replayed, "it remembers")
        },

        TestCase("The relay gets the envelope and nothing a person wrote") { t in
            guard let sending = keys()?.mac,
                  let sealed = try? PushEnvelope.seal(content(), with: sending),
                  let request = try? RelayPushRequest.make(capability: capability, kind: .alert, urgent: true, sealed: sealed, content: content()),
                  let wire = try? V1Codec.encoder().encode(request) else { t.expect(false, "no request"); return }
            let text = String(decoding: wire, as: UTF8.self)
            t.expect(!text.contains("project-alpha") && !text.contains("asking"), "no title or body in the request")
            t.expectEqual(request.priority, 10, "a permission rings now")
        },

        TestCase("A push that was never sealed is refused before it leaves") { t in
            // The relay must not be able to read: an envelope carrying the text in
            // clear is a seal that did not happen, and the source does not send it.
            let unsealed = ((try? V1Codec.encoder().encode(content())) ?? Data()).base64EncodedString()
            t.expectThrows(RelayPushRequest.Refusal.readable) {
                _ = try RelayPushRequest.make(capability: capability, kind: .alert, urgent: false, sealed: unsealed, content: content())
            }
        },

        TestCase("A push the relay would refuse is refused here") { t in
            let huge = Data(repeating: 9, count: 4000).base64EncodedString()
            t.expectThrows(RelayPushRequest.Refusal.tooLarge) {
                _ = try RelayPushRequest.make(capability: capability, kind: .alert, urgent: false, sealed: huge, content: content())
            }
            guard let sending = keys()?.mac, let sealed = try? PushEnvelope.seal(content(), with: sending) else { return }
            t.expectThrows(RelayPushRequest.Refusal.badPriority) {
                _ = try RelayPushRequest.make(capability: capability, kind: .background, urgent: true, sealed: sealed, content: content())
            }
        },

        TestCase("One Registro item, one collapse id: opaque, stable, the machine's own, never the item's id") { t in
            let secret = Data(repeating: 7, count: 32)
            let id = PushCollapse.id(item: "shop-1764000000-42", secret: secret)
            t.expectEqual(id.count, 33)
            t.expect(id.hasPrefix("r") && PushCollapse.isValid(id), "a header the relay takes: \(id)")
            t.expect(!id.contains("shop"), "the project's name stays home")
            t.expectEqual(PushCollapse.id(item: "shop-1764000000-42", secret: secret), id, "the same item, the same id")
            t.expect(PushCollapse.id(item: "shop-1764000000-43", secret: secret) != id, "another item, another id")
            t.expect(PushCollapse.id(item: "shop-1764000000-42", secret: Data(repeating: 8, count: 32)) != id,
                     "another machine, another id")
        },

        TestCase("An alert may name a collapse id, a withdraw must, and an old alert's JSON is unchanged") { t in
            guard let sending = keys()?.mac, let sealed = try? PushEnvelope.seal(content(), with: sending) else {
                return t.fail("no seal")
            }
            let collapse = PushCollapse.id(item: "q1", secret: Data(repeating: 1, count: 32))
            func wire(_ r: RelayPushRequest?) -> String { r.flatMap { try? V1Codec.encoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) } ?? "" }
            let old = try? RelayPushRequest.make(capability: capability, kind: .alert, urgent: false, sealed: sealed, content: content())
            t.expect(!wire(old).contains("collapseId"), "no key at all: a relay before 1.1.0 reads it as always")
            let replacing = try? RelayPushRequest.make(capability: capability, kind: .alert, urgent: false, sealed: sealed,
                                                       content: content(), collapseId: collapse)
            t.expect(wire(replacing).contains("\"collapseId\":\"\(collapse)\""), wire(replacing))
            let withdraw = try? RelayPushRequest.make(capability: capability, kind: .withdraw, urgent: false, sealed: sealed,
                                                      content: content(), collapseId: collapse)
            t.expectEqual(withdraw?.kind, .withdraw)
            t.expectEqual(withdraw?.priority, 5, "silent, as APNs wants a background push")
            t.expectThrows(RelayPushRequest.Refusal.badCollapseId) {
                _ = try RelayPushRequest.make(capability: capability, kind: .withdraw, urgent: false, sealed: sealed, content: content())
            }
            t.expectThrows(RelayPushRequest.Refusal.badPriority) {
                _ = try RelayPushRequest.make(capability: capability, kind: .withdraw, urgent: true, sealed: sealed, content: content(),
                                              collapseId: collapse)
            }
            for bad in ["", String(repeating: "a", count: 65), "has space", "new\nline", "path/to", "città"] {
                t.expectThrows(RelayPushRequest.Refusal.badCollapseId, "refused: \(bad.debugDescription)") {
                    _ = try RelayPushRequest.make(capability: capability, kind: .alert, urgent: false, sealed: sealed, content: content(),
                                                  collapseId: bad)
                }
            }
            t.expectThrows(RelayPushRequest.Refusal.badCollapseId, "counts replace nothing") {
                _ = try RelayPushRequest.make(capability: capability, kind: .background, urgent: false, sealed: sealed, content: content(),
                                              collapseId: collapse)
            }
            t.expect(PushCollapse.isValid(String(repeating: "a", count: 64)) && PushCollapse.isValid("a.b_c:d-e"), "the edges are taken")
        },

        TestCase("The relay's version, as its /health says it, decides the per-item path") { t in
            t.expect(RelayVersion("1.0.0")! < RelayVersion.collapse, "1.0.0 takes no collapse id")
            t.expect(!(RelayVersion("1.1.0")! < RelayVersion.collapse) && !(RelayVersion("1.10")! < RelayVersion.collapse), "1.1.0 and later do")
            t.expect(RelayVersion("1.0.9")! < RelayVersion("1.1")!, "compared as numbers")
            t.expect(RelayVersion("2")! > RelayVersion("1.9.9")!, "a major is more")
            for bad in ["", "1.x", "1..0", "-1.0.0", "1.0.0.0", "v1.1.0"] { t.expectNil(RelayVersion(bad), bad) }
        },

        TestCase("The app reads a withdraw only with its envelope and a collapse id the relay would take") { t in
            let id = PushCollapse.id(item: "q1", secret: Data(repeating: 1, count: 32))
            t.expectEqual(RelayWithdrawal(userInfo: ["lb": ["w": id, "e": "c2VhbGVk"]])?.collapseId, id)
            t.expectNil(RelayWithdrawal(userInfo: ["lb": ["w": id]]), "no envelope: nobody vouches for it")
            t.expectNil(RelayWithdrawal(userInfo: ["lb": ["w": "a b", "e": "c2VhbGVk"]]))
            t.expectNil(RelayWithdrawal(userInfo: ["lb": ["e": "c2VhbGVk"]]), "a background push is not a withdraw")
            t.expectNil(RelayWithdrawal(userInfo: ["aps": ["content-available": 1]]))
        },
    ])
}
