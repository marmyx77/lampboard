import SwiftUI
import LampBoardCore

/// One lamp, as the panel draws it: filled; a grey ring at rest; a dashed ring when
/// stuck on a tool; a blue ring inside when something listens. Only amber blinks.
struct LampView: View {
    let status: LightStatus
    var size: CGFloat
    var calm = false
    var listening = false
    var style: LampStyle = .solid
    var glowScale: CGFloat = 1

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.uiTesting) private var uiTesting

    /// The blinking lamp is a different view, removed when amber ends: a flag on one
    /// view kept pulsing under every colour that followed (the trap in `Blinking.swift`).
    var body: some View {
        if status.shouldBlink && !calm && !reduceMotion && !uiTesting {
            glowing(BlinkingLamp(content: circle)).transition(.identity)
        } else {
            glowing(circle).transition(.identity)
        }
    }

    private var color: Color { Theme.lamp(status) }

    private var circle: some View {
        disc
            .frame(width: size, height: size)
            .overlay {
                if listening {
                    Circle().strokeBorder(Theme.listening, lineWidth: size * 2.5 / 13)
                }
            }
            .opacity(LightPalette.lampOpacity(status))
    }

    @ViewBuilder
    private var disc: some View {
        if status == .idle {
            Circle().strokeBorder(color, lineWidth: size * 2 / 13)
        } else {
            switch style {
            case .solid:
                Circle().fill(color)
            case .stalled:
                Circle().strokeBorder(color, style: StrokeStyle(lineWidth: size * 2.4 / 13,
                                                                dash: [2.6 * size / 13, 1.8 * size / 13]))
            case .hollow:
                Circle().strokeBorder(color, lineWidth: size * 2 / 13)
            }
        }
    }

    private func glowing<Lamp: View>(_ lamp: Lamp) -> some View {
        lamp.shadow(color: color.opacity(0.8), radius: LightPalette.glowRadius(status) * glowScale)
    }
}

/// Between full and a quarter, 0.7 s each way, for as long as the view lives.
private struct BlinkingLamp<Content: View>: View {
    let content: Content
    @State private var dimmed = false

    var body: some View {
        content
            .opacity(dimmed ? 0.25 : 1)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { dimmed = true }
            }
    }
}

/// How full the context is, and which model holds it: a monochrome ring with a letter.
/// Dashed when nothing has been read yet; a dim letter when the figure is known to be wrong.
struct ContextRingView: View {
    let gauge: ContextGauge?
    let metrics: RowMetrics

    var body: some View {
        ZStack {
            if gauge == nil {
                Circle()
                    .inset(by: metrics.ringWidth / 2)
                    .stroke(Color.white.opacity(0.24),
                            style: StrokeStyle(lineWidth: metrics.ringWidth, dash: [1.6 * metrics.scale, 1.6 * metrics.scale]))
            } else {
                Circle().strokeBorder(Color.white.opacity(0.20), lineWidth: metrics.ringWidth)
            }
            if let fraction = gauge?.fraction {
                Circle()
                    .inset(by: metrics.ringWidth / 2)
                    .trim(from: 0, to: fraction)
                    .stroke(Color.white.opacity(gauge?.confidence == .floor ? 0.62 : 0.92),
                            style: StrokeStyle(lineWidth: metrics.ringWidth))
                    .rotationEffect(.degrees(-90))
            }
            if let gauge {
                Text(gauge.modelInitial)
                    .font(.system(size: metrics.ringLetter, weight: .bold, design: .rounded))
                    .foregroundStyle(gauge.fraction == nil ? Color(LightPalette.unknownLetter) : Color.white.opacity(0.85))
            }
        }
        .frame(width: metrics.ring, height: metrics.ring)
        .accessibilityHidden(true)
    }
}
