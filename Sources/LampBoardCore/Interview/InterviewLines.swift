import Foundation

/// The person's own lines in a first conversation, as the Mac sent them, kept by the
/// conversation they belong to (J2): one project's words never show in the next one's chat.
public struct InterviewLines: Equatable, Sendable {

    public struct Line: Equatable, Sendable {
        public var at: Date
        public var text: String
        public init(at: Date, text: String) { (self.at, self.text) = (at, text) }
    }

    public struct Key: Hashable, Sendable {
        public var project: String
        public var task: String
        public init(project: String, task: String) { (self.project, self.task) = (project, task) }
    }

    private var lines: [Key: [Line]] = [:]

    public init() {}

    public mutating func add(_ text: String, at: Date, project: String, task: String) {
        lines[Key(project: project, task: task), default: []].append(Line(at: at, text: text))
    }

    /// What the person said in this one conversation, oldest first.
    public func of(project: String, task: String) -> [Line] { lines[Key(project: project, task: task)] ?? [] }
}
