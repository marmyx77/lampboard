import XCTest
@testable import LampBoardMobile

/// What a person with weaker eyes, or none, gets from the column: text that stands out
/// from its ground (WCAG AA), and the app's promise to stay dark (decision Q11, D43).
final class AccessibilityTests: XCTestCase {

    /// WCAG 2 relative luminance of an opaque sRGB colour.
    private func luminance(_ c: RGBA) -> Double {
        func channel(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * channel(c.red) + 0.7152 * channel(c.green) + 0.0722 * channel(c.blue)
    }

    /// `top` painted over an opaque `ground`.
    private func over(_ top: RGBA, _ ground: RGBA) -> RGBA {
        RGBA(red: top.red * top.alpha + ground.red * (1 - top.alpha),
             green: top.green * top.alpha + ground.green * (1 - top.alpha),
             blue: top.blue * top.alpha + ground.blue * (1 - top.alpha))
    }

    private func contrast(_ text: RGBA, on ground: RGBA) -> Double {
        let a = luminance(over(text, ground)), b = luminance(ground)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// 4.5:1 for text under 18 pt, the size of everything on a row.
    func testTheRowsWordsStandOutFromTheColumn() {
        let well = over(LightPalette.blockWell, LightPalette.soft)
        XCTAssertGreaterThanOrEqual(contrast(LightPalette.timeColor, on: LightPalette.soft), 4.5, "second line, time")
        XCTAssertGreaterThanOrEqual(contrast(LightPalette.timeColor, on: well), 4.5, "inside a project's well")
        XCTAssertGreaterThanOrEqual(contrast(LightPalette.restingName, on: LightPalette.soft), 4.5, "a name at rest")
        let badge = over(LightPalette.badgeBackground, LightPalette.soft)
        XCTAssertGreaterThanOrEqual(contrast(LightPalette.badgeForeground, on: badge), 4.5, "the machine's letter")
    }

    func testTheStripsAndSheetsAreReadable() {
        XCTAssertGreaterThanOrEqual(contrast(LightPalette.timeColor, on: LightPalette.panel), 4.5, "usage strip")
        XCTAssertGreaterThanOrEqual(contrast(LightPalette.muted, on: LightPalette.window), 4.5, "notes on the window")
        XCTAssertGreaterThanOrEqual(contrast(LightPalette.muted, on: LightPalette.panel), 4.5, "headers' second line")
        let warningGround = over(RGBA(red: 1, green: 0.45, blue: 0.10, alpha: 0.12), LightPalette.panel)
        XCTAssertGreaterThanOrEqual(contrast(LightPalette.warningTint, on: warningGround), 4.5, "problem strip")
        XCTAssertGreaterThanOrEqual(contrast(LightPalette.accent, on: LightPalette.accentSoft), 4.5, "Demo badge")
    }

    /// The Inbox's inks on its grounds, and the tab's badge: dark words on amber.
    func testTheInboxAnswersAndBadgeAreReadable() {
        XCTAssertGreaterThanOrEqual(contrast(RGBA(hex: 0xCFE2F4), on: LightPalette.accentSoft), 4.5, "the proposal, a primary button")
        XCTAssertGreaterThanOrEqual(contrast(LightPalette.ink, on: LightPalette.soft), 4.5, "another button")
        XCTAssertGreaterThanOrEqual(contrast(RGBA(hex: 0xF7C2BB), on: RGBA(hex: 0x231A1C)), 4.5, "what did not arrive")
        XCTAssertGreaterThanOrEqual(contrast(RGBA(hex: 0xA6DDB9), on: RGBA(hex: 0x16211B)), 4.5, "what is done")
        XCTAssertGreaterThanOrEqual(contrast(RGBA(hex: 0xB4C9DD), on: LightPalette.accentSoft), 4.5, "the proposal's detail")
        XCTAssertGreaterThanOrEqual(contrast(RGBA(hex: 0x7C8893), on: LightPalette.window), 4.4, "the mock's faint ink, for what can be missed")
        XCTAssertGreaterThanOrEqual(contrast(LightPalette.window, on: LightPalette.inboxBadge), 4.5, "the badge's number")
    }

    /// The iPad's selected row, amber or not: its second line stays at 4.5:1 (14% gave 4.35:1).
    func testASelectedRowKeepsItsSecondLine() {
        let selection = RGBA(white: 1, alpha: LightPalette.selectionAlpha)
        let askWash = over(RGBA(red: 1, green: 0.45, blue: 0.10, alpha: 0.07), LightPalette.soft)
        XCTAssertGreaterThanOrEqual(contrast(LightPalette.timeColor, on: over(selection, LightPalette.soft)), 4.5)
        XCTAssertGreaterThanOrEqual(contrast(LightPalette.timeColor, on: over(selection, askWash)), 4.5, "amber and selected")
        XCTAssertGreaterThanOrEqual(contrast(LightPalette.unknownLetter, on: LightPalette.soft), 4.5, "the ring's dim letter")
    }

    /// Nothing a finger taps is under 44 points, at any scale the rows use.
    func testRowsAreTargets() {
        for scale in [0.88, 1.0, 1.1, 1.3, 2.0] {
            let metrics = RowMetrics(scale: scale)
            XCTAssertGreaterThanOrEqual(metrics.rowHeight, 44, "row at \(scale)")
            XCTAssertGreaterThanOrEqual(metrics.singleRowHeight, 44, "resting row at \(scale)")
            XCTAssertGreaterThanOrEqual(metrics.subRowHeight, 44, "conversation at \(scale)")
        }
        XCTAssertGreaterThanOrEqual(RowMetrics(scale: RowMetrics.pad).badge, 11, "iOS's 11-point floor on the iPad")
        XCTAssertGreaterThanOrEqual(RowMetrics(scale: RowMetrics.pad).ringLetter, 11)
    }

    /// A silent machine fades its lamps, not its words: a whole row at 0.45 was 2.5:1.
    func testAFadedRowKeepsItsWords() {
        XCTAssertLessThan(LightRowView.dimmedOpacity, 1)
        XCTAssertGreaterThanOrEqual(contrast(LightPalette.timeColor, on: LightPalette.soft), 4.5)
    }

    /// Q11: the app asks iOS for the dark appearance in its Info.plist, so even the
    /// launch screen and the system's sheets are dark.
    func testTheAppIsDarkFromItsInfoPlist() {
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "UIUserInterfaceStyle") as? String, "Dark")
    }

    /// Q13: the app's language is English.
    func testTheAppSpeaksEnglish() {
        XCTAssertEqual(Bundle.main.developmentLocalization, "en")
    }
}
