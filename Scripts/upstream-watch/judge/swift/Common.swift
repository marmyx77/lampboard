import Foundation
@testable import LampBoardCore

// Judge <calls.jsonl> <answers.jsonl>: each recorded call of Paperclip's, answered by LampBoard's own code.
// An answer is {"i": line, "out": …} in the words compare.mjs projects theirs to, {"i", "skip": why} for an
// input this code never has, or nothing at all for a function no adapter of this build knows.
typealias J = [String: Any]
struct Skip: Error { var why: String; init(_ why: String) { self.why = why } }
let iso: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
func date(_ x: Any?) -> Date? { ((x as? J)?["__date"] as? String ?? x as? String).flatMap { iso.date(from: $0) } }
func out(_ d: Date?) -> Any { d.map { iso.string(from: $0) as Any } ?? NSNull() }
func opt(_ x: Any?) -> Any { x ?? NSNull() }
func str(_ x: Any?) -> String? { x as? String }
func yes(_ x: Any?) -> Bool { (x as? Bool) == true }
func num(_ x: Any?) -> Double? { x is Bool ? nil : (x as? NSNumber)?.doubleValue }
func has(_ x: Any?) -> Bool { !(x == nil || x is NSNull || (x as? J)?["__undefined"] != nil) }

@main struct Judge {
    static func main() throws {
        let args = CommandLine.arguments
        let text = try String(contentsOfFile: args[1], encoding: .utf8)
        var buf = Data(); var n = 0
        for (i, line) in text.utf8.split(separator: 10).enumerated() {
            guard let c = try JSONSerialization.jsonObject(with: Data(line)) as? J, let fn = c["fn"] as? String else { continue }
            var answer: J = ["i": i]
            do {
                guard let o = try ours(fn, c["args"] as? [Any] ?? [], date(c["now"]) ?? Date()) else { continue }
                answer["out"] = o
            } catch let s as Skip { answer["skip"] = s.why }
            buf.append(try JSONSerialization.data(withJSONObject: answer, options: [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed])); buf.append(10); n += 1
        }
        try buf.write(to: URL(fileURLWithPath: args[2])); print("answered", n)
    }
}
