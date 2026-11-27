import Foundation
import LampBoardCore

/// How the terminal looks (H1.8-1, H1.8-3, H1.8-4): the Mac's looks from the
/// Core's `LiveTheme` — Night, Lagoon, Ember, Paper, VS Code Light and Dark —
/// or Custom with every colour the person's, the font's size, the space between
/// lines and between letters (the vendored SwiftTerm's patch 2). The font is the
/// system's monospaced one; «Like my VS Code» needs the Mac to compute it (W5).
struct TerminalLook: Codable, Equatable, Sendable {
    var themeId: String = LiveTheme.defaultId
    /// `nil`: the device's own default (13 on a phone, 15 on an iPad).
    var fontSize: Double?
    var lineSpacing: Double = 1
    var letterSpacing: Double = 1
    var customBackground: String = "#13151f"
    var customText: String = "#e4e6ef"
    /// The sixteen of Custom; `nil` keeps VS Code's for that background.
    var customAnsi: [String]?

    /// The looks offered, in the Mac's order, then Custom.
    static let themes: [(id: String, name: String)] =
        LiveTheme.presets.map { ($0.id, $0.name) } + [(LiveTheme.customId, "Custom")]

    static func defaultFontSize(pad: Bool) -> Double { pad ? 15 : 13 }

    var theme: LiveTheme {
        themeId == LiveTheme.customId
            ? .custom(background: customBackground, text: customText, ansi: customAnsi)
            : .named(themeId)
    }

    func appearance(pad: Bool) -> LiveAppearance {
        LiveAppearance(theme: theme, fontSize: fontSize ?? Self.defaultFontSize(pad: pad),
                       lineSpacing: lineSpacing, letterSpacing: letterSpacing)
    }

    /// The sixteen the terminal draws with: the theme's own, or `nil` for the
    /// terminal's defaults (the Mac's rule, D142).
    var ansi: [String]? { theme.ansi.flatMap { $0.count == 16 ? $0 : nil } }

    private enum CodingKeys: String, CodingKey {
        case themeId, fontSize, lineSpacing, letterSpacing, customBackground, customText, customAnsi
    }

    init() {}

    /// Every field optional on the way in, and every value held to the Mac's
    /// ranges: a look saved by another version never breaks the terminal.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = (try? c.decodeIfPresent(String.self, forKey: .themeId)) ?? LiveTheme.defaultId
        themeId = Self.themes.contains { $0.id == id } ? id : LiveTheme.defaultId
        fontSize = (try? c.decodeIfPresent(Double.self, forKey: .fontSize))?.map(LiveTheme.clampedFontSize)
        lineSpacing = LiveTheme.clampedLineSpacing((try? c.decodeIfPresent(Double.self, forKey: .lineSpacing)) ?? 1)
        letterSpacing = LiveTheme.clampedLetterSpacing((try? c.decodeIfPresent(Double.self, forKey: .letterSpacing)) ?? 1)
        if let hex = try? c.decodeIfPresent(String.self, forKey: .customBackground), LiveTheme.rgb(hex) != nil {
            customBackground = hex
        }
        if let hex = try? c.decodeIfPresent(String.self, forKey: .customText), LiveTheme.rgb(hex) != nil {
            customText = hex
        }
        let ansi = try? c.decodeIfPresent([String].self, forKey: .customAnsi)
        customAnsi = ansi.flatMap { $0.count == 16 && $0.allSatisfy { LiveTheme.rgb($0) != nil } ? $0 : nil }
    }
}

extension RGBA {
    /// From `#rrggbb`, black when it is not one.
    init(liveHex hex: String) {
        let (r, g, b) = LiveTheme.rgb(hex) ?? (0, 0, 0)
        self.init(red: r, green: g, blue: b)
    }
}
