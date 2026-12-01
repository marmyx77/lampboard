import Foundation

/// A project's setup as the team page shows it (E-K7, D411): what the project declares, whether the
/// person let it, what its runs did, and what is red. Sent by the machine; the page shows it as it is.
public struct CrewSetup: Codable, Equatable, Sendable {

    public struct Service: Codable, Equatable, Sendable {
        public var name: String
        public var command: String
        /// `auto`, or the number the project asks for.
        public var port: String
        /// `http /health`, `tcp`, `none`.
        public var health: String
        public init(name: String, command: String, port: String, health: String) { (self.name, self.command, self.port, self.health) = (name, command, port, health) }
    }

    public struct Op: Codable, Equatable, Sendable {
        public var at: Date
        public var run: String
        /// `provision`, `teardown`, `service`, `fault`.
        public var kind: String
        public var name: String
        public var state: String
        public var detail: String?
        public var red: Bool
        public init(at: Date, run: String, kind: String, name: String, state: String, detail: String?, red: Bool) {
            (self.at, self.run, self.kind, self.name, self.state, self.detail, self.red) = (at, run, kind, name, state, detail, red)
        }
    }

    public struct Port: Codable, Equatable, Sendable {
        public var port: Int, service: String, run: String
        public init(port: Int, service: String, run: String) { (self.port, self.service, self.run) = (port, service, run) }
    }

    public var project: String
    /// `off` (nothing let), `on`, `changed` (the file is not what was let: nothing of it runs).
    public var state: String
    /// One sentence, the state's.
    public var words: String
    /// The project's file is there; why it cannot be taken, when it cannot.
    public var declared: Bool
    public var problem: String?
    public var provision: [String]
    public var teardown: [String]
    public var services: [Service]
    public var allowedBy: String?
    public var allowedAt: Date?
    /// The last operations, oldest first; the faults among them are red.
    public var ops: [Op]
    /// Ports held now.
    public var ports: [Port]

    public init(project: String, state: String, words: String, declared: Bool, problem: String? = nil, provision: [String] = [], teardown: [String] = [],
                services: [Service] = [], allowedBy: String? = nil, allowedAt: Date? = nil, ops: [Op] = [], ports: [Port] = []) {
        self.project = project; self.state = state; self.words = words; self.declared = declared; self.problem = problem
        self.provision = provision; self.teardown = teardown; self.services = services; self.allowedBy = allowedBy; self.allowedAt = allowedAt
        self.ops = ops; self.ports = ports
    }

    /// The faults, newest first: what the page shows red.
    public var faults: [Op] { ops.filter(\.red).reversed() }

    /// The file the project declares it in.
    public static let file = ".lampboard/workspace.json"
}
