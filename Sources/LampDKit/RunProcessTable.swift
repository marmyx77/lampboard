// The sample ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/codex-local/src/server/process-activity-monitor.ts at
// dadbc495. MIT, Copyright (c) 2025 Paperclip AI. Changed: the run's mark beside
// its group, one sample a caller asks for. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// The processes of a run: its group, and on Linux whatever carries its mark —
/// a tool's shell leads a session of its own and leaves the group.
struct RunProcessTable {
    let group: pid_t
    let mark: String
    /// The group is the run's only while something in it carries the mark: whoever
    /// did not see its leader die cannot know its number is still its own.
    var proven = false

    struct Entry { var pid: pid_t; var zombie: Bool; var ticks: Int; var name: String; var marked = false; var inGroup = true }

    /// The run's processes that are alive. Where there is no `/proc`, the group
    /// as one answer.
    func alive() -> [Entry] {
        guard let all = Self.pids() else {
            // EPERM is a group of which nothing is left but the dead (Darwin).
            return kill(-group, 0) == 0 ? [Entry(pid: group, zombie: false, ticks: 0, name: "")] : []
        }
        let found = all.compactMap(entry).filter { !$0.zombie }
        guard proven, !found.contains(where: { $0.marked && $0.inGroup }) else { return found }
        return found.filter(\.marked)
    }

    /// Signals the group, and each marked process outside it.
    // theirs: packages/adapter-utils/src/server-utils.ts#signalRunningProcess at dadbc495
    func signal(_ number: Int32) {
        let entries = alive()
        if !proven || entries.contains(where: \.inGroup) { kill(-group, number) }
        guard Self.pids() != nil else { return }
        // What it started between the look and the signal, too.
        for entry in alive() { kill(entry.pid, number) }
    }

    /// Every process below `root` now, by their parents: one in a session of its own with nothing in
    /// its environment is below it all the same while its parent lives.
    static func descendants(of roots: Set<pid_t>) -> Set<pid_t> {
        guard let all = pids() else { return [] }
        var parent: [pid_t: pid_t] = [:]
        for pid in all {
            guard let stat = read("/proc/\(pid)/stat"), let close = stat.lastIndex(of: ")") else { continue }
            if let up = stat[stat.index(after: close)...].split(separator: " ").dropFirst().first.flatMap({ pid_t($0) }) { parent[pid] = up }
        }
        var out = Set<pid_t>(), grew = true
        while grew {
            grew = false
            for (pid, up) in parent where !out.contains(pid) && (roots.contains(up) || out.contains(up)) {
                out.insert(pid)
                grew = true
            }
        }
        return out
    }

    static func pids() -> [pid_t]? {
        #if os(Linux)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: "/proc") else { return nil }
        let found = names.compactMap { pid_t($0) }
        return found.isEmpty ? nil : found
        #else
        return nil
        #endif
    }

    private func entry(_ pid: pid_t) -> Entry? {
        guard pid != getpid(), let stat = Self.read("/proc/\(pid)/stat"), let parsed = Self.parse(stat: stat) else { return nil }
        let inGroup = parsed.group == group
        // A group that is the run's own needs no other proof, which is costly.
        let marked = inGroup && !proven ? false : Self.read("/proc/\(pid)/environ").map {
            $0.split(separator: "\0").contains { $0 == "\(RunEnvironment.mark)=\(mark)" }
        } ?? false
        guard inGroup || marked else { return nil }
        return Entry(pid: pid, zombie: parsed.state == "Z" || parsed.state == "X", ticks: parsed.ticks, name: parsed.name, marked: marked, inGroup: inGroup)
    }

    static func read(_ path: String) -> String? {
        guard let data = FileManager.default.contents(atPath: path), !data.isEmpty else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// State, group, CPU ticks and the command's name: it may hold spaces and
    /// parentheses, so fields count from the last «)».
    // theirs: packages/adapters/codex-local/src/server/process-activity-monitor.ts#parseProcStat at dadbc495
    static func parse(stat: String) -> (state: String, group: pid_t, ticks: Int, name: String)? {
        guard let open = stat.firstIndex(of: "("), let close = stat.lastIndex(of: ")"), open < close else { return nil }
        let fields = stat[stat.index(after: close)...].split(separator: " ")
        guard fields.count > 12, let group = pid_t(fields[2]), let user = Int(fields[11]), let system = Int(fields[12]) else { return nil }
        return (String(fields[0]), group, user + system, String(stat[stat.index(after: open)..<close]))
    }

    /// Bytes read and written, from `/proc/<pid>/io`.
    // theirs: packages/adapters/codex-local/src/server/process-activity-monitor.ts#parseProcIo at dadbc495
    static func parse(io: String) -> Int {
        io.split(separator: "\n").reduce(0) { sum, line in
            let parts = line.split(separator: " ")
            guard parts.count == 2, parts[0] == "read_bytes:" || parts[0] == "write_bytes:" else { return sum }
            return sum + (Int(parts[1]) ?? 0)
        }
    }

    /// What the run did so far; nil where it cannot be read.
    // theirs: packages/adapters/codex-local/src/server/process-activity-monitor.ts#sampleCodexProcessActivity at dadbc495
    func sample() -> RunActivity.Sample? {
        guard Self.pids() != nil else { return nil }
        let entries = alive()
        guard !entries.isEmpty else { return nil }
        let bytes = entries.reduce(0) { $0 + (Self.read("/proc/\($1.pid)/io").map(Self.parse(io:)) ?? 0) }
        return RunActivity.Sample(ticks: entries.reduce(0) { $0 + $1.ticks }, bytes: bytes, pids: entries.map(\.pid).sorted())
    }
}
