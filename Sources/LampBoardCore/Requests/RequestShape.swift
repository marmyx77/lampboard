// Follows the validators of Paperclip's packages/shared/src/validators/issue.ts at dadbc495
// (MIT, Copyright (c) 2025 Paperclip AI): its limits and its words, every problem told at once.
// See Ported/PAPERCLIP.md.
import Foundation

/// What is wrong with a piece of JSON, each with where: every problem, not the first.
public struct RequestProblem: Sendable, Equatable, CustomStringConvertible {
    /// `payload.questions[2].id`.
    public var path: String
    public var message: String
    public init(_ path: String, _ message: String) { self.path = path; self.message = message }
    public var description: String { path.isEmpty ? message : "\(path): \(message)" }
}

/// An object being read, field by field, with its problems gathered as it goes. A field
/// nobody asked for is a problem too: a misspelled one would be dropped in silence.
final class RequestShape {
    let path: String
    private let fields: [String: Engine.JSON]
    private var asked: Set<String> = []
    private(set) var problems: [RequestProblem] = []

    /// At a writing a field nobody knows is refused; read back, it may be a newer lampd's.
    let strict: Bool

    init?(_ value: Engine.JSON?, _ path: String, strict: Bool, into problems: inout [RequestProblem]) {
        guard case .object(let fields)? = value else {
            problems.append(RequestProblem(path, "an object is needed"))
            return nil
        }
        self.fields = fields
        self.path = path
        self.strict = strict
    }

    func place(_ name: String) -> String { path.isEmpty ? name : "\(path).\(name)" }
    func fail(_ name: String, _ message: String) { problems.append(RequestProblem(place(name), message)) }
    func add(_ more: [RequestProblem]) { problems += more }

    /// Nil when it is absent or `null`.
    func raw(_ name: String) -> Engine.JSON? {
        asked.insert(name)
        guard let value = fields[name], value != .null else { return nil }
        return value
    }

    func has(_ name: String) -> Bool { raw(name) != nil }

    /// Text. Trimmed unless it is kept as written; its length counted as theirs is, in UTF-16
    /// units (`validators/text.ts#maxStringLength`): one letter may carry any number of marks,
    /// and they are all on the page.
    /// - Parameter units: UTF-16's, where theirs bounds with `maxStringLength`; else code points,
    ///   which are what Zod's `max` counts.
    func text(_ name: String, max: Int, min: Int = 0, needed: Bool = false, verbatim: Bool = false, units: Bool = false) -> String? {
        guard let value = raw(name) else {
            if needed { fail(name, "is needed") }
            return nil
        }
        guard case .string(let written) = value else { fail(name, "is not text"); return nil }
        let text = verbatim ? written : written.scriptTrimmed
        let count = units ? text.utf16.count : text.unicodeScalars.count
        if count < min || (min > 0 && text.scriptTrimmed.isEmpty) { fail(name, min == 1 ? "is empty" : "is shorter than \(min) characters"); return nil }
        if count > max { fail(name, "is longer than \(max) characters"); return nil }
        return text
    }

    /// Written, and `null`.
    func isNull(_ name: String) -> Bool { fields[name] == .null }

    func flag(_ name: String) -> Bool? {
        let value = raw(name)
        if value == nil, fields[name] != nil { fail(name, "is true or false: left out when it is neither") }
        guard let value else { return nil }
        guard case .bool(let flag) = value else { fail(name, "is true or false"); return nil }
        return flag
    }

    func whole(_ name: String, _ range: ClosedRange<Int>) -> Int? {
        guard let value = raw(name) else { return nil }
        guard case .number(let n) = value, n.rounded() == n, n >= Double(range.lowerBound), n <= Double(range.upperBound) else {
            fail(name, "is a whole number from \(range.lowerBound) to \(range.upperBound)")
            return nil
        }
        return Int(n)
    }

    func number(_ name: String) -> Double? {
        guard let value = raw(name) else { return nil }
        guard case .number(let n) = value, n.isFinite else { fail(name, "is a number"); return nil }
        return n
    }

    /// One of a closed list.
    func choice<C: RawRepresentable & CaseIterable>(_ name: String, _ type: C.Type, needed: Bool = false) -> C? where C.RawValue == String {
        guard let value = raw(name) else {
            if needed { fail(name, "is one of \(Self.names(type))") }
            return nil
        }
        guard case .string(let text) = value, let found = C(rawValue: text) else { fail(name, "is one of \(Self.names(type))"); return nil }
        return found
    }

    private static func names<C: RawRepresentable & CaseIterable>(_ type: C.Type) -> String where C.RawValue == String {
        C.allCases.map(\.rawValue).joined(separator: ", ")
    }

    func list(_ name: String, _ count: ClosedRange<Int>, needed: Bool = false) -> [Engine.JSON]? {
        guard let value = raw(name) else {
            if needed { fail(name, "is needed") }
            return nil
        }
        guard case .array(let items) = value else { fail(name, "is a list"); return nil }
        guard count.contains(items.count) else {
            fail(name, items.count < count.lowerBound ? "needs at least \(count.lowerBound)" : "takes at most \(count.upperBound)")
            return nil
        }
        return items
    }

    /// A list of names.
    func names(_ name: String, _ count: ClosedRange<Int>, max: Int) -> [String]? {
        guard let items = list(name, count) else { return nil }
        var out: [String] = []
        for (index, item) in items.enumerated() {
            guard case .string(let text) = item, !text.trimmed.isEmpty, text.trimmed.utf16.count <= max else {
                problems.append(RequestProblem("\(place(name))[\(index)]", "is text of at most \(max) characters"))
                continue
            }
            out.append(text.trimmed)
        }
        return out
    }

    /// Objects of a list, each read by `body` with its place in it.
    func objects<T>(_ name: String, _ count: ClosedRange<Int>, needed: Bool = true, _ body: (RequestShape, Int) -> T?) -> [T] {
        guard let items = list(name, count, needed: needed) else { return [] }
        return items.enumerated().compactMap { index, item in
            guard let shape = RequestShape(item, "\(place(name))[\(index)]", strict: strict, into: &problems) else { return nil }
            let value = body(shape, index)
            shape.finish()
            problems += shape.problems
            return value
        }
    }

    func object<T>(_ name: String, _ body: (RequestShape) -> T?) -> T? {
        guard let value = raw(name), let shape = RequestShape(value, place(name), strict: strict, into: &problems) else { return nil }
        let out = body(shape)
        shape.finish()
        problems += shape.problems
        return out
    }

    /// What was written and nobody read.
    func finish() {
        guard strict else { return }
        for name in fields.keys.sorted() where !asked.contains(name) { fail(name, "is not a field here") }
    }

    /// Fields nobody reads are the writer's own here.
    func passOver() { asked.formUnion(fields.keys) }

    /// Ids that must not repeat in a list.
    func unique(_ name: String, _ ids: [String], field: String = "id", _ message: String) {
        var seen: Set<String> = []
        for (index, id) in ids.enumerated() where !seen.insert(id).inserted {
            problems.append(RequestProblem("\(place(name))[\(index)]" + (field.isEmpty ? "" : ".\(field)"), message))
        }
    }
}

extension String {
    /// Trimmed of what JavaScript's `trim` takes, and of nothing else: not of U+200B or U+0085,
    /// and of a byte order mark.
    var scriptTrimmed: String {
        func isSpace(_ c: Unicode.Scalar) -> Bool {
            switch c.value {
            case 0x09...0x0D, 0x20, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF: return true
            default: return false
            }
        }
        let all = unicodeScalars
        guard let first = all.firstIndex(where: { !isSpace($0) }), let last = all.lastIndex(where: { !isSpace($0) }) else { return "" }
        return String(all[first...last])
    }
}
