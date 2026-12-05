import AppKit
import LampBoardCore
import SwiftUI

// What an item's page draws that the Inbox had before its three views: the frozen
// act, whole, a proposed role, and the rows of buttons that wrap.

/// The mock's `.ifnothing` box.
struct HubInboxBox<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .padding(.horizontal, 13).padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 9).fill(HubPalette.panel))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(HubPalette.line2, lineWidth: 1))
    }
}

/// The mock's `.actbox`: the class by rule, when, the hash, each part with its
/// own class, what is checked before it runs.
struct HubInboxAct: View {
    let act: ItemFacts.Act
    let deadline: Date?
    let outcome: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                HubInboxClass(kind: act.kind, small: false)
                Text(outcome == nil ? deadline.map { "at \(ItemWords(now: Date()).when($0))" } ?? "no deadline" : "no deadline")
                    .css(12).monospacedDigit().foregroundStyle(HubPalette.muted)
                Spacer(minLength: 8)
                Text(act.hash).font(.system(size: 11, design: .monospaced)).foregroundStyle(InboxInk.faint)
            }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(act.parts.enumerated()), id: \.offset) { _, part in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        HubInboxClass(kind: part.kind, small: true)
                        Text(part.text).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(HubPalette.inkSoft)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.leading, 18)
            if !act.preconditions.isEmpty {
                MockFlow(spacing: 12, lineSpacing: 4) {
                    // Not a tick: they are checked when it runs, not now.
                    ForEach(act.preconditions, id: \.self) { Text("checked first: \($0)").css(11.5).foregroundStyle(HubPalette.muted) }
                }
            }
            Text("Class by rule, from the act type" + (act.parts.count > 1 ? "; a bundle takes its worst part." : "."))
                .css(12, lines: nil).foregroundStyle(HubPalette.muted).padding(.top, 8)
        }
        .padding(.horizontal, 11).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(HubPalette.window))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(HubPalette.line, lineWidth: 1))
        .padding(.top, 10)
    }
}

/// The mock's `.cls`: a class in its colour.
struct HubInboxClass: View {
    let kind: String
    let small: Bool
    var body: some View {
        let (ink, fill, line) = colors
        Text(kind).css(small ? 10 : 11, .semibold).foregroundStyle(ink)
            .padding(.horizontal, small ? 6 : 7).padding(.vertical, small ? 1 : 2)
            .background(RoundedRectangle(cornerRadius: 4).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(line, lineWidth: 1))
            .fixedSize()
    }

    private var colors: (Color, Color, Color) {
        switch kind {
        case ActClass.reversible.label: return (HubPalette.greenInk, Color(hub: 0x1C3326), Color(hub: 0x2B5038))
        case ActClass.outward.label: return (HubPalette.amberInk, HubPalette.amberSoft, Color(hub: 0x5B4423))
        case ActClass.destructive.label, ActClass.crossAccount.label: return (InboxInk.redInk, Color(hub: 0x3A2224), Color(hub: 0x5A3034))
        default: return (HubPalette.inkSoft, .clear, HubPalette.line2)
        }
    }
}

/// Buttons and words side by side, wrapping onto the next line.
struct MockFlow: SwiftUI.Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat?

    private struct Line { var items: [(index: Int, size: CGSize)] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func lines(_ subviews: LayoutSubviews, _ width: CGFloat) -> [Line] {
        var out: [Line] = [], line = Line()
        for index in subviews.indices {
            var size = subviews[index].sizeThatFits(.unspecified)
            if size.width > width { size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if !line.items.isEmpty, line.width + spacing + size.width > width + 0.5 { out.append(line); line = Line() }
            line.width += (line.items.isEmpty ? 0 : spacing) + size.width
            line.height = max(line.height, size.height)
            line.items.append((index, size))
        }
        return line.items.isEmpty ? out : out + [line]
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()) -> CGSize {
        let all = lines(subviews, proposal.width ?? .infinity)
        let gap = lineSpacing ?? spacing
        return CGSize(width: all.map(\.width).max() ?? 0, height: all.map(\.height).reduce(0, +) + gap * CGFloat(max(all.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()) {
        var y = bounds.minY
        for line in lines(subviews, bounds.width) {
            var x = bounds.minX
            for item in line.items {
                subviews[item.index].place(at: CGPoint(x: x, y: y + (line.height - item.size.height) / 2), proposal: ProposedViewSize(item.size))
                x += item.size.width + spacing
            }
            y += line.height + (lineSpacing ?? spacing)
        }
    }
}

/// A conversation's lamp, nine points: its state, a ring at rest, dotted when it does not run.
struct InboxLamp: View {
    /// Nil: not running.
    let status: SessionStatus?
    var body: some View {
        Group {
            switch status {
            case nil: Circle().strokeBorder(Color(hub: 0x9E9E9E), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0.01, 3.1])).opacity(0.6)
            case .idle?: Circle().strokeBorder(Color(hub: 0x9E9E9E), lineWidth: 2)
            case let status?: Circle().fill(MockLamp.color(status))
            }
        }
        .frame(width: 9, height: 9)
    }
}

/// A picture of a conversation, 44 points tall.
/// A document attached to a message, by its name and what it is (item 83).
struct InboxFileChip: View {
    let file: ItemFile
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: file.type == "application/pdf" ? "doc.richtext" : file.type == "text/plain" ? "doc.plaintext" : "doc.zipper")
                .font(.system(size: 11))
            Text(file.name).css(11.5).lineLimit(1).truncationMode(.middle)
            Text(ByteCountFormatter.string(fromByteCount: Int64(file.bytes), countStyle: .file)).css(10.5).foregroundStyle(HubPalette.muted)
        }
        .foregroundStyle(HubPalette.ink)
        .padding(.horizontal, 7).frame(height: 42)
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(HubPalette.line2, lineWidth: 1))
        .accessibilityElement(children: .ignore).accessibilityLabel("Attached file \(file.name)")
        .accessibilityIdentifier("hub.inbox.file")
    }
}

struct InboxThumb: View {
    let image: NSImage?
    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).frame(height: 42) }
            else { Color.clear.frame(width: 64, height: 42) }
        }
        .padding(1)
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(HubPalette.line2, lineWidth: 1))
    }
}

extension View {
    /// The mock's framed box: its fill, its edge, its radius.
    func inboxBox(_ fill: Color = HubPalette.panel, _ edge: Color = HubPalette.line2, radius: CGFloat = 9) -> some View {
        background(RoundedRectangle(cornerRadius: radius).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(edge, lineWidth: 1))
    }
}
