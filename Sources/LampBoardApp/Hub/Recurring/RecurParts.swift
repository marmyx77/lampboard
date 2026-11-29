import AppKit
import LampBoardCore
import SwiftUI

// The mock's form parts (`.fld`, `.fi`, `.fa`, `.fs1`), boxes, tabs and toast.

/// `.fld`: its label over the control.
struct RecField<Content: View>: View {
    let label: String
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).wraps(12).foregroundStyle(HubPalette.muted)
            content()
        }
    }
}

/// `.fi`: one line; red when what is in it is wrong.
struct RecInput: View {
    var placeholder = ""
    @Binding var text: String
    var width: CGFloat?
    var wide = false
    var wrong = false
    var mono = false
    var id = ""
    @FocusState private var focused: Bool
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(RecInk.faint))
            .textFieldStyle(.plain).font(.system(size: 13, design: mono ? .monospaced : .default)).foregroundStyle(HubPalette.ink)
            .focused($focused)
            .frame(height: 18.2)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .frame(width: width).frame(maxWidth: wide ? .infinity : nil)
            .background(RoundedRectangle(cornerRadius: 7).fill(HubPalette.window))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(wrong ? HubPalette.red : HubPalette.line2, lineWidth: 1))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(HubPalette.accent, lineWidth: focused ? 2 : 0).padding(-1))
            .opacity(enabled ? 1 : 0.6)
            .accessibilityIdentifier(id).accessibilityLabel(placeholder)
    }
}

/// `.fa`: several lines.
struct RecArea: View {
    @Binding var text: String
    var lines = 3
    var id = ""
    @FocusState private var focused: Bool
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        TextEditor(text: $text).font(.system(size: 13)).foregroundStyle(HubPalette.ink).scrollContentBackground(.hidden).focused($focused)
            .lineSpacing(3)
            .padding(.horizontal, 5).padding(.vertical, 6)
            .frame(height: CGFloat(lines) * 18.85 + 14)
            .background(RoundedRectangle(cornerRadius: 7).fill(HubPalette.window))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(HubPalette.line2, lineWidth: 1))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(HubPalette.accent, lineWidth: focused ? 2 : 0).padding(-1))
            .opacity(enabled ? 1 : 0.6)
            .accessibilityIdentifier(id)
    }
}

/// `.fs1`: a choice. The menu that opens is the Mac's.
struct RecSelect<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    @Binding var value: Value
    var wide = false
    /// As wide as the mock's, which is as its widest option: never as the word that is chosen.
    var least: CGFloat = 0
    var id = ""
    @Environment(\.isEnabled) private var enabled
    private var title: String { options.first { $0.value == value }?.title ?? "" }
    var body: some View {
        Menu {
            ForEach(options, id: \.value) { option in
                Button { value = option.value } label: {
                    if option.value == value { Label(option.title, systemImage: "checkmark") } else { Text(option.title) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                // Every option is laid out, one is seen.
                ZStack(alignment: .leading) {
                    if !wide { ForEach(Array(options.enumerated()), id: \.offset) { _, option in Text(option.title).css(13).hidden() } }
                    Text(title).css(13).foregroundStyle(HubPalette.ink)
                }
                Spacer(minLength: 0)
                RecIconView(.down, size: 11).foregroundStyle(HubPalette.muted)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .frame(minWidth: least, maxWidth: wide ? .infinity : nil)
            .background(RoundedRectangle(cornerRadius: 7).fill(HubPalette.window))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(HubPalette.line2, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize(horizontal: !wide, vertical: true)
        .opacity(enabled ? 1 : 0.75)
        .accessibilityIdentifier(id).accessibilityLabel(title)
    }
}

/// `.err`.
struct RecWrong: View {
    let text: String
    var body: some View { Text(text).wraps(12).foregroundStyle(RecInk.redInk).accessibilityAddTraits(.isStaticText) }
}

struct RecHint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).wraps(12).foregroundStyle(HubPalette.muted) }
}

/// `.sec4`.
struct RecHeading: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).css(13, .semibold).padding(.top, 20).padding(.bottom, 8) }
}

/// `.box2`: rows in a frame.
struct RecBox<Content: View>: View {
    var most: CGFloat = 640
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .padding(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(HubPalette.panel))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(HubPalette.line, lineWidth: 1))
            .frame(maxWidth: most, alignment: .leading)
    }
}

struct RecRule: View {
    var body: some View { Rectangle().fill(HubPalette.line).frame(height: 1) }
}

/// `.tabsu`.
struct RecTabs<Value: Hashable>: View {
    let tabs: [(value: Value, title: String)]
    @Binding var value: Value
    var body: some View {
        HStack(spacing: 18) {
            ForEach(tabs, id: \.value) { tab in
                Button { value = tab.value } label: {
                    Text(tab.title).css(13, value == tab.value ? .semibold : .regular)
                        .foregroundStyle(value == tab.value ? HubPalette.ink : HubPalette.muted)
                        .padding(.top, 8).padding(.bottom, 10)
                        .overlay(alignment: .bottom) { if value == tab.value { Rectangle().fill(HubPalette.accent).frame(height: 2) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("hub.tab.\(tab.title)").accessibilityAddTraits(value == tab.value ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .overlay(alignment: .bottom) { Rectangle().fill(HubPalette.line).frame(height: 1).zIndex(-1) }
        .frame(maxWidth: 760, alignment: .leading)
    }
}

/// `.skel`: lines that breathe while something is read.
struct RecSkeleton: View {
    var rows = 6
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(0..<rows, id: \.self) { _ in
                GeometryReader { box in
                    VStack(alignment: .leading, spacing: 6) {
                        RoundedRectangle(cornerRadius: 5).fill(HubPalette.soft).frame(height: 10)
                        RoundedRectangle(cornerRadius: 5).fill(HubPalette.soft).frame(width: box.size.width * 0.62, height: 8)
                    }
                }
                .frame(height: 24)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .blinking(to: 0.45)
        .accessibilityLabel("Loading")
    }
}

/// What was just done, with the way back, for seven seconds.
struct RecToast: Equatable, Identifiable {
    let id = UUID()
    var text: String
    var undo: (@MainActor () -> Void)?
    static func == (a: RecToast, b: RecToast) -> Bool { a.id == b.id }
}

struct RecToastView: View {
    let toast: RecToast
    let close: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Text(toast.text).css(12.5)
            Button(toast.undo == nil ? "Close" : "Undo") {
                close()
                toast.undo?()
            }
            .buttonStyle(RecButtonStyle(kind: .ghost, size: .small)).accessibilityIdentifier("hub.toast.button")
        }
        .padding(EdgeInsets(top: 9, leading: 15, bottom: 9, trailing: 9))
        .background(RoundedRectangle(cornerRadius: 10).fill(HubPalette.panel))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(HubPalette.line2, lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 16, y: 12)
        .padding(.bottom, 18)
        .accessibilityElement(children: .contain)
    }
}

/// A page's bare keys (`j`, `k`, `r`, `1`–`4`): never while something is typed, nor with ⌘.
struct RecKeys: NSViewRepresentable {
    let press: (String) -> Bool

    func makeNSView(context: Context) -> NSView { Listener() }
    func updateNSView(_ view: NSView, context: Context) { (view as? Listener)?.press = press }

    final class Listener: NSView {
        var press: ((String) -> Bool)?
        private var monitor: Any?

        /// Where keys are words: a field, or a terminal beside the page.
        static func typing(_ responder: NSResponder?) -> Bool {
            responder is NSText || responder.map { String(describing: type(of: $0)).contains("Terminal") } == true
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window, window.attachedSheet == nil,
                      event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty, !Self.typing(window.firstResponder),
                      let key = event.charactersIgnoringModifiers, self.press?(key) == true else { return event }
                return nil
            }
        }
    }
}
