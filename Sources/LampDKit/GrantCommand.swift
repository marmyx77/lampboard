import Foundation
import LampBoardCore

/// `lampd grant`: what a role's runs may do. The person's alone: who asks is the one
/// `Caller`, fail closed (D267), and what cannot be shown to be the person is refused.
/// A fence, not a wall: a program of the same account writes the same files.
public struct GrantCommand {
    public let paths: LampDPaths
    public let caller: Caller

    public init(paths: LampDPaths, caller: Caller) {
        self.paths = paths
        self.caller = caller
    }

    public struct Output: Equatable, Sendable {
        public var text: String
        public var code: Int32
        init(_ text: String, _ code: Int32 = 0) {
            self.text = text
            self.code = code
        }
    }

    public var refusal: String? { Self.refusal(caller, "gives a role more") }

    /// The words of a verb that is the person's, to anybody else (`grant`, `task say`).
    public static func refusal(_ caller: Caller, _ what: String) -> String? {
        guard case .agent(let why) = caller else { return nil }
        return "only the person \(what): this is \(why)"
    }

    /// As the command line says it: `grant <verb> --name value…`.
    public func run(_ arguments: [String], option: (String) -> String?, home: String) -> Output {
        run(Array(arguments.dropFirst().prefix { !$0.hasPrefix("-") }),
            options: ["project", "role", "permissions", "tools", "folders", "mcp", "confine"].reduce(into: [:]) { $0[$1] = option($1) }, home: home, now: Date())
    }

    /// `grant list`, `grant set --project p --role r …`, `grant revoke --project p --role r`.
    public func run(_ words: [String], options: [String: String], home: String, now: Date) -> Output {
        let grants = RunGrants(paths: paths)
        if words.first == "list" {
            let lines = grants.all().map { "\($0.project)/\($0.role)  \($0.grant.line)" }
            return Output(lines.isEmpty ? "no grant: every role's runs accept edits, with five tools, and skip nothing" : lines.joined(separator: "\n"))
        }
        if let refusal { return Output(refusal, 1) }
        guard let project = options["project"], let role = options["role"], !project.isEmpty, !role.isEmpty else { return Output("grant \(words.first ?? "set") --project <p> --role <r>", 2) }
        do {
            if words.first == "revoke" {
                return try grants.revoke(project: project, role: role) ? Output("\(project)/\(role): no grant") : Output("\(project)/\(role) had no grant", 1)
            }
            var grant = grants.of(project: project, role: role) ?? RunGrant()
            func list(_ name: String) -> [String]? { options[name].map { $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } } }
            if let said = options["permissions"] {
                guard let one = RunGrant.Permissions(rawValue: said) else { return Output("permissions are \(RunGrant.Permissions.allCases.map(\.rawValue).joined(separator: ", "))", 2) }
                grant.permissions = one
            }
            if let tools = list("tools") { grant.tools = tools }
            if let folders = list("folders") { grant.folders = folders }
            if let mcp = options["mcp"] { grant.mcp = mcp == "all" ? nil : mcp == "none" ? [] : list("mcp") }
            if let said = options["confine"] {
                guard let one = RunGrant.Confine(rawValue: said) else { return Output("confine is none or folder", 2) }
                grant.confine = one
            }
            if let problem = grant.problem(home: home) { return Output(problem, 2) }
            try grants.set(project: project, role: role, grant, by: "terminal", now: now)
            return Output("\(project)/\(role): \(grant.line)")
        } catch {
            return Output("not kept: \(error)", 1)
        }
    }
}
