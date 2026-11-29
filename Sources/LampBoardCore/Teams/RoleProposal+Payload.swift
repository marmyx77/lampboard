// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/shared/src/validators/agent.ts (`createAgentHireSchema`) and the hire
// route's fingerprint of server/src/routes/agents.ts at dadbc495. MIT, Copyright (c)
// 2025 Paperclip AI. Changed: a role of a team, its settings the sidecar's; the same
// payload is the same proposal whoever repeats it, another for the same role is
// refused. See Ported/PAPERCLIP.md.
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

extension RoleSettings.Wake: Codable {}
extension RoleSettings.Runs: Codable {}
extension RoleSettings.Permissions: Codable {}
extension RoleSettings.Host: Codable {}

extension RoleProposal {

    /// Its settings, as the team's sidecar would say them.
    public var settings: RoleSettings {
        var s = RoleSettings()
        s.agent = agent
        s.wake = wake
        s.every = every
        s.runs = runs
        s.permissions = permissions
        s.tokens = tokens
        s.host = host
        return s
    }

    /// The role as it is written: its instructions with what it needs said after them.
    public var teamRole: TeamRole {
        var words = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tools.isEmpty { words += "\n\nWhat you need: " + tools.joined(separator: ", ") + "." }
        return TeamRole(slug: role, name: name, title: title, reportsTo: reportsTo, skills: skills, instructions: words, settings: settings)
    }

    static let maxName = 80
    static let maxWhy = 2000

    /// What is wrong with it on its own.
    var shapeProblems: [String] {
        var out: [String] = []
        func line(_ value: String?, _ what: String, _ most: Int) {
            guard let value else { return }
            if value.count > most { out.append("\(what) is \(most) characters at most") }
            if value.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) { out.append("\(what) is one line") }
        }
        line(name, "the name", Self.maxName)
        line(title, "the title", Self.maxName)
        if why.count > Self.maxWhy { out.append("why is \(Self.maxWhy) characters at most") }
        if instructions.utf8.count > TeamFormat.maxFileBytes { out.append("the instructions are \(TeamFormat.maxFileBytes) bytes at most") }
        if role.hasSuffix("\n") { out.append("role is one line") }
        for skill in skills where !TeamFormat.isSlug(skill) || skill.hasSuffix("\n") { out.append("\(skill.debugDescription) is not a skill's name") }
        for tool in tools { line(tool, "a tool", 200) }
        if Set(skills).count != skills.count { out.append("a skill is named twice") }
        if wake == .timer, every == nil { out.append("a timer says every how many minutes") }
        if let every, wake != .timer || every < 1 { out.append(every < 1 ? "every is minutes, at least 1" : "every is for a role that wakes by a timer") }
        if from.count > 20 || from.contains(where: { $0.isEmpty || $0.count > 200 }) { out.append("from is the items it comes from, at most 20") }
        return out
    }

    var moreDetail: String {
        var out = ""
        if let title { out += "\nTitle: \(title)" }
        if !tools.isEmpty { out += "\nNeeds: \(tools.joined(separator: ", "))" }
        if !skills.isEmpty { out += "\nSkills: \(skills.joined(separator: ", "))" }
        out += "\nRuns: \(AgentChoice(agent).label), \(TeamChange.wake(settings)), \(TeamChange.runs(runs)), permissions \(permissions.rawValue)"
            + (host == .mac ? ", on the Mac" : "")
        if !from.isEmpty { out += "\nFrom: \(from.joined(separator: ", "))" }
        return out
    }

    // theirs: packages/shared/src/validators/agent.ts#createAgentHireSchema at dadbc495
    /// Reads the JSON an agent wrote, field by field: what is missing, what is not what
    /// it should be, what it does not have.
    public static func read(_ data: Data, project: String) -> Result<RoleProposal, ProposalProblems> {
        guard var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return .failure(.init([#"not a JSON object: {"role":…,"name":…,"why":…,"instructions":…,"tokens":…}"#]))
        }
        var out: [String] = []
        // A template, or nothing said, is words of the role's from here on (T-H13).
        if let template = object.removeValue(forKey: "template") {
            if let words = (template as? String).flatMap(RoleTemplate.init(rawValue:)) {
                if object["instructions"] != nil { out.append("instructions or a template, not both") }
                object["instructions"] = words.instructions(name: object["name"] as? String ?? "", project: project)
            } else {
                out.append("template is one of \(RoleTemplate.allCases.map(\.rawValue).joined(separator: ", "))")
            }
        } else if object["instructions"] == nil {
            object["instructions"] = RoleTemplate.standard(name: object["name"] as? String ?? "", project: project)
        }
        let known = Set(CodingKeys.allCases.map(\.rawValue))
        for key in object.keys.sorted() where !known.contains(key) { out.append("\(key) is not a field of a role") }
        for key in ["role", "name", "why", "tokens"] where object[key] == nil || object[key] is NSNull { out.append("\(key) is missing") }
        for key in ["role", "name", "why", "instructions", "reportsTo", "title", "agent", "wake", "runs", "permissions", "host"] {
            if let value = object[key], !(value is NSNull), !(value is String) { out.append("\(key) is text") }
        }
        for key in ["tokens", "estimatedTokens", "every"] {
            guard let value = object[key], !(value is NSNull) else { continue }
            if !isInteger(value) { out.append("\(key) is a whole number") }
        }
        for key in ["tools", "skills", "from"] {
            if let value = object[key], !(value is NSNull), !(value is [String]) { out.append("\(key) is a list of texts") }
        }
        func one(_ key: String, _ values: [String]) {
            if let value = object[key] as? String, !values.contains(value) { out.append("\(key) is one of \(values.joined(separator: ", "))") }
        }
        one("agent", RoleSettings.Agent.allCases.map(\.rawValue))
        one("wake", RoleSettings.Wake.allCases.map(\.rawValue))
        one("runs", RoleSettings.Runs.allCases.map(\.rawValue))
        one("permissions", RoleSettings.Permissions.allCases.map(\.rawValue))
        one("host", RoleSettings.Host.allCases.map(\.rawValue))
        guard out.isEmpty, let clean = try? JSONSerialization.data(withJSONObject: object),
              let proposal = try? JSONDecoder().decode(RoleProposal.self, from: clean) else {
            return .failure(.init(out.isEmpty ? ["not a role proposal"] : out))
        }
        let problems = proposal.problems()
        return problems.isEmpty ? .success(proposal) : .failure(.init(problems))
    }

    /// A number of JSON's that is whole, and not a true or a false.
    public static func isInteger(_ value: Any) -> Bool {
        guard let number = value as? NSNumber else { return false }
        let type = String(cString: number.objCType)
        if type == "c" || type == "B" { return false }
        return number.doubleValue == number.doubleValue.rounded() && abs(number.doubleValue) < 1e15
    }

    // MARK: asked again (T-H04)

    // theirs: server/src/routes/agents.ts#hireFingerprint at dadbc495
    /// What its proposal is named by in a project: the role, the words, and how many of
    /// the role's were settled before. Two written at once, word for word, are one item;
    /// other words never fall into an older item's, whose words the person read; and a
    /// «Not now» stands for the same words.
    public func identity(_ project: String, routed: Bool = false, in state: RegistroState = RegistroState()) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let hash = SHA256.hash(data: (try? encoder.encode(self)) ?? Data()).prefix(8).map { String(format: "%02x", $0) }.joined()
        let settled = state.all.filter { entry in
            guard entry.item.kind == .roleProposal || routed, entry.item.owner.project == project, entry.item.proposal?.role == role, let stage = Self.stage(of: entry) else { return false }
            return stage == .withdrawn || stage == .ready
        }.count
        return "\(project):role:\(role):\(hash)" + (routed ? ":director" : "") + (settled > 0 ? ":\(settled + 1)" : "")
    }

    public enum Admission: Equatable, Sendable {
        case new
        /// Already asked, word for word: the item that asks it.
        case same(String)
        case refused(String)
    }

    /// A proposal that comes while the person may still be reading one for the same
    /// role. The same words are the same question, whichever run says them: one person
    /// reads both. Other words for the same role are another role in the same folder:
    /// refused, with what to do.
    ///
    /// One a role wrote in an org chart waits for its director (`routed`), and is not the
    /// person's: the director's, word for word the same, is another question.
    public func admission(project: String, routed: Bool = false, in state: RegistroState) -> Admission {
        let first = admission(project: project, in: state, kind: .roleProposal)
        return first == .new && routed ? admission(project: project, in: state, kind: .blocked) : first
    }

    private func admission(project: String, in state: RegistroState, kind: ItemKind) -> Admission {
        let all = state.all.filter { $0.item.owner.project == project && $0.item.proposal?.role == role }
        let open = all.filter { $0.item.kind == kind }
        if let entry = open.first(where: { $0.isOpen }) {
            return entry.item.proposal == self ? .same(entry.item.id)
                : .refused("\(entry.item.id) already proposes \(role), with other words: withdraw it first (lampd item withdraw --item \(entry.item.id)), or propose another role")
        }
        // Said yes to, and not settled yet: it is being made, whichever item the yes was to.
        if let entry = all.first(where: { Self.stage(of: $0) == .preparing }) {
            return entry.item.proposal == self ? .same(entry.item.id) : .refused("\(role) is being made, from \(entry.item.id)")
        }
        // Asked for changes: the same words again are not an answer to that.
        if let entry = all.last(where: { Self.stage(of: $0) == .revisionRequested }), entry.item.proposal == self {
            return .refused("\(entry.item.id) proposes these words, and the person asked for changes: «\(entry.answer ?? "")». Propose it changed, or withdraw it")
        }
        return .new
    }

    // theirs: server/src/services/approvals.ts#resubmit at dadbc495
    /// The proposal this one answers: the same role's, whose changes the person asked for,
    /// when it is its own proposer who proposes it again.
    public func revises(project: String, by proposer: String?, in state: RegistroState) -> RegistroState.Entry? {
        state.all.last { entry in
            entry.item.owner.project == project && entry.item.proposal?.role == role && entry.item.owner.role == proposer
                && Self.stage(of: entry) == .revisionRequested
        }
    }
}

public struct ProposalProblems: Error, Equatable {
    public var lines: [String]
    public init(_ lines: [String]) { self.lines = lines }
}
