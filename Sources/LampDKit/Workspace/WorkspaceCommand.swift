import Foundation
import LampBoardCore

/// `lampd workspace show|allow|off|log|sweep` (E-K7, D411): a project's setup and services. Off until
/// the person lets what the project declares; the letting and the turning off are the person's alone,
/// as `lampd grant` is. Whatever is red is said with ✗.
public enum WorkspaceCommand {

    public static let usage = "lampd workspace show --project <p> [--json] | allow --project <p> | off --project <p> | log --project <p> [--run <r>] | sweep"

    /// `lampd workspace …`; nil for any other verb.
    public static func output(_ arguments: [String], paths: LampDPaths, caller: () -> Caller, now: Date = Date()) -> TeamCommand.Output? {
        guard arguments.first == "workspace" else { return nil }
        func option(_ name: String) -> String? { arguments.firstIndex(of: "--\(name)").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil } }
        let verb = arguments.dropFirst().first ?? "show"
        if verb == "sweep" {
            let said = WorkspaceSweep.sweep(paths, live: { live($0, paths) }, now: now)
            return .init(text: said.isEmpty ? "nothing was left behind" : said.map { "✗ " + $0 }.joined(separator: "\n"), code: said.isEmpty ? 0 : 3)
        }
        guard let project = option("project"), TeamAction.isName(project) else { return .init(text: "usage: \(usage)", code: 2) }
        switch verb {
        case "allow", "off":
            if let why = PersonOnly.refusal(caller(), to: verb == "allow" ? "let a project's setup run" : "turn a project's setup off") {
                // An agent's try is itself red: the setup is the person's (D411).
                WorkspaceLog(paths: paths).fault(project: project, run: "-", .changed, "an agent tried to \(verb) \(project)'s setup: refused", now: now)
                return .init(text: why, code: 2)
            }
            return verb == "allow" ? allow(project, paths: paths, now: now) : off(project, paths: paths)
        case "show":
            let page = setup(project, paths: paths)
            if arguments.contains("--json") {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
                encoder.dateEncodingStrategy = .iso8601
                return .init(text: String(decoding: (try? encoder.encode(page)) ?? Data(), as: UTF8.self), code: 0)
            }
            return .init(text: lines(page).joined(separator: "\n"), code: page.state == "changed" || !page.faults.isEmpty ? 3 : 0)
        case "log":
            let ops = WorkspaceLog(paths: paths).ops(project: project, run: option("run"), limit: 200)
            return .init(text: ops.isEmpty ? "nothing was run" : ops.map(line).joined(separator: "\n"), code: 0)
        default: return .init(text: "usage: \(usage)", code: 2)
        }
    }

    static func folder(_ project: String, _ paths: LampDPaths) -> String? { TeamsConfig.load(paths.teamsFile).projects[project]?.folder }

    static func allow(_ project: String, paths: LampDPaths, now: Date) -> TeamCommand.Output {
        guard let folder = folder(project, paths) else { return .init(text: "\(project) has no team in teams.json; nothing was let", code: 2) }
        do {
            let allowed = try WorkspaceSetups(paths: paths).allow(project: project, folder: folder, by: "person", now: now)
            let s = allowed.setup
            return .init(text: "\(project)'s setup is let: \(s.provision.count) provision, \(s.services.count) service(s), \(s.teardown.count) teardown. It runs around each of its roles' runs, under the role's grant.", code: 0)
        } catch { return .init(text: "\(error); nothing was let", code: 2) }
    }

    static func off(_ project: String, paths: LampDPaths) -> TeamCommand.Output {
        do {
            return try WorkspaceSetups(paths: paths).off(project: project) ? .init(text: "\(project)'s setup is off: its runs are as they were", code: 0)
                : .init(text: "\(project) had no setup let", code: 1)
        } catch { return .init(text: "not done: \(error)", code: 1) }
    }

    static func live(_ run: String, _ paths: LampDPaths) -> Bool {
        guard let store = try? Store.open(paths) else { return true }
        return ((try? store.read { try $0.get(Engine.Run.self, run) }) ?? nil)?.state.isLive ?? false
    }

    /// The page of a project's setup, as the Mac and `show` have it.
    public static func setup(_ project: String, paths: LampDPaths) -> CrewSetup {
        let setups = WorkspaceSetups(paths: paths), log = WorkspaceLog(paths: paths)
        let found = folder(project, paths).flatMap { WorkspaceSetup.fileDigest(folder: $0) }
        let allowed = setups.allowed(project)
        let shown = allowed?.setup ?? found?.setup
        var page = CrewSetup(project: project, state: "off", words: "", declared: found != nil, problem: found?.problem,
                             provision: shown?.provision ?? [], teardown: shown?.teardown ?? [],
                             services: (shown?.services ?? []).map {
                                 .init(name: $0.name, command: $0.command, port: $0.port.map(String.init) ?? "auto",
                                       health: $0.readiness.type == "http" ? "http \($0.readiness.path ?? "/")" : $0.readiness.type)
                             },
                             allowedBy: allowed?.by, allowedAt: allowed?.at,
                             ops: log.ops(project: project, limit: 40).map {
                                 .init(at: $0.at, run: $0.run, kind: $0.kind, name: $0.name, state: $0.state, detail: $0.detail, red: $0.isRed)
                             },
                             ports: log.open().filter { $0.project == project }.map { .init(port: $0.port, service: $0.service, run: $0.run) })
        switch folder(project, paths).map({ setups.check(project: project, folder: $0) }) ?? .off {
        case .off:
            page.words = found == nil ? "Off: \(project) declares no setup (\(WorkspaceSetup.file))."
                : "Off: \(project) declares a setup, and nothing of it runs until you let it."
        case .run:
            page.state = "on"
            page.words = "On: it runs around each of \(project)'s roles' runs, under the role's grant, and nothing is left running after."
        case .changed(let why):
            page.state = "changed"
            page.words = why + ": its runs are not started until you let it again, or turn it off."
        }
        return page
    }

    static func lines(_ page: CrewSetup) -> [String] {
        var out = [(page.state == "changed" ? "✗ " : "") + page.words]
        if let problem = page.problem { out.append("✗ \(CrewSetup.file): \(problem)") }
        if let by = page.allowedBy, let at = page.allowedAt { out.append("let by the \(by) at \(ISO8601DateFormatter().string(from: at))") }
        out += page.provision.map { "provision  \($0)" } + page.services.map { "service    \($0.name): \($0.command) (port \($0.port), \($0.health))" }
            + page.teardown.map { "teardown   \($0)" }
        out += page.ports.map { "holds      port \($0.port) for \($0.service) of \($0.run)" }
        let faults = page.faults
        if !faults.isEmpty { out.append("faults:") }
        out += faults.prefix(10).map { "✗ \(ISO8601DateFormatter().string(from: $0.at)) \($0.run) \($0.name): \($0.detail ?? "")" }
        return out
    }

    static func line(_ op: WorkspaceLog.Op) -> String {
        "\(op.isRed ? "✗" : " ") \(ISO8601DateFormatter().string(from: op.at)) \(op.run) \(op.kind) \(op.name) \(op.state)"
            + (op.command.isEmpty ? "" : " «\(op.command)»") + (op.detail.map { ": \($0)" } ?? "")
    }
}
