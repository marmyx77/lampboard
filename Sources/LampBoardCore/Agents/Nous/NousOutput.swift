// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/hermes/src/server/execute.ts at dadbc495 (`SESSION_ID_REGEX`,
// `SESSION_ID_REGEX_LEGACY`, `TOKEN_USAGE_REGEX`, `COST_REGEX`, `cleanResponse`,
// `parseHermesOutput`, the benign standard error of `execute`). MIT, Copyright (c)
// 2025 Paperclip AI. Changed: the emoji are Unicode's own property, not a pattern.
// See Ported/PAPERCLIP.md.
// E-H3.
import Foundation

/// What `hermes chat` printed, read. Pure.
public struct NousOutput: Equatable, Sendable {
    public var session: String?
    public var response: String?
    public var input = 0
    public var output = 0
    public var usageSeen = false
    public var costUsd: Double?
    /// Its error lines, five at most, its own log left out.
    public var errorMessage: String?

    public init() {}

    // theirs: packages/adapters/hermes/src/server/execute.ts#SESSION_ID_REGEX at dadbc495
    static let sessionLine = try! NSRegularExpression(pattern: #"^session_id:\s*(\S+)"#, options: [.anchorsMatchLines])
    // theirs: packages/adapters/hermes/src/server/execute.ts#SESSION_ID_REGEX_LEGACY at dadbc495
    static let legacySession = try! NSRegularExpression(pattern: #"session[_ ](?:id|saved)[:\s]+([a-zA-Z0-9_-]+)"#, options: [.caseInsensitive])
    // theirs: packages/adapters/hermes/src/server/execute.ts#TOKEN_USAGE_REGEX at dadbc495
    static let usage = try! NSRegularExpression(pattern: #"tokens?[:\s]+(\d+)\s*(?:input|in)\b.*?(\d+)\s*(?:output|out)\b"#, options: [.caseInsensitive])
    // theirs: packages/adapters/hermes/src/server/execute.ts#COST_REGEX at dadbc495
    static let cost = try! NSRegularExpression(pattern: #"(?:cost|spent)[:\s]*\$?([\d.]+)"#, options: [.caseInsensitive])

    static func first(_ re: NSRegularExpression, _ text: String) -> [String]? {
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (1..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
    }

    // theirs: packages/adapters/hermes/src/server/execute.ts#parseHermesOutput at dadbc495
    public static func read(stdout: String, stderr: String) -> NousOutput {
        var out = NousOutput()
        let combined = stdout + "\n" + stderr
        if let id = first(sessionLine, stdout)?.first, !id.isEmpty {
            out.session = id
            // The answer is what came before its session's line.
            if let at = stdout.range(of: "\nsession_id:", options: .backwards), at.lowerBound > stdout.startIndex {
                out.response = clean(String(stdout[..<at.lowerBound]))
            }
        } else {
            if let id = first(legacySession, combined)?.first, !id.isEmpty { out.session = id }
            let cleaned = clean(stdout)
            if !cleaned.isEmpty { out.response = cleaned }
        }
        if let words = first(usage, combined) {
            out.input = Int(words[0]) ?? 0
            out.output = Int(words[1]) ?? 0
            out.usageSeen = true
        }
        if let said = first(cost, combined)?.first, let value = Double(said) { out.costUsd = value }
        if !stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let lines = stderr.components(separatedBy: "\n").filter {
                $0.range(of: "error|exception|traceback|failed", options: [.regularExpression, .caseInsensitive]) != nil
                    && $0.range(of: "INFO|DEBUG|warn", options: [.regularExpression, .caseInsensitive]) == nil
            }
            if !lines.isEmpty { out.errorMessage = lines.prefix(5).joined(separator: "\n") }
        }
        return out
    }

    static func emoji(_ c: Character?) -> Bool { c?.unicodeScalars.first?.properties.isEmojiPresentation == true }

    // theirs: packages/adapters/hermes/src/server/execute.ts#cleanResponse at dadbc495
    /// Its answer without the lines of its tools, its log and its spinner.
    public static func clean(_ raw: String) -> String {
        let kept = raw.components(separatedBy: "\n").filter { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { return true }
            if t.hasPrefix("[tool]") || t.hasPrefix("[hermes]") || t.hasPrefix("[paperclip]") || t.hasPrefix("session_id:") { return false }
            if t.range(of: #"^\[\d{4}-\d{2}-\d{2}T"#, options: .regularExpression) != nil { return false }
            if t.range(of: #"^\[done\]\s*┊"#, options: .regularExpression) != nil { return false }
            if t.hasPrefix("┊") {
                let after = t.dropFirst().drop { $0 == " " || $0 == "\t" }
                if emoji(after.first), after.first != "💬" { return false }
            }
            if emoji(t.first) {
                let rest = t.dropFirst().trimmingCharacters(in: .whitespaces)
                if ["", "Completed", "Running", "Error"].contains(rest) { return false }
            }
            return true
        }.map { line -> String in
            var t = line.replacingOccurrences(of: #"^\s*┊\s*💬\s*"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
            t = t.replacingOccurrences(of: #"^\[done\]\s*"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
            return t
        }
        return kept.joined(separator: "\n").replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // theirs: packages/adapters/hermes/src/server/execute.ts#execute (wrappedOnLog) at dadbc495
    /// A line of its standard error that is its own log, not a failure: shown, never as one.
    public static func benign(_ line: String) -> Bool {
        let t = line.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
        return t.range(of: #"^\[?\d{4}[-/]\d{2}[-/]\d{2}T"#, options: .regularExpression) != nil
            || t.range(of: #"^[A-Z]+:\s+(INFO|DEBUG|WARN|WARNING)\b"#, options: .regularExpression) != nil
            || t.contains("Successfully registered all tools") || t.range(of: "MCP [Ss]erver", options: .regularExpression) != nil
            || t.contains("tool registered successfully") || t.contains("Application initialized")
    }

    /// Its standard error without its own log: what a failure is told by.
    public static func errors(_ stderr: String) -> [String] {
        stderr.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !benign($0) }
    }
}
