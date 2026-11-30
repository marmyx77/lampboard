import LampBoardCore
import SwiftUI
import UIKit

// The approved Inbox mock's own colours, lines, buttons and icons (inbox-mock v3,
// the phone): at the default text size the Inbox is drawn to these measures, and
// every word of it grows with the person's text size.

enum InboxInk {
    private static func hex(_ value: UInt32) -> Color { Color(RGBA(hex: value)) }
    static let window = Theme.window, panel = Theme.panel, soft = Theme.soft, line = Theme.line
    static let ink = Theme.ink, muted = Theme.muted, accent = Theme.accent, accentSoft = Theme.accentSoft
    static let ink2 = hex(0xC9D1D7)
    static let faint = hex(0x7C8893)
    static let line2 = hex(0x3A434B)
    static let accentInk = hex(0xCFE2F4)
    static let accentLine = hex(0x33526F)
    static let amber = hex(0xE9B04A), amberInk = hex(0xF3D59B), amberSoft = hex(0x3B3020)
    static let red = hex(0xEF7466), redInk = hex(0xF7C2BB), redSoft = hex(0x3A2224), redLine = hex(0x5A3034)
    static let green = hex(0x5CC082), greenInk = hex(0xA6DDB9), greenSoft = hex(0x1C3326), greenLine = hex(0x2B5038)
    static let badBox = hex(0x231A1C)
    static let goodBox = hex(0x16211B)
    static let onHot = hex(0x1B1206)
    static let onBad = hex(0x2A0F0C)
    static let bubble = hex(0xE3EEF8)
    static let proposedDetail = hex(0xB4C9DD)
    static let strip = hex(0x1B2733)
    static let command = accentInk

    static func tone(_ tone: InboxList.Tone) -> Color {
        switch tone {
        case .bad: return redInk
        case .good: return greenInk
        case .due: return amberInk
        case .plain: return faint
        }
    }
}

/// The mock's text: `size` points at the default text size, on a line of `line`
/// times it, as the browser lays it out.
private struct InkText: ViewModifier {
    let size: CGFloat
    let weight: Font.Weight
    let line: CGFloat
    let mono: Bool
    @ScaledMetric(relativeTo: .body) private var unit: CGFloat = 1
    @Environment(\.displayScale) private var scale

    func body(content: Content) -> some View {
        let size = size * unit
        let natural = mono ? UIFont.monospacedSystemFont(ofSize: size, weight: .regular).lineHeight : UIFont.systemFont(ofSize: size).lineHeight
        // A text is as tall as a whole number of pixels: what is added to it is not counted on top.
        let drawn = (natural * scale).rounded(.up) / scale
        content
            .font(.system(size: size, weight: weight, design: mono ? .monospaced : .default))
            .lineSpacing(max(0, size * line - natural))
            .padding(.vertical, (size * line - drawn) / 2)
    }
}

extension View {
    /// Words that wrap.
    func ink(_ size: CGFloat, _ weight: Font.Weight = .regular, line: CGFloat = 1.4, mono: Bool = false) -> some View {
        modifier(InkText(size: size, weight: weight, line: line, mono: mono))
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// One line, cut at its end.
    func inkLine(_ size: CGFloat, _ weight: Font.Weight = .regular, line: CGFloat = 1.4) -> some View {
        lineLimit(1).truncationMode(.tail).modifier(InkText(size: size, weight: weight, line: line, mono: false))
    }

    /// The mock's `.trip`, `.prior`, `.steps`, `.sheet`: a panel with an edge.
    func inboxBox(_ fill: Color = InboxInk.panel, _ edge: Color = InboxInk.line2, radius: CGFloat = 9) -> some View {
        background(RoundedRectangle(cornerRadius: radius).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(edge, lineWidth: 1))
    }
}

/// The mock's `.btn`, with a finger's own height (`.papp .btn{min-height:38px}`)
/// and a target of 44.
struct InboxButtonStyle: ButtonStyle {
    enum Kind { case plain, primary, ghost, on, link, quiet }
    var kind: Kind = .plain
    var size: CGFloat = 12
    var x: CGFloat = 10
    var y: CGFloat = 6
    /// The bare small ones: the filters, the links in a line.
    var small = false

    /// `.acts .btn`.
    static func acts(_ kind: Kind = .plain) -> InboxButtonStyle { InboxButtonStyle(kind: kind, size: 12.5, x: 12, y: 7) }
    static func filter(on: Bool) -> InboxButtonStyle { InboxButtonStyle(kind: on ? .on : .plain, size: 11.5, x: 8, y: 3) }

    func makeBody(configuration: Configuration) -> some View { Drawn(configuration: configuration, style: self) }

    private struct Drawn: View {
        let configuration: ButtonStyleConfiguration
        let style: InboxButtonStyle
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .ink(style.size)
                .foregroundStyle(ink)
                .padding(.horizontal, style.x + 1).padding(.vertical, style.y + 1)
                .frame(minHeight: 38)
                .background(RoundedRectangle(cornerRadius: 7).fill(fill))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(stroke, lineWidth: 1))
                .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
                .contentShape(Rectangle().inset(by: -3))
        }

        private var ink: Color {
            switch style.kind {
            case .primary, .on: return InboxInk.accentInk
            case .ghost, .quiet: return InboxInk.muted
            case .link: return InboxInk.accent
            case .plain: return InboxInk.ink
            }
        }

        private var fill: Color {
            switch style.kind {
            case .primary, .on: return InboxInk.accentSoft
            case .ghost: return configuration.isPressed ? InboxInk.soft : .clear
            case .plain, .link, .quiet: return InboxInk.soft
            }
        }

        private var stroke: Color {
            switch style.kind {
            case .primary: return InboxInk.accentLine
            case .ghost: return .clear
            case .plain, .on, .link, .quiet: return InboxInk.line2
            }
        }
    }
}

extension ItemButton {
    /// How it is drawn: an address is drawn as one.
    var kind: InboxButtonStyle.Kind {
        // A change to read is a button; any other address is drawn as one.
        if case .link(let url) = act { return ItemLink.isPullRequest(url) ? .plain : .link }
        switch style {
        case .primary: return .primary
        case .plain: return .plain
        case .ghost: return .ghost
        }
    }
}

/// A link in a line of words: `.goes button`, `.st a`.
struct InboxLinkStyle: ButtonStyle {
    var size: CGFloat = 11.5
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.ink(size).foregroundStyle(InboxInk.accent).opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Rectangle().inset(by: -10))
    }
}

/// The mock's icons, by their own path data, 14 points.
enum InboxIcon: String {
    case tray = "M2 9.5l1.8-6h8.4l1.8 6v3a1 1 0 0 1-1 1H3a1 1 0 0 1-1-1z M2 9.5h3.5l1 1.5h3l1-1.5H14"
    case search = "M2.5 7A4.5 4.5 0 1 1 11.5 7A4.5 4.5 0 1 1 2.5 7z M10.5 10.5l3 3"
    case decide = "M8 14V8M8 8L3.5 4M8 8l4.5-4M3.5 7V4h3M9.5 4h3v3"
    case act = "M5 2.5h6a2.5 2.5 0 0 1 2.5 2.5v6a2.5 2.5 0 0 1-2.5 2.5h-6a2.5 2.5 0 0 1-2.5-2.5v-6a2.5 2.5 0 0 1 2.5-2.5z M5.5 8.2l1.8 1.8 3.4-3.8"
    case know = "M8 2.5l6 10.5H2z M8 6.5v3M8 11.2v.1"
    case wait = "M2.3 8A5.7 5.7 0 1 1 13.7 8A5.7 5.7 0 1 1 2.3 8z M8 4.8V8l2.2 1.6"
    case moon = "M13 9.6A5.5 5.5 0 0 1 6.4 3a5.5 5.5 0 1 0 6.6 6.6z"
    case check = "M3 8.5l3 3 7-7"
    case chevron = "M6 3.5L10.5 8 6 12.5"
    case clip = "M12.5 7.5l-5 5a3 3 0 0 1-4.3-4.3l5.6-5.5a2 2 0 0 1 2.9 2.9L6.3 11a1 1 0 0 1-1.5-1.4l4.7-4.6"
    case send = "M8 13V3.5M3.8 7.5L8 3.3l4.2 4.2"
    case terminal = "M3.5 3h9a1.5 1.5 0 0 1 1.5 1.5v7a1.5 1.5 0 0 1-1.5 1.5h-9a1.5 1.5 0 0 1-1.5-1.5v-7a1.5 1.5 0 0 1 1.5-1.5z M4.5 6.5L6.5 8l-2 1.5M8 10h3"

    @MainActor private static var paths: [InboxIcon: Path] = [:]
    @MainActor var path: Path {
        if let known = Self.paths[self] { return known }
        let path = SVGPath.path(rawValue)
        Self.paths[self] = path
        return path
    }

    static func of(_ icon: InboxList.Icon) -> InboxIcon {
        switch icon {
        case .decide: return .decide
        case .do: return .act
        case .know: return .know
        case .wait: return .wait
        case .moon: return .moon
        case .check: return .check
        }
    }
}

struct InboxIconView: View {
    let icon: InboxIcon
    var size: CGFloat = 14
    @ScaledMetric(relativeTo: .body) private var unit: CGFloat = 1
    init(_ icon: InboxIcon, size: CGFloat = 14) {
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

/// The mock's three dots.
struct InboxDots: View {
    @ScaledMetric(relativeTo: .body) private var unit: CGFloat = 1
    var body: some View {
        let size = 14 * unit, r = size / 16
        Canvas { context, _ in
            for x in [3.5, 8.0, 12.5] {
                let box = CGRect(x: (x - 1.8) * r, y: 6.2 * r, width: 3.6 * r, height: 3.6 * r)
                context.fill(Path(ellipseIn: box), with: .foreground)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The mock's `kbd`.
struct InboxKey: View {
    let key: String
    @ScaledMetric(relativeTo: .body) private var unit: CGFloat = 1
    init(_ key: String) { self.key = key }
    var body: some View {
        Text(key).font(.system(size: 10.5 * unit)).foregroundStyle(InboxInk.muted).fixedSize()
            .padding(.leading, 5).padding(.vertical, 1).padding(.bottom, 1)
            .frame(width: 22 * unit, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 4).fill(InboxInk.line2))
            .overlay(RoundedRectangle(cornerRadius: 3).fill(InboxInk.soft).padding(EdgeInsets(top: 1, leading: 1, bottom: 2, trailing: 1)))
            .overlay(alignment: .leading) {
                Text(key).font(.system(size: 10.5 * unit)).foregroundStyle(InboxInk.muted).fixedSize().padding(.leading, 5).padding(.bottom, 1)
            }
            .accessibilityHidden(true)
    }
}

/// The lamp beside an agent's name: filled when it runs, dotted when it does not.
struct InboxLamp: View {
    let status: SessionStatus?
    var body: some View {
        Group {
            switch status {
            case nil: Circle().strokeBorder(Color(LightPalette.lamp(.idle)), style: StrokeStyle(lineWidth: 2, dash: [2, 2])).opacity(0.6)
            case .idle?: Circle().strokeBorder(Color(LightPalette.lamp(.idle)), lineWidth: 2)
            case let status?: Circle().fill(Theme.lamp(status))
            }
        }
        .frame(width: 9, height: 9)
        .accessibilityHidden(true)
    }
}

/// The browser's own disclosure triangle.
struct InboxDisclosure: View {
    let open: Bool
    var body: some View {
        Path { p in
            p.move(to: .zero); p.addLine(to: CGPoint(x: 6.6, y: 3.9)); p.addLine(to: CGPoint(x: 0, y: 7.8)); p.closeSubpath()
        }
        .fill().frame(width: 6.6, height: 7.8).rotationEffect(.degrees(open ? 90 : 0)).frame(width: 7, height: 8, alignment: .leading)
        .accessibilityHidden(true)
    }
}

/// `text-wrap: balance`: as few lines as the width allows, and no wider than they need.
struct InboxBalanced: Layout {
    private func width(_ view: LayoutSubview, _ most: CGFloat) -> CGFloat {
        let height = view.sizeThatFits(ProposedViewSize(width: most, height: nil)).height
        let whole = view.sizeThatFits(ProposedViewSize(width: .infinity, height: nil))
        guard whole.width > most else { return min(whole.width, most) }
        var low: CGFloat = 0, high = most
        while high - low > 0.5 {
            let middle = (low + high) / 2
            if view.sizeThatFits(ProposedViewSize(width: middle, height: nil)).height > height + 0.5 { low = middle } else { high = middle }
        }
        return high
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let view = subviews.first else { return .zero }
        return view.sizeThatFits(ProposedViewSize(width: width(view, proposal.width ?? .infinity), height: nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

/// A row whose last items sit at the right, after an empty one that takes the rest;
/// what does not fit goes on the next line, as the mock's flex row does.
struct InboxTopLayout: Layout {
    var spacing: CGFloat = 8

    struct Trailing: LayoutValueKey { static let defaultValue = false }

    private struct Line { var items: [(index: Int, size: CGSize)] = []; var width: CGFloat = 0; var height: CGFloat = 0; var gapAt: Int? }

    private func lines(_ views: Subviews, _ width: CGFloat) -> [Line] {
        var out: [Line] = [], line = Line(), gap = false
        for index in views.indices {
            var size = views[index].sizeThatFits(.unspecified)
            if size.width > width { size = views[index].sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            // The empty item before the buttons has its own gap, as in the mock's flex row.
            let first = !gap && views[index][Trailing.self]
            let before = (line.items.isEmpty ? 0 : spacing) + (first ? (line.items.isEmpty ? 0 : spacing) : 0)
            if !line.items.isEmpty, line.width + before + size.width > width + 0.5 {
                if first { gap = true }
                out.append(line)
                line = Line()
            } else if first {
                line.gapAt = line.items.count
                gap = true
            }
            line.width += (line.items.isEmpty ? 0 : before) + size.width
            line.height = max(line.height, size.height)
            line.items.append((index, size))
        }
        return line.items.isEmpty ? out : out + [line]
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 620
        let all = lines(subviews, width)
        return CGSize(width: width, height: all.map(\.height).reduce(0, +) + spacing * CGFloat(max(all.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in lines(subviews, bounds.width) {
            var x = bounds.minX
            for (place, item) in line.items.enumerated() {
                if place > 0 { x += spacing }
                if line.gapAt == place { x = max(x, bounds.maxX - trailing(line, from: place)) }
                subviews[item.index].place(at: CGPoint(x: x, y: y + (line.height - item.size.height) / 2), proposal: ProposedViewSize(item.size))
                x += item.size.width
            }
            y += line.height + spacing
        }
    }

    private func trailing(_ line: Line, from place: Int) -> CGFloat {
        let sizes = line.items[place...].map(\.size.width)
        return sizes.reduce(0, +) + spacing * CGFloat(max(sizes.count - 1, 0))
    }
}

/// At most 88% of the line, as the mock's bubble.
struct InboxBubble: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width.map { $0 * 0.88 }, height: nil)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// Buttons side by side, wrapping onto the next line when they do not fit.
struct InboxFlow: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6
    var trailing = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let lines = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = lines.map { $0.width }.max() ?? 0
        let height = lines.reduce(0) { $0 + $1.height } + lineSpacing * CGFloat(max(lines.count - 1, 0))
        return CGSize(width: proposal.width.map { min($0, width) } ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in arrange(width: bounds.width, subviews: subviews) {
            var x = trailing ? bounds.maxX - line.width : bounds.minX
            for index in line.indices {
                let size = measure(subviews[index], bounds.width)
                subviews[index].place(at: CGPoint(x: x, y: y + (line.height - size.height) / 2),
                                      proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height))
                x += min(size.width, bounds.width) + spacing
            }
            y += line.height + lineSpacing
        }
    }

    private func measure(_ view: LayoutSubview, _ width: CGFloat) -> CGSize {
        let own = view.sizeThatFits(.unspecified)
        return own.width <= width ? own : view.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }

    private struct Line { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Line] {
        var lines: [Line] = [], line = Line()
        for index in subviews.indices {
            let size = measure(subviews[index], width)
            let itemWidth = min(size.width, width)
            if !line.indices.isEmpty, line.width + spacing + itemWidth > width + 0.5 {
                lines.append(line)
                line = Line()
            }
            line.width += (line.indices.isEmpty ? 0 : spacing) + itemWidth
            line.height = max(line.height, size.height)
            line.indices.append(index)
        }
        if !line.indices.isEmpty { lines.append(line) }
        return lines
    }
}
