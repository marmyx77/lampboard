import Foundation
import LampBoardCore

/// `claude /login` on a terminal of its own, held for the Mac's link (E-N3): the sign-in page
/// read off it and sent to the Mac, the code the person pastes typed into it, and Claude Code
/// writing its own credentials. LampBoard never reads, keeps or sends a token. A session that is
/// not finished in ten minutes, or whose link closes, is ended, and its process reaped.
public final class LoginSessions: @unchecked Sendable {
    static let lifetime: TimeInterval = 600
    static let pageWait: TimeInterval = 60
    static let codeWait: TimeInterval = 90

    final class Session: @unchecked Sendable {
        let id = UUID().uuidString
        let process: Process
        let input: FileHandle
        let started = Date()
        let credentials: String
        let before: Date?
        private let lock = NSLock()
        private var said = ""
        init(process: Process, input: FileHandle, credentials: String) {
            self.process = process; self.input = input; self.credentials = credentials
            before = (try? FileManager.default.attributesOfItem(atPath: credentials))?[.modificationDate] as? Date
        }
        var output: String { lock.withLock { said } }
        func heard(_ data: Data) { lock.withLock { said += String(decoding: data, as: UTF8.self); if said.utf8.count > 1 << 20 { said = String(said.suffix(1 << 19)) } } }
        func type(_ text: String) { try? input.write(contentsOf: Data(text.utf8)) }
        /// Claude Code wrote its own file since it was started.
        var wrote: Bool { ((try? FileManager.default.attributesOfItem(atPath: credentials))?[.modificationDate] as? Date).map { $0 != before } ?? false }
        func end() {
            if process.isRunning { process.terminate() }
            let deadline = Date().addingTimeInterval(3)
            while process.isRunning, Date() < deadline { usleep(50_000) }
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            process.waitUntilExit()
        }
    }

    private let lock = NSLock()
    private var sessions: [String: Session] = [:]
    let environment: [String: String]
    let claude: () -> String?
    let terminal: String

    /// Ends `script` (and the Claude Code it holds) once lampd's link is gone, however it went.
    static let watcher = #"while kill -0 "$1" 2>/dev/null && kill -0 "$2" 2>/dev/null; do sleep 0.5; done; kill "$2" 2>/dev/null"#

    public init(environment: [String: String], claude: (() -> String?)? = nil, terminal: String = "/usr/bin/script") {
        self.environment = environment
        self.claude = claude ?? { TaskRunner.locate("claude", environment: environment) }
        self.terminal = terminal
    }

    public func answer(_ ask: LoginAsk) -> LoginAnswer {
        reap()
        switch ask.verb {
        case .start: return start(ask)
        case .code:
            guard let s = session(ask.session) else { return .init(id: ask.id, session: ask.session, state: .failed, words: "That sign-in is over: start again.") }
            guard let code = ask.code?.trimmingCharacters(in: .whitespacesAndNewlines), ClaudeLogin.isCode(code) else {
                return .init(id: ask.id, session: s.id, state: .open, words: "That is not a code from the sign-in page. Paste it again.")
            }
            s.type(code + "\r")
            return settle(ask, s)
        case .cancel:
            if let s = take(ask.session) { s.end() }
            return .init(id: ask.id, session: ask.session, state: .cancelled, words: "Sign-in cancelled. Nothing was changed.")
        }
    }

    /// Every session ended: the link is closing.
    public func close() { lock.withLock { let all = sessions.values; sessions = [:]; return Array(all) }.forEach { $0.end() } }

    private func start(_ ask: LoginAsk) -> LoginAnswer {
        close()
        guard let claude = claude() else { return .init(id: ask.id, state: .failed, words: "Claude Code is not installed on this machine.") }
        guard FileManager.default.isExecutableFile(atPath: terminal) else { return .init(id: ask.id, state: .failed, words: "This machine has no script(1) to give Claude Code a terminal.") }
        var env = environment.filter { !Caller.variables.contains($0.key) }
        env["TERM"] = "xterm-256color"
        let config = env["CLAUDE_CONFIG_DIR"] ?? (env["HOME"] ?? NSHomeDirectory()) + "/.claude"
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: terminal)
        // A wide terminal, so the page's link is never cut; the program by its own path.
        process.arguments = ["-qfec", "stty cols 1000 rows 50; exec '\(claude.replacingOccurrences(of: "'", with: ""))' /login", "/dev/null"]
        process.environment = env
        process.standardInput = input
        process.standardOutput = output
        process.standardError = output
        do { try process.run() } catch { return .init(id: ask.id, state: .failed, words: "Claude Code could not be started: \(error)") }
        let s = Session(process: process, input: input.fileHandleForWriting, credentials: config + "/.credentials.json")
        // Its watcher: when the link is gone, a kill included, nothing lives on.
        let watch = Process()
        watch.executableURL = URL(fileURLWithPath: "/bin/sh")
        watch.arguments = ["-c", Self.watcher, "login-watch", String(getpid()), String(process.processIdentifier)]
        watch.standardInput = FileHandle.nullDevice
        watch.standardOutput = FileHandle.nullDevice
        watch.standardError = FileHandle.nullDevice
        try? watch.run()
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil } else { s.heard(data) }
        }
        lock.withLock { sessions[s.id] = s }
        var answered: Set<String> = []
        let deadline = Date().addingTimeInterval(Self.pageWait)
        while Date() < deadline, process.isRunning {
            let said = s.output
            if let url = ClaudeLogin.url(in: said) {
                return .init(id: ask.id, session: s.id, state: .open, url: url, words: "Open the page, sign in, and paste the code it gives you here.")
            }
            if ClaudeLogin.failed(said) { break }
            // Its own first questions: the default each time (the theme; a Claude subscription).
            for (name, asked) in [("theme", ClaudeLogin.asksTheme(said)), ("method", ClaudeLogin.asksMethod(said))] where asked && !answered.contains(name) {
                answered.insert(name)
                usleep(300_000)
                s.type("\r")
            }
            usleep(100_000)
        }
        _ = take(s.id)
        s.end()
        return .init(id: ask.id, state: .failed, words: "Claude Code showed no sign-in page. Run `claude /login` on this machine to see why.")
    }

    private func settle(_ ask: LoginAsk, _ s: Session) -> LoginAnswer {
        let deadline = Date().addingTimeInterval(Self.codeWait)
        let mark = s.output.utf8.count
        while Date() < deadline {
            let after = String(s.output.utf8.dropFirst(mark)) ?? ""
            if ClaudeLogin.signedIn(after) || s.wrote {
                _ = take(s.id); s.end()
                return .init(id: ask.id, session: s.id, state: .signedIn, words: "Signed in. Claude Code keeps its own credentials on this machine.")
            }
            if ClaudeLogin.failed(after) || !s.process.isRunning {
                _ = take(s.id); s.end()
                return .init(id: ask.id, session: s.id, state: .failed, words: "The code was refused. Start the sign-in again.")
            }
            usleep(100_000)
        }
        _ = take(s.id); s.end()
        return .init(id: ask.id, session: s.id, state: .failed, words: "Claude Code did not say it was signed in. Start again.")
    }

    private func session(_ id: String?) -> Session? { lock.withLock { id.flatMap { sessions[$0] } } }
    private func take(_ id: String?) -> Session? { lock.withLock { id.flatMap { sessions.removeValue(forKey: $0) } } }
    private func reap() {
        let old = lock.withLock { () -> [Session] in
            let gone = sessions.values.filter { Date().timeIntervalSince($0.started) > Self.lifetime }
            gone.forEach { sessions[$0.id] = nil }
            return gone
        }
        old.forEach { $0.end() }
    }
}
