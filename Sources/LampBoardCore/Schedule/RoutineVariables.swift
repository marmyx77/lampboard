// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/shared/src/routine-variables.ts, and the variable rules of
// server/src/services/routines.ts (`normalizeRoutineVariableValue`,
// `assertScheduleCompatibleVariables`, `resolveRoutineVariableValues`), at dadbc495.
// MIT, Copyright (c) 2025 Paperclip AI.
// Changed: a value is text, a number or yes/no (no objects); the clock is handed in;
// the problems are LampBoard's words. See Ported/PAPERCLIP.md.
import Foundation

/// A value of a variable: text, a number, or yes/no.
public enum RoutineValue: Codable, Sendable, Equatable {
    case text(String)
    case number(Double)
    case bool(Bool)

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else { self = .text(try c.decode(String.self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .text(let s): try c.encode(s)
        case .number(let n): try c.encode(n)
        case .bool(let b): try c.encode(b)
        }
    }

    /// As it reads in a sentence.
    public var words: String {
        switch self {
        case .text(let s): return s
        case .bool(let b): return b ? "true" : "false"
        case .number(let n): return PlainNumber.text(n)
        }
    }

    var isBlank: Bool {
        if case .text(let s) = self { return s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return false
    }
}

/// A variable a routine's words name with `{{name}}`.
public struct RoutineVariable: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable, CaseIterable { case text, textarea, number, boolean, select, date }

    public var name: String
    public var label: String?
    public var type: Kind
    public var defaultValue: RoutineValue?
    public var required: Bool
    public var options: [String]

    public init(name: String, label: String? = nil, type: Kind = .text, defaultValue: RoutineValue? = nil,
                required: Bool = true, options: [String] = []) {
        self.name = name
        self.label = label
        self.type = type
        self.defaultValue = defaultValue
        self.required = required
        self.options = options
    }

    /// A declaration says its name; the rest has a default.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        label = try c.decodeIfPresent(String.self, forKey: .label)
        type = try c.decodeIfPresent(Kind.self, forKey: .type) ?? .text
        defaultValue = try c.decodeIfPresent(RoutineValue.self, forKey: .defaultValue)
        required = try c.decodeIfPresent(Bool.self, forKey: .required) ?? true
        options = try c.decodeIfPresent([String].self, forKey: .options) ?? []
    }

    public struct Problem: Error, Equatable, CustomStringConvertible {
        public var description: String
        init(_ text: String) { description = text }
    }

    /// The value as the variable takes it, or why not.
    public func normalized(_ raw: RoutineValue?) throws -> RoutineValue? {
        guard let raw else { return nil }
        switch type {
        case .boolean: return .bool(try yes(raw))
        case .number: return .number(try number(raw))
        case .date:
            guard case .text(let s) = raw else { throw Problem("Variable \"\(name)\" must be a YYYY-MM-DD date") }
            let day = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard RoutineVariables.isDate(day) else { throw Problem("Variable \"\(name)\" must be a valid YYYY-MM-DD date") }
            return .text(day)
        case .select:
            guard options.contains(raw.words) else {
                throw Problem("Variable \"\(name)\" must match one of: \(options.joined(separator: ", "))")
            }
            return .text(raw.words)
        case .text, .textarea: return .text(raw.words)
        }
    }

    private func yes(_ raw: RoutineValue) throws -> Bool {
        switch raw {
        case .bool(let b): return b
        case .number(let n) where n == 0 || n == 1: return n == 1
        case .text(let s):
            let word = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if ["true", "1", "yes", "y", "on"].contains(word) { return true }
            if ["false", "0", "no", "n", "off"].contains(word) { return false }
        default: break
        }
        throw Problem("Variable \"\(name)\" must be a boolean")
    }

    private func number(_ raw: RoutineValue) throws -> Double {
        switch raw {
        case .number(let n) where n.isFinite: return n
        case .text(let s):
            if let n = PlainNumber.lenient(s) { return n }
        default: break
        }
        throw Problem("Variable \"\(name)\" must be a number")
    }
}

public enum RoutineVariables {

    /// `{{name}}`, its underscores escaped or not, as a rich text editor writes them.
    private static let matcher = try! NSRegularExpression(pattern: #"\{\{[\s\x0B\x{FEFF}]*([A-Za-z](?:\\_|[A-Za-z0-9_])*)[\s\x0B\x{FEFF}]*\}\}"#)

    /// Always there, with no need to be declared.
    public static let builtins: Set<String> = ["date", "timestamp"]

    public static func builtinValues(now: Date) -> [String: RoutineValue] {
        let iso = DateFormatter()
        iso.locale = Locale(identifier: "en_US_POSIX")
        iso.timeZone = TimeZone(identifier: "UTC")
        iso.dateFormat = "yyyy-MM-dd"
        let day = iso.string(from: now)
        iso.dateFormat = "MMMM d, yyyy 'at' h:mm a 'UTC'"
        return ["date": .text(day), "timestamp": .text(iso.string(from: now))]
    }

    public static func isName(_ s: String) -> Bool {
        s.range(of: #"^[A-Za-z][A-Za-z0-9_]*\z"#, options: .regularExpression) != nil
    }

    /// `startDate`: a name ending in a capital `Date` is a date unless it is said otherwise.
    public static func isDateName(_ s: String) -> Bool { isName(s) && s.count > 4 && s.hasSuffix("Date") }

    /// A real day, written YYYY-MM-DD.
    public static func isDate(_ s: String) -> Bool {
        guard s.utf8.count == 10, s.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}\z"#, options: .regularExpression) != nil else { return false }
        let parts = s.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]) else { return false }
        let leap = (parts[0] % 4 == 0 && parts[0] % 100 != 0) || parts[0] % 400 == 0
        let days = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][parts[1] - 1]
        return (1...days).contains(parts[2])
    }

    /// The names the templates use, each once, in the order they appear.
    public static func names(in templates: [String?]) -> [String] {
        var out: [String] = []
        for template in templates.compactMap({ $0 }) {
            for (_, name) in places(template) where !out.contains(name) { out.append(name) }
        }
        return out
    }

    private static func places(_ template: String) -> [(range: Range<String.Index>, name: String)] {
        let all = NSRange(template.startIndex..., in: template)
        return matcher.matches(in: template, range: all).compactMap { match in
            guard let whole = Range(match.range, in: template), let name = Range(match.range(at: 1), in: template) else { return nil }
            return (whole, template[name].replacingOccurrences(of: "\\_", with: "_"))
        }
    }

    /// The variables of a routine whose words changed: the ones it names now,
    /// each as it was declared, the new ones required.
    public static func synced(_ templates: [String?], existing: [RoutineVariable] = []) -> [RoutineVariable] {
        names(in: templates).filter { !builtins.contains($0) }.map { name in
            existing.first { $0.name == name } ?? RoutineVariable(name: name, type: isDateName(name) ? .date : .text)
        }
    }

    /// The template with its values; a name nobody gave a value stays as it is written.
    public static func filled(_ template: String?, _ values: [String: RoutineValue]) -> String? {
        guard let template, !values.isEmpty else { return template }
        var out = ""
        var from = template.startIndex
        for (range, name) in places(template) {
            guard let value = values[name] else { continue }
            out += template[from..<range.lowerBound] + value.words
            from = range.upperBound
        }
        return out + template[from...]
    }

    /// What is wrong with a declaration: its names, its default, its options.
    public static func check(_ variables: [RoutineVariable]) throws {
        var seen: Set<String> = []
        for v in variables {
            guard seen.insert(v.name).inserted else { throw RoutineVariable.Problem("Variable \"\(v.name)\" is declared twice") }
            if v.type != .select, !v.options.isEmpty { throw RoutineVariable.Problem("Variable \"\(v.name)\": only a select has options") }
            if v.type == .select, let d = v.defaultValue {
                guard case .text = d else {
                    throw RoutineVariable.Problem("Variable \"\(v.name)\" must match one of: \(v.options.joined(separator: ", "))")
                }
            }
            guard isName(v.name) else { throw RoutineVariable.Problem("Variable \"\(v.name)\" is not a name: letters, digits and _") }
            if let value = v.defaultValue { _ = try v.normalized(value) }
            if v.type == .select, v.options.isEmpty { throw RoutineVariable.Problem("Variable \"\(v.name)\" must define at least one option") }
        }
    }

    /// Nobody is there to fill in a scheduled run: every required variable has a
    /// default that can be read.
    public static func checkForSchedule(_ variables: [RoutineVariable]) throws {
        let missing = variables.filter { v in
            guard v.required else { return false }
            guard let value = try? v.normalized(v.defaultValue) else { return true }
            return value.isBlank
        }.map(\.name)
        if !missing.isEmpty {
            throw RoutineVariable.Problem("Scheduled routines require defaults for required variables: \(missing.joined(separator: ", "))")
        }
    }

    /// The values of one run: given, or the default; what is required and has
    /// neither is said.
    public static func resolved(_ variables: [RoutineVariable], given: [String: RoutineValue] = [:]) throws -> [String: RoutineValue] {
        var out: [String: RoutineValue] = [:]
        var missing: [String] = []
        for v in variables {
            if let value = try v.normalized(given[v.name] ?? v.defaultValue), !value.isBlank {
                out[v.name] = value
            } else if v.required {
                missing.append(v.name)
            }
        }
        if !missing.isEmpty { throw RoutineVariable.Problem("Missing routine variables: \(missing.joined(separator: ", "))") }
        return out
    }

    /// One run's words: its title and text with every value in place, and the
    /// values as they are kept with the run. A variable declared
    /// with a built-in name is the declared one.
    public static func run(title: String, text: String?, variables: [RoutineVariable], given: [String: RoutineValue] = [:],
                           now: Date) throws -> (title: String, text: String?, values: [String: RoutineValue]) {
        let values = try resolved(variables, given: given)
        let all = builtinValues(now: now).merging(values) { _, declared in declared }
        return (filled(title, all) ?? title, filled(text, all), values)
    }
}
