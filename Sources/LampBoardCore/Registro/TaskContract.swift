import Foundation

/// The executor's contract (§13 step 7): what a task asks of an adapter, and
/// what every adapter answers, in the same JSON whichever agent ran it. Two
/// adapters: Claude Code headless, built in, and `command` — any executable that
/// reads the spec on standard input and writes its answer on standard output
/// (`CommandTaskRun`). The field names are shared by both: keep them exactly.
public enum TaskAdapter: String, Codable, Sendable, CaseIterable {
    case claude, command
}

/// The contract's JSON: ISO 8601 dates, keys sorted.
public enum TaskContract {
    public static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    public static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    /// A spec from its JSON, or why not.
    public static func spec(_ data: Data) -> Result<TaskSpec, TaskSpecError> {
        let spec: TaskSpec
        do { spec = try decoder.decode(TaskSpec.self, from: data) } catch {
            return .failure(TaskSpecError(message: "the spec is not a task: \(describe(error))"))
        }
        if let problem = spec.problem { return .failure(TaskSpecError(message: problem)) }
        return .success(spec)
    }

    public static func json(_ result: TaskResult) -> String {
        (try? encoder.encode(result)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    static func describe(_ error: Error) -> String {
        switch error {
        case DecodingError.keyNotFound(let key, _): return "\(key.stringValue) is missing"
        case DecodingError.typeMismatch(_, let context), DecodingError.valueNotFound(_, let context):
            return "\(context.codingPath.map(\.stringValue).joined(separator: ".")) has the wrong type"
        case DecodingError.dataCorrupted(let context):
            let path = context.codingPath.map(\.stringValue).joined(separator: ".")
            return path.isEmpty ? "not JSON" : "\(path) is not one of the values it takes"
        default: return "\(error)"
        }
    }
}

public struct TaskSpecError: Error, Equatable, Sendable {
    public var message: String
}

extension KeyedEncodingContainer {
    mutating func encodeOrNull<T: Encodable>(_ value: T?, forKey key: Key) throws {
        if let value { try encode(value, forKey: key) } else { try encodeNil(forKey: key) }
    }
}
