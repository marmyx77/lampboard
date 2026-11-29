import LampBoardCore
import SwiftUI

/// The mock's `.trip`: where the person's words are, or how the item ended. Only
/// this is drawn again for the seconds of the wait.
struct HubInboxTrip: View {
    @ObservedObject var feed: HubInboxFeed
    @ObservedObject var clock: HubInboxClock
    let item: InboxItem

    var body: some View {
        // A held item says its seconds: worked out again at each beat of the clock.
        let item = self.item.here.local?.stage == .held ? feed.item(self.item.row) : self.item
        ForEach(Array(item.boxes.enumerated()), id: \.offset) { _, box in
            HubInboxTripBox(box: box) { feed.press($0) }
        }
    }
}

struct HubInboxTripBox: View {
    let box: InboxTripBox
    let press: (ItemButton) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HubInboxTop(box: box, press: press)
            if let text = box.text { Text(text).words(12.5).foregroundStyle(HubPalette.muted).padding(.top, 4).accessibilityIdentifier("hub.inbox.trip.text") }
            if !box.rail.isEmpty { HubInboxRail(stops: box.rail).padding(.top, 10) }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .inboxBox(fill, edge, radius: 10)
        .padding(.top, 16)
    }

    private var fill: Color {
        switch box.tone { case .plain: return HubPalette.panel; case .bad: return InboxInk.badBox; case .good: return InboxInk.goodBox }
    }
    private var edge: Color {
        switch box.tone { case .plain: return HubPalette.line2; case .bad: return InboxInk.redLine; case .good: return InboxInk.greenLine }
    }
}

/// The box's first line: its icon, its title, whose word it was, its buttons at the
/// right; wrapping, as the mock's does.
struct HubInboxTop: View {
    let box: InboxTripBox
    let press: (ItemButton) -> Void

    var body: some View {
        InboxTopLayout(spacing: 8) {
            if let icon = box.icon { InboxIconView(icon == .check ? .check : icon == .box ? .box : .moon).foregroundStyle(HubPalette.ink).layoutValue(key: InboxTopLayout.Trailing.self, value: false) }
            Text(box.title).ink(13, .semibold).foregroundStyle(ink).accessibilityIdentifier("hub.inbox.trip.title")
            if let aside = box.aside { Text(aside).ink(12).foregroundStyle(HubPalette.muted) }
            ForEach(box.buttons) { button in
                Button(button.title) { press(button) }.buttonStyle(InboxButtonStyle(kind: button.kind)).disabled(!button.enabled)
                    .accessibilityIdentifier("hub.inbox.action.\(button.id)")
                    .layoutValue(key: InboxTopLayout.Trailing.self, value: true)
            }
        }
    }

    private var ink: Color {
        switch box.tone { case .plain: return HubPalette.ink; case .bad: return InboxInk.redInk; case .good: return HubPalette.greenInk }
    }
}

/// A row whose last items sit at the right, after an empty one that takes the rest;
/// what does not fit goes on the next line.
struct InboxTopLayout: SwiftUI.Layout {
    var spacing: CGFloat

    struct Trailing: LayoutValueKey { static let defaultValue = false }

    private struct Line { var items: [(index: Int, size: CGSize)] = []; var width: CGFloat = 0; var height: CGFloat = 0; var gapAt: Int? }

    private func lines(_ views: LayoutSubviews, _ width: CGFloat) -> [Line] {
        var out: [Line] = [], line = Line(), gap = false
        for index in views.indices {
            let size = views[index].sizeThatFits(.unspecified)
            // The empty item before the buttons has its own gap, as in the mock's flex row.
            let first = !gap && views[index][Trailing.self]
            let before = (line.items.isEmpty ? 0 : spacing) + (first ? (line.items.isEmpty ? 0 : spacing) : 0)
            if !line.items.isEmpty, line.width + before + size.width > width + 0.5 {
                if first { line.gapAt = line.items.count; gap = true }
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

    func sizeThatFits(proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 620
        let all = lines(subviews, width)
        return CGSize(width: width, height: all.map(\.height).reduce(0, +) + spacing * CGFloat(max(all.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()) {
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

/// The mock's `.rail`: the four stages, those with a date reached.
struct HubInboxRail: View {
    let stops: [InboxTripBox.Stop]

    var body: some View {
        HStack(alignment: .top, spacing: 4) {
            ForEach(Array(stops.enumerated()), id: \.offset) { _, stop in
                VStack(alignment: .leading, spacing: 0) {
                    Rectangle().fill(edge(stop)).frame(height: 3)
                    Text(stop.text).monospacedDigit().words(11.5).foregroundStyle(ink(stop)).padding(.top, 5)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .modifier(InboxPulse(on: stop.now))
            }
        }
        .accessibilityElement(children: .combine).accessibilityIdentifier("hub.inbox.rail")
    }

    private func edge(_ stop: InboxTripBox.Stop) -> Color {
        switch stop.tone { case .none: return HubPalette.line2; case .on: return HubPalette.accent; case .no: return HubPalette.red }
    }
    private func ink(_ stop: InboxTripBox.Stop) -> Color {
        switch stop.tone { case .none: return InboxInk.faint; case .on: return HubPalette.inkSoft; case .no: return InboxInk.redInk }
    }
}

/// The stage being waited for breathes, unless the Mac is told to hold still.
struct InboxPulse: ViewModifier {
    let on: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    func body(content: Content) -> some View {
        if on, !still { content.blinking(to: 0.45) } else { content }
    }
}
