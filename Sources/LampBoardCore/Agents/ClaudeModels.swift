// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/claude-local/src/server/model-order.ts and
// src/index.ts (`models`) at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: the list alone, not the one the provider's API gives a key.
// See Ported/PAPERCLIP.md.
import Foundation

/// Claude's models, in the order they are shown.
public enum ClaudeModels {

    // theirs: packages/adapters/claude-local/src/index.ts#models at dadbc495
    public static let known = ["claude-fable-5-2", "claude-mythos-5", "claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-4-5", "claude-fable-5-1", "claude-fable-5",
                               "claude-opus-5", "claude-opus-4-8", "claude-opus-4-7", "claude-opus-4-6", "claude-opus-4-5", "claude-sonnet-5", "claude-sonnet-4-6",
                               "claude-sonnet-4-5"]

    static let families = ["fable": 0, "mythos": 1, "opus": 2, "sonnet": 3, "haiku": 4]
    static let names = "fable|mythos|opus|sonnet|haiku"
    static let modern = try? NSRegularExpression(pattern: "^claude-(\(names))-(\\d+)(?:-(\\d+))?$")
    static let legacy = try? NSRegularExpression(pattern: "^claude-(\\d+)(?:-(\\d+))?-(\(names))$")

    public struct Key: Equatable, Sendable {
        public var family: Int
        public var major: Int
        public var minor: Int
        /// A dated snapshot, or a revision of Bedrock's, and not the bare name.
        public var pinned: Bool
        /// Its day, 0 for none.
        public var snapshot: Int
    }

    // theirs: packages/adapters/claude-local/src/server/model-order.ts#parseClaudeModelId at dadbc495
    /// Nil for an id that is no Claude model's.
    public static func key(_ id: String) -> Key? {
        var bare = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        func cut(_ pattern: String) -> String? {
            guard let range = bare.range(of: pattern, options: .regularExpression) else { return nil }
            let found = String(bare[range])
            bare.removeSubrange(range)
            return found
        }
        _ = cut(#"\[1m\]$"#)
        _ = cut(#"^[a-z]+\.anthropic\."#)
        var pinned = cut(#"-v\d+(?::\d+)?$"#) != nil
        var snapshot = 0
        if let dated = cut(#"-\d{8}$"#) {
            pinned = true
            snapshot = Int(dated.dropFirst()) ?? 0
        }
        _ = cut("-latest$")
        func groups(_ re: NSRegularExpression?) -> [String]? {
            guard let match = re?.firstMatch(in: bare, range: NSRange(bare.startIndex..., in: bare)) else { return nil }
            return (1..<match.numberOfRanges).map { Range(match.range(at: $0), in: bare).map { String(bare[$0]) } ?? "" }
        }
        if let g = groups(modern) { return Key(family: families[g[0]] ?? 9, major: Int(g[1]) ?? 0, minor: Int(g[2]) ?? 0, pinned: pinned, snapshot: snapshot) }
        if let g = groups(legacy) { return Key(family: families[g[2]] ?? 9, major: Int(g[0]) ?? 0, minor: Int(g[1]) ?? 0, pinned: pinned, snapshot: snapshot) }
        return nil
    }

    // theirs: packages/adapters/claude-local/src/server/model-order.ts#sortClaudeModels at dadbc495
    /// The newest release of each family first, by capability; then the older ones the
    /// same way; what is no Claude model at the end, as it came.
    public static func sorted(_ ids: [String]) -> [String] {
        let keyed = ids.enumerated().map { (index: $0.offset, id: $0.element, key: key($0.element)) }
        func version(_ k: Key) -> (Int, Int) { (k.major, k.minor) }
        var newest: [Int: (Int, Int)] = [:]
        for case let k? in keyed.map(\.key) where newest[k.family].map({ version(k) > $0 }) ?? true { newest[k.family] = version(k) }
        func section(_ k: Key?) -> Int {
            guard let k, let top = newest[k.family] else { return 2 }
            return version(k) == top ? 0 : 1
        }
        func order(_ e: (index: Int, id: String, key: Key?)) -> [Int] {
            guard let k = e.key else { return [2, e.index] }
            return [section(k), k.family, -k.major, -k.minor, k.pinned ? 1 : 0, -k.snapshot, e.index]
        }
        return keyed.sorted { order($0).lexicographicallyPrecedes(order($1)) }.map(\.id)
    }
}
