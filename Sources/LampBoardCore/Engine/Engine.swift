import Foundation

/// The engine's contract (docs/11-engine-contract.md): what a run, a wake, a
/// role, a delivery, a request, a product, a cost and a routine are, the states
/// they go through, and the rows `lampd`'s store keeps them in. Plain values,
/// shared by `lampd`, which writes them, and the apps, which read them.
///
/// The items stay the Registro's: there is no second task object. An item is
/// what is to be done; an `Execution` (the executor's task) is an item, or a
/// spec of the person's, being carried out; a `Run` is one try of it.
public enum Engine {

    /// The version of this contract, said in docs/11.
    public static let version = 1

    /// The kinds of value a column holds besides text. A column is named as the
    /// property is.
    public enum Column: Sendable, Equatable {
        case int, real, bool, date
        /// An array or an object, kept as JSON text.
        case json
    }

    /// JSON as it came, for what a source carries and nobody here reads into.
    public enum JSON: Codable, Hashable, Sendable {
        case null, bool(Bool), number(Double), string(String), array([JSON]), object([String: JSON])

        public init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if c.decodeNil() { self = .null }
            else if let v = try? c.decode(Bool.self) { self = .bool(v) }
            else if let v = try? c.decode(Double.self) { self = .number(v) }
            else if let v = try? c.decode(String.self) { self = .string(v) }
            else if let v = try? c.decode([JSON].self) { self = .array(v) }
            else { self = .object(try c.decode([String: JSON].self)) }
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.singleValueContainer()
            switch self {
            case .null: try c.encodeNil()
            case .bool(let v): try c.encode(v)
            case .number(let v): try c.encode(v)
            case .string(let v): try c.encode(v)
            case .array(let v): try c.encode(v)
            case .object(let v): try c.encode(v)
            }
        }
    }
}

/// A row of the store: a Codable value, the table it lives in, the columns that
/// name it, and the columns that are not text.
public protocol EngineRow: Codable, Sendable, Equatable {
    static var table: String { get }
    static var key: [String] { get }
    static var columns: [String: Engine.Column] { get }
}

/// What an event does to a state.
public enum EngineMove<State: Equatable & Sendable>: Equatable, Sendable {
    case to(State)
    /// It is already so: the event is heard again and changes nothing.
    case same
    case refused(String)

    public var state: State? { if case .to(let s) = self { return s }; return nil }
}

/// A state with its table: every pair of state and event has one answer. A pair
/// the table does not name is refused, so a new state or a new event is refused
/// everywhere until somebody writes its line.
public protocol EngineState: RawRepresentable, CaseIterable, Codable, Hashable, Sendable where RawValue == String {
    associatedtype Event: RawRepresentable & CaseIterable & Hashable & Sendable where Event.RawValue == String
    /// Event → state → the state after it; the same state is `same`.
    static var moves: [Event: [Self: Self]] { get }
    /// What it is called in a refusal: «run», «wake».
    static var noun: String { get }
}

extension EngineState {
    public func after(_ event: Event) -> EngineMove<Self> {
        guard let next = Self.moves[event]?[self] else {
            return .refused("a \(rawValue) \(Self.noun) does not take \(event.rawValue)")
        }
        return next == self ? .same : .to(next)
    }

    /// Nothing moves it any more.
    public var isTerminal: Bool {
        !Self.moves.values.contains { $0[self].map { $0 != self } ?? false }
    }

    /// The states an event moves, for a compare-and-set that names them.
    public static func movable(by event: Event) -> [Self] {
        (moves[event] ?? [:]).filter { $0.key != $0.value }.map(\.key).sorted { $0.rawValue < $1.rawValue }
    }
}

extension Dictionary {
    /// `[.a, .b]` all to one value: how the tables are written.
    static func all(_ from: [Key], to value: Value) -> [Key: Value] {
        Dictionary(uniqueKeysWithValues: from.map { ($0, value) })
    }

    func also(_ other: [Key: Value]) -> [Key: Value] { merging(other) { _, new in new } }
}
