import XCTest
import LampBoardCore
import LampBoardNodeLink
@testable import LampBoardMobile

/// W3b: the lights through the read key and `lampd`, the action key only as a
/// fallback that says so, two addresses, and the line of gesture 17.
@MainActor
final class ReadPathTests: XCTestCase {

    /// Made-up addresses: the tailnet one is assembled from pieces, so that the
    /// repository's guard against real mesh addresses keeps reading every file.
    private static let tailnetHost = "100." + "101.5.7"
    private let lan = NodeEndpoint(host: "192.168.1.20", port: 22, user: "dev")
    private let tailnet = NodeEndpoint(host: ReadPathTests.tailnetHost, port: 2222, user: "dev")
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: - Addresses

    func testAnAddressSaysWhichNetworkItIsOn() {
        XCTAssertEqual(MachineAddressing.kind(of: Self.tailnetHost), .tailnet)
        XCTAssertEqual(MachineAddressing.kind(of: "100." + "127.255.1"), .tailnet, "the top of the tailnet range")
        XCTAssertEqual(MachineAddressing.kind(of: "100.128.0.1"), .other, "outside the tailnet range")
        XCTAssertEqual(MachineAddressing.kind(of: "build.tail1234.ts.net"), .tailnet)
        XCTAssertEqual(MachineAddressing.kind(of: "fd7a:115c:a1e0::7"), .tailnet)
        XCTAssertEqual(MachineAddressing.kind(of: "192.168.1.20"), .lan)
        XCTAssertEqual(MachineAddressing.kind(of: "10.0.0.2"), .lan)
        XCTAssertEqual(MachineAddressing.kind(of: "172.20.1.1"), .lan)
        XCTAssertEqual(MachineAddressing.kind(of: "build.local"), .lan)
        XCTAssertEqual(MachineAddressing.kind(of: "build.example.com"), .other)
        XCTAssertEqual(MachineAddressing.kind(of: "192.168.1"), .other, "not an address")
    }

    func testPort22OnTheTailnetIsTailscaleSSH() {
        XCTAssertTrue(MachineAddressing.isTailscaleSSH(host: Self.tailnetHost, port: 22))
        XCTAssertFalse(MachineAddressing.isTailscaleSSH(host: Self.tailnetHost, port: 2222), "OpenSSH's own")
        XCTAssertFalse(MachineAddressing.isTailscaleSSH(host: "192.168.1.20", port: 22), "OpenSSH at home")
    }

    /// At home the LAN first; away from it, the tailnet first. Both are tried.
    func testAtHomeTheLanComesFirstAndAwayTheTailnet() throws {
        let home = try XCTUnwrap(IPv4Network("192.168.1.0/24"))
        let cellular = try XCTUnwrap(IPv4Network("10.44.0.0/16"))
        XCTAssertEqual(MachineAddressing.order([tailnet, lan], phone: [home], lastGood: nil), [lan, tailnet])
        XCTAssertEqual(MachineAddressing.order([lan, tailnet], phone: [cellular], lastGood: nil), [tailnet, lan])
        XCTAssertEqual(MachineAddressing.order([lan, tailnet], phone: [], lastGood: lan), [tailnet, lan],
                       "an address that worked before does not make the phone at home")
    }

    func testWhenHomeCannotBeToldTheAddressThatWorkedLastGoesFirst() {
        let named = NodeEndpoint(host: "build.example.com", port: 22, user: "dev")
        XCTAssertEqual(MachineAddressing.order([named, tailnet], phone: [], lastGood: nil), [named, tailnet], "as saved")
        XCTAssertEqual(MachineAddressing.order([named, tailnet], phone: [], lastGood: tailnet), [tailnet, named])
    }

    func testAMachineSavedWithOneAddressStillLoadsAndGainsATailnetOne() throws {
        let older = #"[{"id":"6B0D7B62-8F2B-4D0E-9C61-2F1C3A3E4B5D","name":"build","host":"192.168.1.20","port":22,"user":"dev","hostKey":"ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl"}]"#
        let machine = try XCTUnwrap(try JSONDecoder().decode([Machine].self, from: Data(older.utf8)).first)
        XCTAssertEqual(machine.endpoints, [lan])
        XCTAssertNil(machine.tailnetAddress)
        let both = try XCTUnwrap(machine.withAddresses(host: "192.168.1.20", port: "22",
                                                       tailnetHost: Self.tailnetHost, tailnetPort: "2222"))
        XCTAssertEqual(both.endpoints, [lan, tailnet])
        XCTAssertEqual(both.tailnetAddress, "dev@" + Self.tailnetHost + ":2222")
        XCTAssertEqual(both.hostKey, machine.hostKey, "the confirmed host key stays")
        XCTAssertNil(both.tailscaleSSHAddress)
        let none = try XCTUnwrap(both.withAddresses(host: "192.168.1.20", port: "22", tailnetHost: " ", tailnetPort: "2222"))
        XCTAssertEqual(none.endpoints, [lan], "an empty tailnet host removes it")
        XCTAssertFalse(Machine.tailnetProblems(host: Self.tailnetHost, port: "0").isEmpty)
        XCTAssertNotNil(machine.withAddresses(host: Self.tailnetHost, port: "22", tailnetHost: "", tailnetPort: "")?
            .tailscaleSSHAddress, "port 22 on the tailnet is pointed out")
    }

    /// The next address after one that does not answer; never after another host key.
    func testARouteTriesTheNextAddressButNeverStepsAroundAnotherHostKey() async throws {
        // At home: the LAN first, and it does not answer.
        let home: MachineRoute.Networks = { [IPv4Network("192.168.1.0/24")!] }
        let route = MachineRoute(endpoints: [lan, tailnet], networks: home)
        let tried = Tried()
        let lan = self.lan
        let reached = try await route.connect { endpoint, deadlines in
            await tried.add(endpoint, deadlines.connect)
            if endpoint == lan { throw NodeLinkError.timedOut("connecting", seconds: deadlines.connect) }
            return endpoint.host
        }
        XCTAssertEqual(reached, tailnet.host)
        let first = await tried.all
        XCTAssertEqual(first.map(\.0), [lan, tailnet])
        XCTAssertEqual(first.first?.1, 4, "the address tried first has a short deadline")
        let lastGood = await route.lastGood
        XCTAssertEqual(lastGood, tailnet)

        let strict = MachineRoute(endpoints: [lan, tailnet], networks: home)
        let triedStrict = Tried()
        do {
            _ = try await strict.connect { endpoint, deadlines -> String in
                await triedStrict.add(endpoint, deadlines.connect)
                throw NodeLinkError.hostKeyMismatch(presented: "a", expected: "b")
            }
            XCTFail("another host key is an error")
        } catch {
            XCTAssertEqual(error as? NodeLinkError, .hostKeyMismatch(presented: "a", expected: "b"))
        }
        let strictTried = await triedStrict.all
        XCTAssertEqual(strictTried.count, 1, "nothing is tried after another host key")
    }

    func testOfTwoFailuresTheMachinesAnswerIsTheOneSaid() {
        let said = MachineRoute.mostTelling([NodeLinkError.timedOut("connecting", seconds: 4),
                                             NodeLinkError.refused("connecting: the machine refused the key")])
        XCTAssertEqual(said as? NodeLinkError, .refused("connecting: the machine refused the key"))
    }

    // MARK: - The read key

    func testTheReadKeyIsMadeOnceAndNeverAsksForFaceID() throws {
        let asked = ActionKeyStore.shared.asks, used = ActionKeyStore.shared.uses
        let first = try ReadKeyStore.shared.publicKey()
        let again = try ReadKeyStore.shared.publicKey()
        XCTAssertTrue(first.hasPrefix("ecdsa-sha2-nistp256 "), first)
        XCTAssertEqual(first, again, "one read key per device")
        XCTAssertNotEqual(first, try ActionKeyStore.shared.publicKey(), "two keys, not one key twice")
        XCTAssertEqual(ActionKeyStore.shared.asks, asked, "the read key never unlocks the action key")
        XCTAssertEqual(ActionKeyStore.shared.uses, used)
    }

    /// The read key's failures: another host key stops, a refused key falls back
    /// to the action key, silence is retried. None of them reaches for Face ID.
    func testWhatAFailedReadConnectionLeadsTo() {
        XCTAssertEqual(MachineSource.readFailure(NodeLinkError.hostKeyMismatch(presented: "x", expected: "y")),
                       .stop(.hostKeyChanged(presented: "x")))
        XCTAssertEqual(MachineSource.readFailure(NodeLinkError.refused("connecting: the machine refused the key")),
                       .fallback(.readKeyRefused))
        XCTAssertEqual(MachineSource.readFailure(NodeLinkError.timedOut("connecting", seconds: 10)),
                       .retry(.unreachable("it did not answer in time")))
    }

    func testHelloSaysWhetherLampdReadsTheFilesItself() {
        func hello(_ mode: V1ServingMode?) -> V1Hello {
            V1Hello(version: "0.1.0", source: V1SourceIdentity(kind: .node, name: "build"), startedAt: now,
                    stateAge: V1StateAge(seq: 0, lastEventAt: nil, lastProbeAt: now, at: now), role: .read, mode: mode)
        }
        XCTAssertEqual(MachineSource.condition(for: hello(.live)), .live)
        XCTAssertEqual(MachineSource.condition(for: hello(.files)), .readingFiles)
        XCTAssertEqual(MachineSource.condition(for: hello(nil)), .live, "a source that serves one way only")
    }

    /// A machine nobody answers for: the read key tries, the action key is never unlocked.
    func testAnUnreachableMachineIsReadWithoutFaceID() async {
        var machine = Machine(name: "asleep", host: "127.0.0.1", port: 1, user: "dev")
        machine.hostKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl"
        let asked = ActionKeyStore.shared.asks, used = ActionKeyStore.shared.uses
        let source = MachineSource(machine: machine)
        source.start()
        for _ in 0..<250 {
            if case .unreachable = source.condition { break }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        guard case .unreachable = source.condition else { return XCTFail("still \(source.condition)") }
        XCTAssertNil(source.readFallback, "silence is not a refusal: no fallback to the action key")
        XCTAssertEqual(ActionKeyStore.shared.asks, asked, "no Face ID to read")
        XCTAssertEqual(ActionKeyStore.shared.uses, used, "the action key is not even reached for")
        source.stop()
    }

    // MARK: - The strip

    func testLampdReadingTheFilesItselfIsSaidAndKeepsTheRowsBright() {
        let source = SourceStatus(sourceId: "machine-a", name: "build", stateAt: now, reachable: true,
                                  unreachableSince: nil, condition: .readingFiles)
        let issues = SourceHealth.issues([source], now: now)
        XCTAssertEqual(issues.map(\.kind), [.readingFiles])
        XCTAssertTrue(issues.first?.text.contains("reading files") == true, issues.first?.text ?? "")
        XCTAssertEqual(SourceHealth.dimmed([source], now: now), [], "a stopped service does not make the rows old")
    }

    func testAFallbackSaysWhyTheReadKeyDidNotServe() {
        func line(_ why: ReadFallback?) -> SourceIssue? {
            SourceHealth.issues([SourceStatus(sourceId: "machine-a", name: "build", stateAt: now, reachable: true,
                                              unreachableSince: nil, condition: .limited(why))], now: now).first
        }
        XCTAssertEqual(line(.readKeyRefused)?.kind, .limited)
        XCTAssertEqual(line(.readKeyRefused)?.fallback, .readKeyRefused)
        XCTAssertTrue(line(.readKeyRefused)?.text.contains("state from session files") == true)
        XCTAssertTrue(line(.readKeyRefused)?.text.contains("read key not authorised") == true)
        XCTAssertTrue(line(.noService(tailscaleSSH: true))?.text.contains("Tailscale SSH") == true)
        XCTAssertTrue(line(.noService(tailscaleSSH: false))?.text.contains("no LampBoard service") == true)
        XCTAssertTrue(MachineNotice.limitedDetail(.readKeyRefused).contains("Settings › Machines"))
        XCTAssertTrue(MachineNotice.limitedDetail(.noService(tailscaleSSH: true)).contains("2222"))
    }

    /// After gesture 17 the person can ask again by hand; the app also tries the
    /// read key alone each time it comes back to the front.
    func testARefusedReadKeyCanBeTriedAgain() {
        XCTAssertTrue(MachineDetailView.canRetry(.limited(.readKeyRefused)))
        XCTAssertTrue(MachineDetailView.canRetry(.limited(.noService(tailscaleSSH: false))), "its service may have started")
        XCTAssertFalse(MachineDetailView.canRetry(.readingFiles))
    }

    /// W3b's gap: a machine in the fallback because no service answered never
    /// tried the read key again by itself, so a lampd started later was never
    /// seen until the app was restarted. Now it is asked on a clock, and at every
    /// return; a refused key only at a return.
    func testAMachineWithNoServiceTriesTheReadKeyAgainByItself() {
        XCTAssertEqual(MachineSource.readRetry(after: .noService(tailscaleSSH: false)), .onWakeAndEvery(60))
        XCTAssertEqual(MachineSource.readRetry(after: .noService(tailscaleSSH: true)), .onWakeAndEvery(60))
        XCTAssertEqual(MachineSource.readRetry(after: .readKeyRefused), .onWake, "a refused key is not signed on a clock")
        XCTAssertEqual(MachineSource.readRetry(after: nil), .never)
    }

    func testTheProbesVerdictCarriesTheFallback() {
        let verdict = MachineSource.probeVerdict(error: nil, looks: 1, answeredAt: now, condition: .connecting, told: nil,
                                                 limited: .limited(.readKeyRefused))
        XCTAssertEqual(verdict.condition, .limited(.readKeyRefused))
    }

    // MARK: - Gesture 17

    func testTheLineThatAuthorisesThisDevice() {
        let command = DeviceGesture.command(name: "Robin's iPad", readKey: "ecdsa-sha2-nistp256 AAAAread",
                                            actionKey: "ecdsa-sha2-nistp256 AAAAact")
        XCTAssertEqual(command,
                       #"lampd devices add --name 'Robin'\''s iPad' --read 'ecdsa-sha2-nistp256 AAAAread' --action 'ecdsa-sha2-nistp256 AAAAact'"#)
        XCTAssertFalse(command.contains("\n"), "one line, so that it pastes whole")
    }

    func testTheDevicesOwnNameAsLampdTakesIt() {
        XCTAssertEqual(DeviceGesture.deviceName("  iPad\u{7}  "), "iPad", "control characters out")
        XCTAssertEqual(DeviceGesture.deviceName("", fallback: "iPad"), "iPad", "no name: the kind of device")
        XCTAssertEqual(DeviceGesture.deviceName(String(repeating: "x", count: 60)).count, 40, "lampd's limit")
    }
}

private actor Tried {
    private(set) var all: [(NodeEndpoint, TimeInterval)] = []
    func add(_ endpoint: NodeEndpoint, _ connect: TimeInterval) { all.append((endpoint, connect)) }
}
