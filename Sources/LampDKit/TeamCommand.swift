import Foundation
import LampBoardCore

/// `lampd team`: a team folder checked, and the brake on a director's wakes.
///
///   lampd team check <folder>               the folder's format; exit 1 with each problem
///   lampd team wake --project p [--trigger message|blocked|digest|timer] [--role r]
///                                           run, skip or hold, and why; exit 0 to run, 3 not to
///   lampd team done --project p [--role r] [--failed] [--progress|--no-progress]
///                                           the run that `wake` let go has ended
///   lampd team log --project p [--role r]   the skips and holds, newest first
///
/// lampd launches nothing (D179): whatever wakes the director asks `team wake`
/// first, starts the director only on `run`, with the digest it prints, and says
/// `team done` when the director's turn ends.
public enum TeamCommand {

    public struct Output: Equatable {
        public var text: String
        public var code: Int32
        public init(text: String, code: Int32) {
            self.text = text
            self.code = code
        }
    }

    // MARK: check

    /// The folder's files, read as `TeamFormat` wants them; what the disk itself
    /// refuses (a link, a file too large, text that is not UTF-8) comes back as problems.
    public static func read(folder: String) -> (files: [String: String], problems: [TeamProblem]) {
        var files: [String: String] = [:]
        var problems: [TeamProblem] = []
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: folder, isDirectory: &isDirectory), isDirectory.boolValue else {
            return ([:], [TeamProblem(folder, "is not a folder")])
        }
        func walk(_ relative: String) {
            let base = relative.isEmpty ? folder : folder + "/" + relative
            guard let names = try? fm.contentsOfDirectory(atPath: base) else {
                problems.append(TeamProblem(relative.isEmpty ? "." : relative, "could not be read"))
                return
            }
            for name in names.sorted() where name != ".git" && name != ".DS_Store" {
                let path = relative.isEmpty ? name : relative + "/" + name
                let full = folder + "/" + path
                guard let attributes = try? fm.attributesOfItem(atPath: full), let type = attributes[.type] as? FileAttributeType else { continue }
                if type == .typeSymbolicLink {
                    problems.append(TeamProblem(path, "is a link: copy the file into the team folder"))
                } else if type == .typeDirectory {
                    walk(path)
                } else if type == .typeRegular {
                    let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
                    if size > TeamFormat.maxFileBytes {
                        problems.append(TeamProblem(path, "is larger than \(TeamFormat.maxFileBytes) bytes"))
                    } else if name.hasSuffix(".md") || name.hasSuffix(".yaml") || name.hasSuffix(".yml") {
                        if let data = fm.contents(atPath: full), let text = String(data: data, encoding: .utf8) {
                            files[path] = text
                        } else {
                            problems.append(TeamProblem(path, "is not UTF-8 text"))
                        }
                    } else {
                        // Assets and scripts belong to the team, but nothing here reads them.
                        files[path] = ""
                    }
                }
            }
        }
        walk("")
        return (files, problems)
    }

    public static func check(folder: String) -> Output {
        let trimmed = folder.hasSuffix("/") && folder.count > 1 ? String(folder.dropLast()) : folder
        let (files, disk) = read(folder: trimmed)
        let name = URL(fileURLWithPath: trimmed).lastPathComponent
        let result = TeamFormat.check(files: files, folder: name)
        let problems = disk + result.problems
        var lines = problems.map { "✗ \($0)" } + result.notes.map { "· \($0)" }
        if problems.isEmpty, let team = result.team {
            let chart = team.mode == .org ? "org chart, director \(team.director ?? "?")" : "flat"
            lines.insert("✓ \(team.name) (\(team.slug)): \(team.roles.count) role\(team.roles.count == 1 ? "" : "s"), \(chart), account \(team.account)", at: 0)
            for role in team.roles {
                let boss = role.reportsTo.map { " → \($0)" } ?? ""
                lines.append("  \(role.slug)\(boss): \(role.settings.agent.rawValue), wakes by \(role.settings.wake.rawValue), "
                             + "runs as \(role.settings.runs.rawValue), permissions \(role.settings.permissions.rawValue)"
                             + (role.settings.tokens.map { ", \($0) tokens a week" } ?? ""))
            }
            return Output(text: lines.joined(separator: "\n"), code: 0)
        }
        lines.append("\(problems.count) problem\(problems.count == 1 ? "" : "s") in \(trimmed)")
        return Output(text: lines.joined(separator: "\n"), code: 1)
    }

    // MARK: the brake

    /// The ledgers of the wakes, one per `project/role`, in `team-wakes.json`.
    public struct Ledgers {
        public let path: String
        public let lockPath: String
        public init(paths: LampDPaths) {
            path = paths.stateDirectory + "/team-wakes.json"
            lockPath = paths.stateDirectory + "/team-wakes.lock"
        }

        public func load() -> [String: WakeBrake.Ledger] {
            guard let data = FileManager.default.contents(atPath: path) else { return [:] }
            return (try? JSONDecoder().decode([String: WakeBrake.Ledger].self, from: data)) ?? [:]
        }

        /// Reads, changes and writes one ledger under the lock.
        public func update<T>(_ key: String, _ body: (inout WakeBrake.Ledger) -> T) throws -> T {
            try LampDPaths.makeDirectory(URL(fileURLWithPath: path).deletingLastPathComponent().path)
            return try FileLock.with(lockPath) {
                var all = load()
                var ledger = all[key] ?? WakeBrake.Ledger()
                let out = body(&ledger)
                all[key] = ledger
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                try AtomicFile.write(try encoder.encode(all), to: path)
                return out
            }
        }
    }

    /// Who is woken: `--role`, or the project's director.
    enum Wakee { case role(String), refused(String) }

    static func wakee(project: String, role: String?, teams: TeamsConfig) -> Wakee {
        if let role { return .role(role) }
        guard let team = teams.projects[project] else { return .refused("\(project) has no team in teams.json: say --role") }
        guard team.mode == .org, let director = team.director else {
            return .refused("\(project) is a flat team: it has no director to wake (say --role)")
        }
        return .role(director)
    }

    /// The digest the next run would read: since the last run started.
    static func digest(_ state: RegistroState, project: String, ledger: WakeBrake.Ledger, now: Date) -> RegistroDigest.Digest {
        let since = ledger.running?.startedAt ?? ledger.runs.first?.startedAt
        return RegistroDigest.make(state, project: project, since: since, now: now)
    }

    public static func wake(paths: LampDPaths, project: String, role: String?, trigger: WakeBrake.Trigger?, now: Date) -> Output {
        let who: String
        switch wakee(project: project, role: role, teams: TeamsConfig.load(paths.teamsFile)) {
        case .role(let w): who = w
        case .refused(let why): return Output(text: why, code: 2)
        }
        let state = RegistroStore(paths: paths).state()
        let stopped = RegistroSwitches(paths: paths).stopped
        do {
            let (verdict, d) = try Ledgers(paths: paths).update("\(project)/\(who)") { ledger -> (WakeBrake.Verdict, RegistroDigest.Digest) in
                let d = digest(state, project: project, ledger: ledger, now: now)
                let fresh = WakeBrake.newInput(state, project: project, since: ledger.runs.first?.finishedAt, wakee: who)
                let (after, verdict) = WakeBrake.request(ledger, trigger, .init(now: now, digest: d, newInput: fresh, stopped: stopped))
                ledger = after
                return (verdict, d)
            }
            guard verdict.runs else { return Output(text: verdict.line, code: 3) }
            return Output(text: ([verdict.line, "fingerprint \(d.fingerprint)"] + d.lines).joined(separator: "\n"), code: 0)
        } catch {
            return Output(text: "\(error)", code: 1)
        }
    }

    public static func done(paths: LampDPaths, project: String, role: String?, failed: Bool, progress: Bool?, now: Date) -> Output {
        let who: String
        switch wakee(project: project, role: role, teams: TeamsConfig.load(paths.teamsFile)) {
        case .role(let w): who = w
        case .refused(let why): return Output(text: why, code: 2)
        }
        let state = RegistroStore(paths: paths).state()
        do {
            let line = try Ledgers(paths: paths).update("\(project)/\(who)") { ledger -> String? in
                guard ledger.running != nil else { return nil }
                let left = digest(state, project: project, ledger: ledger, now: now)
                ledger = WakeBrake.finished(ledger, at: now, succeeded: !failed, progress: progress, fingerprint: left.fingerprint)
                return ledger.runs.first?.progress == true ? "ended, it moved something" : "ended, it moved nothing"
            }
            guard let line else { return Output(text: "no run of \(who) in \(project) is going", code: 1) }
            return Output(text: line, code: 0)
        } catch {
            return Output(text: "\(error)", code: 1)
        }
    }

    public static func log(paths: LampDPaths, project: String, role: String?) -> Output {
        let who: String
        switch wakee(project: project, role: role, teams: TeamsConfig.load(paths.teamsFile)) {
        case .role(let w): who = w
        case .refused(let why): return Output(text: why, code: 2)
        }
        let ledger = Ledgers(paths: paths).load()["\(project)/\(who)"] ?? WakeBrake.Ledger()
        let iso = ISO8601DateFormatter()
        var lines = ledger.skips.map { "\(iso.string(from: $0.at))  \($0.reason)  (\($0.wakes) wake\($0.wakes == 1 ? "" : "s"))" }
        if let run = ledger.running { lines.insert("running since \(iso.string(from: run.startedAt))", at: 0) }
        if lines.isEmpty { lines = ["nothing skipped"] }
        return Output(text: lines.joined(separator: "\n"), code: 0)
    }
}
