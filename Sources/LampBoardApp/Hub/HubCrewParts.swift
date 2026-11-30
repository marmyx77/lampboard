import LampBoardCore
import SwiftUI

// The parts the team pages are made of, as the approved mocks draw them (`HubCrewStyle`).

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
    /// Beside the title, quieter.
    var hint: String? = nil
    @ViewBuilder var trailing: () -> Trailing
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(title).css(12.5, .semibold)
                if let hint { Text(hint).css(12).foregroundStyle(HubPalette.muted) }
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
            HStack(spacing: 8, content: content).font(.system(size: 12.5)).foregroundStyle(HubPalette.muted).frame(minHeight: MockLine.box(12.5))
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
    /// Under a fake home, «<mark> <label>» for a click of real events (`click` wish).
    var mark: String?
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
                .clickMark(mark.map { "\($0) \(choice.label)" })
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

extension View {
    /// Where a test's click of real events lands, found by these words (`click` wish);
    /// nothing at all outside a fake home, and no hover card.
    func clickMark(_ words: String?) -> some View {
        background(TooltipAnchor(holder: TooltipAnchor.Holder(), words: Tooltip.isObserved ? words ?? "" : ""))
    }
}
