import AppKit

/// A drop on the Hub's terminal, as AppKit hands one to it, for the end-to-end
/// suite (fake home only): its own pasteboard, the files or the text on it.
@MainActor
enum HubTestDrop {

    static func drop(on view: NSView, files: [String], text: String?) -> Bool {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("lampboard.test.drop"))
        pasteboard.clearContents()
        if !files.isEmpty {
            pasteboard.writeObjects(files.map { URL(fileURLWithPath: $0) as NSURL })
        } else if let text {
            pasteboard.setString(text, forType: .string)
        }
        let info = TestDraggingInfo(pasteboard: pasteboard, window: view.window)
        guard view.draggingEntered(info) != [] else { return false }
        return view.performDragOperation(info)
    }

    /// A project of the column carried over `view` and let go there, as AppKit hands the
    /// drag to the column: entered, moved, dropped.
    static func move(project id: String, onto view: NSView, in host: NSView) -> Bool {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("lampboard.test.move"))
        pasteboard.clearContents()
        pasteboard.setData(Data(id.utf8), forType: NSPasteboard.PasteboardType(HubDragged.type.identifier))
        pasteboard.setData(Data(id.utf8), forType: NSPasteboard.PasteboardType("public.data"))
        view.scrollToVisible(view.bounds)
        let box = view.convert(view.bounds, to: nil)
        let info = TestDraggingInfo(pasteboard: pasteboard, window: view.window, at: NSPoint(x: box.minX + min(box.width / 2, 60), y: box.midY))
        // The view AppKit would hand it to: the deepest under the point that takes drags.
        func takers(_ view: NSView) -> [NSView] { (view.registeredDraggedTypes.isEmpty ? [] : [view]) + view.subviews.flatMap(takers) }
        let at = takers(host).filter { $0.convert($0.bounds, to: nil).contains(info.draggingLocation) }
        Diagnostics.log("test drag: takers \(at.map { "\(type(of: $0))".prefix(40) })")
        for taker in at.reversed() {
            let entered = taker.draggingEntered(info), updated = taker.draggingUpdated(info)
            Diagnostics.log("test drag: \("\(type(of: taker))".prefix(40)) entered \(entered.rawValue) updated \(updated.rawValue)")
            guard updated != [] else { continue }
            return taker.prepareForDragOperation(info) && taker.performDragOperation(info)
        }
        return false
    }

    /// A click through the app's own event queue, at `view`'s leading edge: what a
    /// hand's click is to the window, modifiers and click count with it.
    static func click(_ view: NSView, in window: NSWindow, keys: [String], clicks: Int) {
        // A first click on a window without the keys only gives it the keys.
        // A quiet test instance never comes in front: the suite that clicks asks for an accessory.
        Presence.activate()
        window.makeKeyAndOrderFront(nil)
        let names: [String: NSEvent.ModifierFlags] = ["command": .command, "option": .option, "shift": .shift]
        let flags = keys.reduce(into: NSEvent.ModifierFlags()) { $0.formUnion(names[$1] ?? []) }
        view.scrollToVisible(view.bounds)
        let box = view.convert(view.bounds, to: nil)
        Diagnostics.log("test click: \(Int(box.midX)),\(Int(box.midY)) active \(NSApp.isActive) key \(window.isKeyWindow)")
        let at = NSPoint(x: box.minX + min(box.width / 2, 60), y: box.midY)
        for count in 1...max(1, clicks) {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(with: type, location: at, modifierFlags: flags,
                                                     timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                     context: nil, eventNumber: 0, clickCount: count, pressure: 1) else { continue }
                NSApp.postEvent(event, atStart: false)
            }
        }
    }

    /// The menu a right click there opens, as it is written when it opens: opened with the
    /// app's own event, read, and closed.
    static fileprivate(set) var menu: [String] = []
    private static let reader = TestMenuReader()

    static func readMenu(of view: NSView, in window: NSWindow) {
        menu = []
        Presence.activate()
        window.makeKeyAndOrderFront(nil)
        view.scrollToVisible(view.bounds)
        let box = view.convert(view.bounds, to: nil), at = NSPoint(x: box.minX + min(box.width / 2, 60), y: box.midY)
        reader.listen()
        Diagnostics.log("test menu: \(Int(at.x)),\(Int(at.y)) of \(Int(window.frame.height)), active \(NSApp.isActive)")
        for type in [NSEvent.EventType.rightMouseDown, .rightMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { continue }
            NSApp.postEvent(event, atStart: false)
        }
    }

    /// Pressed on one view, carried to another and a little past it, let go. The handle reads the pointer, so
    /// it is told where it is by hand.
    static func carry(_ view: NSView, to target: NSView, in window: NSWindow) {
        func at(_ view: NSView) -> NSPoint {
            let box = view.convert(view.bounds, to: nil)
            return NSPoint(x: box.minX + 60, y: box.midY)
        }
        guard let handle = window.contentView?.hitTest(at(view)) as? PanelHeadingHandle.HandleView else { return Diagnostics.log("test carry: no handle") }
        // Past it: where a tall project lands on a short one is nearer to the next.
        let travelled = at(view).y - at(target).y + 60
        handle.carried(by: travelled)
    }

    /// A point of the screen from its top left, in AppKit's.
    static func point(_ o: [String: Any]) -> NSPoint? {
        guard let x = o["x"] as? Double, let y = o["y"] as? Double, let screen = NSScreen.screens.first else { return nil }
        return NSPoint(x: x, y: screen.frame.maxY - y)
    }

    /// Files carried over a point of the window and let go there, as AppKit hands them to
    /// the deepest view that takes them.
    static func drop(files: [String], at screen: NSPoint, in host: NSView) -> Bool {
        guard let window = host.window else { return false }
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("lampboard.test.files"))
        pasteboard.clearContents()
        pasteboard.writeObjects(files.map { URL(fileURLWithPath: $0) as NSURL })
        let info = TestDraggingInfo(pasteboard: pasteboard, window: window, at: window.convertPoint(fromScreen: screen))
        func takers(_ view: NSView) -> [NSView] { (view.registeredDraggedTypes.isEmpty ? [] : [view]) + view.subviews.flatMap(takers) }
        for taker in takers(host).filter({ $0.convert($0.bounds, to: nil).contains(info.draggingLocation) }).reversed() {
            _ = taker.draggingEntered(info)
            guard taker.draggingUpdated(info) != [] else { continue }
            return taker.prepareForDragOperation(info) && taker.performDragOperation(info)
        }
        return false
    }

    static func key(_ code: UInt16, _ characters: String, keys: NSEvent.ModifierFlags = [], in window: NSWindow) {
        // As a click: a key reaches only the window that has the keys, of an app in front. Without
        // this a quiet test instance never saw its Escape and item 63's case failed whatever the app did.
        Presence.activate()
        window.makeKeyAndOrderFront(nil)
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: keys, timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, characters: characters,
                                               charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) else { continue }
            NSApp.postEvent(event, atStart: false)
        }
    }
}

/// Reads the next menu that opens, with its submenus, and closes it.
@MainActor
private final class TestMenuReader: NSObject {
    private var opened: NSMenu?

    func listen() {
        NotificationCenter.default.removeObserver(self)
        NotificationCenter.default.addObserver(self, selector: #selector(began), name: NSMenu.didBeginTrackingNotification, object: nil)
    }

    @objc private func began(_ note: Notification) {
        NotificationCenter.default.removeObserver(self)
        opened = note.object as? NSMenu
        perform(#selector(read), with: nil, afterDelay: 0, inModes: [.eventTracking, .default])
    }

    @objc private func read() {
        guard let opened else { return }
        HubTestDrop.menu = titles(opened)
        opened.cancelTracking()
        self.opened = nil
    }

    private func titles(_ menu: NSMenu) -> [String] {
        menu.items.flatMap { item -> [String] in
            if let inner = item.submenu { inner.delegate?.menuNeedsUpdate?(inner) }
            return [item.title] + (item.submenu.map(titles) ?? [])
        }
    }
}

/// What AppKit hands a view at a drop, made by hand.
private final class TestDraggingInfo: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    let draggingDestinationWindow: NSWindow?
    let draggingLocation: NSPoint
    init(pasteboard: NSPasteboard, window: NSWindow?, at point: NSPoint = .zero) {
        draggingLocation = point
        draggingPasteboard = pasteboard
        draggingDestinationWindow = window
    }
    var draggingSourceOperationMask: NSDragOperation { [.copy, .move, .generic] }
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
}
