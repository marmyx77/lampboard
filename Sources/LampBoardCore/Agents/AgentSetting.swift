// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapter-utils/src/types.ts at dadbc495 (`AdapterConfigSchema`: a
// field's key, type, label, default, whether it must be there). MIT, Copyright
// (c) 2025 Paperclip AI. Changed: the schema is what a setting is checked by, and
// a name that is not in it is refused. See Ported/PAPERCLIP.md.
import Foundation

// theirs: packages/adapter-utils/src/types.ts#ConfigFieldSchema at dadbc495
/// One setting an agent takes in a spec's `settings`.
public struct AgentSetting: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case string, bool, number, list, map, object }

    public var name: String
    public var kind: Kind
    public var label: String
    public var required: Bool
    public var values: [String]?

    public init(_ name: String, _ kind: Kind, _ label: String, required: Bool = false, values: [String]? = nil) {
        self.name = name
        self.kind = kind
        self.label = label
        self.required = required
        self.values = values
    }

    enum CodingKeys: String, CodingKey { case name, kind, label, required, values }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        kind = try c.decode(Kind.self, forKey: .kind)
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? name
        required = try c.decodeIfPresent(Bool.self, forKey: .required) ?? false
        values = try c.decodeIfPresent([String].self, forKey: .values)
    }

    /// Why these settings are not the agent's, or nil.
    static func problem(_ given: [String: Engine.JSON], schema: [AgentSetting], of label: String) -> String? {
        for name in given.keys.sorted() where !schema.contains(where: { $0.name == name }) { return "\(label) has no setting \(name)" }
        for setting in schema {
            guard let value = given[setting.name], value != .null else {
                if setting.required { return "\(label) needs the setting \(setting.name)" }
                continue
            }
            guard setting.takes(value) else { return "settings.\(setting.name) is a \(setting.kind.rawValue)" }
            if let values = setting.values, case .string(let text) = value, !values.contains(text) {
                return "settings.\(setting.name) is one of \(values.joined(separator: ", "))"
            }
        }
        return nil
    }

    func takes(_ value: Engine.JSON) -> Bool {
        switch (kind, value) {
        case (.string, .string), (.bool, .bool), (.number, .number), (.object, .object): return true
        case (.list, .array(let all)): return all.allSatisfy { if case .string = $0 { return true } else { return false } }
        case (.map, .object(let all)): return all.values.allSatisfy { if case .string = $0 { return true } else { return false } }
        default: return false
        }
    }
}

extension TaskSpec {
    public func text(_ setting: String) -> String? { if case .string(let v)? = settings?[setting] { return v } else { return nil } }
    public func flag(_ setting: String) -> Bool? { if case .bool(let v)? = settings?[setting] { return v } else { return nil } }
    public func number(_ setting: String) -> Double? { if case .number(let v)? = settings?[setting] { return v } else { return nil } }
    public func list(_ setting: String) -> [String] {
        guard case .array(let all)? = settings?[setting] else { return [] }
        return all.compactMap { if case .string(let v) = $0 { return v } else { return nil } }
    }
    public func map(_ setting: String) -> [String: String] {
        guard case .object(let all)? = settings?[setting] else { return [:] }
        return all.compactMapValues { if case .string(let v) = $0 { return v } else { return nil } }
    }
}
