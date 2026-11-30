import Foundation

/// A number as JSON and YAML write it: the shortest digits that read back the
/// same, with no exponent between 1e-6 and 1e21. Swift's own description writes
/// 1e15 as `1e+15` and a whole number with `.0`.
public enum PlainNumber {

    public static func text(_ n: Double) -> String {
        guard n.isFinite else { return "null" }
        if n == 0 { return "0" }
        // The shortest digits and the exponent, from Swift's own.
        let halves = "\(abs(n))".lowercased().split(separator: "e")
        let mantissa = halves[0].split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        let whole = mantissa[0], part = mantissa.count > 1 ? mantissa[1] : ""
        var digits = Array(whole + part)
        // The point stands after `point` digits.
        var point = whole.count + (halves.count > 1 ? Int(halves[1]) ?? 0 : 0)
        while digits.count > 1, digits.first == "0" {
            digits.removeFirst()
            point -= 1
        }
        while digits.count > 1, digits.last == "0" { digits.removeLast() }
        return (n < 0 ? "-" : "") + placed(digits, point)
    }

    private static func placed(_ digits: [Character], _ point: Int) -> String {
        let k = digits.count
        if point >= k, point <= 21 { return String(digits) + String(repeating: "0", count: point - k) }
        if point > 0, point <= 21 { return String(digits[..<point]) + "." + String(digits[point...]) }
        if point > -6, point <= 0 { return "0." + String(repeating: "0", count: -point) + String(digits) }
        let e = point - 1
        return String(digits[0]) + (k > 1 ? "." + String(digits[1...]) : "") + "e" + (e < 0 ? "-" : "+") + String(abs(e))
    }

    /// A number written as `text` writes it, and nothing else: `007`, `1.0`,
    /// `1e10` and more digits than a number keeps are texts.
    public static func exact(_ s: String) -> Double? {
        guard let first = s.utf8.first, s.utf8.count <= 32, first == UInt8(ascii: "-") || (48...57).contains(first),
              s.utf8.allSatisfy({ (48...57).contains($0) || "-+.e".utf8.contains($0) }),
              let n = Double(s), n.isFinite, text(n) == s else { return nil }
        return n
    }

    /// A number a person or a form wrote: decimal, or a whole one in 0x, 0o, 0b.
    public static func lenient(_ raw: String) -> Double? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for (prefix, radix) in [("0x", 16), ("0o", 8), ("0b", 2)] where s.lowercased().hasPrefix(prefix) {
            return UInt64(s.dropFirst(2), radix: radix).map { Double($0) }
        }
        guard s.range(of: #"^[+-]?([0-9]+\.?[0-9]*|\.[0-9]+)([eE][+-]?[0-9]+)?\z"#, options: .regularExpression) != nil else { return nil }
        return Double(s.hasSuffix(".") ? s + "0" : s).flatMap { $0.isFinite ? $0 : nil }
    }
}
