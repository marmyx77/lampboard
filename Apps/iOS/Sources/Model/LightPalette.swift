// W1: replace with LampBoardCore (the palette stays in the app: it is UI, but its values are the Mac's)
import Foundation

/// A colour as three sRGB components and an opacity, with no UI framework in it,
/// so the tests can hold the palette to the exact values of the Mac's panel.
struct RGBA: Equatable, Sendable {
    let red: Double
    let green: Double
    let blue: Double
    var alpha: Double = 1

    /// `#RRGGBB`, each component rounded to the nearest of 256 steps.
    var hex: String {
        func byte(_ value: Double) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(red), byte(green), byte(blue))
    }

    init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    init(white: Double, alpha: Double = 1) {
        self.init(red: white, green: white, blue: white, alpha: alpha)
    }

    /// From `0xRRGGBB`.
    init(hex value: UInt32, alpha: Double = 1) {
        self.init(red: Double((value >> 16) & 0xFF) / 255,
                  green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255,
                  alpha: alpha)
    }
}

/// The dark palette (D43, decision Q11): the panel's `StatusPalette` and the Hub's
/// `HubPalette`, as decimals copied from the Mac's code. Always dark: the lamps were
/// chosen and measured against a dark ground, like the dashboard of a car.
enum LightPalette {

    static func lamp(_ status: LightStatus) -> RGBA {
        switch status {
        case .failed: return RGBA(red: 0.85, green: 0.24, blue: 0.24)
        case .idle: return RGBA(white: 0.62)
        case .working: return RGBA(red: 0.98, green: 0.75, blue: 0.16)
        case .awaiting: return RGBA(red: 1.00, green: 0.45, blue: 0.10)
        case .ready: return RGBA(red: 0.20, green: 0.85, blue: 0.42)
        case .waiting: return RGBA(red: 0.42, green: 0.66, blue: 0.98)
        }
    }

    /// At rest the ring stays readable without catching the eye.
    static func lampOpacity(_ status: LightStatus) -> Double { status == .idle ? 0.75 : 1 }

    /// Only the states that ask for attention glow.
    static func glowRadius(_ status: LightStatus) -> Double {
        switch status {
        case .idle: return 0
        case .working, .waiting: return 3
        case .awaiting, .ready, .failed: return 6
        }
    }

    /// The usage bar borrows the lamps' grammar, at 85 percent.
    static func allowance(percent: Int) -> RGBA {
        let base: RGBA
        switch percent {
        case ..<40: base = lamp(.ready)
        case ..<75: base = lamp(.working)
        default: base = lamp(.failed)
        }
        return RGBA(red: base.red, green: base.green, blue: base.blue, alpha: 0.85)
    }

    static let lampMasterTint = RGBA(red: 0.25, green: 0.78, blue: 0.72)
    static let listeningTint = RGBA(red: 0.42, green: 0.66, blue: 0.98)
    static let warningTint = RGBA(red: 1.00, green: 0.45, blue: 0.10)
    static let claudeGrip = RGBA(red: 0.85, green: 0.47, blue: 0.34, alpha: 0.80)
    static let codexGrip = RGBA(red: 0.18, green: 0.83, blue: 0.75)
    static let neutralGrip = RGBA(white: 1, alpha: 0.46)
    static let timeColor = RGBA(white: 1, alpha: 0.62)
    static let badgeForeground = RGBA(white: 1, alpha: 0.80)
    static let badgeBackground = RGBA(white: 1, alpha: 0.14)
    static let restingName = RGBA(white: 1, alpha: 0.72)
    static let blockWell = RGBA(white: 0, alpha: 0.39)
    /// The selected row's wash (iPad), drawn over the column or the amber row's wash.
    static let selectionAlpha = 0.10
    /// The ring's letter when the figure is not known: dimmer than a known one, still 4.5:1.
    static let unknownLetter = RGBA(white: 1, alpha: 0.55)
    static let blockEdge = RGBA(white: 1, alpha: 0.08)

    // The Hub's grounds: iOS has no `.hudWindow` material to put the panel on.
    static let window = RGBA(hex: 0x14181C)
    static let panel = RGBA(hex: 0x1C2227)
    static let soft = RGBA(hex: 0x252C32)
    static let line = RGBA(hex: 0x2E363D)
    static let ink = RGBA(hex: 0xE4E8EB)
    static let muted = RGBA(hex: 0x9AA5AE)
    static let accent = RGBA(hex: 0x7FB0DE)
    static let accentSoft = RGBA(hex: 0x22364A)
    /// Swipe actions carry white words: a deeper accent, so they read at 4.5:1.
    static let action = RGBA(hex: 0x2E6DA4)
    static let actionQuiet = RGBA(hex: 0x4A545C)
    static let codex = RGBA(hex: 0x46C4B8)
    static let codexSoft = RGBA(hex: 0x173A37)
    /// The Inbox's default answer (the mock's `.pacts .def`): amber ink on an
    /// amber-dark chip, 10:1.
    static let answerDefault = RGBA(hex: 0x3B3020)
    static let answerDefaultInk = RGBA(hex: 0xF3D59B)
    /// The Inbox tab's badge when nothing is broken (the mocks' `.bdg`), dark words on it.
    static let inboxBadge = RGBA(hex: 0xE9B04A)

    // The terminal's «Night» theme.
    static let terminalBackground = RGBA(hex: 0x13151F)
    static let terminalForeground = RGBA(hex: 0xE4E6EF)
}
