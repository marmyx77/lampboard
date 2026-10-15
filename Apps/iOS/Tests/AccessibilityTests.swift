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
