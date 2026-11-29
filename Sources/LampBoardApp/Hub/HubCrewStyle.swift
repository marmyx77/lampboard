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

/// `.note`: what the page has to say, with what can be done about it.
struct CrewNote<Actions: View>: View {
    enum Look { case plain, bad, warn, good }
    var look: Look = .plain
    let icon: CrewIcon
    let title: String
    var text = ""
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            CrewGlyph(icon: icon).foregroundStyle(ink).padding(.top, 2).frame(width: 16, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).crewWords(12.5, .semibold).foregroundStyle(ink)
                if !text.isEmpty { Text(text).crewWords(12).foregroundStyle(HubPalette.muted) }
                HStack(spacing: 6, content: actions).padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 9).fill(fill))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(stroke, lineWidth: 1))
        .frame(maxWidth: 640, alignment: .leading)
        .padding(.top, 12)
        .accessibilityElement(children: .contain)
    }

    private var ink: Color {
        switch look {
        case .plain: return HubPalette.ink
        case .bad: return CrewInk.redInk
        case .warn: return HubPalette.amberInk
        case .good: return HubPalette.greenInk
        }
    }
    private var fill: Color {
        switch look {
        case .plain: return HubPalette.panel
        case .bad: return CrewInk.badBox
        case .warn: return CrewInk.warnBox
        case .good: return CrewInk.goodBox
        }
    }
    private var stroke: Color {
        switch look {
        case .plain: return HubPalette.line2
        case .bad: return CrewInk.redLine
        case .warn: return CrewInk.amberLine
        case .good: return CrewInk.greenLine
        }
    }
}

extension CrewNote where Actions == EmptyView {
    init(look: Look = .plain, icon: CrewIcon, title: String, text: String = "") {
        self.init(look: look, icon: icon, title: title, text: text) { EmptyView() }
    }
}

/// `.box2`: a panel with a heading line and rows.
struct CrewBox<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(1)
            .background(RoundedRectangle(cornerRadius: 10).fill(HubPalette.panel))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(HubPalette.line, lineWidth: 1))
            .frame(maxWidth: 640, alignment: .leading)
            .padding(.top, 14)
    }
}

/// `.bh` / `.bf`: a box's heading, and its foot.
struct CrewBoxHead<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: () -> Trailing
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(title).css(12.5, .semibold)
                Spacer(minLength: 8)
                trailing()
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            CrewRule()
        }
    }
}

struct CrewRule: View { var body: some View { Rectangle().fill(HubPalette.line).frame(height: 1) } }

struct CrewBoxFoot<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(spacing: 0) {
            CrewRule()
            HStack(spacing: 8, content: content).css(12.5, lines: nil).foregroundStyle(HubPalette.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).padding(.vertical, 9)
        }
    }
}

/// `.li2`: a line of a box, its small line under it, its buttons at the right.
struct CrewRow<Trailing: View>: View {
    let title: String
    var small: String?
    var first = true
    @ViewBuilder var trailing: () -> Trailing
    var body: some View {
        VStack(spacing: 0) {
            if !first { CrewRule() }
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).crewWords(13)
                    if let small { Text(small).crewWords(12).foregroundStyle(HubPalette.muted) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 6, content: trailing)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
        }
    }
}

extension CrewRow where Trailing == EmptyView {
    init(title: String, small: String? = nil, first: Bool = true) { self.init(title: title, small: small, first: first) { EmptyView() } }
}

/// `.tag`.
struct CrewTag: View {
    let text: String
    var look = ""
    var body: some View {
        Text(text).css(11, .semibold).padding(.horizontal, 6).padding(.vertical, 1)
            .foregroundStyle(look == "good" ? HubPalette.greenInk : look == "warn" ? HubPalette.amberInk : look == "bad" ? CrewInk.redInk : look == "info" ? CrewInk.accentInk : HubPalette.inkSoft)
            .background(RoundedRectangle(cornerRadius: 5).fill(look == "good" ? CrewInk.greenSoft : look == "warn" ? CrewInk.amberSoft : look == "bad" ? CrewInk.redSoft
                                                                : look == "info" ? HubPalette.accentSoft : HubPalette.soft))
            .fixedSize()
    }
}

/// `.fi`: a field of one line.
struct CrewField: View {
    let label: String
    @Binding var text: String
    var width: CGFloat?
    var wrong = false
    var onSubmit: () -> Void = {}
    @FocusState private var focused: Bool
    var body: some View {
        TextField("", text: $text, prompt: Text(label).foregroundColor(CrewInk.faint))
            .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(HubPalette.ink)
            .focused($focused).onSubmit(onSubmit)
            .padding(.horizontal, 10).frame(height: 32)
            .frame(width: width)
            .frame(maxWidth: width == nil ? .infinity : nil)
            .background(RoundedRectangle(cornerRadius: 7).fill(HubPalette.window))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(focused ? HubPalette.accent : wrong ? HubPalette.red : HubPalette.line2, lineWidth: focused ? 2 : 1))
            .accessibilityLabel(label)
    }
}

/// `.fs1`: a choice of one.
struct CrewPick<Value: Hashable>: View {
    let label: String
    @Binding var value: Value
    let choices: [(value: Value, label: String)]
    var body: some View {
        Menu {
            Picker("", selection: $value) { ForEach(choices, id: \.value) { Text($0.label).tag($0.value) } }.labelsHidden().pickerStyle(.inline)
        } label: {
            HStack(spacing: 6) {
                Text(choices.first { $0.value == value }?.label ?? "—").font(.system(size: 13)).foregroundStyle(HubPalette.ink).lineLimit(1)
                Spacer(minLength: 4)
                MockChevron(open: true).foregroundStyle(HubPalette.ink).scaleEffect(0.85)
            }
            .padding(.leading, 10).padding(.trailing, 6).frame(height: 32).frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 7).fill(HubPalette.window))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(HubPalette.line2, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .accessibilityLabel(label).accessibilityValue(choices.first { $0.value == value }?.label ?? "")
    }
}

/// `.fld`: its label over the control.
struct CrewLabelled<Content: View>: View {
    let label: String
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).css(12).foregroundStyle(HubPalette.muted)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// `.sw`: on or off.
struct CrewSwitch: View {
    let label: String
    let on: Bool
    let press: () -> Void
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: press) {
            ZStack(alignment: on ? .trailing : .leading) {
                Capsule().fill(on ? HubPalette.accent : HubPalette.soft)
                Capsule().strokeBorder(on ? HubPalette.accent : HubPalette.line2, lineWidth: 1)
                Circle().fill(on ? HubPalette.window : HubPalette.muted).frame(width: 14, height: 14).padding(3)
            }
            .frame(width: 34, height: 20).contentShape(Capsule()).opacity(enabled ? 1 : 0.45)
        }
        .buttonStyle(.plain).accessibilityLabel(label).accessibilityValue(on ? "on" : "off").accessibilityAddTraits(.isToggle)
    }
}

/// `.seg`: a few choices in one frame.
struct CrewSegments: View {
    let choices: [(id: String, label: String)]
    let value: String
    let press: (String) -> Void
    var y: CGFloat = 6
    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(choices.enumerated()), id: \.element.id) { index, choice in
                if index > 0 { Rectangle().fill(HubPalette.line2).frame(width: 1) }
                Button { press(choice.id) } label: {
                    Text(choice.label).css(12).padding(.horizontal, 9).padding(.vertical, y)
                        .foregroundStyle(choice.id == value ? CrewInk.accentInk : HubPalette.ink)
                        .background(choice.id == value ? HubPalette.accentSoft : HubPalette.soft)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(choice.id == value ? .isSelected : [])
            }
        }
        .padding(1)
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(HubPalette.line2, lineWidth: 1))
        .fixedSize()
    }
}

/// `.skel`: what is being read.
struct CrewSkeleton: View {
    var rows = 5
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(0..<rows, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 6) {
                    RoundedRectangle(cornerRadius: 5).fill(HubPalette.soft).frame(height: 10)
                    GeometryReader { geo in RoundedRectangle(cornerRadius: 5).fill(HubPalette.soft).frame(width: geo.size.width * 0.62, height: 8) }.frame(height: 8)
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .accessibilityLabel("Loading")
    }
}

/// `.toast`: what was just done, with its way back.
struct CrewToast: View {
    let text: String
    let undo: (() -> Void)?
    let close: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Text(text).crewWords(12.5)
            if let undo { Button("Undo", action: undo).crew(.ghost, .small) } else { Button("Close", action: close).crew(.ghost, .small) }
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10).fill(HubPalette.panel))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(HubPalette.line2, lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 16, y: 12)
        .padding(.bottom, 18).padding(.horizontal, 16)
        .accessibilityElement(children: .contain).accessibilityIdentifier("hub.crew.toast")
    }
}
