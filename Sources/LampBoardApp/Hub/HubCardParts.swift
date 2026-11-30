import AppKit
import LampBoardCore
import SwiftUI

// What the cards of the requests are made of, to the approved mock's own measures (kit.css,
// 1-request-cards.css).

enum CardInk {
    static let window = HubPalette.window
    static let warnBox = Color(hub: 0x221E17)
    static let amberLine = Color(hub: 0x5B4423)
    static let hover = Color.white.opacity(0.035)
    static let termInk = Color(hub: 0xD3DADF)
    static let termBack = Color(hub: 0x101418)
}

/// The mock's `.btn` where a card puts it: in `.two`, in `.acts`, small, pressed, dangerous.
struct CardButtonStyle: ButtonStyle {
    enum Kind { case plain, primary, ghost, danger, warn, good, bad, on }
    enum Size { case two, acts, small }
    var kind: Kind = .plain
    var size: Size = .acts

    func makeBody(configuration: Configuration) -> some View { Drawn(configuration: configuration, style: self) }

    private struct Drawn: View {
        let configuration: ButtonStyleConfiguration
        let style: CardButtonStyle
        @Environment(\.isEnabled) private var enabled
        @State private var hovering = false

        var body: some View {
            let (font, x, y): (CGFloat, CGFloat, CGFloat) = switch style.size {
            case .two: (13, 14, 9)
            case .acts: (12.5, 12, 7)
            case .small: (11.5, 8, 3)
            }
            configuration.label.ink(font)
                .foregroundStyle(ink)
                .padding(.horizontal, x + 1).padding(.vertical, y + 1)
                .background(RoundedRectangle(cornerRadius: 7).fill(fill))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(edge, lineWidth: 1))
                .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
                .contentShape(RoundedRectangle(cornerRadius: 7))
                .onHover { hovering = $0 }
                .fixedSize()
        }

        private var over: Bool { hovering && enabled }
        private var ink: Color {
            switch style.kind {
            case .primary, .on: return InboxInk.accentInk
            case .ghost: return over ? HubPalette.ink : HubPalette.muted
            case .danger, .warn, .bad: return InboxInk.redInk
            case .good: return HubPalette.greenInk
            case .plain: return HubPalette.ink
            }
        }
        private var fill: Color {
            switch style.kind {
            case .primary: return over ? InboxInk.accentHover : HubPalette.accentSoft
            case .on: return HubPalette.accentSoft
            case .ghost: return over ? HubPalette.soft : .clear
            case .danger: return over ? InboxInk.redSoft : .clear
            case .warn, .bad: return InboxInk.redSoft
            case .good: return InboxInk.greenSoft
            case .plain: return over ? InboxInk.hover : HubPalette.soft
            }
        }
        private var edge: Color {
            switch style.kind {
            case .primary, .on: return InboxInk.accentLine
            case .ghost: return .clear
            case .danger, .warn, .bad: return InboxInk.redLine
            case .good: return InboxInk.greenLine
            case .plain: return HubPalette.line2
            }
        }
    }
}

/// `.ck`: a box to tick, or a round one.
struct CardMark: View {
    let on: Bool
    var round = false
    var body: some View {
        let fill = on ? HubPalette.accent : CardInk.window, edge = on ? HubPalette.accent : HubPalette.line2
        Group {
            if round { Circle().fill(fill).overlay(Circle().strokeBorder(edge, lineWidth: 1.5)) }
            else { RoundedRectangle(cornerRadius: 5).fill(fill).overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(edge, lineWidth: 1.5)) }
        }
            .overlay { if on { CardTick().foregroundStyle(CardInk.window) } }
            .frame(width: 18, height: 18)
    }
}

/// The check at 12 points, its stroke 2.4 sixteenths.
struct CardTick: View {
    var body: some View {
        InboxIcon.check.path.applying(CGAffineTransform(scaleX: 0.75, y: 0.75))
            .stroke(style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)).frame(width: 12, height: 12)
    }
}

/// `.pickrow`: a mark, a label, what is beside it, a line under it.
struct CardPickRow: View {
    let id: String
    let title: String
    var detail: String?
    /// At the right: the proposal's word, or a plain one.
    var proposal = false
    var beside: String?
    let on: Bool
    var round = false
    let press: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: press) {
            HStack(alignment: .top, spacing: 10) {
                VStack(spacing: 0) { CardMark(on: on, round: round) }.frame(height: InboxLine.box(13))
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .center, spacing: 10) {
                        Text(title).words(13).frame(maxWidth: .infinity, alignment: .leading)
                        if proposal { Text("agent's proposal").ink(11).foregroundStyle(InboxInk.accentInk).fixedSize() }
                        else if let beside { Text(beside).ink(12).foregroundStyle(HubPalette.muted).fixedSize() }
                    }
                    if let detail { Text(detail).words(12).foregroundStyle(on ? InboxInk.proposedDetail : HubPalette.muted) }
                }
            }
            .foregroundStyle(HubPalette.ink)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 7).fill(on ? HubPalette.accentSoft : hovering ? CardInk.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .accessibilityIdentifier("hub.card.\(id)").measured("pick " + title + "#" + id)
        .accessibilityLabel([title, detail, proposal ? "agent's proposal" : beside].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

/// `.box2` with its head and its foot.
struct CardBox<Head: View, Content: View, Foot: View>: View {
    var top: CGFloat = 14
    @ViewBuilder let head: () -> Head
    @ViewBuilder let content: () -> Content
    @ViewBuilder let foot: () -> Foot

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let head = self.head(), foot = self.foot()
            if Head.self != EmptyView.self {
                HStack(spacing: 8) { head }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 9)
                CardLine()
            }
            content()
            if Foot.self != EmptyView.self {
                CardLine()
                HStack(spacing: 8) { foot }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 9)
            }
        }
        .padding(1)
        .inboxBox(HubPalette.panel, HubPalette.line, radius: 10)
        .measured("box \(Head.self)")
        .padding(.top, top)
    }
}

struct CardLine: View {
    var body: some View { Rectangle().fill(HubPalette.line).frame(height: 1) }
}

/// `.note`: what is said over a card.
struct CardNoteBox<Acts: View>: View {
    let note: CardNote
    @ViewBuilder let acts: () -> Acts

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            InboxIconView(icon).foregroundStyle(ink).frame(width: 16, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(note.title).words(12.5, .semibold).foregroundStyle(ink).accessibilityIdentifier("hub.card.note")
                if !note.text.isEmpty { Text(note.text).words(12).foregroundStyle(HubPalette.muted) }
                if Acts.self != EmptyView.self { acts().padding(.top, 6) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .inboxBox(fill, edge)
        .measured("note " + note.title)
        .padding(.top, 12)
        .accessibilityElement(children: .contain)
    }

    private var icon: InboxIcon {
        switch note.icon { case .know: return .know; case .wait: return .wait; case .moon: return .moon; case .check: return .check }
    }
    private var ink: Color {
        switch note.tone { case .plain: return HubPalette.ink; case .bad: return InboxInk.redInk; case .warn: return HubPalette.amberInk; case .good: return HubPalette.greenInk }
    }
    private var fill: Color {
        switch note.tone { case .plain: return HubPalette.panel; case .bad: return InboxInk.badBox; case .warn: return CardInk.warnBox; case .good: return InboxInk.goodBox }
    }
    private var edge: Color {
        switch note.tone { case .plain: return HubPalette.line2; case .bad: return InboxInk.redLine; case .warn: return CardInk.amberLine; case .good: return InboxInk.greenLine }
    }
}

/// `.err`, `.hint`, `.lk`.
struct CardError: View {
    let text: String
    var body: some View {
        Text(text).words(12).foregroundStyle(InboxInk.redInk).measured("error " + text).padding(.top, 4).accessibilityIdentifier("hub.card.error")
    }
}

struct CardHint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).words(12).foregroundStyle(HubPalette.muted) }
}

/// `.fi`: a line to write. The words are the desk's, so that a redraw never loses one.
struct CardTextField: View {
    let id: String
    let text: String
    var hint = ""
    var bad = false
    var width: CGFloat?
    let label: String
    let write: (String) -> Void
    var submit: () -> Void = {}
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: Binding(get: { text }, set: write), prompt: Text(hint).foregroundColor(InboxInk.faint))
            .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(HubPalette.ink).focused($focused)
            .onSubmit(submit)
            .frame(height: InboxLine.box(13))
            .padding(.horizontal, 10).padding(.vertical, 7)
            .frame(maxWidth: width ?? .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 7).fill(CardInk.window))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(focused ? HubPalette.accent : bad ? HubPalette.red : HubPalette.line2, lineWidth: focused ? 2 : 1))
            .accessibilityIdentifier("hub.card.field.\(id)").accessibilityLabel(label).measured("field " + id)
    }
}

/// `.fa`: several lines, at least two.
struct CardTextArea: View {
    let id: String
    let text: String
    var hint = ""
    var bad = false
    let label: String
    let write: (String) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: Binding(get: { text }, set: write), prompt: Text(hint).foregroundColor(InboxInk.faint), axis: .vertical)
            .textFieldStyle(.plain).font(.system(size: 13)).lineSpacing(InboxLine.box(13, 1.45) - MockLine.natural(13, .regular)).lineLimit(2...12)
            .foregroundStyle(HubPalette.ink).focused($focused)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 7).fill(CardInk.window))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(focused ? HubPalette.accent : bad ? HubPalette.red : HubPalette.line2, lineWidth: focused ? 2 : 1))
            .accessibilityIdentifier("hub.card.field.\(id)").accessibilityLabel(label).measured("field " + id)
    }
}

/// `.tag`.
struct CardTag: View {
    enum Tone { case plain, good, bad, warn, info }
    let text: String
    var tone = Tone.plain
    var body: some View {
        Text(text).ink(11, .semibold).foregroundStyle(ink).padding(.horizontal, 6).padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 5).fill(fill)).fixedSize()
    }
    private var ink: Color {
        switch tone { case .plain: return HubPalette.inkSoft; case .good: return HubPalette.greenInk; case .bad: return InboxInk.redInk; case .warn: return HubPalette.amberInk; case .info: return InboxInk.accentInk }
    }
    private var fill: Color {
        switch tone { case .plain: return HubPalette.soft; case .good: return InboxInk.greenSoft; case .bad: return InboxInk.redSoft; case .warn: return HubPalette.amberSoft; case .info: return HubPalette.accentSoft }
    }
}
