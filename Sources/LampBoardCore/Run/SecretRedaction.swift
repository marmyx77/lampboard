// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapter-utils/src/command-redaction.ts and
// packages/adapter-utils/src/sigv4-presigned-url.ts at dadbc495. MIT, Copyright
// (c) 2025 Paperclip AI. Changed: the names found by a scan of the bytes instead
// of regular expressions, which overflow on a long run of letters here and then
// match nothing; quoted authorization values; no masking of home folders, which
// are the person's own. See Ported/PAPERCLIP.md.
import Foundation

/// Credentials taken out of a text before it is kept or shown (E20): the values
/// the run was given, whatever is said to be a secret by its name, and what is
/// one by its shape. A link signed for one operation stays usable.
public enum SecretRedaction {

    public static let redacted = "***REDACTED***"

    /// What every place that keeps or shows a run's text calls, before it cuts it.
    /// - Parameter known: what the run was given and must not say, any order.
    public static func text(_ text: String, known: [String]) -> String {
        guard !text.isEmpty else { return text }
        var out = text
        // The longer first: one value may hold another.
        for value in Set(known.filter { $0.utf8.count >= 4 }).sorted(by: { ($0.utf8.count, $0) > ($1.utf8.count, $1) }) {
            for form in forms(value) where out.contains(form) { out = out.replacingOccurrences(of: form, with: redacted) }
        }
        return diagnostic(out)
    }

    /// A value as JSON writes it, and as an address does.
    static func forms(_ value: String) -> [String] {
        var out = [value]
        if let data = try? JSONSerialization.data(withJSONObject: [value], options: [.withoutEscapingSlashes]) {
            let quoted = String(decoding: data, as: UTF8.self).dropFirst(2).dropLast(2)
            if quoted != value { out.append(String(quoted)) }
        }
        // As another writer of JSON may: each «/» escaped, each letter not of ASCII by its number.
        let slashed = (out.last ?? value).replacingOccurrences(of: "/", with: "\\/")
        func numbered(_ text: String, _ format: String) -> String { text.utf16.map { $0 < 0x80 ? String(UnicodeScalar(UInt8($0))) : String(format: format, $0) }.joined() }
        for form in [slashed, numbered(out.last ?? value, "\\u%04x"), numbered(out.last ?? value, "\\u%04X"), numbered(slashed, "\\u%04x")] where !out.contains(form) { out.append(form) }
        if let encoded = value.addingPercentEncoding(withAllowedCharacters: .alphanumerics), encoded != value { out.append(encoded) }
        return out
    }

    /// `redactCommandText`: options, assignments, headers, tokens by their shape.
    // theirs: packages/adapter-utils/src/command-redaction.ts#redactCommandText at dadbc495
    public static func command(_ text: String) -> String {
        guard mayHold(text) else { return text }
        let signed = SignedLinks.protect(text, holdsSecret: holdsToken)
        return signed.restore(tokens(named(signed.text, json: false)))
    }

    /// `redactSensitiveText` and `redactDiagnosticText` in one: the credentials a text
    /// says are ones, JSON's fields, escaped or not, names before a value in any quote,
    /// and what `command` takes out.
    // theirs: server/src/redaction.ts#redactSensitiveText at dadbc495
    // theirs: packages/adapter-utils/src/command-redaction.ts#redactDiagnosticText at dadbc495
    public static func diagnostic(_ text: String) -> String {
        guard mayHold(text) else { return text }
        // JSON's own strings first, whole: a quote inside one ends nothing.
        var loose = SecretScan(Array(AuthorizationScan.redact(text).scanned(json: true).utf8))
        let signed = SignedLinks.protect(String(decoding: loose.looseFields(), as: UTF8.self), holdsSecret: holdsToken)
        // Past theirs: a value under a secret's name in shapes they let through (verifier two,
        // 30 Nov), with a signed link still set aside.
        var ours = SecretScan(Array(tokens(named(signed.text, json: false)).utf8))
        return signed.restore(String(decoding: ours.namedValues(), as: UTF8.self)).scanned(json: true)
    }

    // MARK: names

    static let names = #"(?:api[-_]?key|(?:access[-_]?|auth[-_]?)?token|token|authorization(?:[-_]?code)?|bearer|secrets?|passwd|passwords?|credentials?|jwt|private[-_]?key|access[-_]?key|cookie|connectionstring)(?:[-_]?(?:value|header|prod(?:uction)?|dev(?:elopment)?|test|staging|primary|secondary))*"#
    static let nameAtEnd = RunFailure.rx("\(names)$")
    static let hints = ["api", "key", "token", "auth", "bearer", "secret", "pass", "credential", "jwt", "private", "cookie", "connectionstring",
                        "sk-", "sk_live_", "sk_test_", "rk_live_", "rk_test_", "ghp_", "gho_", "ghu_", "ghs_", "ghr_", "github_pat_",
                        "xoxb-", "xoxp-", "xoxa-", "xoxr-", "xoxs-", "akia", "asia", "aiza", "glpat-", "hf_", "npm_", "_v1_", "://", "curl", "lbrt_"]

    // theirs: packages/adapter-utils/src/command-redaction.ts#maybeContainsSecretText at dadbc495
    static func mayHold(_ text: String) -> Bool {
        if text.contains(".") { return true }
        let lower = text.lowercased()
        return hints.contains { lower.contains($0) }
    }

    /// Whether a name says it is a secret: the words at its end.
    public static func isSecretName<S: Sequence>(_ name: S) -> Bool where S.Element == UInt8 {
        // The words are short: the end of a long run is enough.
        let tail = String(decoding: Array(name).suffix(160), as: UTF8.self)
        return RunFailure.matches(nameAtEnd, tail)
    }

    static let fieldAtEnd = RunFailure.rx("(?:\(names)|(?:auth|browser[-_]?code|login[-_]?url)(?:[-_]?(?:value|header|prod(?:uction)?|dev(?:elopment)?|test|staging|primary|secondary))*)$")

    /// The same before a colon and a quoted value.
    // theirs: server/src/redaction.ts#SECRET_FIELD_NAME_PATTERN at dadbc495
    static func isFieldName<S: Sequence>(_ name: S) -> Bool where S.Element == UInt8 {
        RunFailure.matches(fieldAtEnd, String(decoding: Array(name).suffix(160), as: UTF8.self))
    }

    static func named(_ text: String, json: Bool) -> String { text.scanned(json: json) }

    // MARK: shapes

    /// Where a token may begin and end: at a letter of ours, not of any alphabet («è» ends
    /// no word here), and after the escape of a line inside a JSON string («\\n»), whose
    /// letter is not the token's.
    static let opens = #"(?:(?<![A-Za-z0-9_])|(?<=\\[nrtbf]))"#
    static let closes = "(?![A-Za-z0-9_])"
    static func token(_ body: String) -> String { opens + body + closes }

    static let bearer = RunFailure.rx(opens + #"(Authorization\s*:?\s*(?:Bearer|Basic)\s+)[^\s"'`\\]+"#)
    static let standaloneBearer = RunFailure.rx(opens + #"(Bearer\s+)(?=[^\s"'`]*\d)[A-Za-z0-9._~+/=-]{16}[A-Za-z0-9._~+/=-]*"#)
    static func exact(_ pattern: String) -> NSRegularExpression? { try? NSRegularExpression(pattern: pattern) }
    static let openAI = token(#"sk-[A-Za-z0-9_-]{12}[A-Za-z0-9_-]*"#)
    static let underscored = token(#"(?:sk|rk)_(?:live|test)_[A-Za-z0-9]{16}[A-Za-z0-9]*"#)
    static let gitHub = token(#"(?:gh[pousr]|github_pat)_[A-Za-z0-9_]{16}[A-Za-z0-9_]*"#)
    /// The last four are LampBoard's.
    static let shapes = [openAI, underscored, gitHub, token(#"xox[baprs]-[A-Za-z0-9-]{10}[A-Za-z0-9-]*"#), token(#"(?:AKIA|ASIA)[0-9A-Z]{16}"#),
                         token(#"AIza[0-9A-Za-z_-]{20}[0-9A-Za-z_-]*"#), token(#"glpat-[A-Za-z0-9_-]{16}[A-Za-z0-9_-]*"#),
                         token(#"hf_[A-Za-z0-9]{20}[A-Za-z0-9]*"#), token(#"npm_[A-Za-z0-9]{20}[A-Za-z0-9]*"#), token(#"do[opr]_v1_[a-f0-9]{32}[a-f0-9]*"#),
                         token(#"SG\.[A-Za-z0-9_-]{16}[A-Za-z0-9_-]*\.[A-Za-z0-9_-]{16}[A-Za-z0-9_-]*"#),
                         // A run's own token (D267).
                         #"\blbrt_[A-Za-z0-9_-]{43}"#].map(exact)
    /// A header's value, a password beside its name, the password of an address and of
    /// `curl -u`: LampBoard's, since a run's output is kept here on one person's machine.
    static let header = RunFailure.rx(opens + #"((?:x-api-key|x-auth-token|x-access-token|api-key|proxy-authorization)\s*:\s*)[^\s"'`\\,;]{8}[^\s"'`\\,;]*"#)
    static let cookie = RunFailure.rx(opens + #"((?:set-)?cookie\s*:\s*)(?=[^\s=;]{1,64}=)[^\s"'`\\][^"'`\\\r\n]{7}[^"'`\\\r\n]*"#)
    static let password = RunFailure.rx(opens + #"((?:password|passwd|passphrase)\s*:\s*)(?=[^\s"'`\\,;]*[0-9!@#$%^&*?+=~])[^\s"'`\\,;]{6}[^\s"'`\\,;]*"#)
    static let addressed = RunFailure.rx(#"([a-z][a-z0-9+.-]{1,30}://[^\s/:@"'`\\]{0,128}:)[^\s/@"'`\\]{1,256}(?=@)"#)
    static let curlUser = RunFailure.rx(#"((?<![A-Za-z0-9_])curl\b[^\n\r]{0,400}?\s(?:-u|--user)[ =]['"]?[^\s:'"`\\]{1,80}:)[^\s'"`\\]+"#)
    static let standalone = exact("\(openAI)|\(gitHub)|\(underscored)")
    static let dotted = exact(#"(?:(?<![A-Za-z0-9_\\])|(?<=\\[nrtbf])|(?<=\\)(?![nrtbf]))(?=[A-Za-z0-9_])(?<![A-Za-z0-9_]-{1,8})[A-Za-z0-9_-]{8}[A-Za-z0-9_-]*(?:\.[A-Za-z0-9_-]{8}[A-Za-z0-9_-]*){2}(?:\.[A-Za-z0-9_-]{8}[A-Za-z0-9_-]*\.[A-Za-z0-9_-]{8}[A-Za-z0-9_-]*)?"# + closes)
    static let pem = exact(#"-----BEGIN (?:[A-Z]+ )*PRIVATE KEY-----[\s\S]*?(?:-----END (?:[A-Z]+ )*PRIVATE KEY-----|$)"#)

    static func replace(_ re: NSRegularExpression?, in text: String, with template: String) -> String {
        guard let re else { return text }
        return re.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }

    static func tokens(_ text: String) -> String {
        var out = replace(bearer, in: text, with: "$1\(redacted)")
        out = replace(standaloneBearer, in: out, with: "$1\(redacted)")
        for shape in shapes { out = replace(shape, in: out, with: redacted) }
        for named in [header, cookie, password, addressed, curlUser] { out = replace(named, in: out, with: "$1\(redacted)") }
        out = replace(pem, in: out, with: redacted)
        return replaceJWTs(out)
    }

    static func jwts(_ text: String) -> [NSRange] {
        guard let dotted, text.contains(".") else { return [] }
        return dotted.matches(in: text, range: NSRange(text.startIndex..., in: text)).map(\.range)
            .filter { Range($0, in: text).map { looksLikeJWT(String(text[$0])) } ?? false }
    }

    static func replaceJWTs(_ text: String) -> String {
        let found = jwts(text)
        guard !found.isEmpty else { return text }
        let out = NSMutableString(string: text)
        for range in found.reversed() { out.replaceCharacters(in: range, with: redacted) }
        return out as String
    }

    // theirs: packages/adapter-utils/src/command-redaction.ts#containsStandaloneSecretToken at dadbc495
    static func holdsToken(_ text: String) -> Bool {
        if let standalone, standalone.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil { return true }
        return !jwts(text).isEmpty
    }

    /// An encoded JSON header, not a dotted name.
    // theirs: packages/adapter-utils/src/command-redaction.ts#looksLikeCredentialJwt at dadbc495
    public static func looksLikeJWT(_ value: String) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3 || parts.count == 5 else { return false }
        for (i, part) in parts.enumerated() {
            // Compact JWE direct encryption has no encrypted-key value.
            if parts.count == 5, i == 1, part.isEmpty { continue }
            guard !part.isEmpty, part.utf8.allSatisfy(isNameByte) else { return false }
        }
        if parts[0].hasPrefix("eyJ") { return true }
        var header = parts[0].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        header += String(repeating: "=", count: (4 - header.count % 4) % 4)
        guard let data = Data(base64Encoded: header),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return false }
        return object["alg"] is String
    }

    static func isNameByte(_ b: UInt8) -> Bool {
        (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) || b == 0x2D || b == 0x5F
    }

    // MARK: the environment

    static let credentialSegments: Set<String> = ["TOKEN", "TOKENS", "SECRET", "SECRETS", "PASSWORD", "PASSWD", "PASSPHRASE", "CREDENTIAL",
                                                  "CREDENTIALS", "PRIVATE", "BEARER", "AUTHORIZATION", "APIKEY"]
    static let publicNames: Set<String> = ["PUBLIC_KEY_PATH", "PUBLIC_KEY", "SORT_KEY", "CACHE_KEY", "ROUTING_KEY", "PARTITION_KEY", "IDEMPOTENCY_KEY", "KEYBOARD_LAYOUT"]

    /// A setting whose name and whose value both say it is one: a count is a number.
    // theirs: packages/adapter-utils/src/command-redaction.ts#isOrdinaryDiagnosticEnvSetting at dadbc495
    static func isOrdinary(_ key: String, _ value: String) -> Bool {
        let name = key.uppercased()
        if publicNames.contains(name) { return true }
        func ends(_ pattern: String) -> Bool { name.range(of: "(?:^|_)(?:\(pattern))$", options: .regularExpression) != nil }
        if ends("FLAG|ENABLED|DISABLED|DEBUG"), ["0", "1", "true", "false"].contains(value.lowercased()) { return true }
        return ends("COUNT|WORKERS|PORT|MAX_TOKENS") && !value.isEmpty && value.utf8.allSatisfy { $0 >= 0x30 && $0 <= 0x39 }
    }

    /// The values of an environment a run must not say: under a name that says
    /// secret, or a secret by their shape, and the password of an address. Not
    /// every value under a name nobody knows, as Paperclip's: here those are
    /// folders and settings, and a report without them says nothing.
    // theirs: packages/adapter-utils/src/command-redaction.ts#collectDiagnosticEnvironmentSecrets at dadbc495
    public static func secrets(of environment: [String: String]) -> [String] {
        var out = Set<String>()
        for (key, value) in environment where !value.isEmpty {
            let segments = key.uppercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
            let named = segments.contains { credentialSegments.contains($0) }
                || segments.last == "KEY" || (segments.last == "ID" && segments.dropLast().last == "KEY") || isSecretName(key.utf8)
            if (named && !isOrdinary(key, value)) || SignedLinks.holds(value) || diagnostic(value) != value || looksLikeJWT(value) { out.insert(value) }
            if let password = URLComponents(string: value)?.percentEncodedPassword, !password.isEmpty {
                out.formUnion([value, password, password.removingPercentEncoding ?? password])
            }
        }
        return out.sorted { ($0.count, $0) > ($1.count, $1) }
    }
}
