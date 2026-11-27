import Foundation

/// A pretend Claude Code for the demo's terminal: it draws a recorded session and
/// answers the keys that matter on a phone — Return, Esc, the arrows, ⇧⇥, ⌃C, ⌃J —
/// so the key bar and an iPad keyboard can be tried, and tested, with nothing running.
@MainActor
final class DemoTerminalTransport: TerminalTransport {

    enum Mode: Equatable {
        case prompt
        /// A permission dialog, with the highlighted choice (0 = Yes, 1 = No).
        case permission(selected: Int)
        case working
    }

    var onOutput: (([UInt8]) -> Void)?
    var onClose: ((String?) -> Void)?
    /// The demo connects to nothing: no note to pass.
    var onNotice: ((String?) -> Void)?
    private(set) var sentLog: [[UInt8]] = []
    var reportsTmuxSize = false
    private(set) var mode: Mode
    private(set) var input = ""
    private(set) var permissionMode = 0
    private var history: [String] = []
    private var submitted: [String] = []
    private var statusNote: String?
    private var interruptArmed = false
    private var cols = 80
    private let session: LightSession
    private weak var world: DemoWorld?

    static let permissionModes = ["default", "acceptEdits", "plan"]

    init(session: LightSession, world: DemoWorld?) {
        self.session = session
        self.world = world
        switch session.status {
        case .awaiting where session.pendingAsk != nil: mode = .permission(selected: 0)
        case .working: mode = .working
        default: mode = .prompt
        }
        history = Self.recorded(for: session)
    }

    func open(cols: Int, rows: Int) {
        self.cols = max(20, cols)
        render()
    }

    func resize(cols: Int, rows: Int) {
        let width = max(20, cols)
        guard width != self.cols else { return }
        self.cols = width
        render()
    }

    func close() {
        onClose?(nil)
    }

    func send(_ bytes: [UInt8]) {
        sentLog.append(bytes)
        guard !bytes.isEmpty else { return }
        if bytes == [0x1b] { escape(); return }
        if bytes.count == 3, bytes[0] == 0x1b, bytes[1] == 0x5b || bytes[1] == 0x4f {
            switch bytes[2] {
            case 0x41: arrow(up: true)
            case 0x42: arrow(up: false)
            case 0x5a: cycleMode()
            default: break
            }
            render()
            return
        }
        var text: [UInt8] = []
        func flush() {
            guard !text.isEmpty else { return }
            type(String(decoding: text, as: UTF8.self))
            text.removeAll()
        }
        for byte in bytes {
            switch byte {
            case 0x0d: flush(); enter()
            case 0x0a: flush(); newline()
            case 0x7f, 0x08: flush(); backspace()
            case 0x03: flush(); interrupt()
            case 0x09, 0x1b: flush()
            case 0x00..<0x20: flush()
            default: text.append(byte)
            }
        }
        flush()
        render()
    }

    // MARK: - Keys

    private func escape() {
        switch mode {
        case .permission: decide(allowed: false)
        case .working:
            history.append(Ansi.dim("  ⎿ Interrupted by user"))
            mode = .prompt
        case .prompt:
            input = ""
        }
        render()
    }

    private func arrow(up: Bool) {
        switch mode {
        case .permission(let selected):
            mode = .permission(selected: up ? max(0, selected - 1) : min(1, selected + 1))
        case .prompt where up:
            if let last = submitted.last { input = last }
        default: break
        }
    }

    private func cycleMode() {
        permissionMode = (permissionMode + 1) % Self.permissionModes.count
    }

    private func type(_ text: String) {
        switch mode {
        case .permission:
            if text == "1" { decide(allowed: true) } else if text == "2" { decide(allowed: false) }
        case .prompt, .working:
            input += text
        }
        interruptArmed = false
    }

    private func newline() {
        if case .permission = mode { return }
        input += "\n"
    }

    private func backspace() {
        if !input.isEmpty { input.removeLast() }
    }

    private func interrupt() {
        if mode == .working {
            history.append(Ansi.dim("  ⎿ Interrupted by user"))
            mode = .prompt
        } else if !input.isEmpty {
            input = ""
        } else if interruptArmed {
            history.append("⏺ The demo stays open: there is no session behind it to end.")
            interruptArmed = false
        } else {
            interruptArmed = true
        }
    }

    private func enter() {
        switch mode {
        case .permission(let selected):
            decide(allowed: selected == 0)
        case .prompt, .working:
            let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            submitted.append(input)
            history.append(Ansi.dim("> " + input.replacingOccurrences(of: "\n", with: "\n  ")))
            if text.hasPrefix("/") {
                history.append("⏺ \(text.split(separator: " ").first ?? ""): in the demo a command only prints this line.")
            } else {
                history.append("⏺ This is a recorded conversation, so nothing runs. On a paired machine this is the session's own terminal, and Claude answers here.")
            }
            input = ""
            mode = .prompt
        }
        interruptArmed = false
    }

    private func decide(allowed: Bool) {
        let ask = session.pendingAsk ?? "Bash: a command"
        let command = ask.split(separator: ":", maxSplits: 1).dropFirst().first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ask
        if allowed {
            history.append(Ansi.color("⏺", Ansi.green) + " Bash(\(command))")
            history.append(Ansi.dim("  ⎿ + api@2.4.0"))
            history.append("⏺ " + DemoTimeline.publishAnswer)
        } else {
            history.append(Ansi.dim("  ⎿ Interrupted · What should Claude do instead?"))
        }
        world?.answerPermission(session.id, allowed: allowed)
        mode = .prompt
    }

    // MARK: - Drawing

    /// The whole screen again: small enough in a demo, and it keeps every state simple.
    private func render() {
        var lines: [String] = []
        lines.append(Ansi.color("✻", Ansi.claude) + " " + Ansi.bold("LampBoard demo") + " · " + session.displayName)
        lines.append(Ansi.dim("  Recorded: nothing runs here. A paired machine shows its real terminal."))
        lines.append(Ansi.dim("  " + session.project + " · " + (session.context.map { model(of: $0.model) } ?? "Claude Code")))
        lines.append("")
        lines += history
        lines.append("")
        switch mode {
        case .permission(let selected):
            lines += permissionBox(selected: selected)
        case .working:
            let tool = session.runningTool.map { "\($0.tool) \($0.detail ?? "")" } ?? "Thinking"
            lines.append(Ansi.color("✻", Ansi.amber) + " Running \(tool.trimmingCharacters(in: .whitespaces))… " + Ansi.dim("(esc to interrupt)"))
            lines += promptBox()
        case .prompt:
            lines += promptBox()
        }
        let screen = "\u{1b}[2J\u{1b}[3J\u{1b}[H" + lines.joined(separator: "\r\n")
        onOutput?(Array(screen.replacingOccurrences(of: "\n", with: "\r\n").replacingOccurrences(of: "\r\r\n", with: "\r\n").utf8))
    }

    private var boxWidth: Int { min(max(cols - 2, 18), 60) }

    private func promptBox() -> [String] {
        let inner = boxWidth - 2
        var lines = ["╭" + String(repeating: "─", count: inner) + "╮"]
        let parts = input.isEmpty ? [""] : input.components(separatedBy: "\n")
        for (index, part) in parts.enumerated() {
            let prefix = index == 0 ? "> " : "  "
            lines.append("│" + pad(prefix + part, inner) + "│")
        }
        lines.append("╰" + String(repeating: "─", count: inner) + "╯")
        lines.append(Ansi.dim("  " + modeLine))
        return lines
    }

    private var modeLine: String {
        if interruptArmed { return "Press Ctrl-C again to exit" }
        switch Self.permissionModes[permissionMode] {
        case "acceptEdits": return "⏵⏵ accept edits on (shift+tab to cycle)"
        case "plan": return "⏸ plan mode on (shift+tab to cycle)"
        default: return "? for shortcuts"
        }
    }

    private func permissionBox(selected: Int) -> [String] {
        let inner = boxWidth - 2
        let ask = session.pendingAsk ?? "Bash: a command"
        let command = ask.split(separator: ":", maxSplits: 1).dropFirst().first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ask
        let options = ["1. Yes", "2. No, and tell Claude what to do differently (esc)"]
        var lines = [Ansi.color("╭" + String(repeating: "─", count: inner) + "╮", Ansi.amber)]
        let body = ["Bash command", "", "  " + command, "", "Do you want to proceed?"]
            + options.enumerated().map { ($0.offset == selected ? "❯ " : "  ") + $0.element }
        for line in body {
            lines.append(Ansi.color("│", Ansi.amber) + pad(" " + line, inner) + Ansi.color("│", Ansi.amber))
        }
        lines.append(Ansi.color("╰" + String(repeating: "─", count: inner) + "╯", Ansi.amber))
        return lines
    }

    private func pad(_ text: String, _ width: Int) -> String {
        let cut = text.count > width ? String(text.prefix(max(0, width - 1))) + "…" : text
        return cut + String(repeating: " ", count: max(0, width - cut.count))
    }

    private func model(of id: String) -> String {
        switch ContextGauge.initial(of: id) {
        case "O": return "Opus 5.5"
        case "S": return "Sonnet 5.5"
        case "H": return "Haiku 4.5"
        case "G": return "Codex"
        default: return id
        }
    }

    /// What the session said before the phone attached.
    private static func recorded(for session: LightSession) -> [String] {
        let messages = DemoTranscripts.messages(for: session.id, lastMessage: session.lastMessage).suffix(4)
        var lines: [String] = []
        for message in messages {
            switch message.role {
            case .user: lines.append(Ansi.dim("> " + message.text))
            case .assistant: lines.append("⏺ " + (message.text.components(separatedBy: "\n").first ?? ""))
            case .tool: lines.append(Ansi.color("⏺", Ansi.green) + " " + toolCall(message.text))
            }
        }
        if session.status == .failed {
            lines.append(Ansi.color("  ⎿ API Error: " + (session.failureReason ?? .unknown).detailedLabel, Ansi.red))
        }
        return lines
    }
}

/// `Bash: npm test` drawn the way Claude Code draws a call: `Bash(npm test)`.
private func toolCall(_ text: String) -> String {
    guard let range = text.range(of: ": ") else { return text }
    return String(text[..<range.lowerBound]) + "(" + String(text[range.upperBound...]) + ")"
}

/// The few escape sequences the demo draws with.
enum Ansi {
    static let claude = (217, 120, 87)
    static let amber = (255, 115, 26)
    static let green = (51, 217, 107)
    static let red = (217, 61, 61)

    static func color(_ text: String, _ rgb: (Int, Int, Int)) -> String {
        "\u{1b}[38;2;\(rgb.0);\(rgb.1);\(rgb.2)m" + text + "\u{1b}[0m"
    }
    static func dim(_ text: String) -> String { "\u{1b}[2m" + text + "\u{1b}[0m" }
    static func bold(_ text: String) -> String { "\u{1b}[1m" + text + "\u{1b}[0m" }
}
