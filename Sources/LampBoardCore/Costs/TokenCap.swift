import Foundation

/// A cap typed by a person, in tokens a week (J6). The field said «300k tokens» and
/// took a bare 300 as three hundred tokens: a cap a role's first test passed at once.
/// Here the unit is said and read: `300k` is 300,000, `2M` two million, a whole
/// figure of a thousand or more is tokens, and a bare number under a thousand is
/// refused with what it would have meant.
public enum TokenCap {

    public enum Read: Equatable, Sendable {
        /// Nothing typed: no cap.
        case none
        case tokens(Int)
        /// What is wrong, in the words shown under the field.
        case wrong(String)
    }

    /// The field's label: the unit, with an example of each.
    public static let label = "Cap a week (300k, 2M)"

    public static func read(_ text: String) -> Read {
        var t = text.lowercased().replacingOccurrences(of: "tokens", with: "").replacingOccurrences(of: "token", with: "")
        t = t.filter { !$0.isWhitespace && $0 != "," && $0 != "_" }
        if t.isEmpty { return .none }
        let unit: Double
        if t.hasSuffix("k") { unit = 1000; t.removeLast() } else if t.hasSuffix("m") { unit = 1_000_000; t.removeLast() } else { unit = 1 }
        guard let n = Double(t), n.isFinite, n > 0 else { return .wrong("A cap is a number of tokens: 300k, 2M or 300,000.") }
        if unit == 1, n < 1000 {
            let whole = Int(n)
            return .wrong("Say the unit: \(whole)k is \(grouped(whole * 1000)) tokens, \(whole) alone is too few to run anything.")
        }
        let total = (n * unit).rounded()
        guard total >= 1, total < Double(Int.max) else { return .wrong("A cap is a number of tokens: 300k, 2M or 300,000.") }
        return .tokens(Int(total))
    }

    /// The tokens, said back under the field.
    public static func said(_ tokens: Int) -> String { "\(grouped(tokens)) tokens a week" }

    static func grouped(_ n: Int) -> String {
        let digits = String(n)
        var out = ""
        for (i, c) in digits.enumerated() {
            if i > 0, (digits.count - i) % 3 == 0 { out.append(",") }
            out.append(c)
        }
        return out
    }
}
