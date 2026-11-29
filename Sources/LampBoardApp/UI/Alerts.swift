import AppKit
import LampBoardCore

/// The app's dialog windows.
///
/// Every alert brings LampBoard in front explicitly: the panel never does, so a
/// click in it would otherwise raise a dialog behind the other windows, and the
/// user would see the app freeze without understanding why.
@MainActor
enum Alerts {

    /// Under a fake home, the answer a test gives in the person's place, and what was
    /// asked: a modal dialog would hold its main thread. `nil`, the dialog is drawn.
    static var testAnswer: Bool?
    private(set) static var said: [String] = []

    static func info(title: String, message: String) {
        present(title: title, message: message, style: .informational, buttons: ["OK"])
    }

    static func warn(title: String, message: String) {
        present(title: title, message: message, style: .warning, buttons: ["OK"])
    }

    /// Something the user has to know, with nothing to decide.
    static func tell(title: String, message: String) {
        _ = present(title: title, message: message, style: .informational, buttons: ["OK"])
    }

    /// The same, at a moment nobody asked for anything: a launch behind the
    /// person's work, the menu bar running out of room. A regular app says it
    /// when they next come to it — in front of them now it would take the
    /// keyboard, and behind them macOS would bounce the Dock icon (D194).
    static func tellWhenActive(title: String, message: String) {
        guard Presence.current == .regular, !Presence.isFront else { return tell(title: title, message: message) }
        waiting.append((title, message))
        guard watching == nil else { return }
        watching = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                // Active with a panel's keyboard is not in front: what waits goes on waiting.
                guard Presence.isFront else { return }
                let said = waiting
                waiting = []
                for (title, message) in said { tell(title: title, message: message) }
            }
        }
    }

    private static var waiting: [(title: String, message: String)] = []
    private static var watching: NSObjectProtocol?

    /// - Returns: `true` when the user confirmed.
    @discardableResult
    static func confirm(title: String, message: String, confirmTitle: String) -> Bool {
        present(
            title: title,
            message: message,
            style: .informational,
            buttons: [confirmTitle, "Cancel"]
        ) == .alertFirstButtonReturn
    }

    /// A one-line question. Returns the text, trimmed, or `nil` on cancel.
    static func ask(
        title: String, message: String, initialValue: String, placeholder: String, confirmTitle: String
    ) -> String? {
        Presence.activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .informational
        alert.addButton(withTitle: confirmTitle)
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.stringValue = initialValue
        field.placeholderString = placeholder
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @discardableResult
    private static func present(
        title: String,
        message: String,
        style: NSAlert.Style,
        buttons: [String]
    ) -> NSApplication.ModalResponse {
        if let testAnswer, AppConfig.isUsingHomeOverride {
            said.append(title + " | " + message + " | " + (buttons.first ?? ""))
            return testAnswer ? .alertFirstButtonReturn : .alertSecondButtonReturn
        }
        Presence.activate()

        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = style
        for button in buttons {
            alert.addButton(withTitle: button)
        }
        return alert.runModal()
    }
}
