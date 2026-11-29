import Foundation

/// The shapes a key or a token is known by, written over before text leaves the
/// conversation it was said in. What has no shape is not known: this is no promise.
public enum SecretWords {

    public static let shown = "[redacted]"

    static let shapes = [
        "sk-[A-Za-z0-9_-]{16,}", "gh[pousr]_[A-Za-z0-9]{20,}", "github_pat_[A-Za-z0-9_]{20,}", "xox[abprs]-[A-Za-z0-9-]{10,}",
        "AKIA[0-9A-Z]{16}", "AIza[0-9A-Za-z_-]{30,}", "eyJ[A-Za-z0-9_-]{8,}\\.[A-Za-z0-9_-]{8,}\\.[A-Za-z0-9_-]{8,}",
        "-----BEGIN [A-Z ]*PRIVATE KEY-----[\\s\\S]*?-----END [A-Z ]*PRIVATE KEY-----",
    ]
    /// A name that says so, and what follows it.
    static let named = "(?i)\\b(password|passwd|secret|token|api[_-]?key|authorization)(\"?\\s*[:=]\\s*\"?(?:bearer\\s+)?)([^\\s\"',;]{6,})"

    public static func redact(_ text: String) -> String {
        var out = text
        for shape in shapes { out = out.replacingOccurrences(of: shape, with: shown, options: .regularExpression) }
        return out.replacingOccurrences(of: named, with: "$1$2\(shown)", options: .regularExpression)
    }
}
