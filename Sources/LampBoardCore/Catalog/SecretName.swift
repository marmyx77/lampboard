import Foundation

/// Whether an environment variable's name says it holds a secret, with a
/// separator in it or without (`MYAPIKEY`, `AUTHTOKEN`).
public enum SecretName {

    public static func matches(_ key: String) -> Bool {
        let words = words(key), lower = key.lowercased()
        // A count of them, the text they are cut into, what is around one.
        if isCount(words) || lower.contains("tokenizer") { return false }
        if words.contains("cookie") || words.contains("cookies"), let last = words.last, ["domain", "name", "path", "samesite", "secure", "ttl"].contains(last) { return false }
        if words.contains(where: exact.contains) { return true }
        if lower == "key" || lower.hasSuffix("_key") || lower.hasSuffix("-key") { return true }
        if let last = words.last, ["url", "uri", "dsn"].contains(last), words.contains(where: stores.contains) { return true }
        let flat = words.filter { !$0.hasPrefix("author") || $0.hasPrefix("authoriz") }.joined()
        return parts.contains { flat.contains($0) }
    }

    /// A word of its own, too short to be looked for inside others.
    private static let exact: Set<String> = ["pat", "dsn", "pwd", "psk", "pin", "otp", "salt"]
    private static let parts = ["apikey", "auth", "accesstoken", "authtoken", "token", "secret", "password", "passwd", "passphrase", "credential", "privatekey", "bearer",
                                "jwt", "cookie", "connectionstring", "webhookurl"]
    /// An address of one of these has who may open it in it.
    private static let stores: Set<String> = ["database", "db", "redis", "mongo", "mongodb", "postgres", "postgresql", "mysql", "amqp", "rabbitmq", "broker", "cache", "smtp"]
    private static let counts: Set<String> = ["max", "min", "num", "limit", "count", "budget", "context", "total"]

    private static func isCount(_ words: [String]) -> Bool { words.contains("tokens") && words.contains(where: counts.contains) }

    /// `OPENAI_API_KEY`, `dbPasswd`: the words, in small letters.
    static func words(_ key: String) -> [String] {
        var out = [""], previous: Character = "_"
        for c in key {
            if !c.isLetter && !c.isNumber { out.append("") } else {
                if c.isUppercase, previous.isLowercase { out.append("") }
                out[out.count - 1] += c.lowercased()
            }
            previous = c
        }
        return out.filter { !$0.isEmpty }
    }

    // MARK: a value

    private static let shapes = try! NSRegularExpression(pattern: [
        #"-----BEGIN [A-Z ]*PRIVATE KEY"#, #"\bgh[pousr]_[A-Za-z0-9]{6,}"#, #"\bgithub_pat_\w{6,}"#, #"\bglpat-[\w-]{6,}"#, #"\bsk[-_](ant-|live_|test_|proj-)?[\w-]{6,}"#,
        #"\brk_(live|test)_\w{6,}"#, #"\bxox[abeoprs]-[\w-]{6,}"#, #"\bAKIA[0-9A-Z]{12,}"#, #"\bAIza[\w-]{20,}"#, #"\beyJ[\w-]{8,}\.[\w-]{8,}"#,
        #"\b\d{8,10}:[\w-]{30,}"#, #"://[^/\s:@]*:[^/\s@]+@"#, #"\bhooks\.slack\.com/services/\w+"#,
    ].joined(separator: "|"))

    /// Whether a text has in it what a key looks like. What it does not find may
    /// still be one: it is a second look, never a promise.
    public static func isShown(in text: String) -> Bool { shapes.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil }
}
