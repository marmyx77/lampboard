// Ported from Paperclip (github.com/paperclipai/paperclip),
// ui/src/components/task-chat/question-validation-pattern.ts at dadbc495,
// `matchSafeQuestionValidationPattern`. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: Swift's characters as UTF-16 units, as theirs are. See Ported/PAPERCLIP.md.
import Foundation

/// A pattern of fixed width, matched by hand: what an app may check while the person
/// types. Any other pattern is `unsupported` there, and checked where a process can be
/// stopped (`PatternChild`): a pattern that backtracks never runs in the app or in `lampd`.
public enum QuestionPattern {

    public enum Match: Sendable, Equatable { case match, noMatch, unsupported }

    static let maxLength = 256
    private typealias Unit = UInt16
    private typealias Matcher = (Unit) -> Bool

    private static func unit(_ c: Character) -> Unit { c.utf16.first! }
    private static let refused = Set("(){}*+?|^$".utf16)

    // theirs: ui/src/components/task-chat/question-validation-pattern.ts#matchSafeQuestionValidationPattern at dadbc495
    public static func match(_ pattern: String, _ value: String) -> Match {
        let units = Array(pattern.utf16)
        guard units.count >= 2, units.count <= maxLength, units.first == unit("^"), units.last == unit("$") else { return .unsupported }
        let source = Array(units.dropFirst().dropLast())
        var matchers: [Matcher] = []
        var at = 0
        while at < source.count {
            let token = source[at]
            at += 1
            if refused.contains(token) || token == unit("]") { return .unsupported }
            if token == unit("[") {
                guard let (matcher, next) = characterClass(source, at) else { return .unsupported }
                matchers.append(matcher)
                at = next
            } else if token == unit("\\") {
                guard at < source.count else { return .unsupported }
                matchers.append(escaped(source[at]))
                at += 1
            } else if token == unit(".") {
                matchers.append { ![0x0A, 0x0D, 0x2028, 0x2029].contains($0) }
            } else {
                matchers.append { $0 == token }
            }
        }
        let text = Array(value.utf16)
        guard text.count == matchers.count else { return .noMatch }
        return zip(matchers, text).allSatisfy { $0($1) } ? .match : .noMatch
    }

    private static func escaped(_ token: Unit) -> Matcher {
        let digit: Matcher = { (0x30...0x39).contains($0) }
        let word: Matcher = { digit($0) || (0x41...0x5A).contains($0) || (0x61...0x7A).contains($0) || $0 == 0x5F }
        let space: Matcher = { [0x20, 0x09, 0x0A, 0x0D, 0x0C, 0x0B].contains($0) }
        switch token {
        case unit("d"): return digit
        case unit("D"): return { !digit($0) }
        case unit("w"): return word
        case unit("W"): return { !word($0) }
        case unit("s"): return space
        case unit("S"): return { !space($0) }
        default: return { $0 == token }
        }
    }

    /// A class, and where it ends; an escape with a meaning of its own is not read in one.
    private static func characterClass(_ source: [Unit], _ start: Int) -> (Matcher, Int)? {
        var at = start
        let negated = at < source.count && source[at] == unit("^")
        if negated { at += 1 }
        var ranges: [ClosedRange<Unit>] = []
        func read() -> Unit? {
            guard at < source.count, source[at] != unit("]") else { return nil }
            let current = source[at]
            at += 1
            guard current == unit("\\") else { return current }
            guard at < source.count else { return nil }
            let escaped = source[at]
            at += 1
            return Array("dDsSwW".utf16).contains(escaped) ? nil : escaped
        }
        while at < source.count, source[at] != unit("]") {
            guard let first = read() else { return nil }
            if at + 1 < source.count, source[at] == unit("-"), source[at + 1] != unit("]") {
                at += 1
                guard let last = read(), first <= last else { return nil }
                ranges.append(first...last)
            } else {
                ranges.append(first...first)
            }
        }
        guard at < source.count, !ranges.isEmpty else { return nil }
        let kept = ranges
        return ({ c in kept.contains { $0.contains(c) } != negated }, at + 1)
    }
}
