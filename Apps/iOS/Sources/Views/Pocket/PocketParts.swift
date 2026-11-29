import LampBoardCore
import SwiftUI

// The mock's boxes, rows, tags and bars (mock 8), shared by the project's pages.

extension View {
    /// `.gc`: a card.
    func pocketCard() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 13).padding(.horizontal, 14)
            .inboxBox(InboxInk.panel, InboxInk.line, radius: 12)
    }
}

/// `.lst`: rows in one box, a line between them.
struct PocketList<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .padding(1)
            .inboxBox(InboxInk.panel, InboxInk.line, radius: 12)
            .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

struct PocketRule: View {
    var body: some View { Rectangle().fill(InboxInk.line).frame(height: 1) }
}

/// `.lrow`: a title, a small line, a value at the right, an arrow.
struct PocketRow: View {
    let title: String
    let text: String
    var value: String?
    var ink: Color = InboxInk.muted
    let id: String
    let press: () -> Void

    var body: some View {
        Button(action: press) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).ink(13.5).foregroundStyle(InboxInk.ink)
                    Text(text).ink(12).foregroundStyle(ink)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let value { Text(value).inkLine(12.5).monospacedDigit().foregroundStyle(InboxInk.muted).layoutPriority(1) }
                PocketIconView(.chevron, size: 11).foregroundStyle(PocketInk.faint).frame(width: 14, alignment: .leading)
            }
            .padding(.vertical, 11).padding(.horizontal, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }
}

/// `.li2`: a line only read, with something at its right.
struct PocketLine<Trailing: View>: View {
    let title: String
    let text: String
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).ink(13).foregroundStyle(InboxInk.ink)
                Text(text).ink(12).foregroundStyle(InboxInk.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            trailing
        }
        .padding(.vertical, 9).padding(.horizontal, 12)
        // Its button stays one of its own: combined, a tap on the line went to its words.
        .accessibilityElement(children: .contain)
    }
}

/// `.h3b`.
struct PocketHeading: View {
    let title: String
    var body: some View {
        Text(title).ink(13, .semibold).foregroundStyle(InboxInk.ink).accessibilityAddTraits(.isHeader)
    }
}

struct PocketTag: View {
    enum Kind { case plain, info, good, warn, bad }
    let text: String
    var kind: Kind = .plain

    var body: some View {
        Text(text).inkLine(11, .semibold).foregroundStyle(ink)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 5).fill(fill))
            .fixedSize()
    }

    private var ink: Color {
        switch kind {
        case .plain: return InboxInk.ink2
        case .info: return InboxInk.accentInk
        case .good: return InboxInk.greenInk
        case .warn: return InboxInk.amberInk
        case .bad: return InboxInk.redInk
        }
    }

    private var fill: Color {
        switch kind {
        case .plain: return InboxInk.soft
        case .info: return InboxInk.accentSoft
        case .good: return InboxInk.greenSoft
        case .warn: return InboxInk.amberSoft
        case .bad: return InboxInk.redSoft
        }
    }
}

/// `.meter`: how much of it, and the mark where the person is warned.
struct PocketMeter: View {
    let share: Double
    var color: Color = InboxInk.accent
    var warnAt: Double?

    var body: some View {
        GeometryReader { box in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4).fill(InboxInk.soft)
                RoundedRectangle(cornerRadius: 4).fill(color).frame(width: box.size.width * min(1, max(0, share)))
            }
            .frame(height: 8)
            .overlay(alignment: .leading) {
                if let warnAt { RoundedRectangle(cornerRadius: 1).fill(InboxInk.ink2).frame(width: 2, height: 14).offset(x: box.size.width * warnAt - 1) }
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}

/// `.note`: what is wrong, and what to do about it.
struct PocketNote<Buttons: View>: View {
    enum Kind { case plain, bad, warn }
    let kind: Kind
    let icon: PocketIcon
    let title: String
    let text: String
    @ViewBuilder let buttons: Buttons

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            PocketIconView(icon).foregroundStyle(ink).frame(width: 16, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).ink(12.5, .semibold).foregroundStyle(ink)
                if !text.isEmpty { Text(text).ink(12).foregroundStyle(InboxInk.muted) }
                buttons.padding(.top, 6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 10).padding(.horizontal, 12)
        .inboxBox(fill, stroke)
        .accessibilityElement(children: .contain)
    }

    private var ink: Color {
        switch kind {
        case .plain: return InboxInk.ink
        case .bad: return InboxInk.redInk
        case .warn: return InboxInk.amberInk
        }
    }

    private var fill: Color {
        switch kind {
        case .plain: return InboxInk.panel
        case .bad: return InboxInk.badBox
        case .warn: return PocketInk.warnBox
        }
    }

    private var stroke: Color {
        switch kind {
        case .plain: return InboxInk.line2
        case .bad: return InboxInk.redLine
        case .warn: return PocketInk.amberLine
        }
    }
}

extension PocketNote where Buttons == EmptyView {
    init(kind: Kind, icon: PocketIcon, title: String, text: String) {
        self.init(kind: kind, icon: icon, title: title, text: text) { EmptyView() }
    }
}

/// `.skel`: what is not read yet.
struct PocketSkeleton: View {
    let lines: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(0..<lines, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 6) {
                    RoundedRectangle(cornerRadius: 5).fill(InboxInk.soft).frame(height: 10)
                    GeometryReader { box in RoundedRectangle(cornerRadius: 5).fill(InboxInk.soft).frame(width: box.size.width * 0.62) }.frame(height: 8)
                }
            }
        }
        .padding(.vertical, 14).padding(.horizontal, 16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading")
        .accessibilityIdentifier("pocket.loading")
    }
}

/// `.seg`.
struct PocketSegments<Value: Hashable>: View {
    let values: [Value]
    let title: (Value) -> String
    @Binding var chosen: Value
    let id: String

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(values.enumerated()), id: \.element) { place, value in
                if place > 0 { Rectangle().fill(InboxInk.line2).frame(width: 1) }
                Button { chosen = value } label: {
                    Text(title(value)).inkLine(12)
                        .foregroundStyle(value == chosen ? InboxInk.accentInk : InboxInk.ink)
                        .padding(.horizontal, 9).padding(.vertical, 6)
                        .background(value == chosen ? InboxInk.accentSoft : InboxInk.soft)
                        .contentShape(Rectangle().inset(by: -6))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(value == chosen ? .isSelected : [])
                .accessibilityIdentifier("pocket.\(id).\(title(value))")
            }
        }
        .fixedSize()
        .padding(1)
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(InboxInk.line2, lineWidth: 1))
    }
}

/// `.mk`: the machine's letter.
struct PocketMark: View {
    let mark: String
    var body: some View {
        if !mark.isEmpty {
            Text(mark).font(.system(size: 10, weight: .semibold)).foregroundStyle(PocketInk.faint)
                .padding(.horizontal, 5).frame(height: 16)
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(InboxInk.line2, lineWidth: 1))
        }
    }
}
