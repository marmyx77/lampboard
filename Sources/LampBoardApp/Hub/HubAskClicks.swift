import AppKit
import SwiftUI

/// The field «Search or ask…» and the clicks outside it (item 63): a click anywhere in the Hub but
/// the field and its list closes the list, as Escape does; the click goes on to what it hit.
extension HubWindowController {

    /// Watches the window's clicks while the list shows. Real use, 5 December 2026 (3.0.96): the
    /// results stayed over the column until another field took the keys.
    func watchClicksOutsideAsk() {
        outsideClick = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            guard let self, event.window === self.window, self.window?.attachedSheet == nil,
                  !self.model.ask.entries.isEmpty, let host = self.sidebarHost?.view else { return event }
            let p = host.convert(event.locationInWindow, from: nil)
            // The field's frame is measured from the column's top-left.
            let top = host.isFlipped ? p : CGPoint(x: p.x, y: host.bounds.height - p.y)
            guard !(host.bounds.contains(p) && self.model.ask.frame.contains(top)) else { return event }
            self.model.ask.bar.clear()
            // The field gives the keys back, as Escape in it does.
            if let editor = self.window?.firstResponder as? NSText, editor.isDescendant(of: host) { self.window?.makeFirstResponder(nil) }
            return event
        }
    }

    /// `{"clickAsk": true}` (fake home only): a click of real events on the field itself; false
    /// when there is no field to click.
    func clickAsk() -> Bool {
        guard let window, let host = sidebarHost?.view else { return false }
        func field(_ view: NSView) -> NSTextField? { view as? NSTextField ?? view.subviews.lazy.compactMap(field).first }
        guard let field = field(host) else { return false }
        HubTestDrop.click(field, in: window, keys: [], clicks: 1)
        return true
    }
}
