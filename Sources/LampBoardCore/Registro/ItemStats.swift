import Foundation

/// What the audit counts to: asked, answered, rejected, expired, by kind and by
/// agent (`lampd item stats`, D235).
public struct ItemStats: Codable, Sendable, Equatable {

    public struct Filter: Codable, Sendable, Equatable {
        public var project: String?
        public var role: String?
        public var since: Date?

        public init(project: String? = nil, role: String? = nil, since: Date? = nil) {
            self.project = project
            self.role = role
            self.since = since
        }

        func takes(_ line: ItemAudit) -> Bool {
            (project == nil || line.project == project) && (role == nil || line.role == role) && since.map { line.at >= $0 } ?? true
        }
    }

    public struct Counts: Codable, Sendable, Equatable {
        public var asked = 0
        public var again = 0
        public var reopened = 0
        public var answered = 0
        public var settled = 0
        public var rejected = 0
        public var withdrawn = 0
        public var given = 0
        public var expired = 0
        public var reversed = 0
        /// Answered with another choice than the one proposed, words included.
        public var overruled = 0
        public init() {}

        mutating func take(_ line: ItemAudit) {
            switch line.step {
            case .asked: asked += 1
            case .again: again += 1
            case .reopened: reopened += 1
            case .reversed: reversed += 1
            case .resolved:
                switch line.status {
                case .answered?: answered += 1
                case .settled?: settled += 1
                case .rejected?: rejected += 1
                case .withdrawn?: withdrawn += 1
                case .given?: given += 1
                case .expired?: expired += 1
                case nil: break
                }
                if line.asProposed == false { overruled += 1 }
            }
        }

        /// Times an item left; with `asked` and `reopened` it says how many are open.
        public var left: Int { answered + settled + rejected + withdrawn + given + expired }
    }

    public struct Group: Codable, Sendable, Equatable {
        public var name: String
        public var counts: Counts
    }

    public var filter: Filter
    public var total: Counts
    public var kinds: [Group]
    public var agents: [Group]

    public static func make(_ events: [RegistroEvent], filter: Filter = .init()) -> ItemStats {
        let lines = ItemAudit.lines(events).filter(filter.takes)
        return ItemStats(filter: filter, total: counts(lines), kinds: groups(lines) { $0.kind.rawValue }, agents: groups(lines, by: agent))
    }

    /// A role by its name; a conversation by its project, never by its id.
    static func agent(_ line: ItemAudit) -> String { line.role.map { "\(line.project)/\($0)" } ?? line.project }

    private static func counts(_ lines: [ItemAudit]) -> Counts {
        lines.reduce(into: Counts()) { $0.take($1) }
    }

    private static func groups(_ lines: [ItemAudit], by name: (ItemAudit) -> String) -> [Group] {
        Dictionary(grouping: lines, by: name).map { Group(name: $0.key, counts: counts($0.value)) }.sorted { $0.name < $1.name }
    }
}
