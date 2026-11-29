import AppKit
import LampBoardCore
import SwiftUI

/// Help › Keyboard shortcuts (D194): every key LampBoard answers, and where,
/// from the table the collision test reads (`AppShortcuts`).
@MainActor
final class ShortcutsWindowController: NSObject, NSWindowDelegate {

    static let shared = ShortcutsWindowController()
    private var window: NSWindow?

    func show() {
        let window = self.window ?? NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        if self.window == nil {
            window.title = "Keyboard shortcuts"
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.window = window
        }
        window.contentView = NSHostingView(rootView: ShortcutsView(presence: Presence.current))
        Presence.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { window = nil }
}

private struct ShortcutsView: View {
    let presence: AppPresence

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(AppShortcuts.Place.allCases, id: \.self) { place in
                    let uses = AppShortcuts.all(presence: presence).filter { $0.place == place }
                    if !uses.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(place.rawValue.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            ForEach(Array(uses.enumerated()), id: \.offset) { _, use in
                                HStack(alignment: .firstTextBaseline) {
                                    Text(use.does)
                                    Spacer(minLength: 12)
                                    Text(use.key.label).monospaced().foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 380, minHeight: 300)
    }
}
