import SwiftUI
import UIKit

extension Color {
    init(_ rgba: RGBA) {
        self.init(.sRGB, red: rgba.red, green: rgba.green, blue: rgba.blue, opacity: rgba.alpha)
    }
}

extension UIColor {
    convenience init(_ rgba: RGBA) {
        self.init(red: rgba.red, green: rgba.green, blue: rgba.blue, alpha: rgba.alpha)
    }
}

/// The palette as SwiftUI colours. Every value comes from `LightPalette`, which the tests hold to the Mac's.
enum Theme {
    static func lamp(_ status: LightStatus) -> Color { Color(LightPalette.lamp(status)) }
    static let time = Color(LightPalette.timeColor)
    static let badgeForeground = Color(LightPalette.badgeForeground)
    static let badgeBackground = Color(LightPalette.badgeBackground)
    static let restingName = Color(LightPalette.restingName)
    static let lampMaster = Color(LightPalette.lampMasterTint)
    static let listening = Color(LightPalette.listeningTint)
    static let warning = Color(LightPalette.warningTint)
    static let blockWell = Color(LightPalette.blockWell)
    static let blockEdge = Color(LightPalette.blockEdge)
    static let window = Color(LightPalette.window)
    static let panel = Color(LightPalette.panel)
    static let soft = Color(LightPalette.soft)
    static let line = Color(LightPalette.line)
    static let ink = Color(LightPalette.ink)
    static let muted = Color(LightPalette.muted)
    static let accent = Color(LightPalette.accent)
    static let accentSoft = Color(LightPalette.accentSoft)
    static let action = Color(LightPalette.action)
    static let actionQuiet = Color(LightPalette.actionQuiet)
    static let codex = Color(LightPalette.codex)
    static let codexSoft = Color(LightPalette.codexSoft)
    static let answerDefault = Color(LightPalette.answerDefault)
    static let answerDefaultInk = Color(LightPalette.answerDefaultInk)
    /// Text on an accent-filled button: the window's ink-dark, 8:1 on the accent.
    static let onAccent = Color(LightPalette.window)
    /// The amber row's frame and wash, as the Mac panel draws a row with a question under it.
    static let askEdge = Color(LightPalette.lamp(.awaiting)).opacity(0.55)
    static let askWash = Color(LightPalette.lamp(.awaiting)).opacity(0.07)
    /// The row open beside the column (iPad): white at 10%, so the second line keeps
    /// 4.5:1 even on the amber row's wash (at 14% it fell to 4.35:1).
    static let selection = Color.white.opacity(LightPalette.selectionAlpha)

    static func grip(_ agent: Agent?) -> Color {
        switch agent {
        case .claudeCode: return Color(LightPalette.claudeGrip)
        case .codex: return Color(LightPalette.codexGrip)
        case .command: return Color.white.opacity(0.36)
        case nil: return Color(LightPalette.neutralGrip)
        }
    }
}

/// The panel's measurements, times one scale: 1.3 on iPhone, so a row is 47 points
/// (above the 44 Apple asks for) and its second line 13 points, read at arm's length
/// while walking; 1.1 in the iPad column. Proportions stay those of the Mac, so a
/// screenshot beside the panel compares at a glance. Dynamic Type multiplies the scale.
struct RowMetrics: Equatable {
    var scale: CGFloat

    static let phone: CGFloat = 1.3
    /// 1.1 rather than the Hub's 1.0: the second line stays at the 11 pt floor of iOS, and
    /// the iPad is touched as well as typed on.
    static let pad: CGFloat = 1.1

    var dot: CGFloat { 13 * scale }
    var ring: CGFloat { 16 * scale }
    var ringWidth: CGFloat { 3 * scale }
    /// Never under iOS's 11-point floor at the default text size (the iPad column's
    /// scale gave 9.4); smaller only when the person chose smaller text.
    var ringLetter: CGFloat { max(8.5 * scale, min(11, 10 * scale)) }
    var dotToRing: CGFloat { 4 * scale }
    var spacing: CGFloat { 7 * scale }
    var name: CGFloat { 12 * scale }
    var badge: CGFloat { max(9 * scale, min(11, 10 * scale)) }
    var chevron: CGFloat { 7 * scale }
    var time: CGFloat { 12 * scale }
    var activity: CGFloat { 10 * scale }
    var place: CGFloat { 8.5 * scale }
    /// Every row is a target: 44 points at least (the iPad column's scale gave 39.6).
    var rowHeight: CGFloat { max(36 * scale, Self.minimumTarget) }
    var singleRowHeight: CGFloat { max(24 * scale, Self.minimumTarget) }
    var subRowHeight: CGFloat { max(22 * scale, Self.minimumTarget) }
    /// Apple's minimum for anything a finger taps.
    static let minimumTarget: CGFloat = 44
    var subName: CGFloat { 11 * scale }
    var horizontalPadding: CGFloat { 6 * scale }
    var rowSpacing: CGFloat { 2 * scale }
    var blockRadius: CGFloat { 10 * scale }
    var blockInset: CGFloat { 3 * scale }
    var grip: CGFloat { 14 * scale }
    var recall: CGFloat { 7 * scale }
    var listeningRing: CGFloat { 2.5 * scale }
    var note: CGFloat { 11 * scale }
    /// At the accessibility sizes a name and its second line may take two lines each.
    var lineLimit: Int { scale >= 2 ? 2 : 1 }
}

private struct RowMetricsKey: EnvironmentKey {
    static let defaultValue = RowMetrics(scale: RowMetrics.phone)
}

private struct UITestingKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var rowMetrics: RowMetrics {
        get { self[RowMetricsKey.self] }
        set { self[RowMetricsKey.self] = newValue }
    }

    /// No blinking and no repeating animation while UI tests drive the app.
    var uiTesting: Bool {
        get { self[UITestingKey.self] }
        set { self[UITestingKey.self] = newValue }
    }
}
