import LampBoardCore
import SwiftUI

// The approved mock 8's own colours, boxes, buttons and rows, on the Inbox's letters
// (`ink`): at the default text size the pages are drawn to its measures.

enum PocketInk {
    private static func hex(_ value: UInt32, _ alpha: Double = 1) -> Color { Color(RGBA(hex: value)).opacity(alpha) }
    static let faint = hex(0x8E9BA6)
    static let amberLine = hex(0x5B4423), warnBox = hex(0x221E17)
    static let termBox = hex(0x101418), termInk = hex(0xD3DADF)
    static let shade = hex(0x05080A, 0.6)
    static let headBox = Color.white.opacity(0.035)

    static func lamp(_ lamp: Pocket.Lamp) -> Color {
        switch lamp {
        case .idle, .off: return hex(0x9E9E9E)
        case .working: return hex(0xFABF29)
        case .awaiting: return hex(0xFF731A)
        case .waiting, .paused: return hex(0x6BA8FA)
        case .stopped: return hex(0xE14B42)
        case .ghost: return InboxInk.accent
        case .ready: return hex(0x33D96B)
        }
    }

    static func tone(_ tone: Pocket.Tone) -> Color {
        switch tone {
        case .plain: return InboxInk.muted
        case .held: return InboxInk.accentInk
        case .working, .awaiting: return InboxInk.amberInk
        case .failed: return InboxInk.redInk
        }
    }

    static func heat(_ heat: Pocket.Heat) -> Color {
        switch heat {
        case .plain: return InboxInk.greenInk
        case .hot: return InboxInk.amberInk
        case .over: return InboxInk.redInk
        }
    }

    static func bar(_ heat: Pocket.Heat) -> Color {
        switch heat {
        case .plain: return InboxInk.accent
        case .hot: return InboxInk.amber
        case .over: return InboxInk.red
        }
    }
}

/// Whether the page is drawn in an iPad's wide column: the mock's two sets of measures.
private struct PocketWideKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var pocketWide: Bool {
        get { self[PocketWideKey.self] }
        set { self[PocketWideKey.self] = newValue }
    }
}

struct PocketLamp: View {
    let lamp: Pocket.Lamp
    var size: CGFloat = 12

    var body: some View {
        let color = PocketInk.lamp(lamp)
        Group {
            switch lamp {
            case .idle, .paused: Circle().strokeBorder(color, lineWidth: 2)
            case .off: Circle().strokeBorder(color, style: StrokeStyle(lineWidth: 2, dash: [2, 2])).opacity(0.6)
            case .ghost: Circle().strokeBorder(color, style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
            default: Circle().fill(color)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The mock's icons that the Inbox does not have, by their own path data.
enum PocketIcon: String {
    case folder = "M2 4.5a1 1 0 0 1 1-1h3l1.5 1.5H13a1 1 0 0 1 1 1V12a1 1 0 0 1-1 1H3a1 1 0 0 1-1-1z"
    case chevron = "M6 3.5L10.5 8 6 12.5"
    case play = "M5 3.2l7.5 4.8L5 12.8z"
    case pause = "M5.5 3.5v9M10.5 3.5v9"
    case stop = "M5.5 4h5a1.5 1.5 0 0 1 1.5 1.5v5a1.5 1.5 0 0 1-1.5 1.5h-5a1.5 1.5 0 0 1-1.5-1.5v-5a1.5 1.5 0 0 1 1.5-1.5z"
    case terminal = "M3.5 3h9a1.5 1.5 0 0 1 1.5 1.5v7a1.5 1.5 0 0 1-1.5 1.5h-9a1.5 1.5 0 0 1-1.5-1.5v-7a1.5 1.5 0 0 1 1.5-1.5z M4.5 6.5L6.5 8l-2 1.5M8 10h3"
    case gauge = "M2.5 11.5a5.8 5.8 0 1 1 11 0 M8 11l2.5-4"
    case off = "M2.5 6.5a8 8 0 0 1 11 0M4.8 9a4.8 4.8 0 0 1 6.4 0M8 12v.1M2.5 2.5l11 11"
    case know = "M8 2.5l6 10.5H2z M8 6.5v3M8 11.2v.1"
    case wait = "M2.3 8A5.7 5.7 0 1 1 13.7 8A5.7 5.7 0 1 1 2.3 8z M8 4.8V8l2.2 1.6"
    case lock = "M5 7h6a1.5 1.5 0 0 1 1.5 1.5v3.5a1.5 1.5 0 0 1-1.5 1.5h-6a1.5 1.5 0 0 1-1.5-1.5v-3.5a1.5 1.5 0 0 1 1.5-1.5z M5.5 7V5a2.5 2.5 0 0 1 5 0v2"

    @MainActor private static var paths: [PocketIcon: Path] = [:]
    @MainActor var path: Path {
        if let known = Self.paths[self] { return known }
        let path = SVGPath.path(rawValue)
        Self.paths[self] = path
        return path
    }

    /// The icon before a button's word, where the mock draws one.
    static func of(_ verb: Pocket.Verb) -> PocketIcon? {
        switch verb {
        case .pause: return .pause
        case .resume: return .play
        case .stop: return .stop
        case .conversation: return .terminal
        default: return nil
        }
    }
}

struct PocketIconView: View {
    let icon: PocketIcon
    var size: CGFloat = 14
    @ScaledMetric(relativeTo: .body) private var unit: CGFloat = 1

    init(_ icon: PocketIcon, size: CGFloat = 14) {
        self.icon = icon
        self.size = size
    }

    var body: some View {
        let size = size * unit
        icon.path.applying(CGAffineTransform(scaleX: size / 16, y: size / 16))
            .stroke(style: StrokeStyle(lineWidth: 1.6 * size / 16, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The mock's `.btn` on these pages: 40 points tall on a phone, 34 on an iPad, the
/// small ones 34 on both; a target of 44.
struct PocketButtonStyle: ButtonStyle {
    var look: Pocket.Button.Look = .plain
    var small = false
    /// In a heading its word is as heavy as the heading's.
    var weight: Font.Weight = .regular

    func makeBody(configuration: Configuration) -> some View { Drawn(configuration: configuration, style: self) }

    private struct Drawn: View {
        let configuration: ButtonStyleConfiguration
        let style: PocketButtonStyle
        @Environment(\.isEnabled) private var enabled
        @Environment(\.pocketWide) private var wide

        var body: some View {
            configuration.label
                .ink(style.small ? 11.5 : 12.5, style.weight)
                .foregroundStyle(ink)
                .padding(.horizontal, style.small ? 9 : 13).padding(.vertical, style.small ? 4 : 8)
                .frame(minHeight: style.small || wide ? 34 : 40)
                .background(RoundedRectangle(cornerRadius: 7).fill(fill))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(stroke, lineWidth: 1))
                .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
                .contentShape(Rectangle().inset(by: -5))
        }

        private var ink: Color {
            switch style.look {
            case .primary: return InboxInk.accentInk
            case .plain: return InboxInk.ink
            case .ghost: return InboxInk.muted
            case .danger: return InboxInk.redInk
            }
        }

        private var fill: Color {
            switch style.look {
            case .primary: return InboxInk.accentSoft
            case .plain: return InboxInk.soft
            case .ghost, .danger: return configuration.isPressed ? InboxInk.soft : .clear
            }
        }

        private var stroke: Color {
            switch style.look {
            case .primary: return InboxInk.accentLine
            case .plain: return InboxInk.line2
            case .ghost: return .clear
            case .danger: return InboxInk.redLine
            }
        }
    }
}

/// A button as Core says it: its icon, its word, and why it is off.
struct PocketButton: View {
    let button: Pocket.Button
    var small = false
    let press: (Pocket.Verb) -> Void

    var body: some View {
        Button { press(button.verb) } label: {
            HStack(spacing: 6) {
                if let icon = PocketIcon.of(button.verb) { PocketIconView(icon) }
                Text(button.title)
            }
        }
        .buttonStyle(PocketButtonStyle(look: button.look, small: small))
        .disabled(button.off != nil)
        .accessibilityHint(button.off ?? "")
        .accessibilityIdentifier("pocket.button.\(button.title)")
    }
}

struct PocketButtons: View {
    let buttons: [Pocket.Button]
    var small = false
    let press: (Pocket.Verb) -> Void

    var body: some View {
        InboxFlow { ForEach(buttons) { PocketButton(button: $0, small: small, press: press) } }
    }
}
