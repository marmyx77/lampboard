import Foundation

extension ClaudeTaskRun {
    /// The JSON objects of an output, a line each, split at LF and CRLF alone (a
    /// U+2028 inside a text splits nothing): what the probes of the other agents read.
    static func records(_ stdout: String) -> [[String: Any]] {
        Data(stdout.utf8).split(separator: 0x0A).compactMap { line in
            let trimmed = String(decoding: line, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("{") else { return nil }
            return (try? JSONSerialization.jsonObject(with: Data(trimmed.utf8))) as? [String: Any]
        }
    }
}
