import LampBoardCore
import SwiftUI

// The parity mock's own pieces (2-archive-and-filters): its notes, its fields, its small
// buttons, the menu that opens over the page.

enum ListInk {
    static let amberLine = Color(hub: 0x5B4423)
    static let warnBox = Color(hub: 0x221E17)
    static let grey = HubPalette.soft
}

/// Icons the v3 mock did not have.
enum ListIcon {
    static let box = "M2.5 5h11v8a1 1 0 0 1-1 1h-9a1 1 0 0 1-1-1z M2 2.5h12V5H2z M6.5 8h3"
    static let cross = "M4 4l8 8M12 4l-8 8"
    static let calendar = "M2.5 4h11v9.5h-11z M2.5 6.8h11 M5.5 2.2v2.6 M10.5 2.2v2.6"
    static let off = "M2.5 6.5a8 8 0 0 1 11 0M4.8 9a4.8 4.8 0 0 1 6.4 0M8 12v.1M2.5 2.5l11 11"
}

struct ListIconView: View {
    let data: String
    var size: CGFloat = 14
    @MainActor private static var paths: [String: Path] = [:]

    @MainActor private var path: Path {
        if let known = Self.paths[data] { return known }
        let path = SVGPath.path(data)
        Self.paths[data] = path
        return path
    }

    var body: some View {
        path.applying(CGAffineTransform(scaleX: size / 16, y: size / 16))
            .stroke(style: StrokeStyle(lineWidth: 1.6 * size / 16, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
    }
}

/// The kit's `.note`.
struct ListNote<Buttons: View>: View {
    enum Tone { case plain, bad, warn }
    let tone: Tone
    let icon: String
    let title: String
    var text: String = ""
    @ViewBuilder var buttons: () -> Buttons

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            ListIconView(data: icon).foregroundStyle(ink).frame(width: 16, alignment: .leading).padding(.top, 1.75)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .top, spacing: 9) {
                    Text(title).words(12.5, .semibold).foregroundStyle(tone == .plain ? HubPalette.ink : ink)
                    Spacer(minLength: 0)
                    buttons()
                }
                if !text.isEmpty { Text(text).words(12).foregroundStyle(HubPalette.muted) }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: 640, alignment: .leading)
        .inboxBox(fill, edge)
    }

    private var ink: Color { tone == .bad ? InboxInk.redInk : tone == .warn ? HubPalette.amberInk : HubPalette.ink }
    private var fill: Color { tone == .bad ? InboxInk.badBox : tone == .warn ? ListInk.warnBox : HubPalette.panel }
    private var edge: Color { tone == .bad ? InboxInk.redLine : tone == .warn ? ListInk.amberLine : HubPalette.line2 }
}

extension ListNote where Buttons == EmptyView {
    init(tone: Tone, icon: String, title: String, text: String = "") {
        self.init(tone: tone, icon: icon, title: title, text: text) { EmptyView() }
    }
}

extension InboxButtonStyle {
    /// `.btn.sm`.
    static func small(on: Bool = false, _ kind: Kind = .plain) -> InboxButtonStyle { InboxButtonStyle(kind: on ? .pressed : kind, size: 11.5, x: 8, y: 3) }
}

/// The mock's `select`: what is chosen, and its list.
struct ListSelect: View {
    let label: String
    let id: String
    let choices: [(id: String, title: String)]
    let chosen: String
    let pick: (String) -> Void
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).ink(12).foregroundStyle(HubPalette.muted)
            Menu {
                ForEach(choices, id: \.id) { choice in
                    Button { pick(choice.id) } label: {
                        if choice.id == chosen { Label(choice.title, systemImage: "checkmark") } else { Text(choice.title) }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(choices.first { $0.id == chosen }?.title ?? chosen).ink(13).foregroundStyle(HubPalette.ink).truncationMode(.tail)
                    Spacer(minLength: 0)
                    InboxIconView(.chevron, size: 10).rotationEffect(.degrees(90)).foregroundStyle(InboxInk.faint)
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .frame(maxWidth: .infinity)
                .inboxBox(HubPalette.window, hovering ? HubPalette.muted.opacity(0.6) : HubPalette.line2, radius: 7)
                .contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .onHover { hovering = $0 }
            .accessibilityLabel(label).accessibilityValue(choices.first { $0.id == chosen }?.title ?? chosen).accessibilityIdentifier("hub.inbox.look.\(id)")
        }
    }
}

/// `.cm button`: a line of the menu.
struct ListMenuLine: View {
    let title: String
    var small: String?
    var enabled = true
    let press: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: press) {
            HStack(spacing: 8) {
                Text(title).ink(12.8).foregroundStyle(hovering && enabled ? InboxInk.accentInk : HubPalette.ink)
                Spacer(minLength: 8)
                if let small { Text(small).ink(12.8).foregroundStyle(InboxInk.faint).fixedSize() }
            }
            .padding(.horizontal, 9).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 5).fill(hovering && enabled ? HubPalette.accentSoft : .clear))
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.45)
        }
        .buttonStyle(.plain).disabled(!enabled).onHover { hovering = $0 }
    }
}
