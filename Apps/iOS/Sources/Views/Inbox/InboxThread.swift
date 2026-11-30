import LampBoardCore
import SwiftUI

/// The mock's `.trip`: where the person's words are, or how the item ended.
struct InboxTripBoxView: View {
    let box: InboxTripBox
    var disabled = false
    let press: (ItemButton) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            InboxTopLayout(spacing: 8) {
                if let icon = box.icon { InboxIconView(icon == .check ? .check : .moon).foregroundStyle(InboxInk.ink) }
                Text(box.title).ink(13, .semibold).foregroundStyle(ink).accessibilityIdentifier("inbox.trip.title")
                if let aside = box.aside { Text(aside).ink(12).foregroundStyle(InboxInk.muted).accessibilityIdentifier("inbox.trip.aside") }
                ForEach(box.buttons, id: \.drawn) { button in
                    Button(button.title) { press(button) }.buttonStyle(InboxButtonStyle(kind: button.kind)).disabled(!button.enabled || disabled)
                        .accessibilityIdentifier("inbox.action.\(button.id)")
                        .layoutValue(key: InboxTopLayout.Trailing.self, value: true)
                }
            }
            if let text = box.text, !text.isEmpty {
                Text(text).ink(12.5).foregroundStyle(InboxInk.muted).padding(.top, 4).accessibilityIdentifier("inbox.trip.text")
            }
            if !box.rail.isEmpty { InboxRail(stops: box.rail).padding(.top, 10) }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .inboxBox(fill, edge, radius: 10)
        .padding(.top, 16)
        .accessibilityElement(children: .contain).accessibilityIdentifier("inbox.trip")
    }

    private var ink: Color {
        switch box.tone { case .plain: return InboxInk.ink; case .bad: return InboxInk.redInk; case .good: return InboxInk.greenInk }
    }
    private var fill: Color {
        switch box.tone { case .plain: return InboxInk.panel; case .bad: return InboxInk.badBox; case .good: return InboxInk.goodBox }
    }
    private var edge: Color {
        switch box.tone { case .plain: return InboxInk.line2; case .bad: return InboxInk.redLine; case .good: return InboxInk.greenLine }
    }
}

/// The mock's `.rail`: the four stages, those with a date reached.
struct InboxRail: View {
    let stops: [InboxTripBox.Stop]
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Four words side by side do not fit the largest letters: one under the other.
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .top, spacing: 4))
        layout {
            ForEach(Array(stops.enumerated()), id: \.offset) { _, stop in
                VStack(alignment: .leading, spacing: 0) {
                    Rectangle().fill(edge(stop)).frame(height: 3)
                    Text(stop.text).monospacedDigit().ink(11.5).foregroundStyle(ink(stop)).padding(.top, 5)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .modifier(InboxPulse(on: stop.now))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(stops)).accessibilityIdentifier("inbox.rail")
    }

    static func spoken(_ stops: [InboxTripBox.Stop]) -> String {
        stops.map { $0.text + ($0.tone == .none ? ($0.now ? ", waited for" : ", not yet") : "") }.joined(separator: "; ")
    }

    private func edge(_ stop: InboxTripBox.Stop) -> Color {
        switch stop.tone { case .none: return InboxInk.line2; case .on: return InboxInk.accent; case .no: return InboxInk.red }
    }
    private func ink(_ stop: InboxTripBox.Stop) -> Color {
        switch stop.tone { case .none: return InboxInk.faint; case .on: return InboxInk.ink2; case .no: return InboxInk.redInk }
    }
}

/// The stage being waited for breathes, unless the device is told to hold still.
private struct InboxPulse: ViewModifier {
    let on: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.uiTesting) private var uiTesting
    @State private var dim = false

    func body(content: Content) -> some View {
        if on, !still, !uiTesting {
            content.opacity(dim ? 0.45 : 1)
                .onAppear { withAnimation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true)) { dim = true } }
        } else {
            content
        }
    }
}

/// The conversation about an item: the agents' words on the left, the person's on
/// the right, each with how far it got.
struct InboxThread: View {
    @Environment(LightsStore.self) private var store
    let id: String
    let item: InboxItem
    let press: (ItemButton) -> Void

    var body: some View {
        let messages = item.thread
        if !messages.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Conversation about this").ink(11.5, .semibold).foregroundStyle(InboxInk.faint).accessibilityAddTraits(.isHeader)
                ForEach(messages) { message in
                    switch message.by {
                    case .rule: Text("\(message.at) · \(message.text)").ink(12.5, line: 1.5).foregroundStyle(InboxInk.muted).accessibilityIdentifier("inbox.message.rule")
                    case .agent: agent(message)
                    case .you: you(message)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 22)
            .accessibilityElement(children: .contain).accessibilityIdentifier("inbox.item.thread")
        }
    }

    private func agent(_ message: InboxItem.Message) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            InboxFlow(spacing: 7, lineSpacing: 0) {
                Text(message.name).ink(12, .semibold).foregroundStyle(InboxInk.ink2)
                Text(message.at).ink(12).foregroundStyle(InboxInk.faint)
            }
            pictures(message, trailing: false)
            Text(message.text).ink(13.5, line: 1.5).foregroundStyle(InboxInk.ink2).textSelection(.enabled)
        }
        .accessibilityElement(children: .combine).accessibilityIdentifier("inbox.message.agent")
    }

    private func you(_ message: InboxItem.Message) -> some View {
        let bad = message.tone == .no
        return VStack(alignment: .trailing, spacing: 2) {
            pictures(message, trailing: true)
            if !message.text.isEmpty {
                InboxBubble {
                    Text(message.text).ink(13.5, line: 1.5).foregroundStyle(bad ? InboxInk.redInk : InboxInk.bubble).textSelection(.enabled)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 12, bottomTrailingRadius: 3, topTrailingRadius: 12)
                            .fill(bad ? InboxInk.redSoft : InboxInk.accentSoft))
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("You: \(message.text)").accessibilityIdentifier("inbox.message.you")
            }
            InboxFlow(spacing: 4, lineSpacing: 0, trailing: true) {
                Text(message.state).ink(11.5).foregroundStyle(bad ? InboxInk.redInk : message.tone == .ok ? InboxInk.greenInk : InboxInk.faint)
                    .accessibilityIdentifier("inbox.message.state")
                ForEach(message.buttons) { button in
                    Text("·").ink(11.5).foregroundStyle(InboxInk.redInk).accessibilityHidden(true)
                    Button(button.title) { press(button) }.buttonStyle(InboxLinkStyle()).accessibilityIdentifier("inbox.action.\(button.id)")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    @ViewBuilder private func pictures(_ message: InboxItem.Message, trailing: Bool) -> some View {
        let desk = store.inboxDesk
        if !message.files.isEmpty || !message.here.isEmpty {
            InboxFlow(spacing: 6, lineSpacing: 6, trailing: trailing) {
                ForEach(message.files, id: \.id) { file in
                    InboxThumb(image: desk.pictures.shown[file.id]).onAppear { desk.pictures.need(file, of: id) }
                        .accessibilityLabel("Attached screenshot").accessibilityIdentifier("inbox.picture")
                }
                ForEach(message.here, id: \.self) { name in
                    InboxThumb(image: desk.pictures.here(name)).accessibilityLabel("Attached screenshot").accessibilityIdentifier("inbox.picture")
                }
            }
        }
    }
}

/// The field that is always open, its pictures, and where its words go, said before
/// they are sent.
struct InboxComposer: View {
    @Environment(LightsStore.self) private var store
    let id: String
    let row: RegistroInboxJSON.RowPayload
    let item: InboxItem
    let takes: Bool
    let wide: Bool
    let press: (ItemButton) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool
    /// The window's own bottom inset, the home indicator's: read after an update, never
    /// in one (`readInset`).
    @State private var safe: CGFloat = 0

    private var desk: InboxDesk { store.inboxDesk }

    /// The mock's words end 26 points over the screen's edge, the home indicator under
    /// them; over a keyboard, or where there is no indicator, its eight.
    private var foot: CGFloat { focused || safe == 0 ? 8 : 26 - safe }

    /// Asked of UIKit inside SwiftUI's update, a window's inset asks the status bar,
    /// which asks the same graph again, and the main thread never came back (the stack
    /// of the app opened again on a held answer, iPhone, 30 November). Read on the next
    /// turn instead, and again when the window turns.
    private func readInset() {
        DispatchQueue.main.async {
            let found = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.safeAreaInsets.bottom }.max() ?? 0
            if found != safe { safe = found }
        }
    }

    /// Where the words go; or that this phone may write none to that machine.
    private var goes: InboxItem.Goes {
        guard takes else {
            return InboxItem.Goes(text: "This machine takes answers only with its action key paired.", tone: .no, sends: false, writes: false)
        }
        return item.goes
    }

    var body: some View {
        let goes = goes, files = desk.drafts.files[id] ?? []
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(InboxInk.line).frame(height: 1)
            VStack(alignment: .leading, spacing: 0) {
                if !files.isEmpty { attached(files) }
                HStack(alignment: .bottom, spacing: 4) {
                    TextField("", text: $text, prompt: Text(goes.writes ? item.hint : "").foregroundStyle(InboxInk.faint), axis: .vertical)
                        .lineLimit(1...5)
                        .ink(13.5).foregroundStyle(InboxInk.ink).padding(.vertical, 7).frame(minHeight: 38)
                        .focused($focused).disabled(!goes.writes)
                        .accessibilityLabel(goes.writes ? item.hint : goes.text).accessibilityIdentifier("inbox.field")
                    if item.takesFiles, takes {
                        InboxPick(several: true, id: "inbox.attach") { desk.attach($0, to: id) } label: {
                            InboxIconView(.clip).foregroundStyle(InboxInk.muted).padding(8).frame(minWidth: 38, minHeight: 38).contentShape(Rectangle())
                        }
                        .accessibilityLabel("Attach")
                    }
                    Button { send() } label: { InboxIconView(.send).frame(minWidth: 14, minHeight: 18) }
                        .buttonStyle(InboxButtonStyle(kind: .primary)).disabled(!goes.writes)
                        .accessibilityLabel("Send").accessibilityIdentifier("inbox.send")
                }
                .padding(EdgeInsets(top: 5, leading: 12, bottom: 5, trailing: 5))
                .inboxBox(InboxInk.panel, focused ? InboxInk.accentLine : InboxInk.line2, radius: 10)
                InboxFlow(spacing: 6, lineSpacing: 0) {
                    Text(goes.text).ink(11.5).foregroundStyle(goes.tone == .no ? InboxInk.redInk : goes.tone == .wait ? InboxInk.amberInk : InboxInk.muted)
                        .accessibilityIdentifier("inbox.goes")
                    if let button = goes.button {
                        Button(button.title) { press(button) }.buttonStyle(InboxLinkStyle()).accessibilityIdentifier("inbox.action.\(button.id)")
                    }
                }
                .padding(.top, 6)
            }
            .frame(maxWidth: InboxItemView.widest, alignment: .leading)
            .padding(EdgeInsets(top: wide ? 10 : 8, leading: wide ? 22 : 12, bottom: wide ? 12 : foot, trailing: wide ? 22 : 12))
        }
        .background(InboxInk.window.ignoresSafeArea(edges: .bottom))
        .onAppear { text = desk.text(id); readInset() }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in readInset() }
        .onChange(of: text) { _, words in desk.write(id, words) }
        .onChange(of: desk.fields[id]) { _, _ in if text != desk.text(id) { text = desk.text(id) } }
        .onDisappear { desk.flush() }
    }

    private func send() {
        desk.write(id, text)
        let before = desk.drafts.local[id]
        desk.sendWords(row)
        // Gone from the field: the box says where it is now.
        if desk.drafts.local[id] != before { focused = false }
    }

    private func attached(_ files: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            InboxFlow(spacing: 6, lineSpacing: 6) {
                ForEach(files, id: \.self) { InboxThumb(image: desk.pictures.here($0)).accessibilityLabel("Attached").accessibilityIdentifier("inbox.attached") }
                Button("Remove") { desk.dropFiles(id) }.buttonStyle(InboxButtonStyle(kind: .ghost)).accessibilityIdentifier("inbox.files.remove")
            }
            // How much goes, and how much can: before it is sent.
            Text("\(files.count) of \(ItemFile.maxPerMessage) pictures, \(InboxPictures.size(desk.pictures.bytes(files))); each at most \(InboxPictures.size(ItemFile.maxBytes)).")
                .ink(11.5).foregroundStyle(InboxInk.faint).accessibilityIdentifier("inbox.files.caps")
        }
        .padding(.bottom, 6)
    }
}
