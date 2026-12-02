// Follows Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/claude-local/src/server/setup-token-parse.ts at dadbc495: the terminal's
// controls taken out, the hyperlink's own target first, only the provider's sign-in page. MIT,
// Copyright (c) 2025 Paperclip AI. Changed: `claude /login`, not `setup-token` (D: the person's
// word, 01/12): Claude Code writes its own credentials, and no token passes through LampBoard;
// its link's query is the opaque one Claude Code 2.1 prints. See Ported/PAPERCLIP.md.
import Foundation

/// Signing a machine's Claude Code in from the app (E-N3): what is asked over the Mac's link,
/// as a crew ask (`CrewAsk.Verb.login`).
public struct LoginAsk: Codable, Equatable, Sendable {
    public enum Verb: String, Codable, Sendable { case start, code, cancel }
    public var id: String
    public var verb: Verb
    /// The session a code or a cancel is for.
    public var session: String?
    /// What the person pasted from the sign-in page.
    public var code: String?
    public init(id: String = UUID().uuidString, _ verb: Verb, session: String? = nil, code: String? = nil) {
        self.id = id; self.verb = verb; self.session = session; self.code = code
    }

    /// Read off a crew ask: `text` is `start`, `cancel` or the code, `run` the session.
    public init(_ ask: CrewAsk) {
        switch ask.text {
        case "start": self.init(id: ask.id, .start, session: ask.run)
        case "cancel": self.init(id: ask.id, .cancel, session: ask.run)
        default: self.init(id: ask.id, .code, session: ask.run, code: ask.text)
        }
    }
}

public struct LoginAnswer: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable { case open, signedIn = "signed_in", failed, cancelled }
    public var id: String
    public var session: String?
    public var state: State
    /// The page to open, the provider's own and nothing else.
    public var url: String?
    public var words: String
    public init(id: String, session: String? = nil, state: State, url: String? = nil, words: String) {
        self.id = id; self.session = session; self.state = state; self.url = url; self.words = words
    }
}

/// What `claude /login` says on its terminal, read without trusting it.
public enum ClaudeLogin {
    static let hosts = ["claude.ai", "claude.com"]
    static let paths = ["/oauth/authorize", "/cai/oauth/authorize"]
    // theirs: packages/adapters/claude-local/src/server/setup-token-parse.ts (SETUP_TOKEN_URL_QUERY_KEYS) at dadbc495
    static let keys: Set<String> = ["client_id", "code", "code_challenge", "code_challenge_method", "redirect_uri", "response_type", "scope", "state"]
    static let maxLength = 2048

    // theirs: packages/adapters/claude-local/src/server/setup-token-parse.ts#stripTerminalControls at dadbc495
    public static func plain(_ text: String) -> String {
        var out = text
        for (pattern, with) in [(#"\x{1B}\]8;[^;\x{1B}\x{07}]*;([^\x{1B}\x{07}]*)(?:\x{1B}\\|\x{07})"#, ""), (#"\x{1B}\][^\x{1B}\x{07}]*(?:\x{1B}\\|\x{07})"#, ""),
                                (#"\x{1B}\[[0-9;]*[GC]"#, " "), (#"\x{1B}\[[0-?]*[ -/]*[@-~]"#, "")] {
            out = out.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
        }
        return out
    }

    /// The sign-in page it shows: a hyperlink's target first, else the text's; nil when none is the provider's.
    public static func url(in text: String) -> String? {
        let linked = matches(#"\x{1B}\]8;[^;\x{1B}\x{07}]*;(https://[^\x{1B}\x{07}]+)"#, text)
        let written = matches(#"https://claude\.(?:ai|com)/[^\s\x{1B}]+"#, plain(text))
        return (linked + written).lazy.compactMap(safe).first
    }

    // theirs: packages/adapters/claude-local/src/server/setup-token-parse.ts#parseSetupTokenUrl at dadbc495
    public static func safe(_ raw: String) -> String? {
        let raw = raw.replacingOccurrences(of: #"[)\].,;:!]+$"#, with: "", options: .regularExpression)
        guard raw.count <= maxLength, raw.range(of: #"^[A-Za-z0-9\-._~:/?#\[\]@!$&'()*+,;=%]+$"#, options: .regularExpression) != nil,
              let parts = URLComponents(string: raw), parts.scheme == "https", parts.user == nil, parts.password == nil, parts.port == nil,
              parts.fragment == nil, let host = parts.host?.lowercased(), hosts.contains(host), paths.contains(parts.path),
              let query = parts.percentEncodedQuery, !query.isEmpty else { return nil }
        // Claude Code 2.1 prints one opaque word; the long form names only the OAuth keys.
        let opaque = query.dropFirst(2)
        if query.hasPrefix("z-"), (16...512).contains(opaque.count), opaque.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }) { return raw }
        let items = parts.queryItems ?? []
        guard !items.isEmpty, items.allSatisfy({ keys.contains($0.name) && $0.value != nil }),
              items.first(where: { $0.name == "redirect_uri" })?.value.map({ $0 == "https://platform.claude.com/oauth/code/callback" }) ?? true else { return nil }
        return raw
    }

    /// What the person pastes: the page's code, no space, no control, not a key.
    // theirs: packages/adapters/claude-local/src/server/setup-token-parse.ts (CODE_RE, API_KEY_RE) at dadbc495
    public static func isCode(_ code: String) -> Bool {
        code.range(of: #"^[A-Za-z0-9._~#-]{8,2048}$"#, options: .regularExpression) != nil && code.range(of: "sk-ant-", options: .caseInsensitive) == nil
    }

    public static func asksMethod(_ text: String) -> Bool { plain(text).contains("Select login method") }
    public static func asksTheme(_ text: String) -> Bool { plain(text).contains("Choose the text style") }
    public static func signedIn(_ text: String) -> Bool { plain(text).range(of: "Login successful", options: .caseInsensitive) != nil }
    // theirs: packages/adapters/claude-local/src/server/setup-token-parse.ts#hasSetupTokenOAuthError at dadbc495
    public static func failed(_ text: String) -> Bool { plain(text).range(of: #"OAuth\s+error\s*:"#, options: .regularExpression) != nil }

    static func matches(_ pattern: String, _ text: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        return re.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m in
            let r = m.numberOfRanges > 1 ? m.range(at: 1) : m.range
            return Range(r, in: text).map { String(text[$0]) }
        }
    }
}

/// Where the person is in a machine's sign-in on the Mac (E-N3): its session and the page to open.
public struct LoginPlace: Equatable, Sendable {
    public var session: String?
    public var page: String?
    public init(session: String? = nil, page: String? = nil) { self.session = session; self.page = page }

    /// The code's field shows while a session has its page.
    public var asksCode: Bool { session != nil && page != nil }

    /// After the machine's answer: still open, the page it says, else the one before (a refused
    /// paste says none, and the person stays at the code's field); ended, nothing.
    public func after(_ answer: LoginAnswer) -> LoginPlace {
        guard answer.state == .open else { return LoginPlace() }
        return LoginPlace(session: answer.session ?? session, page: answer.url ?? page)
    }
}
