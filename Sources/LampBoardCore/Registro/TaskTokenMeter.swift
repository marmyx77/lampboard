import Foundation

/// The tokens of a run while it runs, for the budget: the stream's assistant
/// records, counted as `TranscriptTokens` counts them, one message once.
public struct TaskTokenMeter: Sendable {
    var assistantLines: [String] = []
    public private(set) var tokens = TaskTokens()

    public init() {}

    /// Takes one line of the stream; the tokens so far.
    @discardableResult
    public mutating func add(_ line: String) -> TaskTokens {
        guard line.contains("\"assistant\""), line.contains("\"usage\"") else { return tokens }
        assistantLines.append(line)
        tokens = TaskTokens(TranscriptTokens.read(lines: assistantLines))
        return tokens
    }
}
