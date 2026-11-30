import LampBoardCore
import SwiftUI

// The approved mocks of the team pages (4-role-lifecycle, 5-caps-and-usage): their
// own colours, buttons, boxes and lamps, drawn to their measures and to no others.

enum CrewInk {
    static let faint = Color(hub: 0x8E9BA6)
    static let accentInk = Color(hub: 0xCFE2F4)
    static let accentLine = Color(hub: 0x33526F)
    static let accentHover = Color(hub: 0x2A4259)
    static let hover = Color(hub: 0x2C343B)
    static let redInk = Color(hub: 0xF7C2BB)
    static let redSoft = Color(hub: 0x3A2224)
    static let redLine = Color(hub: 0x5A3034)
    static let greenSoft = Color(hub: 0x1C3326)
    static let greenLine = Color(hub: 0x2B5038)
    static let amberSoft = Color(hub: 0x3B3020)
    static let amberLine = Color(hub: 0x5B4423)
    static let badBox = Color(hub: 0x231A1C)
    static let goodBox = Color(hub: 0x16211B)
    static let warnBox = Color(hub: 0x221E17)
    static let termBox = Color(hub: 0x101418)
    static let termInk = Color(hub: 0xD3DADF)
    static let stopped = Color(hub: 0xE14B42)
    static let rowHover = Color.white.opacity(0.035)

    static func tone(_ tone: CrewWords.Tone) -> Color {
        switch tone {
        case .plain: return HubPalette.muted
        case .held: return accentInk
        case .working, .awaiting: return HubPalette.amberInk
        case .failed: return redInk
        }
    }

    static func heat(_ heat: CrewWords.Heat) -> Color {
        switch heat {
        case .plain: return HubPalette.greenInk
        case .hot: return HubPalette.amberInk
        case .over: return redInk
        }
    }
}

extension View {
    /// Words that wrap at the mock's line of 1.4.
    func crewWords(_ size: CGFloat, _ weight: Font.Weight = .regular) -> some View {
        css(size, weight, lines: nil).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
    }
}

/// `.btn` and its kinds: `.sm` is 3×8 and 11.5, `.acts .btn` 7×12 and 12.5.
struct CrewButtonStyle: ButtonStyle {
    enum Kind { case plain, primary, ghost, warn, danger, on }
    enum Place { case plain, small, acts }
    var kind: Kind = .plain
    var place: Place = .plain

    func makeBody(configuration: Configuration) -> some View { Drawn(configuration: configuration, style: self) }

    private struct Drawn: View {
        let configuration: ButtonStyleConfiguration
        let style: CrewButtonStyle
        @Environment(\.isEnabled) private var enabled
        @State private var hovering = false

        private var size: (text: CGFloat, x: CGFloat, y: CGFloat) {
            switch style.place {
            case .plain: return (12, 10, 6)
            case .small: return (11.5, 8, 3)
            case .acts: return (12.5, 12, 7)
            }
        }

        var body: some View {
            configuration.label.css(size.text)
                .foregroundStyle(ink)
                .padding(.horizontal, size.x + 1).padding(.vertical, size.y + 1)
                .background(RoundedRectangle(cornerRadius: 7).fill(fill))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(stroke, lineWidth: 1))
                .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
                .contentShape(RoundedRectangle(cornerRadius: 7))
                .onHover { hovering = $0 }
                .fixedSize()
        }

        private var over: Bool { hovering && enabled }

        private var ink: Color {
            switch style.kind {
            case .primary, .on: return CrewInk.accentInk
            case .ghost: return over ? HubPalette.ink : HubPalette.muted
            case .warn, .danger: return CrewInk.redInk
            case .plain: return HubPalette.ink
            }
        }

        private var fill: Color {
            switch style.kind {
            case .primary: return over ? CrewInk.accentHover : HubPalette.accentSoft
            case .on: return HubPalette.accentSoft
            case .ghost: return over ? HubPalette.soft : .clear
            case .warn: return CrewInk.redSoft
            case .danger: return over ? CrewInk.redSoft : .clear
            case .plain: return over ? CrewInk.hover : HubPalette.soft
            }
        }

        private var stroke: Color {
            switch style.kind {
            case .primary, .on: return CrewInk.accentLine
            case .ghost: return .clear
            case .warn, .danger: return CrewInk.redLine
            case .plain: return HubPalette.line2
            }
        }
    }
}

extension View {
    func crew(_ kind: CrewButtonStyle.Kind = .plain, _ place: CrewButtonStyle.Place = .plain) -> some View {
        buttonStyle(CrewButtonStyle(kind: kind, place: place))
    }
}

/// `.lamp`: a role's lamps are a session's and five more.
struct CrewLamp: View {
    let lamp: CrewWords.Lamp
    var size: CGFloat = 12

    var body: some View {
        Group {
            switch lamp {
            case .idle: Circle().strokeBorder(MockLamp.color(.idle), lineWidth: 2)
            case .off: Circle().strokeBorder(MockLamp.color(.idle), style: StrokeStyle(lineWidth: 2, dash: [2, 2])).opacity(0.6)
            case .working: Circle().fill(MockLamp.color(.working))
            case .awaiting: Circle().fill(MockLamp.color(.awaiting))
            case .ready: Circle().fill(MockLamp.color(.ready))
            case .waiting: Circle().fill(MockLamp.color(.waiting))
            case .paused: Circle().strokeBorder(MockLamp.color(.waiting), lineWidth: 2)
            case .stopped: Circle().fill(CrewInk.stopped)
            case .ghost: Circle().strokeBorder(HubPalette.accent, style: StrokeStyle(lineWidth: 2, dash: [3, 2]))
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(lamp.rawValue)
    }
}

/// The mock's icons (`IC`), on its 16-point grid.
enum CrewIcon {
    case pause, play, stop, log, know, wait, off, check, cross, file, box, gauge, dots, plus, search

    var path: Path {
        Path { p in
            func line(_ points: [(CGFloat, CGFloat)], close: Bool = false) {
                guard let first = points.first else { return }
                p.move(to: CGPoint(x: first.0, y: first.1))
                for q in points.dropFirst() { p.addLine(to: CGPoint(x: q.0, y: q.1)) }
                if close { p.closeSubpath() }
            }
            func round(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) { p.addRoundedRect(in: CGRect(x: x, y: y, width: w, height: h), cornerSize: CGSize(width: r, height: r)) }
            switch self {
            case .pause: line([(5.5, 3.5), (5.5, 12.5)]); line([(10.5, 3.5), (10.5, 12.5)])
            case .play: line([(5, 3.2), (12.5, 8), (5, 12.8)], close: true)
            case .stop: round(4, 4, 8, 8, 1.5)
            case .log: round(2, 3, 12, 10, 1.5); line([(4.5, 6.5), (6.5, 8), (4.5, 9.5)]); line([(8, 10), (11, 10)])
            case .know: line([(8, 2.5), (14, 13), (2, 13)], close: true); line([(8, 6.5), (8, 9.5)]); line([(8, 11.2), (8, 11.3)])
            case .wait: p.addEllipse(in: CGRect(x: 2.3, y: 2.3, width: 11.4, height: 11.4)); line([(8, 4.8), (8, 8), (10.2, 9.6)])
            case .off:
                p.addArc(center: CGPoint(x: 8, y: 12.2), radius: 8, startAngle: .degrees(-135), endAngle: .degrees(-45), clockwise: false)
                p.move(to: CGPoint(x: 4.8, y: 9)); p.addQuadCurve(to: CGPoint(x: 11.2, y: 9), control: CGPoint(x: 8, y: 6.2))
                line([(8, 12), (8, 12.1)]); line([(2.5, 2.5), (13.5, 13.5)])
            case .check: line([(3, 8.5), (6, 11.5), (13, 4.5)])
            case .cross: line([(4, 4), (12, 12)]); line([(12, 4), (4, 12)])
            case .file: line([(4, 2), (9, 2), (12, 5), (12, 14), (4, 14)], close: true); line([(9, 2), (9, 5), (12, 5)]); line([(6, 8.5), (10, 8.5)]); line([(6, 11), (10, 11)])
            case .box: round(2.5, 5, 11, 9, 1); p.addRect(CGRect(x: 2, y: 2.5, width: 12, height: 2.5)); line([(6.5, 8), (9.5, 8)])
            case .gauge:
                p.addArc(center: CGPoint(x: 8, y: 9.6), radius: 5.8, startAngle: .degrees(161), endAngle: .degrees(19), clockwise: false)
                line([(8, 11), (10.5, 7)])
            case .dots: for x in [3.5, 8, 12.5] as [CGFloat] { p.addEllipse(in: CGRect(x: x - 1, y: 7, width: 2, height: 2)) }
            case .plus: line([(8, 3), (8, 13)]); line([(3, 8), (13, 8)])
            case .search: p.addEllipse(in: CGRect(x: 2.5, y: 2.5, width: 9, height: 9)); line([(10.5, 10.5), (13.5, 13.5)])
            }
        }
    }
}

struct CrewGlyph: View {
    let icon: CrewIcon
    var size: CGFloat = 14
    var body: some View {
        icon.path.applying(CGAffineTransform(scaleX: size / 16, y: size / 16))
            .stroke(style: StrokeStyle(lineWidth: 1.6 * size / 16, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
    }
}

/// A button's words with its icon before them, 6 apart.
struct CrewLabel: View {
    let text: String
    var icon: CrewIcon?
    var body: some View {
        HStack(spacing: 6) {
            if let icon { CrewGlyph(icon: icon) }
            if !text.isEmpty { Text(text) }
        }
    }
}

/// A control of the mock that lampd has no verb for: drawn as the button would be, off,
/// and no button at all, so nothing can be pressed and nothing pretends (BRIEF rule 3,
/// D222's gate). Its reason is on the page beside it, and on hover.
struct CrewOffControl: View {
    let title: String
    let why: String
    var ghost = false

    var body: some View {
        Text(title).css(11.5)
            .foregroundStyle(ghost ? HubPalette.muted : HubPalette.ink)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 7).fill(ghost ? Color.clear : HubPalette.soft))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(ghost ? Color.clear : HubPalette.line2, lineWidth: 1))
            .opacity(0.45)
            .fixedSize()
            .help(why)
            .accessibilityLabel("\(title), not available: \(why)")
    }
}
