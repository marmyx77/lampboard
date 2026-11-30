import LampBoardCore
import SwiftUI

/// Mock 2's `.box2.ev` on the phone: what an item holds up, and what comes with a lead, each
/// counted once (A-A17, A-A22). The Mac draws the same from the same Core words.
struct InboxHolds: View {
    let holding: (count: Int, waits: [String])?
    let comes: [(title: String, detail: String)]
    let said: String?
    @State private var saidOpen = true

    var body: some View {
        if let holding {
            box("Holds \(holding.count) task\(holding.count == 1 ? "" : "s")", holding.waits.map { ($0, "Waits") }, id: "item.holding", line: "item.holding.wait")
        }
        if !comes.isEmpty {
            box("Comes with it", comes.map { ($0.title, $0.detail) }, id: "item.comes", line: "item.comes.line")
        }
        if let said { machine(said) }
    }

    /// The mock's `details.det`: open as the mock draws it, folded on a tap, secrets hidden (A-A35).
    private func machine(_ said: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { saidOpen.toggle() } label: {
                HStack(spacing: 4) {
                    InboxDisclosure(open: saidOpen)
                    Text("What the machine said").ink(12.5)
                }
                .foregroundStyle(InboxInk.muted).contentShape(Rectangle().inset(by: -10))
            }
            .buttonStyle(.plain).accessibilityIdentifier("item.said").accessibilityValue(saidOpen ? "expanded" : "collapsed")
            if saidOpen {
                Text(said).font(.system(size: 12, design: .monospaced)).foregroundStyle(InboxInk.ink).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                    .inboxBox(InboxInk.panel, InboxInk.line, radius: 6)
                    .accessibilityIdentifier("item.said.text")
            }
        }
        .padding(.top, 14)
    }

    private func box(_ title: String, _ lines: [(String, String)], id: String, line: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(title).ink(12.5, .semibold).foregroundStyle(InboxInk.ink)
                Text("counted once").ink(12).foregroundStyle(InboxInk.muted)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader).accessibilityIdentifier("\(id).head")
            ForEach(Array(lines.enumerated()), id: \.offset) { index, words in
                Rectangle().fill(InboxInk.line).frame(height: 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(words.0).ink(13).foregroundStyle(InboxInk.ink)
                    if !words.1.isEmpty { Text(words.1).ink(12).foregroundStyle(InboxInk.muted) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).padding(.vertical, 9)
                .accessibilityElement(children: .combine).accessibilityIdentifier("\(line).\(index)")
            }
        }
        .inboxBox(InboxInk.panel, InboxInk.line, radius: 10)
        .padding(.top, 14)
        .accessibilityElement(children: .contain).accessibilityIdentifier(id)
    }
}
