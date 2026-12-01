// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapter-utils/src/types.ts and server/src/adapters/registry.ts at
// dadbc495 (`ServerAdapterModule`: the type, the capability flags, the session
// management, the skill delivery, the model list). MIT, Copyright (c) 2025
// Paperclip AI. Changed: one value that says what an agent takes, read before a
// run and by the sheets; what an agent does not take is refused, not dropped.
// See Ported/PAPERCLIP.md.
import Foundation

/// The executor's agent, by its name (E-P4): `claude`, `codex`, or one a folder of
/// the person's adds (`AgentManifest`). A name this `lampd` does not know is read,
/// kept and refused where it would be run, never a line lost.
public struct TaskAdapter: RawRepresentable, Codable, Hashable, Sendable, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public var description: String { rawValue }

    public static let claude = TaskAdapter(rawValue: "claude")
    /// An executable that speaks the executor's contract (`CommandTaskRun`).
    public static let command = TaskAdapter(rawValue: "command")
    /// Any program, judged by its exit (`PlainTaskRun`).
    public static let process = TaskAdapter(rawValue: "process")
    /// An agent reached by its address (`HTTPTaskRun`).
    public static let http = TaskAdapter(rawValue: "http")
    public static let codex = TaskAdapter(rawValue: "codex")
    /// Gemini CLI (T-L10).
    public static let gemini = TaskAdapter(rawValue: "gemini")

    /// A type's name: short, lower case, no separator a file or a unit would read.
    public static func isName(_ text: String) -> Bool {
        text.range(of: "^[a-z][a-z0-9_-]{0,39}$", options: .regularExpression) == text.startIndex..<text.endIndex
    }
}

// theirs: packages/adapter-utils/src/types.ts#ServerAdapterModule at dadbc495
/// What an agent is and what it takes: the one entry of it in the registry.
public struct AgentDescriptor: Codable, Equatable, Sendable {

    /// What a spec may ask of it. One it does not have is refused before a run.
    public enum Capability: String, Codable, Sendable, CaseIterable {
        case resume, model, effort, maxTurns, tokenBudget, systemPrompt, configDir
    }

    /// The shape of a session of its that may be resumed: `dated` is a canonical id
    /// (`NextSession.Form.dated`), and a failed run never replaces a good one (E-H4).
    public enum Session: String, Codable, Sendable { case none, uuid, word, dated }

    /// How the manual of the agents' commands reaches it.
    public enum Manual: String, Codable, Sendable { case flag, prompt, folder }

    /// What its environment test does: asks it to say hello, looks for its
    /// program, asks its address, or nothing.
    public enum Test: String, Codable, Sendable { case hello, lookup, address }

    // theirs: packages/adapter-utils/src/session-compaction.ts#AdapterSessionManagement at dadbc495
    /// How its context is kept small.
    public struct SessionManagement: Codable, Equatable, Sendable {
        public var resumes: Bool
        /// It compacts by itself; nil when nobody measured it.
        public var compacts: Bool?
        /// LampBoard starts a fresh session from a handoff, read in its transcript.
        public var rotates: Bool
        public init(resumes: Bool, compacts: Bool? = nil, rotates: Bool = false) {
            self.resumes = resumes
            self.compacts = compacts
            self.rotates = rotates
        }
    }

    public var type: TaskAdapter
    public var label: String
    /// The program looked for on the machine; nil when it is named by the spec.
    public var program: String?
    public var capabilities: [Capability]
    public var settings: [AgentSetting]
    /// The models it is known to have; an empty list takes any name.
    public var models: [String]
    public var efforts: [String]
    public var session: Session
    public var sessionManagement: SessionManagement?
    public var manual: Manual
    public var test: Test
    /// Its output is a stream of records, one a line; else it is its own words.
    public var streams: Bool
    /// The folder it was read from; nil for one of `lampd`'s own.
    public var folder: String?
    /// The executable of one that was read from a folder, absolute.
    public var command: String?

    public init(_ type: TaskAdapter, _ label: String, program: String? = nil, capabilities: [Capability] = [], settings: [AgentSetting] = [],
                models: [String] = [], efforts: [String] = [], session: Session = .none, sessionManagement: SessionManagement? = nil,
                manual: Manual = .folder, test: Test = .lookup, streams: Bool = false, folder: String? = nil, command: String? = nil) {
        self.type = type
        self.label = label
        self.program = program
        self.capabilities = capabilities
        self.settings = settings
        self.models = models
        self.efforts = efforts
        self.session = session
        self.sessionManagement = sessionManagement
        self.manual = manual
        self.test = test
        self.streams = streams
        self.folder = folder
        self.command = command
    }

    public func has(_ capability: Capability) -> Bool { capabilities.contains(capability) }
    public var isBuiltIn: Bool { folder == nil }

    /// The session to resume, or nil (S4): an id of another shape is never resumed.
    public func resumable(_ id: String?) -> String? {
        guard has(.resume), let id = id?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { return nil }
        switch session {
        case .none: return nil
        case .uuid: return SessionId.isUUID(id) ? id : nil
        case .word: return SessionId.isWord(id) ? id : nil
        case .dated: return NextSession.Form.dated.accepts(id) ? id : nil
        }
    }

    /// Why a spec asks of it what it does not take, or nil.
    public func problem(_ spec: TaskSpec) -> String? {
        let asked: [(Capability, Bool)] = [
            (.resume, spec.session != nil), (.model, spec.model != nil), (.effort, spec.effort != nil), (.maxTurns, spec.maxTurns != nil),
            (.tokenBudget, spec.tokenBudget != nil), (.systemPrompt, spec.appendSystemPrompt != nil), (.configDir, spec.configDir != nil),
        ]
        if let refused = asked.first(where: { $0.1 && !has($0.0) }) { return "\(label) takes no \(refused.0.field)" }
        if let effort = spec.effort, !efforts.isEmpty, !efforts.contains(effort) { return "effort is one of \(efforts.joined(separator: ", "))" }
        return AgentSetting.problem(spec.settings ?? [:], schema: settings, of: label)
    }

    /// The spec with nothing in it that the agent does not take: for who asks the
    /// same of whichever agent a role has.
    public func fitted(_ spec: TaskSpec) -> TaskSpec {
        var out = spec
        if !has(.resume) { out.session = nil }
        if !has(.model) { out.model = nil }
        if !has(.effort) { out.effort = nil }
        if !has(.maxTurns) { out.maxTurns = nil }
        if !has(.tokenBudget) { out.tokenBudget = nil }
        if !has(.systemPrompt) { out.appendSystemPrompt = nil }
        if !has(.configDir) { out.configDir = nil }
        return out
    }
}

extension AgentDescriptor.Capability {
    /// The spec's field it is asked by.
    var field: String {
        switch self {
        case .resume: return "session"
        case .systemPrompt: return "appendSystemPrompt"
        default: return rawValue
        }
    }
}
