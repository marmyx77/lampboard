import Foundation
import LampBoardCore

/// What each role of a team spent in the last seven days, counted on this
/// machine: the transcripts of the sessions lampd ran it in, and of the
/// director's conversation; for a run with no transcript here (another agent,
/// another account's folder), the tokens its result said. A role with none of
/// these has no measure: never a zero, never its cap.
public final class TeamSpend: @unchecked Sendable {
    public static let shared = TeamSpend()
    public static let span: TimeInterval = 7 * 24 * 3600
    /// How long a count is kept: transcripts of hundreds of megabytes are not
    /// read again at every beat of the Mac's link.
    public static let keeps: TimeInterval = 600

    private let lock = NSLock()
    private var kept: [String: (at: Date, measures: [String: TeamLive.Measure])] = [:]

    public init() {}

    /// By role.
    public func measures(paths: LampDPaths, project: String, team: TeamsConfig.Team, now: Date) -> [String: TeamLive.Measure] {
        let key = paths.stateDirectory + "\u{0}" + project
        if let known = lock.withLock({ kept[key] }), abs(now.timeIntervalSince(known.at)) < Self.keeps { return known.measures }
        let counted = Self.count(paths: paths, project: project, team: team, now: now)
        lock.withLock { kept[key] = (now, counted) }
        return counted
    }

    /// The last session lampd ran each role of `project` in.
    public static func sessions(_ snapshot: TaskLedger.Snapshot, project: String) -> [String: String] {
        var last: [String: (at: Date, session: String)] = [:]
        for (id, runs) in snapshot.runs {
            guard let team = snapshot.tasks[id]?.team, team.project == project else { continue }
            for run in runs { if let session = run.session, last[team.role].map({ $0.at <= run.at }) ?? true { last[team.role] = (run.at, session) } }
        }
        return last.mapValues(\.session)
    }

    static func count(paths: LampDPaths, project: String, team: TeamsConfig.Team, now: Date) -> [String: TeamLive.Measure] {
        let since = now.addingTimeInterval(-span)
        let snapshot = TaskLedger(paths: paths).snapshot()
        let collect = RegistroCollect(paths: paths)
        var runs: [String: [TaskRunRecord]] = [:]
        for (id, all) in snapshot.runs {
            guard let ref = snapshot.tasks[id]?.team, ref.project == project else { continue }
            runs[ref.role, default: []] += all.filter { $0.phase == .finished && $0.at >= since }
        }
        var out: [String: TeamLive.Measure] = [:]
        var roles = Set(runs.filter { !$0.value.isEmpty }.keys)
        if let director = team.director, team.directorSession != nil { roles.insert(director) }
        for role in roles {
            let mine = runs[role] ?? []
            var sessions = Set(mine.compactMap(\.session))
            if role == team.director, let own = team.directorSession { sessions.insert(own) }
            var measure = TeamLive.Measure(runs: mine.count)
            var read: Set<String> = []
            func add(input: Int, cacheWrite: Int, cacheRead: Int, output: Int, calls: Int) {
                measure.tokens += input + cacheWrite + cacheRead + output
                measure.input += input + cacheWrite + cacheRead
                measure.reRead += cacheRead
                measure.calls += calls
            }
            for session in sessions.sorted() {
                guard let t = collect.spent(session: session, since: since) else { continue }
                read.insert(session)
                add(input: t.input, cacheWrite: t.cacheWrite, cacheRead: t.cacheRead, output: t.output, calls: t.calls)
            }
            // A run whose session's transcript was read is in it already.
            for run in mine where run.session.map({ !read.contains($0) }) ?? true {
                guard let t = run.tokens else { measure.uncounted += 1; continue }
                add(input: t.input, cacheWrite: t.cacheWrite, cacheRead: t.cacheRead, output: t.output, calls: t.calls)
            }
            // A director whose conversation is not on this machine, and no run: nothing to say.
            if mine.isEmpty && read.isEmpty { continue }
            out[role] = measure
        }
        return out
    }
}

extension RegistroCollect {
    /// What a conversation and its sub-agents spent since `since`, read a piece
    /// at a time: a file not written since then is not opened, and a line
    /// written before it is not parsed. Nil when its transcript is not here.
    public func spent(session: String, since: Date) -> TranscriptTokens? {
        guard V1Validation.isSessionId(session) else { return nil }
        let fm = FileManager.default
        guard let folders = try? fm.contentsOfDirectory(atPath: projectsDirectory),
              let path = folders.map({ "\(projectsDirectory)/\($0)/\(session).jsonl" }).first(where: fm.fileExists) else { return nil }
        let agents = String(path.dropLast(".jsonl".count)) + "/subagents"
        let side = ((try? fm.contentsOfDirectory(atPath: agents)) ?? []).filter { $0.hasSuffix(".jsonl") }.sorted().map { agents + "/" + $0 }
        var out = TranscriptTokens()
        for file in [path] + side {
            let t = Self.count(file, since: since)
            out.input += t.input
            out.cacheWrite += t.cacheWrite
            out.cacheRead += t.cacheRead
            out.output += t.output
            out.calls += t.calls
        }
        return out
    }

    static func count(_ path: String, since: Date) -> TranscriptTokens {
        let written = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate]) as? Date
        guard let handle = FileHandle(forReadingAtPath: path), written.map({ $0 >= since }) ?? true else { return TranscriptTokens() }
        defer { try? handle.close() }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        let floor = f.string(from: since)
        let usage = Data(#""usage""#.utf8), stamp = Data(#""timestamp":""#.utf8)
        var counter = TranscriptTokens.Counter(since: since)
        var rest = Data()
        func take(_ line: Data) {
            guard line.range(of: usage) != nil else { return }
            // The last one is the record's own; an earlier one may be quoted inside it.
            if let at = line.range(of: stamp, options: .backwards), line.distance(from: at.upperBound, to: line.endIndex) >= 19 {
                let text = String(decoding: line[at.upperBound..<line.index(at.upperBound, offsetBy: 19)], as: UTF8.self)
                // Only a clear «before» skips the line: the count itself checks the date of what it parses.
                if text.first == "2", text < floor, line.range(of: stamp)?.lowerBound == at.lowerBound { return }
            }
            counter.feed(String(decoding: line, as: UTF8.self))
        }
        while let piece = try? handle.read(upToCount: 1 << 20), !piece.isEmpty {
            rest.append(piece)
            while let end = rest.firstIndex(of: 0x0A) {
                take(rest[rest.startIndex..<end])
                rest = rest[rest.index(after: end)...]
            }
            rest = Data(rest)
        }
        if !rest.isEmpty { take(rest) }
        return counter.result
    }
}
