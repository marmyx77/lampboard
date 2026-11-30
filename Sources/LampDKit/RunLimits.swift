import Foundation

/// How long a run's process is let go on, beside its deadline.
public struct RunLimits: Equatable, Sendable {
    /// From SIGTERM to SIGKILL.
    public var grace: TimeInterval
    /// The same for one that stood still, when its agent has another.
    public var inactivityGrace: TimeInterval? = nil
    /// From the stream's last record, or the process's own exit, to the first
    /// signal to what it left running.
    public var terminalGrace: TimeInterval
    /// The same while a message written to it waits to be taken: its turn is over, and
    /// another is to begin.
    public var mailGrace: TimeInterval = 60
    /// With neither output nor work of its own (CPU, disk, processes) for so
    /// long, it is stopped; nil never.
    public var inactivity: TimeInterval?
    /// How often the work of a silent run is looked at.
    public var sampleEvery: TimeInterval
    /// The last bytes of each stream kept.
    public var outputTail: Int
    /// The longest line read as one: a longer one is dropped.
    public var lineLimit: Int
    /// The stream ends with a `{"type":"result"}` record.
    public var endsWithResult: Bool

    public init(grace: TimeInterval = 20, terminalGrace: TimeInterval = 5, inactivity: TimeInterval? = 30 * 60,
                sampleEvery: TimeInterval = 15, outputTail: Int = 4 << 20, lineLimit: Int = 16 << 20, endsWithResult: Bool = false) {
        self.grace = grace
        self.terminalGrace = terminalGrace
        self.inactivity = inactivity
        self.sampleEvery = sampleEvery
        self.outputTail = outputTail
        self.lineLimit = lineLimit
        self.endsWithResult = endsWithResult
    }
}
