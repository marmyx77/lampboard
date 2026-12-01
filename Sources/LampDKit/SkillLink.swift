import Foundation
import LampBoardCore

/// The machine's skills on the Mac's link: the shelf said up when it changes, and
/// what the person asks done by `lampd skill`'s own functions, looked at first as
/// they look (`SkillAudit`). An address is read at the person's asking alone.
public struct SkillLink {

    static let can: [SkillAsk.Verb] = [.list, .text, .standing, .look, .add, .update, .reset, .new, .edit, .rename, .fork, .remove, .scan, .take, .assign, .restore, .pin, .try]

    let paths: LampDPaths
    let git: GitSource
    let asker: RoutineAsker
    let now: () -> Date
    /// Where a try is started (T-S14).
    var trials: SkillTrials
    /// What anybody's link may ask: nothing is written, nothing is fetched.
    static let reads: Set<SkillAsk.Verb> = [.list, .text, .standing, .scan]

    public init(paths: LampDPaths, git: GitSource = .live, asker: RoutineAsker? = nil, now: @escaping () -> Date = Date.init) {
        self.paths = paths
        self.asker = asker ?? .current(paths: paths)
        self.git = git
        self.now = now
        trials = SkillTrials(paths: paths, now: now)
    }

    private var store: SkillStore { SkillStore(paths: paths) }

    public func signature() -> String {
        let a = try? FileManager.default.attributesOfItem(atPath: store.shelfFile)
        return "\((a?[.size] as? NSNumber)?.intValue ?? -1):\((a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
    }

    public func wire() -> SkillsWire {
        var out = SkillsWire(at: now(), can: Self.can.map(\.rawValue))
        do {
            let shelf = try store.load()
            out.skills = shelf.skills.map { s in
                SkillWire(id: s.id, slug: s.slug, name: s.name, description: s.description, source: s.origin.source.rawValue, locator: s.origin.locator,
                          commit: s.origin.commit, mine: s.isManaged, available: FileManager.default.fileExists(atPath: store.folder(s.hash) + "/SKILL.md"),
                          versions: s.versions.map { .init(n: $0.n, why: $0.why, at: $0.at) }, usedBy: shelf.roles(using: s.id), codes: s.codes,
                          pins: { let p = shelf.pins.compactMapValues { $0[s.key] }; return p.isEmpty ? nil : p }())
            }
            out.carried = CarriedSkills.skills.filter { c in !shelf.skills.contains { $0.key == c.key } }
                .map { .init(key: $0.key, slug: $0.slug, description: $0.description) }
        } catch {
            out.broken = "\(error)"
        }
        return out
    }

    public func line() -> String? {
        let wire = wire()
        return MacNodeLink.encode(NodeToMac(skills: wire, at: wire.at))
    }

    // MARK: asked

    public func act(_ a: SkillAsk) -> SkillAnswer {
        var out = SkillAnswer(ask: a.ask)
        if let problem = a.problem { out.why = problem; return out }
        guard Self.can.contains(a.verb) else { out.why = "lampd on this machine does not do this yet"; return out }
        guard Self.reads.contains(a.verb) || (a.verb == .try && a.mode == "list") || asker == .person else { out.why = "only the person does this from the Mac"; return out }
        do { try act(a, &out) } catch { out.why = "\(error)" }
        return out
    }

    private func act(_ a: SkillAsk, _ out: inout SkillAnswer) throws {
        let skill = a.skill ?? ""
        switch a.verb {
        case .list: break
        case .text: out.text = try text(skill, a.version)
        case .standing: try standing(skill, &out)
        case .look: try look(a.source ?? "", &out)
        case .add: run(["add", a.source ?? ""], &out)
        case .update: run(["update", "--skill", skill], &out)
        case .reset: run(["reset", "--skill", skill], &out)
        case .remove: run(["remove", "--skill", skill], &out)
        case .new: run(["new", "--name", a.name ?? "", "--description", a.about ?? ""], a.text ?? "", &out)
        case .edit: run(["edit", "--skill", skill, "--version", "\(a.version ?? 0)"], a.text ?? "", &out)
        case .rename: run(["rename", "--skill", skill, "--name", a.name ?? ""], &out)
        case .fork: run(["fork", "--skill", skill], &out)
        case .assign: run(["assign", "--role", a.role ?? "", "--mode", a.mode ?? "", skill], &out)
        case .scan:
            run(["scan", a.source ?? ""], &out)
            let states = ["new", "kept", "carried", "conflict"]
            out.found = (out.lines ?? []).compactMap { line in
                let p = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true).map { $0.trimmingCharacters(in: .whitespaces) }
                return p.count == 2 && states.contains(p[0]) ? .init(folder: p[1], state: p[0]) : nil
            }
        case .take: run(["scan", a.source ?? ""] + (a.paths ?? []).flatMap { ["--import", $0] }, &out)
        case .restore:
            // An old version's text, written again as a new one: the edit's own check against what is there now.
            let old = try text(skill, a.version)
            let now = try SkillCommand.kept(try store.load(), skill)
            run(["edit", "--skill", skill, "--version", "\(now.versions.last?.n ?? 0)"], old, &out)
        case .pin: run(["assign", "--role", a.role ?? "", "--mode", "add", a.version.map { "\(skill)@\($0)" } ?? skill], &out)
        case .try: out.trials = try tried(a)
        }
    }

    /// Try it (T-S14): what was asked of a skill's tries, then its tries as they stand.
    private func tried(_ a: SkillAsk) throws -> [SkillTrial] {
        let skill = a.skill ?? ""
        switch a.mode {
        case "start": _ = try trials.start(skill: skill, version: a.version, role: a.role ?? "", input: a.text ?? "")
        case "cancel": _ = try trials.cancel(a.name ?? "")
        case "delete": try trials.delete(a.name ?? "")
        case "again": _ = try trials.again(a.name ?? "")
        default: break
        }
        return try trials.list(skill: skill)
    }

    /// The same verb `lampd skill` has, through the same check of its words.
    private func run(_ words: [String], _ input: String = "", _ out: inout SkillAnswer) {
        let arguments = ["skill"] + words
        if case .refused(let why, _) = LampDArguments.check(arguments) { out.why = why; return }
        let said = SkillCommand.run(arguments, paths: paths, input: { Data(input.utf8) }, git: git, now: now())
        out.lines = said.text.split(separator: "\n").map(String.init)
        if said.code != 0 { out.why = said.text }
    }
    private func run(_ words: [String], _ out: inout SkillAnswer) { run(words, "", &out) }

    private func text(_ ref: String, _ version: Int?) throws -> String {
        let skill = try SkillCommand.kept(try store.load(), ref)
        let hash = version.flatMap { n in skill.versions.first { $0.n == n }?.hash } ?? skill.hash
        guard let data = store.files(hash)?["SKILL.md"], let text = String(data: data, encoding: .utf8) else {
            throw SkillShelf.Problem("\(skill.slug)'s files are not there, or are not what they were")
        }
        return text
    }

    private func standing(_ ref: String, _ out: inout SkillAnswer) throws {
        let skill = try SkillCommand.kept(try store.load(), ref)
        guard !skill.isManaged else { return }
        guard let origin = try? SkillCommand.read(origin: skill, git), let read = try? SkillShelf.read(origin.files, slug: skill.slug) else {
            out.gone = true
            return
        }
        out.update = read.hash != skill.origin.hash
    }

    /// Looked at and not kept: what stops it, and what to look at.
    private func look(_ word: String, _ out: inout SkillAnswer) throws {
        let taken = try SkillCommand.take(word, git)
        out.commit = taken.origin.commit
        out.findings = SkillAudit.run(taken.files).findings.map { .init(words: $0.message, place: $0.path, stops: $0.severity == .error) }
        do {
            out.slug = try SkillShelf.read(taken.files, slug: taken.slug, source: taken.external, commit: taken.origin.commit).slug
        } catch {
            // What would stop it from being kept stops it here, in the same words.
            if out.findings?.contains(where: \.stops) != true { out.findings = (out.findings ?? []) + [.init(words: "\(error)", stops: true)] }
        }
    }
}
