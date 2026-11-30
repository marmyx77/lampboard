import Foundation

/// A path in a package from outside, judged by its letters and not by how they
/// are drawn: an accent on a slash hides a `..`, a line break makes two files of
/// one in a list.
public enum PlainPath {

    static let signs: Set<Unicode.Scalar> = Set(" ._-+()[]{}@,&=~#!'%".unicodeScalars)

    /// The path with its letters composed, or nil when it holds one that is
    /// neither a letter, a digit nor a plain sign, or a part that leaves.
    public static func read(_ raw: String) -> String? {
        let path = raw.precomposedStringWithCanonicalMapping
        guard path.utf8.count <= 512, path.unicodeScalars.allSatisfy({ $0 == "/" || isPlain($0) }) else { return nil }
        return parts(path).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." } ? path : nil
    }

    /// Parted at the slash itself, whatever stands on it.
    static func parts(_ path: String) -> [String] {
        path.unicodeScalars.split(separator: "/", omittingEmptySubsequences: false).map { String(Substring($0)) }
    }

    private static func isPlain(_ s: Unicode.Scalar) -> Bool {
        if signs.contains(s) { return true }
        switch s.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .otherLetter, .decimalNumber: return true
        default: return false
        }
    }

    /// Those bytes are there: a letter with an accent on it is still that letter.
    static func has(_ text: String, _ bytes: String) -> Bool { Data(text.utf8).range(of: Data(bytes.utf8)) != nil }
}
