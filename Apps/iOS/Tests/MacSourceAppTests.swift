import XCTest
import LampBoardCore
import LampBoardNodeLink
@testable import LampBoardMobile

private func ok(_ output: String, _ code: Int = 0) -> NodeCommandResult { NodeCommandResult(output: output, exitCode: code) }

/// The Mac as a source on the phone (W5): pairing from its QR code or from
/// Bonjour and a typed code, its rows beside the nodes' without doubles, read
/// both ways, and what the Mac's settings allow.
@MainActor
final class MacSourceAppTests: XCTestCase {

    // A real public key line, so the host key parses as one.
    static let hostKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl"
    static let invitation = MacPairingInvitation(name: "Example Mac", hostKey: hostKey,
                                                 addresses: ["192.168.1.20", "198.51.100.20"], port: 52_022,
                                                 code: "abcdefghjkmn")
    let sid = "33333333-0000-4000-8000-000000000001"

    // MARK: - The nodes the Mac carried the phone to (§2.4)

    func testTheNodesTheMacCarriedThisPhoneToBecomeMachinesPinnedToTheMacsKeys() {
        let ecdsa = ReadKey.generate().publicKey
        let already = ReadKey.generate().publicKey
        let reply = MacPairingReply(ok: true, device: "dev-1", mac: "Example Mac", nodes: [
            MacPairedNode(name: "example-node", address: "192.0.2.30", port: 22, user: "dev",
                          hostKeys: ["ssh-rsa AAAAnotakey", ecdsa, Self.hostKey], device: "lampd-ab12"),
            MacPairedNode(name: "no-key", address: "192.0.2.31", port: 22, user: "dev", hostKeys: ["ssh-rsa AAAAnotakey"], device: nil),
            MacPairedNode(name: "tailscale-only", address: "100." + "64.0.9", port: 22, user: "dev", hostKeys: [ecdsa], device: nil),
            MacPairedNode(name: "known-by-key", address: "192.0.2.32", port: 22, user: "dev", hostKeys: [already], device: nil),
            MacPairedNode(name: "Example Build", address: "192.0.2.33", port: 22, user: "dev", hostKeys: [ecdsa], device: nil),
        ])
        var byKey = Machine(name: "lab", host: "198.51.100.32", user: "dev")
        byKey.hostKey = already
        let byName = Machine(name: "example build", host: "198.51.100.33", user: "dev")
        let nodes = MacPairingPlan.nodes(reply, existing: [byKey, byName])
        XCTAssertEqual(nodes.map(\.name), ["example-node"], "a key to pin, OpenSSH, and not one this phone has")
        XCTAssertEqual(nodes.first?.hostKey, Self.hostKey, "Ed25519 first: the key the Mac's known_hosts holds")
        XCTAssertEqual(nodes.first?.endpoint, NodeEndpoint(host: "192.0.2.30", port: 22, user: "dev"))
        XCTAssertEqual(nodes.first?.device, "lampd-ab12", "what Forget names on the node")
        XCTAssertFalse(nodes.first?.isMac ?? true, "a node, not a Mac")
        XCTAssertEqual(MacPairingPlan.nodes(MacPairingReply(ok: false, error: "no"), existing: []), [])
    }

    // MARK: - The QR code

    func testAScannedCodeIsReadIntoAnInvitation() {
        guard case .success(let read) = MacPairingPlan.invitation(from: Self.invitation.url) else {
            return XCTFail("a code the Mac makes is read")
        }
        XCTAssertEqual(read, Self.invitation)
        XCTAssertEqual(MacPairingPlan.invitation(from: "https://example.com/pair"), .failure(.notACode))
        XCTAssertEqual(MacPairingPlan.invitation(from: "lampboard://pair?name=x&key=bad&port=1&code=abcdefghjkmn"),
                       .failure(.unreadable), "a key that is not one is refused before a byte is sent")
    }

    func testAFoundMacWithATypedCodeIsPinnedToTheKeyBonjourAnnounced() throws {
        let presented = try NodeHostKey(openSSH: Self.hostKey)
        let short = String(presented.fingerprint.dropFirst("SHA256:".count).prefix(8))
        let mac = FoundMac(name: "Example Mac", fingerprint: short, protocolVersion: 1, host: "192.168.1.20", port: 52_022)
        guard case .success(let invitation) = MacPairingPlan.invitation(found: mac, code: "abcd-efgh-jkmn", presented: presented) else {
            return XCTFail("the key Bonjour announced, the code typed with a dash")
        }
        XCTAssertEqual(invitation.hostKey, presented.openSSH)
        XCTAssertEqual(invitation.addresses, ["192.168.1.20"])
        XCTAssertEqual(invitation.code, "abcdefghjkmn")

        let stranger = FoundMac(name: "Example Mac", fingerprint: "AAAAAAAA", protocolVersion: 1, host: "192.168.1.20", port: 52_022)
        XCTAssertEqual(MacPairingPlan.invitation(found: stranger, code: "abcdefghjkmn", presented: presented),
                       .failure(.hostKeyMismatch), "another key at that address: nothing is sent")
        XCTAssertEqual(MacPairingPlan.invitation(found: mac, code: "abc", presented: presented), .failure(.codeMistyped))
        var unresolved = mac
        unresolved.host = nil
        XCTAssertEqual(MacPairingPlan.invitation(found: unresolved, code: "abcdefghjkmn", presented: presented), .failure(.notResolved))
    }

    func testTheMacsYesIsAMachineOfItsOwnKind() throws {
        let reply = MacPairingReply(ok: true, device: "iphone-abc123", mac: "Example Mac")
        guard case .success(let machine) = MacPairingPlan.machine(Self.invitation, reply: reply, answeredAt: "198.51.100.20", existing: []) else {
            return XCTFail("paired")
        }
        XCTAssertTrue(machine.isMac)
        XCTAssertEqual(machine.user, MacBridge.user)
        XCTAssertEqual(machine.port, 52_022)
        XCTAssertEqual(machine.host, "198.51.100.20", "the address that answered first")
        XCTAssertEqual(machine.extraHosts, ["192.168.1.20"])
        XCTAssertEqual(machine.device, "iphone-abc123")
        XCTAssertEqual(machine.endpoints.map(\.host), ["198.51.100.20", "192.168.1.20"])
        XCTAssertTrue(machine.endpoints.allSatisfy { $0.port == 52_022 && $0.user == MacBridge.user })

        guard case .success(let again) = MacPairingPlan.machine(Self.invitation, reply: reply, answeredAt: "192.168.1.20",
                                                                existing: [machine]) else { return XCTFail("paired again") }
        XCTAssertEqual(again.id, machine.id, "the same Mac paired again replaces itself")
        XCTAssertEqual(MacPairingPlan.machine(Self.invitation, reply: MacPairingReply(ok: false, error: "the person said no"),
                                              answeredAt: "x", existing: []),
                       .failure(.refusedByMac("the person said no")))
    }

    func testAMacSavedBeforeKindsReadsAsANode() throws {
        let old = #"{"id":"9C2F1F7A-1111-4222-8333-444455556666","name":"build","host":"192.168.1.30","port":22,"user":"dev"}"#
        let machine = try JSONDecoder().decode(Machine.self, from: Data(old.utf8))
        XCTAssertFalse(machine.isMac)
        XCTAssertEqual(machine.endpoints.count, 1)
    }

    // MARK: - Bonjour

    func testBonjourTXTIsReadStrictly() {
        XCTAssertEqual(MacBonjourTXT.parse(["v": "1", "fp": "Ab3+/x9Z"]).fingerprint, "Ab3+/x9Z")
        XCTAssertEqual(MacBonjourTXT.parse(["v": "1", "fp": "Ab3+/x9Z"]).version, 1)
        XCTAssertNil(MacBonjourTXT.parse(["fp": "short"]).fingerprint, "not eight characters")
        XCTAssertNil(MacBonjourTXT.parse(["fp": "abc def!"]).fingerprint, "not a fingerprint's alphabet")
        var raw = Data([3]) + Data("v=1".utf8)
        raw += Data([11]) + Data("fp=Ab3+/x9Z".utf8)
        XCTAssertEqual(MacBonjourTXT.entries(raw), ["v": "1", "fp": "Ab3+/x9Z"])
        XCTAssertEqual(MacBonjourTXT.entries(Data([40, 1, 2])), [:], "a length past the end reads nothing")
    }

    func testAnAddressFoundNowComesAfterTheLastGoodOne() {
        let lan = NodeEndpoint(host: "192.168.1.20", port: 52_022, user: "lampboard")
        let tail = NodeEndpoint(host: "198.51.100.20", port: 52_022, user: "lampboard")
        let found = NodeEndpoint(host: "192.168.1.77", port: 52_022, user: "lampboard")
        XCTAssertEqual(MachineRoute.withFound([lan, tail], found: [found], lastGood: nil), [found, lan, tail])
        XCTAssertEqual(MachineRoute.withFound([tail, lan], found: [found], lastGood: tail), [tail, found, lan])
        XCTAssertEqual(MachineRoute.withFound([lan], found: [lan], lastGood: nil), [lan], "never twice")
    }

    func testLocalNetworkRefusedIsSaidNeverSilent() {
        XCTAssertEqual(SourceHealth.localNetworkIssue(denied: true, macPaired: true, nothingPaired: false)?.kind, .localNetwork)
        XCTAssertNotNil(SourceHealth.localNetworkIssue(denied: true, macPaired: false, nothingPaired: true), "the welcome looks for a Mac")
        XCTAssertNil(SourceHealth.localNetworkIssue(denied: true, macPaired: false, nothingPaired: false), "only nodes: Bonjour is not needed")
        XCTAssertNil(SourceHealth.localNetworkIssue(denied: false, macPaired: true, nothingPaired: false))
    }

    // MARK: - One session, one row

    func v1Row(_ id: String, source: V1SourceIdentity, status: String = "working", readAt: Date? = nil,
               path: String = "/home/dev/api") -> V1Row {
        let snapshot = SessionSnapshot(id: id, status: status, workspace: "api", path: path, updatedAt: t0,
                                       statusSince: t0, entrypoint: "cli", origin: "terminal", unreadAnswers: 2)
        return V1Row(session: snapshot, source: source, extras: V1RowExtras(readAt: readAt, terminal: "tmux:api"))
    }

    func testARowTheMacRelaysSaysForWhichMachine() {
        let mac = V1SourceIdentity(kind: .mac, name: "Example Mac")
        let node = V1SourceIdentity(kind: .node, name: "example-node")
        XCTAssertEqual(LightSession(row: v1Row(sid, source: node), sourceId: "m", servedBy: mac).relayedFrom, "example-node")
        XCTAssertNil(LightSession(row: v1Row(sid, source: mac), sourceId: "m", servedBy: mac).relayedFrom, "the Mac's own")
        XCTAssertNil(LightSession(row: v1Row(sid, source: node), sourceId: "n", servedBy: node).relayedFrom, "lampd's own rows")
        let relayed = LightSession(row: v1Row(sid, source: node), sourceId: "m", servedBy: mac)
        let own = LightSession(row: v1Row("33333333-0000-4000-8000-000000000002", source: mac), sourceId: "m", servedBy: mac)
        XCTAssertNotEqual(relayed.projectKey, own.projectKey, "the same folder on the node and on the Mac: two rows")
        XCTAssertTrue(relayed.projectKey.hasPrefix("m:"), "still the Mac's: its actions go there")
    }

    func testTheNodesOwnRowWinsOverTheMacsCopy() {
        var direct = session(sid, .awaiting, project: "/home/dev/api", source: "node-1")
        direct.relayedFrom = nil
        var copy = session(sid, .working, project: "/home/dev/api", source: "mac-1")
        copy.relayedFrom = "pop-os"
        var otherNode = session("33333333-0000-4000-8000-000000000009", .working, project: "/srv/x", source: "mac-1")
        otherNode.relayedFrom = "example-vm"
        var namedNode = session("33333333-0000-4000-8000-000000000010", .ready, project: "/srv/y", source: "mac-1")
        namedNode.relayedFrom = "Bestia"
        let macOwn = session("33333333-0000-4000-8000-000000000011", .working, project: "/Users/dev/z", source: "mac-1")
        let names = RelayedRows.names(machineName: "Bestia", sourceName: "Bestia", host: "192.168.1.30")
        let visible = RelayedRows.visible([direct, copy, otherNode, namedNode, macOwn], directNodeSources: ["node-1"],
                                          directNodeNames: names)
        XCTAssertEqual(visible.map(\.sourceId), ["node-1", "mac-1", "mac-1"])
        XCTAssertEqual(visible.filter { $0.id == sid }.count, 1, "the session once, from the node")
        XCTAssertTrue(visible.contains(otherNode), "a node the phone does not read keeps the Mac's copy")
        XCTAssertFalse(visible.contains(namedNode), "a node read directly, by name: the Mac's copy goes even after its session ended there")
        XCTAssertTrue(visible.contains(macOwn))
    }

    // MARK: - Read both ways

    func testAGreenReadElsewhereComesBackRead() {
        let mac = V1SourceIdentity(kind: .mac, name: "Example Mac")
        let unread = LightSession(row: v1Row(sid, source: mac, status: "ready"), sourceId: "m", servedBy: mac)
        XCTAssertEqual(unread.status, .ready)
        XCTAssertEqual(unread.unreadAnswers, 2)
        let read = LightSession(row: v1Row(sid, source: mac, status: "ready", readAt: t0.addingTimeInterval(5)), sourceId: "m", servedBy: mac)
        XCTAssertEqual(read.status, .idle, "read in the panel after the answer came: not green here")
        XCTAssertEqual(read.unreadAnswers, 0)
        let before = LightSession(row: v1Row(sid, source: mac, status: "ready", readAt: t0.addingTimeInterval(-5)), sourceId: "m", servedBy: mac)
        XCTAssertEqual(before.status, .ready, "read before this answer: the new one is still to read")
    }

    func testMarkingSeenGoesToTheRowsSourceAsItsCommand() {
        let commands = MachineSource.commands(.markSeen([sid]), rows: [], sourceId: "m")
        XCTAssertEqual(commands, [V1Command(action: .markSeen, session: sid)])
        let mac = V1SourceIdentity(kind: .mac, name: "Example Mac")
        let node = V1SourceIdentity(kind: .node, name: "example-node")
        let relayed = v1Row(sid, source: node)
        let key = LightSession(row: relayed, sourceId: "m", servedBy: mac).projectKey
        XCTAssertEqual(MachineSource.commands(.mute(projectKey: key, muted: true), rows: [relayed], sourceId: "m", servedBy: mac),
                       [V1Command(action: .mute, session: sid, on: true)], "a relayed row's choice reaches the Mac by its own key")
    }

    // MARK: - Terminals on a Mac

    func testAMacsRowsOpenWhereTheyCan() {
        var own = session(sid, .awaiting, source: "m")
        own.terminalTarget = "api"
        var relayed = own
        relayed.relayedFrom = "example-vm"
        XCTAssertEqual(MachineSource.macTerminalAvailability(for: own, machine: .available, switchOff: false), .available)
        XCTAssertEqual(MachineSource.macTerminalAvailability(for: own, machine: .available, switchOff: true), .offOnThisMac,
                       "the switch off is said, not failed (Q17)")
        XCTAssertEqual(MachineSource.macTerminalAvailability(for: relayed, machine: .available, switchOff: false), .elsewhere)
        XCTAssertEqual(MachineSource.macTerminalAvailability(for: own, machine: .unavailable, switchOff: false), .unavailable)
        XCTAssertNotNil(TerminalAvailability.elsewhere.explanation)
    }

    // MARK: - What the Mac's settings allow

    func testBypassFromTheStartOnlyWhereTheMacSaysSo() async {
        let link = FakeActionLink { _ in ok("api\n") }
        var settings: MacNodeSettings?
        let actions = MachineActions(machineName: "build", link: link, settings: { settings })
        let start = NewSession.Start.new(sessionId: sid, permissions: .bypass)
        _ = try? await actions.start(folder: "/home/dev/work/api", name: nil, start: start)
        XCTAssertEqual(link.commands.count, 0, "unwritten: off, as before W5")
        settings = MacNodeSettings(permissionMode: "allowBypass")
        _ = try? await actions.start(folder: "/home/dev/work/api", name: nil, start: start)
        XCTAssertEqual(link.commands.count, 0, "the Mac's own mode is not Bypass")
        settings = MacNodeSettings(permissionMode: "bypass")
        let name = try? await actions.start(folder: "/home/dev/work/api", name: nil, start: start)
        XCTAssertEqual(name, "api")
        XCTAssertEqual(link.commands.count, 1, "the Mac wrote Bypass: asked")
    }

    func testSendMessagesOffOnTheMacStopsMessagesBeforeTheMachine() async {
        let link = FakeActionLink { _ in ok(#"{"ok": true}"#) }
        var settings: MacNodeSettings? = MacNodeSettings(sendMessages: false)
        let actions = MachineActions(machineName: "build", link: link, settings: { settings })
        var target = session(sid, .idle, project: "/home/dev/work/api", source: "machine-x")
        target.terminalTarget = "api"
        do {
            try await actions.message("Example", to: target)
            XCTFail("refused")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Send messages"))
        }
        XCTAssertEqual(link.commands.count, 0)
        XCTAssertFalse(actions.sendsMessages)
        settings = nil
        XCTAssertTrue(actions.sendsMessages, "a source that says nothing keeps W3's way")
        let menu = RowMenu.of(row([target]), muted: false, calm: false, focused: false, canMoveUp: false, canMoveDown: false,
                              acting: RowMenu.Acting(canDismiss: false, sendsMessages: false))
        XCTAssertFalse(menu.more.contains(.message))
        XCTAssertFalse(menu.more.contains(.mention))
    }

    func testAnActionOnAMacGoesByNameAndASwitchOffIsSaid() async {
        let link = FakeActionLink { _ in ok("[]") }
        let actions = MachineActions(machineName: "Example Mac", link: link, isMac: true)
        _ = try? await actions.run(.gitStatus(root: "/Users/dev/api"))
        XCTAssertEqual(link.commands.first, MacRequest.action(.gitStatus(root: "/Users/dev/api")).line,
                       "a name and its arguments, never a command of the phone's")
        let refusing = FakeActionLink { _ in throw NodeLinkError.refused("the machine refused the command") }
        let off = MachineActions(machineName: "Example Mac", link: refusing, isMac: true)
        var told = false
        off.onMacOff = { told = true }
        do {
            _ = try await off.run(.look)
            XCTFail("refused")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("iPhone & iPad are off"), error.localizedDescription)
        }
        XCTAssertTrue(told, "the Mac's rows say it from now on")
        do {
            _ = try await actions.projects()
            XCTFail("a Mac keeps no lampd projects")
        } catch {}
    }
}
