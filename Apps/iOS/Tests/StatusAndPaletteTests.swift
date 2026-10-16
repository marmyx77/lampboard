import XCTest
import LampBoardCore
@testable import LampBoardMobile

/// The six states and their colours: the phone must say what the panel says.
final class StatusAndPaletteTests: XCTestCase {

    func testWordsAreTheGlossary() {
        XCTAssertEqual(LightStatus.allCases.map(\.label),
                       ["resting", "working", "paused", "needs you", "done", "stopped"])
    }

    func testOnlyAmberBlinks() {
        XCTAssertEqual(LightStatus.allCases.filter(\.shouldBlink), [.awaiting])
    }

    func testUrgencyRanks() {
        let ranked = LightStatus.allCases.sorted { $0.urgencyRank < $1.urgencyRank }
        XCTAssertEqual(ranked, [.awaiting, .ready, .failed, .working, .waiting, .idle])
    }

    func testLegendOrder() {
        XCTAssertEqual(LightStatus.legendOrder, [.ready, .awaiting, .working, .waiting, .idle, .failed])
        XCTAssertEqual(Set(LightStatus.legendOrder), Set(LightStatus.allCases), "every state is in the legend once")
    }

    /// The hex values of the study, converted from the Mac's `StatusPalette` decimals.
    func testLampColoursAreThePanels() {
        let expected: [LightStatus: String] = [
            .awaiting: "#FF731A", .ready: "#33D96B", .failed: "#D93D3D",
            .working: "#FABF29", .waiting: "#6BA8FA", .idle: "#9E9E9E",
        ]
        for status in LightStatus.allCases {
            XCTAssertEqual(LightPalette.lamp(status).hex, expected[status], "\(status)")
        }
    }

    func testHubGrounds() {
        XCTAssertEqual(LightPalette.window.hex, "#14181C")
        XCTAssertEqual(LightPalette.panel.hex, "#1C2227")
        XCTAssertEqual(LightPalette.soft.hex, "#252C32")
        XCTAssertEqual(LightPalette.accent.hex, "#7FB0DE")
        XCTAssertEqual(LightPalette.lampMasterTint.hex, "#40C7B8")
        XCTAssertEqual(LightPalette.terminalBackground.hex, "#13151F")
    }

    func testRestIsDimAndOnlyAttentionGlows() {
        XCTAssertEqual(LightPalette.lampOpacity(.idle), 0.75)
        XCTAssertEqual(LightPalette.lampOpacity(.ready), 1)
        XCTAssertEqual(LightPalette.glowRadius(.idle), 0)
        XCTAssertEqual(LightPalette.glowRadius(.working), 3)
        XCTAssertEqual(LightPalette.glowRadius(.awaiting), 6)
    }

    func testUsageBarBorrowsTheLamps() {
        XCTAssertEqual(LightPalette.allowance(percent: 39).hex, "#33D96B")
        XCTAssertEqual(LightPalette.allowance(percent: 62).hex, "#FABF29")
        XCTAssertEqual(LightPalette.allowance(percent: 75).hex, "#D93D3D")
        XCTAssertEqual(LightPalette.allowance(percent: 62).alpha, 0.85)
    }

    func testOpeningConsumesOnlyWhatWaitsForYou() {
        XCTAssertEqual(LightStatus.allCases.filter(\.clearsOnFocus), [.awaiting, .ready, .failed])
    }
}

/// `ShortSpan`: one number and one letter, never three digits. Cases from the Mac's suite.
final class ShortSpanTests: XCTestCase {
    func testSteps() {
        XCTAssertEqual(ShortSpan.label(seconds: 0), "0s")
        XCTAssertEqual(ShortSpan.label(seconds: 30), "30s")
        XCTAssertEqual(ShortSpan.label(seconds: 59), "59s")
        XCTAssertEqual(ShortSpan.label(seconds: 60), "1m")
        XCTAssertEqual(ShortSpan.label(seconds: 81 * 60), "81m")
        XCTAssertEqual(ShortSpan.label(seconds: 99 * 60), "99m")
        XCTAssertEqual(ShortSpan.label(seconds: 100 * 60), "1.7h")
        XCTAssertEqual(ShortSpan.label(seconds: 90 * 60 + 600), "1.7h")
        XCTAssertEqual(ShortSpan.label(seconds: 9 * 3_600), "9.0h")
        XCTAssertEqual(ShortSpan.label(seconds: 14 * 3_600), "14h")
        XCTAssertEqual(ShortSpan.label(seconds: 3 * 86_400), "3d")
        XCTAssertEqual(ShortSpan.label(seconds: 15 * 86_400), "2w")
        XCTAssertEqual(ShortSpan.label(seconds: 400 * 86_400), "1y")
    }

    func testFutureIsNow() {
        XCTAssertEqual(ShortSpan.label(since: t0.addingTimeInterval(5), now: t0), "0s")
    }

    func testNeverThreeDigits() {
        for seconds in stride(from: 0.0, through: 3e9, by: 7_777_777) {
            let digits = ShortSpan.label(seconds: seconds).filter(\.isNumber).count
            XCTAssertLessThanOrEqual(digits, 2, "\(seconds) s")
        }
    }
}

/// The context ring's letter and label.
final class ContextGaugeTests: XCTestCase {
    func testLetters() {
        XCTAssertEqual(ContextGauge.initial(of: "claude-opus-5-5"), "O")
        XCTAssertEqual(ContextGauge.initial(of: "claude-sonnet-5-5"), "S")
        XCTAssertEqual(ContextGauge.initial(of: "claude-3-5-haiku"), "H")
        XCTAssertEqual(ContextGauge.initial(of: "gpt-5.6-sol"), "G")
        XCTAssertEqual(ContextGauge.initial(of: "mystery-1"), "n")
    }

    func testTheHeaderSpellsTheLetter() {
        XCTAssertEqual(ContextGauge(tokens: 1, model: "claude-opus-5-5", window: 10, confidence: .exact).familyName, "Opus")
        XCTAssertEqual(ContextGauge(tokens: 1, model: "gpt-5.6-sol", window: 10, confidence: .exact).familyName, "GPT")
        XCTAssertEqual(ContextGauge(tokens: 1, model: "mystery-1", window: 10, confidence: .exact).familyName, "mystery-1")
    }

    func testLabelSaysHowFarToTrustIt() {
        XCTAssertEqual(ContextGauge(tokens: 640_000, model: "opus", window: 1_000_000, confidence: .exact).label, "64%")
        XCTAssertEqual(ContextGauge(tokens: 640_000, model: "opus", window: 1_000_000, confidence: .floor).label, "≥64%")
        XCTAssertEqual(ContextGauge(tokens: 640_000, model: "opus", window: 1_000_000, confidence: .unknown).label, "—")
        XCTAssertEqual(ContextGauge(tokens: 640_000, model: "opus", window: nil, confidence: .exact).label, "—")
    }

    func testArcNeverLapsTwice() {
        XCTAssertEqual(ContextGauge(tokens: 3_000_000, model: "opus", window: 1_000_000, confidence: .exact).fraction, 1)
        XCTAssertEqual(ContextGauge(tokens: 3_000_000, model: "opus", window: 1_000_000, confidence: .exact).percent, 300)
    }
}
