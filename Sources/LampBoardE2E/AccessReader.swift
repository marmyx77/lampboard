import AppKit
import ApplicationServices

/// A window of the instance as assistive technology reads it, from outside, over the
/// system's own accessibility: what VoiceOver meets, in its order, and where it is.
enum AccessReader {

    struct Element {
        let id: String
        let role: String
        let says: String
        /// On the screen, from its top left.
        let frame: CGRect
        let handle: AXUIElement
        var middle: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }
    }

    /// Whether this process may ask at all.
    static var allowed: Bool { AXIsProcessTrusted() }

    /// The elements of the process whose identifier starts with `prefix`, and those
    /// inside them, in the order they are met.
    static func elements(pid: pid_t, inside prefix: String) -> [Element] {
        var out: [Element] = []
        func walk(_ it: AXUIElement, _ within: Bool, _ depth: Int) {
            guard depth < 80 else { return }
            let id = text(it, kAXIdentifierAttribute)
            let here = within || id.hasPrefix(prefix)
            let says = [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXPlaceholderValueAttribute].map { text(it, $0) }
                .filter { !$0.isEmpty }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: " | ")
            if here, !says.isEmpty || !id.isEmpty { out.append(Element(id: id, role: text(it, kAXRoleAttribute), says: says, frame: frame(it), handle: it)) }
            for child in (read(it, "AXChildrenInNavigationOrder") ?? read(it, kAXChildrenAttribute)) as? [AXUIElement] ?? [] { walk(child, here, depth + 1) }
        }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 5)
        for window in read(app, kAXWindowsAttribute) as? [AXUIElement] ?? [] { walk(window, false, 0) }
        return out
    }

    static func element(_ id: String, pid: pid_t) -> Element? { elements(pid: pid, inside: id).first { $0.id == id } }

    /// Pressed as VoiceOver presses. What opens a panel answers only when it is closed:
    /// it is not waited for.
    static func press(_ element: Element) {
        AXUIElementSetMessagingTimeout(element.handle, 1)
        AXUIElementPerformAction(element.handle, kAXPressAction as CFString)
    }

    private static func read(_ it: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(it, name as CFString, &value) == .success ? value : nil
    }

    private static func text(_ it: AXUIElement, _ name: String) -> String { read(it, name) as? String ?? "" }

    private static func frame(_ it: AXUIElement) -> CGRect {
        var at = CGPoint.zero, size = CGSize.zero
        if let value = read(it, kAXPositionAttribute), CFGetTypeID(value) == AXValueGetTypeID() { AXValueGetValue(value as! AXValue, .cgPoint, &at) }
        if let value = read(it, kAXSizeAttribute), CFGetTypeID(value) == AXValueGetTypeID() { AXValueGetValue(value as! AXValue, .cgSize, &size) }
        return CGRect(origin: at, size: size)
    }
}
