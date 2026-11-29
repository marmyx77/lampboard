import AppKit
import LampBoardCore
import SwiftUI

/// The composer's field: the mock's textarea. Return sends, ⇧Return is a new line,
/// Escape leaves it, and a picture pasted or dropped is one of its pictures. It
/// never takes the keys by itself.
struct HubInboxEditor: NSViewRepresentable {
    let text: String
    let hint: String
    let enabled: Bool
    /// Takes the keys each time this changes.
    let focus: Int
    let write: (String) -> Void
    let send: () -> Void
    let pictures: ([Data]) -> Void
    @Binding var height: CGFloat

    static let placeholder = Color(nsColor: NSColor(srgbRed: 0x75 / 255, green: 0x75 / 255, blue: 0x75 / 255, alpha: 1))
    static let size: CGFloat = 13.5
    static let line = InboxLine.box(size)
    /// `max-height: 120px`, its padding included.
    static let tallest: CGFloat = 120

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let view = Field(frame: .zero)
        view.delegate = context.coordinator
        view.isRichText = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.textContainerInset = NSSize(width: 0, height: 7)
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.insertionPointColor = NSColor(HubPalette.ink)
        view.selectedTextAttributes = [.backgroundColor: NSColor(HubPalette.accentSoft), .foregroundColor: NSColor(HubPalette.ink)]
        view.typingAttributes = Self.attributes
        view.defaultParagraphStyle = Self.paragraph
        view.setAccessibilityIdentifier("hub.inbox.reply")
        view.registerForDraggedTypes(HubInboxPictures.types)
        context.coordinator.focus = focus
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? Field else { return }
        context.coordinator.owner = self
        view.hint = hint
        view.isEditable = enabled
        view.send = send
        view.pictures = pictures
        view.setAccessibilityPlaceholderValue(hint)
        if view.string != text {
            view.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: Self.attributes))
            context.coordinator.measure(view)
        } else if context.coordinator.measured == nil {
            context.coordinator.measure(view)
        }
        if context.coordinator.focus != focus {
            context.coordinator.focus = focus
            DispatchQueue.main.async { [weak view] in
                guard let view, view.isEditable else { return }
                view.window?.makeFirstResponder(view)
                view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
            }
        }
    }

    static var paragraph: NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = line
        style.maximumLineHeight = line
        return style
    }

    static var attributes: [NSAttributedString.Key: Any] {
        let font = NSFont.systemFont(ofSize: size)
        // The glyphs in the middle of their line, as a browser puts them.
        let natural = font.ascender - font.descender + font.leading
        return [.font: font, .foregroundColor: NSColor(HubPalette.ink), .paragraphStyle: paragraph, .baselineOffset: (line - natural) / 2]
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var owner: HubInboxEditor?
        var focus = 0
        var measured: CGFloat?

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            owner?.write(view.string)
            view.needsDisplay = true
            measure(view)
        }

        func measure(_ view: NSTextView) {
            guard let manager = view.layoutManager, let container = view.textContainer else { return }
            manager.ensureLayout(for: container)
            let used = max(HubInboxEditor.line, manager.usedRect(for: container).height + (view.string.hasSuffix("\n") ? HubInboxEditor.line : 0))
            let height = min(HubInboxEditor.tallest, used + 14)
            guard measured != height else { return }
            measured = height
            let owner = owner
            DispatchQueue.main.async { owner?.height = height }
        }
    }

    final class Field: NSTextView {
        var hint = "" { didSet { if hint != oldValue { needsDisplay = true } } }
        var send: () -> Void = {}
        var pictures: ([Data]) -> Void = { _ in }

        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            guard string.isEmpty else { return }
            var attributes = HubInboxEditor.attributes
            attributes[.foregroundColor] = NSColor(HubInboxEditor.placeholder)
            attributes[.paragraphStyle] = {
                let style = HubInboxEditor.paragraph.mutableCopy() as! NSMutableParagraphStyle
                style.lineBreakMode = .byTruncatingTail
                return style
            }()
            NSAttributedString(string: hint, attributes: attributes).draw(in: NSRect(x: 0, y: 7, width: bounds.width, height: HubInboxEditor.line))
        }

        override func keyDown(with event: NSEvent) {
            // Return, while nothing is being composed: the line leaves.
            if event.keyCode == 36 || event.keyCode == 76, !hasMarkedText(),
               event.modifierFlags.intersection([.shift, .option, .control, .command]).isEmpty {
                return send()
            }
            super.keyDown(with: event)
        }

        override func cancelOperation(_ sender: Any?) { window?.makeFirstResponder(nil) }

        override func paste(_ sender: Any?) {
            // A picture is one of its pictures; words are words.
            let board = NSPasteboard.general
            // A file copied in the Finder has its name beside it: the picture is meant.
            let words = board.string(forType: .string) != nil && board.availableType(from: [.fileURL]) == nil
            if !words, HubInboxPictures.has(board) { return pictures(HubInboxPictures.read(board)) }
            pasteAsPlainText(sender)
        }

        /// A text view greys Paste out when there are no words to paste.
        override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
            if item.action == #selector(paste(_:)), isEditable, HubInboxPictures.has(.general) { return true }
            return super.validateUserInterfaceItem(item)
        }

        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            HubInboxPictures.has(sender.draggingPasteboard) ? .copy : super.draggingEntered(sender)
        }

        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            let found = HubInboxPictures.read(sender.draggingPasteboard)
            guard !found.isEmpty else { return super.performDragOperation(sender) }
            pictures(found)
            return true
        }
    }
}
