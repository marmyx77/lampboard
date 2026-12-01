// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapter-utils/src/server-utils.ts at dadbc495
// (`normalizePaperclipWakePayload`, `stringifyPaperclipWakePayload`: one payload,
// whichever agent reads it, what is malformed left out and never a wake lost).
// MIT, Copyright (c) 2025 Paperclip AI. Changed: the Registro's items, a version.
// See Ported/PAPERCLIP.md.
import Foundation

// theirs: packages/adapter-utils/src/server-utils.ts#normalizePaperclipWakePayload at dadbc495
// theirs: packages/adapter-utils/src/server-utils.ts#stringifyPaperclipWakePayload at dadbc495
/// Why a role is woken and what for, the same for every agent (E-P6): as data in the
/// spec's `wake`, and as the words every agent is given.
public struct WakePayload: Codable, Equatable, Sendable {
    /// A reader that knows another number reads what it knows.
    public static let current = 1
    static let itemLimit = 100
    static let textLimit = 2000

    public struct Item: Codable, Equatable, Sendable {
        public var id: String
        public var kind: String
        public var title: String
        /// Why it is here: `blocked`, `given`, `passed`, `answered`.
        public var why: String
        /// The person's answer, when that is why.
        public var answer: String?

        public init(id: String, kind: String, title: String, why: String, answer: String? = nil) {
            self.id = id
            self.kind = kind
            self.title = title
            self.why = why
            self.answer = answer
        }
    }

    public var version: Int
    public var project: String
    public var role: String
    public var items: [Item]
    /// The digest, a line each.
    public var digest: [String]

    public init(project: String, role: String, items: [Item] = [], digest: [String] = []) {
        version = Self.current
        self.project = project
        self.role = role
        self.items = Array(items.prefix(Self.itemLimit)).map(Self.bounded)
        self.digest = digest.map { String($0.prefix(Self.textLimit)) }
    }

    enum CodingKeys: String, CodingKey { case version, project, role, items, digest }

    /// An entry that cannot be read is left out: the wake is not.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        project = try c.decode(String.self, forKey: .project)
        role = try c.decode(String.self, forKey: .role)
        let read = (try? c.decodeIfPresent([Lenient<Item>].self, forKey: .items)) ?? nil
        items = (read ?? []).compactMap(\.value).filter { !$0.id.isEmpty }.prefix(Self.itemLimit).map(Self.bounded)
        digest = ((try? c.decodeIfPresent([Lenient<String>].self, forKey: .digest)) ?? nil ?? []).compactMap(\.value)
    }

    private struct Lenient<T: Decodable>: Decodable {
        var value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }

    private static func bounded(_ item: Item) -> Item {
        var out = item
        out.title = String(item.title.prefix(textLimit))
        out.answer = item.answer.map { String($0.prefix(textLimit)) }
        return out
    }

    /// What a digest of the project's items says to a role, as data.
    /// - Parameter addressed: whether a blocked item is this role's to answer now (T-C15).
    public static func of(_ state: RegistroState, project: String, role: String, since: Date?, digest: [String],
                          addressed: (RegistroState.Entry) -> Bool = { _ in true }) -> WakePayload {
        func item(_ entry: RegistroState.Entry, _ why: String, answer: String? = nil) -> Item {
            Item(id: entry.item.id, kind: entry.item.kind.rawValue, title: Untrusted.line(entry.item.title), why: why, answer: answer.map(Untrusted.line))
        }
        let mine = state.all.filter { $0.item.owner.project == project }
        var out = mine.filter { $0.isOpen && $0.item.kind == .blocked && $0.directorNote == nil && addressed($0) }.map { item($0, "blocked") }
        out += mine.filter { $0.isOpen && $0.ownerGoneTo != nil && $0.ownerGoneTo != "you" }.map { item($0, "passed") }
        out += mine.filter { RegistroDigest.givenToDirector($0, director: role) }.map { item($0, "given") }
        out += RegistroDigest.answered(state, project: project, since: since).map { item($0, "answered", answer: $0.answer) }
        var seen = Set<String>()
        return WakePayload(project: project, role: role, items: out.filter { seen.insert($0.id).inserted }, digest: digest)
    }
}
