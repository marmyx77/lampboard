import SwiftUI
import UIKit

/// A text input left holding the keyboard by a sheet that is gone. Node-run,
/// 30 November: after Settings was closed, the column's More opened with a
/// keyboard and on the iPhone took no tap; no element on screen had the focus.
/// When a sheet of the column goes, nothing of it may keep the keyboard: a text
/// input that holds it then is let go, and what it was is noted for the UI tests.
@MainActor
enum OrphanKeyboard {
    /// What was let go last, in words (`-ui-testing` shows it as `debug.resigned`).
    static var lastLetGo = "nothing"
    /// The last time the window's root was asked to be first responder, and by whom:
    /// the first frames of the stack that asked (`-ui-testing`'s `debug.rootAsked`).
    static var rootAsked = "never"

    static func noteRootAsked(_ took: Bool) {
        // Frames 2…: past this note and the override itself; the symbol of each, short.
        let frames = Thread.callStackSymbols.dropFirst(2).prefix(10).map { line -> String in
            let words = line.split(separator: " ", omittingEmptySubsequences: true)
            return words.count > 3 ? words[3...].prefix(2).joined(separator: " ") : String(line)
        }
        rootAsked = "took=\(took) by " + frames.joined(separator: " < ")
    }

    /// Lets go of the keyboard if a text input holds it. The window's own root, which
    /// takes first responder for the iPad's keys, is no text input and is left alone.
    static func letGo() {
        guard let holder = UIResponder.current, holder is UIKeyInput else { return }
        let words = describe(holder)
        if holder.resignFirstResponder() { lastLetGo = words }
    }

    /// A responder in words: its kind, whether it is in a window, the nearest identifier
    /// around it and its view controller.
    static func describe(_ responder: UIResponder?) -> String {
        guard let responder else { return "none" }
        var parts = [String(String(describing: type(of: responder)).prefix(40)), "canBecome=\(responder.canBecomeFirstResponder)",
                     "idiom=\(UIDevice.current.userInterfaceIdiom == .pad ? "pad" : "phone")"]
        if responder is UIKeyInput { parts.append("keyinput") }
        if let view = responder as? UIView {
            parts.append(view.window == nil ? "no-window" : "window")
            var around: UIView? = view
            for _ in 0..<12 {
                guard let current = around else { break }
                if let id = current.accessibilityIdentifier, !id.isEmpty { parts.append("in=\(id)"); break }
                around = current.superview
            }
            var next = view.next
            while let found = next, !(found is UIViewController) { next = found.next }
            if let controller = next { parts.append("vc=\(type(of: controller))") }
        }
        return parts.joined(separator: " ")
    }
}

/// Under `-ui-testing` only: who holds the keyboard now, and what was let go last,
/// as two labels a UI test reads (`debug.responder`, `debug.resigned`).
struct ResponderProbe: View {
    @State private var now = "none"
    @State private var resigned = "nothing"
    @State private var asked = "never"

    var body: some View {
        VStack(spacing: 0) {
            Text(now).accessibilityIdentifier("debug.responder")
            Text(resigned).accessibilityIdentifier("debug.resigned")
            Text(asked).accessibilityIdentifier("debug.rootAsked")
        }
        .font(.system(size: 2))
        .opacity(0.02)
        .allowsHitTesting(false)
        .task {
            while !Task.isCancelled {
                // Read outside SwiftUI's update: a state written here is the next update's.
                let found = OrphanKeyboard.describe(UIResponder.current)
                if found != now { now = found }
                if OrphanKeyboard.lastLetGo != resigned { resigned = OrphanKeyboard.lastLetGo }
                if OrphanKeyboard.rootAsked != asked { asked = OrphanKeyboard.rootAsked }
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
        }
    }
}
