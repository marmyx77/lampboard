import AppKit
import LampBoardCore
import SwiftUI

// The approved mock's own measures (cosa-sola.html), for the views drawn to
// match it pixel for pixel: its line height, its buttons, its lamps, its links.

extension View {
    /// The mock's text: `size` points, `weight`, and its line height of 1.4.
    /// One line sits in a box exactly that tall, its glyphs centred in it as a
    /// browser centres them (half the leading above, half below); several
    /// lines get the same leading between them.
    @ViewBuilder
    func css(_ size: CGFloat, _ weight: Font.Weight = .regular, lines: Int? = 1, box: CGFloat? = nil) -> some View {
        let natural = MockLine.natural(size, weight)
        let height = box ?? MockLine.box(size)
        if lines == 1 {
            self.font(.system(size: size, weight: weight)).lineLimit(1)
                .frame(height: height)
        } else {
            self.font(.system(size: size, weight: weight)).lineLimit(lines)
                .lineSpacing(height - natural)
                .padding(.vertical, (height - natural) / 2)
        }
    }
}

@MainActor
enum MockLine {
    private static var measured: [String: CGFloat] = [:]

    /// The height SwiftUI itself gives one line of the system font at `size`,
    /// measured once: what the leading is added to.
    static func natural(_ size: CGFloat, _ weight: Font.Weight = .regular) -> CGFloat {
        let key = "\(size)/\(weight)"
        if let known = measured[key] { return known }
        let host = NSHostingView(rootView: Text("Ag").font(.system(size: size, weight: weight)).fixedSize())
        let height = host.fittingSize.height
        measured[key] = height
        return height
    }

    /// `line-height: 1.4`, as the browser lays it out (in 64ths of a point).
    static func box(_ size: CGFloat) -> CGFloat { (size * 1.4 * 64).rounded(.down) / 64 }
}

/// `.btn`, `.btn.primary`, `.btn.ghost`: 12px, 6×10 padding, radius 7.
struct MockButtonStyle: ButtonStyle {
    enum Kind { case plain, primary, ghost }
    var kind: Kind = .plain
    /// A taller line, where the button holds more than its words.
    var box: CGFloat?

    func makeBody(configuration: Configuration) -> some View {
        MockButtonBody(configuration: configuration, kind: kind, box: box)
    }

    private struct MockButtonBody: View {
        let configuration: ButtonStyleConfiguration
        let kind: Kind
        let box: CGFloat?
        @Environment(\.isEnabled) private var enabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .css(12, box: box)
                .foregroundStyle(kind == .primary ? Color(hub: 0xCFE2F4) : kind == .ghost && !hovering ? HubPalette.muted : HubPalette.ink)
                .padding(.horizontal, 11).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 7).fill(fill))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(stroke, lineWidth: 1))
                .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
                .contentShape(RoundedRectangle(cornerRadius: 7))
                .onHover { hovering = $0 }
                .fixedSize()
        }

        private var fill: Color {
            switch kind {
            case .primary: return HubPalette.accentSoft
            case .ghost: return hovering ? HubPalette.soft : .clear
            case .plain: return hovering ? Color(hub: 0x2C343B) : HubPalette.soft
            }
        }

        private var stroke: Color {
            switch kind {
            case .primary: return Color(hub: 0x33526F)
            case .ghost: return .clear
            case .plain: return HubPalette.line2
            }
        }
    }
}

/// `.linkbtn`: the accent colour, no frame.
struct MockLinkStyle: ButtonStyle {
    var size: CGFloat = 12
    /// 500 in headings and the column's label, the text's own weight inside a sentence.
    var weight: Font.Weight = .medium
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.css(size, weight).foregroundStyle(HubPalette.accent)
            .opacity(configuration.isPressed ? 0.7 : 1).contentShape(Rectangle()).fixedSize()
    }
}

/// `.lamp`: 12 points, a ring for a conversation at rest, the hue for the others.
struct MockLamp: View {
    let status: SessionStatus
    var size: CGFloat = 12
    /// A ring's line, thinner on a slim one.
    var ring: CGFloat = 2
    /// The mock's `blink` on a lamp that needs you, unless the project was told not to («Don't blink»).
    var blinks = false
    /// Stuck on one tool, dashed; no helper heard from its session, hollow.
    var style: LampStyle = .solid
    /// Something still listens behind it (a monitor, a background shell).
    var listening = false
    @Environment(\.accessibilityReduceMotion) private var still

    private var moving: Bool { blinks && status.shouldBlink && !still }

    var body: some View {
        Group { if moving { disc.blinking(to: 0.35) } else { disc } }
            .drawn("lamp:\(status.rawValue)" + (moving ? ":blinks" : "") + (style == .solid ? "" : ":\(style)") + (listening ? ":listening" : ""))
    }

    private var disc: some View {
        Group {
            if status == .idle {
                Circle().strokeBorder(Color(hub: 0x9E9E9E), lineWidth: ring)
            } else {
                switch style {
                case .solid: Circle().fill(Self.color(status))
                case .stalled: Circle().strokeBorder(Self.color(status), style: StrokeStyle(lineWidth: 2.4, dash: [2.6, 1.8]))
                case .hollow: Circle().strokeBorder(Self.color(status), lineWidth: 2)
                }
            }
        }
        .frame(width: size, height: size)
        .overlay { if listening { Circle().strokeBorder(StatusPalette.listeningTint, lineWidth: Layout.listeningRing) } }
    }

    /// The mock's six lamp hues.
    static func color(_ status: SessionStatus) -> Color {
        switch status {
        case .failed: return Color(hub: 0xD93D3D)
        case .idle: return Color(hub: 0x9E9E9E)
        case .working: return Color(hub: 0xFABF29)
        case .awaiting: return Color(hub: 0xFF731A)
        case .ready: return Color(hub: 0x33D96B)
        case .waiting: return Color(hub: 0x6BA8FA)
        }
    }
}

/// The mock's chevron (`IC.chev`) and three dots (`IC.dots`), 14 points.
struct MockChevron: View {
    var open = false
    var body: some View {
        Path { p in
            p.move(to: CGPoint(x: 6, y: 3.5)); p.addLine(to: CGPoint(x: 10.5, y: 8)); p.addLine(to: CGPoint(x: 6, y: 12.5))
        }
        .applying(CGAffineTransform(scaleX: 14 / 16, y: 14 / 16))
        .stroke(style: StrokeStyle(lineWidth: 1.6 * 14 / 16, lineCap: .round, lineJoin: .round))
        .frame(width: 14, height: 14)
        .rotationEffect(.degrees(open ? 90 : 0))
    }
}

struct MockDots: View {
    var size: CGFloat = 14
    var body: some View {
        // `r="1"`, filled and stroked by 1.6: 1.8 from its middle.
        let k = size / 16, r: CGFloat = 1.8 * k
        Canvas { context, _ in
            for x in [3.5, 8.0, 12.5] {
                context.fill(Path(ellipseIn: CGRect(x: x * k - r, y: 8 * k - r, width: 2 * r, height: 2 * r)), with: .foreground)
            }
        }
        .frame(width: size, height: size)
    }
}

/// `IC.folder`, 13 points with a thinner line.
struct MockFolder: View {
    var filled = false
    var size: CGFloat = 13
    var body: some View {
        let path = Path { p in
            p.move(to: CGPoint(x: 2, y: 4.5))
            p.addArc(tangent1End: CGPoint(x: 2, y: 3.5), tangent2End: CGPoint(x: 3, y: 3.5), radius: 1)
            p.addLine(to: CGPoint(x: 6, y: 3.5)); p.addLine(to: CGPoint(x: 7.5, y: 5)); p.addLine(to: CGPoint(x: 13, y: 5))
            p.addArc(tangent1End: CGPoint(x: 14, y: 5), tangent2End: CGPoint(x: 14, y: 6), radius: 1)
            p.addLine(to: CGPoint(x: 14, y: 12))
            p.addArc(tangent1End: CGPoint(x: 14, y: 13), tangent2End: CGPoint(x: 13, y: 13), radius: 1)
            p.addLine(to: CGPoint(x: 3, y: 13))
            p.addArc(tangent1End: CGPoint(x: 2, y: 13), tangent2End: CGPoint(x: 2, y: 12), radius: 1)
            p.closeSubpath()
        }.applying(CGAffineTransform(scaleX: size / 16, y: size / 16))
        ZStack {
            if filled { path.fill().opacity(0.5) }
            path.stroke(style: StrokeStyle(lineWidth: (size < 13 ? 1.6 : 1.4) * size / 16, lineCap: .round, lineJoin: .round))
        }
        .frame(width: size, height: size)
    }
}

/// `IC.grid`, 12 points: an org chart.
struct MockGrid: View {
    var body: some View {
        Path { p in
            for (x, y) in [(5.0, 5.0), (11.0, 5.0), (5.0, 11.0), (11.0, 11.0)] {
                p.addEllipse(in: CGRect(x: x - 2.3, y: y - 2.3, width: 4.6, height: 4.6))
            }
        }
        .applying(CGAffineTransform(scaleX: 12 / 16, y: 12 / 16))
        .stroke(style: StrokeStyle(lineWidth: 1.6 * 12 / 16, lineCap: .round, lineJoin: .round))
        .frame(width: 12, height: 12)
    }
}

/// `.machi`: the machine's letter in a 13-point frame.
struct MockMachine: View {
    let letter: String
    var inset: CGFloat = 1
    var body: some View {
        Text(letter).font(.system(size: 9, weight: .semibold)).foregroundStyle(HubPalette.muted)
            .frame(minWidth: 13, minHeight: 13, maxHeight: 13)
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(HubPalette.line2, lineWidth: 1))
            .padding(.trailing, inset)
    }
}

/// `.ppsec > h3`: 11px, faint, uppercase, tracked; links on the right, which
/// make the heading as tall as their 12-point line.
struct MockSectionHeading<Trailing: View>: View {
    let title: String
    var withLink = true
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(title.uppercased()).tracking(0.66).css(11, .semibold).foregroundStyle(HubPalette.faint)
            Spacer(minLength: 8)
            trailing()
        }
        .frame(height: withLink ? MockLine.box(12) : MockLine.box(11))
        .padding(.bottom, 6)
    }
}

/// The mock's `.row` in the column (Inbox, Today): an icon, a 13-point name, a
/// badge on the right, one 12-point line under, muted or in the broken colour.
struct MockColumnRow<Icon: View, Trailing: View>: View {
    let selected: Bool
    let title: String
    let line: String
    let bad: Bool
    @ViewBuilder let icon: () -> Icon
    @ViewBuilder let trailing: () -> Trailing
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            icon().frame(width: 18, height: 18, alignment: .topLeading)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .top, spacing: 9) {
                    Text(title).css(13, .semibold).foregroundStyle(HubPalette.ink)
                    Spacer(minLength: 0)
                    trailing()
                }
                // The icon's own line box, beside the name's: the taller of the two.
                .frame(height: 19.19, alignment: .top)
                Text(line).css(12).foregroundStyle(bad ? Color(hub: 0xF7C2BB) : HubPalette.muted).truncationMode(.tail)
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9).fill(selected ? HubPalette.soft : hovering ? Color.white.opacity(0.035) : .clear))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? HubPalette.line2 : .clear, lineWidth: 1))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

/// `.count`: the amber number, or a red «!» when nothing can be checked.
struct MockCount: View {
    let text: String
    let bad: Bool
    var body: some View {
        Text(text).font(.system(size: 11, weight: .bold)).monospacedDigit()
            .foregroundStyle(bad ? Color.white : Color(hub: 0x1B1206))
            .padding(.horizontal, 6).frame(minWidth: 20, minHeight: 18)
            .background(Capsule().fill(bad ? HubPalette.red : HubPalette.amber))
    }
}

/// The mock's sun, beside Today: 14 points.
struct MockSun: View {
    private static let rays: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
        (8, 1.5, 0, 1.6), (8, 12.9, 0, 1.6), (1.5, 8, 1.6, 0), (12.9, 8, 1.6, 0),
        (3.4, 3.4, 1.1, 1.1), (11.5, 11.5, 1.1, 1.1), (12.6, 3.4, -1.1, 1.1), (4.5, 11.5, -1.1, 1.1),
    ]

    var body: some View {
        Path { p in
            p.addEllipse(in: CGRect(x: 5.4, y: 5.4, width: 5.2, height: 5.2))
            for (x, y, dx, dy) in Self.rays {
                p.move(to: CGPoint(x: x, y: y))
                p.addLine(to: CGPoint(x: x + dx, y: y + dy))
            }
        }
        .applying(CGAffineTransform(scaleX: 14 / 16, y: 14 / 16))
        .stroke(style: StrokeStyle(lineWidth: 1.6 * 14 / 16, lineCap: .round, lineJoin: .round))
        .frame(width: 14, height: 14)
    }
}

/// The mock's tray (`IC.tray`), 14 points.
struct MockTray: View {
    var body: some View {
        Path { p in
            p.move(to: CGPoint(x: 2, y: 9.5)); p.addLine(to: CGPoint(x: 3.8, y: 3.5)); p.addLine(to: CGPoint(x: 12.2, y: 3.5))
            p.addLine(to: CGPoint(x: 14, y: 9.5)); p.addLine(to: CGPoint(x: 14, y: 12.5))
            p.addQuadCurve(to: CGPoint(x: 13, y: 13.5), control: CGPoint(x: 14, y: 13.5))
            p.addLine(to: CGPoint(x: 3, y: 13.5)); p.addQuadCurve(to: CGPoint(x: 2, y: 12.5), control: CGPoint(x: 2, y: 13.5))
            p.closeSubpath()
            p.move(to: CGPoint(x: 2, y: 9.5)); p.addLine(to: CGPoint(x: 5.5, y: 9.5)); p.addLine(to: CGPoint(x: 6.5, y: 11))
            p.addLine(to: CGPoint(x: 9.5, y: 11)); p.addLine(to: CGPoint(x: 10.5, y: 9.5)); p.addLine(to: CGPoint(x: 14, y: 9.5))
        }
        .applying(CGAffineTransform(scaleX: 14 / 16, y: 14 / 16))
        .stroke(style: StrokeStyle(lineWidth: 1.6 * 14 / 16, lineCap: .round, lineJoin: .round))
        .frame(width: 14, height: 14)
    }
}

/// `.btn.warn`: red-soft, the red border, red ink.
struct MockWarnButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.css(12).foregroundStyle(Color(hub: 0xF7C2BB))
            .padding(.horizontal, 11).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color(hub: 0x3A2224)))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color(hub: 0x5A3034), lineWidth: 1))
            .opacity(configuration.isPressed ? 0.8 : 1).fixedSize()
    }
}
