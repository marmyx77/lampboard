import AppKit
import LampBoardCore
import SwiftUI

// The approved parity mock's own colours, lines and icons (mock 6 and 7, kit.css):
// these pages are drawn to these measures and to no others.

enum RecInk {
    static let faint = Color(hub: 0x8E9BA6)
    static let accentInk = Color(hub: 0xCFE2F4)
    static let accentLine = Color(hub: 0x33526F)
    static let hover = Color.white.opacity(0.035)
    static let buttonHover = Color(hub: 0x2C343B)
    static let primaryHover = Color(hub: 0x2A4259)
    static let amberLine = Color(hub: 0x5B4423)
    static let redInk = Color(hub: 0xF7C2BB)
    static let redSoft = Color(hub: 0x3A2224)
    static let redLine = Color(hub: 0x5A3034)
    static let greenSoft = Color(hub: 0x1C3326)
    static let greenLine = Color(hub: 0x2B5038)
    static let badBox = Color(hub: 0x231A1C)
    static let goodBox = Color(hub: 0x16211B)
    static let warnBox = Color(hub: 0x221E17)
    static let terminal = Color(hub: 0x101418)
    static let terminalInk = Color(hub: 0xD3DADF)
    static let lampIdle = Color(hub: 0x9E9E9E)
    static let lampWorking = Color(hub: 0xFABF29)
    static let lampWaiting = Color(hub: 0x6BA8FA)
    static let lampStopped = Color(hub: 0xE14B42)

    static func tone(_ tone: RecurringWords.Tone, plain: Color = HubPalette.muted) -> Color {
        switch tone {
        case .bad: return redInk
        case .warn: return HubPalette.amberInk
        case .good: return HubPalette.greenInk
        case .plain: return plain
        }
    }
}

/// The mock's icons, by their own path data.
enum RecIcon: String {
    case know = "M8 2.5l6 10.5H2z M8 6.5v3M8 11.2v.1"
    case off = "M2.5 6.5a8 8 0 0 1 11 0M4.8 9a4.8 4.8 0 0 1 6.4 0M8 12v.1M2.5 2.5l11 11"
    case wait = "M2.3 8A5.7 5.7 0 1 1 13.7 8A5.7 5.7 0 1 1 2.3 8z M8 4.8V8l2.2 1.6"
    case pause = "M5.5 3.5v9M10.5 3.5v9"
    case play = "M5 3.2l7.5 4.8L5 12.8z"
    case loop = "M3 8a5 5 0 0 1 8.7-3.4L13 6M13 2.8V6H9.8M13 8a5 5 0 0 1-8.7 3.4L3 10M3 13.2V10h3.2"
    case box = "M2.5 5h11v8a1 1 0 0 1-1 1h-9a1 1 0 0 1-1-1z M2 2.5h12V5H2z M6.5 8h3"
    case check = "M3 8.5l3 3 7-7"
    case down = "M3.5 6L8 10.5 12.5 6"
    case info = "M2.3 8A5.7 5.7 0 1 1 13.7 8A5.7 5.7 0 1 1 2.3 8z M8 7.4v3.6M8 5v.1"
    case search = "M2.5 7A4.5 4.5 0 1 1 11.5 7A4.5 4.5 0 1 1 2.5 7z M10.5 10.5l3 3"
    case folder = "M2 4.5a1 1 0 0 1 1-1h3l1.5 1.5H13a1 1 0 0 1 1 1V12a1 1 0 0 1-1 1H3a1 1 0 0 1-1-1z"
    case link = "M6.5 9.5l3-3M7 4.5l1.2-1.2a3 3 0 0 1 4.3 4.3L11.3 9M9 11.5l-1.2 1.2a3 3 0 0 1-4.3-4.3L4.7 7"
    case file = "M4 2h5l3 3v9H4z M9 2v3h3M6 8.5h4M6 11h4"
    case team = "M5.8 5A2.2 2.2 0 1 1 10.2 5A2.2 2.2 0 1 1 5.8 5z M3.5 13a4.5 4.3 0 0 1 9 0"
    case plus = "M8 3v10M3 8h10"
    case lock = "M5 7h6a1.5 1.5 0 0 1 1.5 1.5v3.5a1.5 1.5 0 0 1-1.5 1.5h-6a1.5 1.5 0 0 1-1.5-1.5v-3.5a1.5 1.5 0 0 1 1.5-1.5z M5.5 7V5a2.5 2.5 0 0 1 5 0v2"
    case send = "M8 13V3.5M3.8 7.5L8 3.3l4.2 4.2"
    case tick = "M5 2.5h6a2.5 2.5 0 0 1 2.5 2.5v6a2.5 2.5 0 0 1-2.5 2.5h-6a2.5 2.5 0 0 1-2.5-2.5v-6a2.5 2.5 0 0 1 2.5-2.5z M5.5 8.2l1.8 1.8 3.4-3.8"
    case cross = "M4 4l8 8M12 4l-8 8"

    @MainActor private static var paths: [RecIcon: Path] = [:]
    /// Read once: parsing is no redraw's work.
    @MainActor var path: Path {
        if let known = Self.paths[self] { return known }
        let path = RecPath.read(rawValue)
        Self.paths[self] = path
        return path
    }

    init(_ icon: RecurringList.Note.Icon) {
        switch icon {
        case .know: self = .know
        case .off: self = .off
        case .wait: self = .wait
        case .pause: self = .pause
        case .loop: self = .loop
        case .box: self = .box
        case .check: self = .check
        case .info: self = .info
        }
    }
}

struct RecIconView: View {
    let icon: RecIcon
    var size: CGFloat = 14
    var line: CGFloat = 1.6
    init(_ icon: RecIcon, size: CGFloat = 14, line: CGFloat = 1.6) {
        self.icon = icon
        self.size = size
        self.line = line
    }
    var body: some View {
        icon.path.applying(CGAffineTransform(scaleX: size / 16, y: size / 16))
            .stroke(style: StrokeStyle(lineWidth: line * size / 16, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
    }
}

/// SVG path data drawn as a `Path`: the commands the mock's icons use.
enum RecPath {
    static func read(_ data: String) -> Path {
        var path = Path(), at = CGPoint.zero, start = CGPoint.zero, tokens = Tokens(data)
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
                let large = tokens.flag(), sweep = tokens.flag(), end = point(tokens.number(), tokens.number())
                arc(&path, from: at, to: end, radius: r, large: large, sweep: sweep)
                at = end
            case "z":
                path.closeSubpath()
                at = start
            default: return path
            }
        }
        return path
    }

    private static func arc(_ path: inout Path, from a: CGPoint, to b: CGPoint, radius: CGFloat, large: Bool, sweep: Bool) {
        let dx = (b.x - a.x) / 2, dy = (b.y - a.y) / 2, half = hypot(dx, dy)
        guard half > 0 else { return }
        // A chord longer than the circle's own width makes the circle grow to it.
        let r = max(radius, half), lift = sqrt(max(0, r * r - half * half)) * (large == sweep ? -1 : 1)
        let c = CGPoint(x: (a.x + b.x) / 2 - lift * dy / half, y: (a.y + b.y) / 2 + lift * dx / half)
        path.addArc(center: c, radius: r, startAngle: .radians(atan2(a.y - c.y, a.x - c.x)), endAngle: .radians(atan2(b.y - c.y, b.x - c.x)), clockwise: !sweep)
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
            if text[i].isLetter {
                i += 1
                return text[i - 1]
            }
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
                if c == "." {
                    if dot { break }
                    dot = true
                }
                guard c == "-" || c == "." || c.isNumber else { break }
                out.append(c)
                i += 1
            }
            return CGFloat(Double(out) ?? 0)
        }
    }
}

/// `.btn` and its kinds: at rest, in `.acts` (12.5 points, 7×12), small (11.5, 3×8).
struct RecButtonStyle: ButtonStyle {
    enum Kind { case plain, primary, ghost, danger, on }
    enum Size { case acts, base, small }
    var kind: Kind = .plain
    var size: Size = .acts

    func makeBody(configuration: Configuration) -> some View { Drawn(configuration: configuration, kind: kind, size: size) }

    private struct Drawn: View {
        let configuration: ButtonStyleConfiguration
        let kind: Kind
        let size: Size
        @Environment(\.isEnabled) private var enabled
        @State private var hovering = false

        var body: some View {
            configuration.label.css(size == .small ? 11.5 : size == .base ? 12 : 12.5)
                .foregroundStyle(ink)
                .padding(.horizontal, size == .small ? 9 : size == .base ? 11 : 13).padding(.vertical, size == .small ? 4 : size == .base ? 7 : 8)
                .background(RoundedRectangle(cornerRadius: 7).fill(fill))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(stroke, lineWidth: 1))
                .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
                .contentShape(RoundedRectangle(cornerRadius: 7))
                .onHover { hovering = $0 }
                .fixedSize()
        }

        private var ink: Color {
            switch kind {
            case .primary, .on: return RecInk.accentInk
            case .ghost: return hovering && enabled ? HubPalette.ink : HubPalette.muted
            case .danger: return RecInk.redInk
            case .plain: return HubPalette.ink
            }
        }
        private var fill: Color {
            let over = hovering && enabled
            switch kind {
            case .primary: return over ? RecInk.primaryHover : HubPalette.accentSoft
            case .on: return HubPalette.accentSoft
            case .ghost: return over ? HubPalette.soft : .clear
            case .danger: return over ? RecInk.redSoft : .clear
            case .plain: return over ? RecInk.buttonHover : HubPalette.soft
            }
        }
        private var stroke: Color {
            switch kind {
            case .primary, .on: return RecInk.accentLine
            case .ghost: return .clear
            case .danger: return RecInk.redLine
            case .plain: return HubPalette.line2
            }
        }
    }
}

extension View {
    /// Off, with why under the pointer.
    func why(_ why: String?) -> some View { disabled(why != nil).help(why ?? "") }
    /// Words that wrap at the mock's line.
    func wraps(_ size: CGFloat, _ weight: Font.Weight = .regular) -> some View {
        css(size, weight, lines: nil).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
    }
}

/// `.lamp`, 10 points, for a routine.
struct RecLamp: View {
    let lamp: RecurringWords.Lamp
    var size: CGFloat = 10
    var body: some View {
        Group {
            switch lamp {
            case .idle: Circle().strokeBorder(RecInk.lampIdle, lineWidth: 2)
            case .draft: Circle().strokeBorder(RecInk.lampIdle, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0, 4])).opacity(0.6)
            case .working: Circle().fill(RecInk.lampWorking)
            case .paused: Circle().strokeBorder(RecInk.lampWaiting, lineWidth: 2)
            case .stopped: Circle().fill(RecInk.lampStopped)
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(lamp.rawValue)
    }
}

/// `.tag`.
struct RecTag: View {
    let text: String
    var tone: RecurringWords.Tone = .plain
    var info = false
    var body: some View {
        Text(text).css(11, .semibold).foregroundStyle(ink).padding(.horizontal, 6).padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 5).fill(fill)).fixedSize()
    }
    private var ink: Color { info ? RecInk.accentInk : RecInk.tone(tone, plain: HubPalette.inkSoft) }
    private var fill: Color {
        if info { return HubPalette.accentSoft }
        switch tone {
        case .plain: return HubPalette.soft
        case .good: return RecInk.greenSoft
        case .warn: return HubPalette.amberSoft
        case .bad: return RecInk.redSoft
        }
    }
}

/// `.note`: an icon, a bold line, a paragraph, buttons.
struct RecNote<Buttons: View>: View {
    let tone: RecurringWords.Tone
    let icon: RecIcon
    let title: String
    var text: String = ""
    @ViewBuilder var buttons: () -> Buttons
    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            RecIconView(icon).foregroundStyle(ink).frame(width: 16, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).wraps(12.5, .semibold).foregroundStyle(ink)
                if !text.isEmpty { Text(text).wraps(12).foregroundStyle(HubPalette.muted) }
                if Buttons.self != EmptyView.self { HStack(spacing: 6) { buttons() }.padding(.top, 6) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 9).fill(fill))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(line, lineWidth: 1))
        .frame(maxWidth: 640, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
    private var ink: Color { tone == .plain ? HubPalette.ink : RecInk.tone(tone) }
    private var fill: Color {
        switch tone {
        case .plain: return HubPalette.panel
        case .bad: return RecInk.badBox
        case .warn: return RecInk.warnBox
        case .good: return RecInk.goodBox
        }
    }
    private var line: Color {
        switch tone {
        case .plain: return HubPalette.line2
        case .bad: return RecInk.redLine
        case .warn: return RecInk.amberLine
        case .good: return RecInk.greenLine
        }
    }
}

extension RecNote where Buttons == EmptyView {
    init(_ note: RecurringList.Note) {
        self.init(tone: note.tone, icon: RecIcon(note.icon), title: note.title, text: note.text) { EmptyView() }
    }
}
extension RecNote {
    init(_ note: RecurringList.Note, @ViewBuilder buttons: @escaping () -> Buttons) {
        self.init(tone: note.tone, icon: RecIcon(note.icon), title: note.title, text: note.text, buttons: buttons)
    }
}
