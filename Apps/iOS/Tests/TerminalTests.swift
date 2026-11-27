import XCTest
@testable import LampBoardMobile

/// The key bar's bytes, as measured in the simulator (S-J), and the pretend Claude Code.
final class TerminalKeysTests: XCTestCase {

    func testBarBytes() {
        let expected: [BarKey: String] = [
            .esc: "1b", .shiftTab: "1b 5b 5a", .tab: "09", .ctrlC: "03", .up: "1b 5b 41", .down: "1b 5b 42",
            .right: "1b 5b 43", .left: "1b 5b 44", .slash: "2f", .at: "40", .ctrlJ: "0a", .enter: "0d",
        ]
        for (key, hex) in expected {
            XCTAssertEqual(key.bytes().map(HexBytes.string), hex, "\(key)")
        }
        XCTAssertNil(BarKey.ctrl.bytes(), "Control arms the next key, it sends nothing")
        XCTAssertEqual(Set(BarKey.bar + BarKey.pinned), Set(BarKey.allCases), "every key is on the bar")
        XCTAssertEqual(BarKey.pinned, [.enter], "Return never scrolls away")
        XCTAssertTrue(Set(BarKey.bar).isDisjoint(with: BarKey.pinned), "and is not on the bar twice")
    }

    func testApplicationCursorArrows() {
        XCTAssertEqual(BarKey.up.bytes(applicationCursor: true).map(HexBytes.string), "1b 4f 41")
    }

    func testCommandPeriodIsEscape() {
        XCTAssertEqual(BarKey.commandPeriodBytes, [0x1b])
    }

    func testControlOfALetter() {
        XCTAssertEqual(BarKey.control(of: Array("c".utf8)), [0x03])
        XCTAssertEqual(BarKey.control(of: Array("J".utf8)), [0x0a])
        XCTAssertNil(BarKey.control(of: Array("é".utf8)))
        XCTAssertNil(BarKey.control(of: Array("ab".utf8)))
    }
}

@MainActor
final class DemoTerminalTests: XCTestCase {

    private func amber() -> (DemoTerminalTransport, DemoWorld, () -> String) {
        let world = DemoWorld(start: t0, frozenElapsed: 30)
        let session = world.session("demo-api-00002")!
        let transport = DemoTerminalTransport(session: session, world: world)
        var screen = ""
        transport.onOutput = { screen = String(decoding: $0, as: UTF8.self) }
        transport.open(cols: 60, rows: 30)
        return (transport, world, { screen })
    }

    func testAnAmberSessionOpensOnItsPermission() {
        let (transport, _, screen) = amber()
        XCTAssertEqual(transport.mode, .permission(selected: 0))
        XCTAssertTrue(screen().contains("npm publish"))
        XCTAssertTrue(screen().contains("❯ 1. Yes"))
    }

    func testArrowsMoveTheChoiceAndReturnTakesIt() {
        let (transport, world, screen) = amber()
        transport.send([0x1b, 0x5b, 0x42])
        XCTAssertEqual(transport.mode, .permission(selected: 1))
        XCTAssertTrue(screen().contains("❯ 2. No"))
        transport.send([0x1b, 0x5b, 0x41])
        transport.send([0x0d])
        XCTAssertEqual(transport.mode, .prompt)
        XCTAssertEqual(world.marks.answered["demo-api-00002"]?.allowed, true)
        XCTAssertTrue(screen().contains(DemoTimeline.publishAnswer))
    }

    func testEscapeDeclines() {
        let (transport, world, screen) = amber()
        transport.send([0x1b])
        XCTAssertEqual(world.marks.answered["demo-api-00002"]?.allowed, false)
        XCTAssertTrue(screen().contains("What should Claude do instead?"))
    }

    func testThePromptTakesTextNewLinesAndModes() {
        let (transport, _, screen) = amber()
        transport.send([0x0d])
        transport.send(Array("hello".utf8))
        transport.send([0x0a])
        transport.send(Array("world".utf8))
        XCTAssertEqual(transport.input, "hello\nworld", "⌃J is a new line, not a send")
        transport.send([0x7f])
        XCTAssertEqual(transport.input, "hello\nworl")
        transport.send([0x1b, 0x5b, 0x5a])
        XCTAssertTrue(screen().contains("accept edits on"), "⇧⇥ cycles the mode")
        transport.send([0x0d])
        XCTAssertEqual(transport.input, "")
        XCTAssertTrue(screen().contains("recorded conversation"))
        XCTAssertEqual(transport.sentLog.count, 7, "every send is recorded")
    }

    func testControlCTwiceAsks() {
        let (transport, _, screen) = amber()
        transport.send([0x1b])
        transport.send([0x03])
        XCTAssertTrue(screen().contains("Press Ctrl-C again"))
    }

    func testTheSessionFeedsTheTransport() {
        let (transport, _, _) = amber()
        let session = TerminalSession(transport: transport)
        session.press(.down)
        XCTAssertEqual(session.lastSent, [0x1b, 0x5b, 0x42])
        session.press(.ctrl)
        XCTAssertTrue(session.controlArmed)
        session.press(.esc)
        XCTAssertFalse(session.controlArmed, "a bar key disarms Control")
        session.commandPeriod()
        XCTAssertEqual(transport.sentLog.last, [0x1b])
    }
}
