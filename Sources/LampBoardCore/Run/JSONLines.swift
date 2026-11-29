import Foundation

/// The objects of an output that has one a line; what is not one is left out. Lines
/// end at a newline and at nothing else (E22).
enum JSONLines {
    static func record(_ line: String) -> [String: Any]? {
        guard line.hasPrefix("{") else { return nil }
        return (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any]
    }

    static func records(_ text: String) -> [[String: Any]] {
        ClaudeStreamReader.lines(of: text).compactMap { record($0.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r"))) }
    }
}
