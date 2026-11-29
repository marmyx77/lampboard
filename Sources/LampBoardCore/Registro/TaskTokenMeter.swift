import Foundation

/// The tokens of a run while it runs, for the budget: the stream's assistant
/// records, counted as `TranscriptTokens` counts them, one message once. Each
/// line is read once, however long the run.
public struct TaskTokenMeter {
    private var counter = TranscriptTokens.Counter()
    public private(set) var tokens = TaskTokens()

    public init() {}

    /// Takes one line of the stream; the tokens so far.
    @discardableResult
    public mutating func add(_ line: String) -> TaskTokens {
        guard line.contains("\"assistant\""), line.contains("\"usage\"") else { return tokens }
        counter.feed(line)
        tokens = TaskTokens(counter.result)
        return tokens
    }
}
