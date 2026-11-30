import AppKit
import LampBoardCore
import SwiftUI

// The approved Inbox mock's own colours, lines, buttons and icons (inbox-mock v3):
// the Inbox is drawn to these measures and to no others.

enum InboxInk {
    static let faint = Color(hub: 0x7C8893)
    static let accentInk = Color(hub: 0xCFE2F4)
    static let accentLine = Color(hub: 0x33526F)
    static let accentHover = Color(hub: 0x2A4259)
    static let hover = Color(hub: 0x2C343B)
    static let redInk = Color(hub: 0xF7C2BB)
    static let redSoft = Color(hub: 0x3A2224)
    static let redLine = Color(hub: 0x5A3034)
    static let greenSoft = Color(hub: 0x1C3326)
    static let greenLine = Color(hub: 0x2B5038)
    static let badBox = Color(hub: 0x231A1C)
    static let goodBox = Color(hub: 0x16211B)
    static let onHot = Color(hub: 0x1B1206)
    static let onBad = Color(hub: 0x2A0F0C)
    static let bubble = Color(hub: 0xE3EEF8)
    static let proposedDetail = Color(hub: 0xB4C9DD)
    static let strip = Color(hub: 0x1B2733)
    static let rowHover = Color.white.opacity(0.03)

    static func tone(_ tone: InboxList.Tone) -> Color {
        switch tone {
        case .bad: return redInk
        case .good: return HubPalette.greenInk
        case .due: return HubPalette.amberInk
        case .plain: return faint
        }
    }
}

extension View {
    /// The mock's text: `size`, `weight` and a line of `line` times the size.
    func ink(_ size: CGFloat, _ weight: Font.Weight = .regular, line: CGFloat = 1.4, lines: Int? = 1) -> some View {
        css(size, weight, lines: lines, box: InboxLine.box(size, line))
    }

    /// Words that wrap, at the mock's line.
    func words(_ size: CGFloat, _ weight: Font.Weight = .regular, line: CGFloat = 1.4) -> some View {
        ink(size, weight, line: line, lines: nil).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
    }
}

enum InboxLine {
    /// A line as the browser lays it out, in 64ths of a point.
    static func box(_ size: CGFloat, _ line: CGFloat = 1.4) -> CGFloat { (size * line * 64).rounded(.down) / 64 }
}

/// `.btn` and its kinds, at the size its place gives it.
struct InboxButtonStyle: ButtonStyle {
    enum Kind { case plain, primary, ghost, on, link, quiet, pressed, warn }
    var kind: Kind = .plain
    var size: CGFloat = 12
    var x: CGFloat = 10
    var y: CGFloat = 6
    /// Only an icon: as tall as it.
    var bare = false

    /// `.acts .btn`, `.filt .btn`.
    static func acts(_ kind: Kind = .plain, bare: Bool = false) -> InboxButtonStyle { InboxButtonStyle(kind: kind, size: 12.5, x: 12, y: 7, bare: bare) }
    static func filter(on: Bool) -> InboxButtonStyle { InboxButtonStyle(kind: on ? .on : .plain, size: 11.5, x: 8, y: 3) }

    func makeBody(configuration: Configuration) -> some View { Drawn(configuration: configuration, style: self) }

    private struct Drawn: View {
        let configuration: ButtonStyleConfiguration
        let style: InboxButtonStyle
        @Environment(\.isEnabled) private var enabled
        @State private var hovering = false

        var body: some View {
            label
                .foregroundStyle(ink)
                .padding(.horizontal, style.x + 1).padding(.vertical, style.y + 1)
                .background(RoundedRectangle(cornerRadius: 7).fill(fill))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(stroke, lineWidth: 1))
                .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
                .contentShape(RoundedRectangle(cornerRadius: 7))
                .onHover { hovering = $0 }
                .fixedSize()
        }

        @ViewBuilder private var label: some View {
            if style.bare { configuration.label } else { configuration.label.ink(style.size) }
        }

        private var ink: Color {
            switch style.kind {
            case .primary, .on, .pressed: return InboxInk.accentInk
            case .warn: return InboxInk.redInk
            case .ghost: return hovering && enabled ? HubPalette.ink : HubPalette.muted
            case .link: return HubPalette.accent
            case .quiet: return HubPalette.muted
            case .plain: return HubPalette.ink
            }
        }

        private var fill: Color {
            let over = hovering && enabled
            switch style.kind {
            case .primary: return over ? InboxInk.accentHover : HubPalette.accentSoft
            case .on, .pressed: return HubPalette.accentSoft
            case .warn: return InboxInk.redSoft
            case .ghost: return over ? HubPalette.soft : .clear
            case .plain, .link, .quiet: return over ? InboxInk.hover : HubPalette.soft
            }
        }

        private var stroke: Color {
            switch style.kind {
            case .primary, .pressed: return InboxInk.accentLine
            case .warn: return InboxInk.redLine
            case .ghost: return .clear
            case .plain, .on, .link, .quiet: return HubPalette.line2
            }
        }
    }
}

extension ItemButton {
    /// How it is drawn: an address is drawn as one.
    @MainActor var kind: InboxButtonStyle.Kind {
        if case .link(let url) = act { return ItemLink.isPullRequest(url) ? .plain : .link }
        switch style {
        case .primary: return .primary
        case .plain: return .plain
        case .ghost: return .ghost
        }
    }
}

/// A link in a line of words: `.goes button`, `.tog button`.
struct InboxLinkStyle: ButtonStyle {
    var size: CGFloat = 11.5
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.ink(size).foregroundStyle(HubPalette.accent).opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Rectangle()).fixedSize()
    }
}

/// The mock's `kbd`, a block of its own: 10.5 points in a line of 14.7, edged.
struct InboxKey: View {
    let key: String
    /// As wide as its column, its letter at the left.
    var width: CGFloat?
    init(_ key: String, width: CGFloat? = nil) {
        self.key = key
        self.width = width
    }
    var body: some View {
        letter
            .background(RoundedRectangle(cornerRadius: 4).fill(HubPalette.line2))
            .overlay(RoundedRectangle(cornerRadius: 3).fill(HubPalette.soft).padding(EdgeInsets(top: 1, leading: 1, bottom: 2, trailing: 1)))
            .overlay(letter)
    }

    private var letter: some View {
        Text(key).font(.system(size: 10.5)).foregroundStyle(HubPalette.muted).fixedSize()
            .padding(.bottom, 1).padding(.horizontal, 5).frame(width: width, height: 17.7, alignment: .leading)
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
    case box = "M2.5 5h11v8a1 1 0 0 1-1 1h-9a1 1 0 0 1-1-1z M2 2.5h12V5H2z M6.5 8h3"
    case send = "M8 13V3.5M3.8 7.5L8 3.3l4.2 4.2"
    case terminal = "M3.5 3h9a1.5 1.5 0 0 1 1.5 1.5v7a1.5 1.5 0 0 1-1.5 1.5h-9a1.5 1.5 0 0 1-1.5-1.5v-7a1.5 1.5 0 0 1 1.5-1.5z M4.5 6.5L6.5 8l-2 1.5M8 10h3"

    /// Measured once each: parsing is not a redraw's work.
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
    init(_ icon: InboxIcon, size: CGFloat = 14) {
        self.icon = icon
        self.size = size
    }
    var body: some View {
        icon.path.applying(CGAffineTransform(scaleX: size / 16, y: size / 16))
            .stroke(style: StrokeStyle(lineWidth: 1.6 * size / 16, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
    }
}

/// The mock's three dots.
struct InboxDots: View {
    var body: some View {
        Canvas { context, _ in
            for x in [3.5, 8.0, 12.5] {
                let r = 14.0 / 16, box = CGRect(x: (x - 1) * r, y: 7 * r, width: 2 * r, height: 2 * r)
                context.fill(Path(ellipseIn: box.insetBy(dx: -0.8 * r, dy: -0.8 * r)), with: .foreground)
            }
        }
        .frame(width: 14, height: 14)
    }
}

/// SVG path data drawn as a `Path`: the few commands the mock's icons use.
enum SVGPath {
    static func path(_ data: String) -> Path {
        var path = Path(), at = CGPoint.zero, start = CGPoint.zero
        var tokens = Tokens(data)
        var command: Character = "M"
        while let next = tokens.next(after: command) {
            command = next
            let relative = command.isLowercase
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { relative ? CGPoint(x: at.x + x, y: at.y + y) : CGPoint(x: x, y: y) }
            switch Character(command.lowercased()) {
            case "m":
                at = point(tokens.number(), tokens.number())
                start = at
                path.move(to: at)
                command = relative ? "l" : "L"
            case "l":
                at = point(tokens.number(), tokens.number())
                path.addLine(to: at)
            case "h":
                let x = tokens.number()
                at.x = relative ? at.x + x : x
                path.addLine(to: at)
            case "v":
                let y = tokens.number()
                at.y = relative ? at.y + y : y
                path.addLine(to: at)
            case "a":
                let r = tokens.number()
                _ = tokens.number()
                _ = tokens.number()
                let large = tokens.flag(), sweep = tokens.flag()
                let end = point(tokens.number(), tokens.number())
                arc(&path, from: at, to: end, radius: r, large: large, sweep: sweep)
                at = end
            case "z":
                path.closeSubpath()
                at = start
            default:
                return path
            }
        }
        return path
    }

    private static func arc(_ path: inout Path, from a: CGPoint, to b: CGPoint, radius: CGFloat, large: Bool, sweep: Bool) {
        let dx = (b.x - a.x) / 2, dy = (b.y - a.y) / 2, half = hypot(dx, dy)
        guard half > 0 else { return }
        // A chord longer than the circle's own width makes the circle grow to it.
        let r = max(radius, half)
        let lift = sqrt(max(0, r * r - half * half)) * (large == sweep ? -1 : 1)
        let c = CGPoint(x: (a.x + b.x) / 2 - lift * dy / half, y: (a.y + b.y) / 2 + lift * dx / half)
        path.addArc(center: c, radius: r, startAngle: .radians(atan2(a.y - c.y, a.x - c.x)), endAngle: .radians(atan2(b.y - c.y, b.x - c.x)),
                    clockwise: !sweep)
    }

    private struct Tokens {
        private let text: [Character]
        private var i = 0
        init(_ data: String) { text = Array(data) }

        private mutating func skip() { while i < text.count, text[i] == " " || text[i] == "," { i += 1 } }

        /// The next command, or the one before again when a number comes.
        mutating func next(after last: Character) -> Character? {
            skip()
            guard i < text.count else { return nil }
            if text[i].isLetter { i += 1; return text[i - 1] }
            return last
        }

        mutating func flag() -> Bool {
            skip()
            defer { i += 1 }
            return i < text.count && text[i] == "1"
        }

        mutating func number() -> CGFloat {
            skip()
            var out = "", dot = false
            while i < text.count {
                let c = text[i]
                if c == "-", !out.isEmpty { break }
                if c == "." { if dot { break }; dot = true }
                guard c == "-" || c == "." || c.isNumber else { break }
                out.append(c)
                i += 1
            }
            return CGFloat(Double(out) ?? 0)
        }
    }
}

/// `text-wrap: balance`: as few lines as the width allows, and no wider than they need.
struct InboxBalanced: SwiftUI.Layout {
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

    func sizeThatFits(proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout CGFloat?) -> CGSize {
        guard let view = subviews.first else { return .zero }
        let width = width(view, proposal.width ?? .infinity)
        return view.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }

    func makeCache(subviews: LayoutSubviews) -> CGFloat? { nil }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout CGFloat?) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}
