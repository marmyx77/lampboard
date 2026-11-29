// The sample ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/codex-local/src/server/process-activity-monitor.ts at
// dadbc495. MIT, Copyright (c) 2025 Paperclip AI. Changed: the run's mark beside
// its group, one sample a caller asks for. See Ported/PAPERCLIP.md.
import Foundation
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

    struct Entry { var pid: pid_t; var zombie: Bool; var ticks: Int; var name: String }

    /// The run's processes that are alive. Where there is no `/proc`, the group
    /// as one answer.
    func alive() -> [Entry] {
        guard let all = Self.pids() else {
            return kill(-group, 0) == 0 || errno == EPERM ? [Entry(pid: group, zombie: false, ticks: 0, name: "")] : []
        }
        return all.compactMap(entry).filter { !$0.zombie }
    }

    /// Signals the group, and each marked process outside it.
    func signal(_ number: Int32) {
        kill(-group, number)
        guard Self.pids() != nil else { return }
        for entry in alive() { kill(entry.pid, number) }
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
        let marked = parsed.group == group || Self.read("/proc/\(pid)/environ").map {
            $0.split(separator: "\0").contains { $0 == "\(RunEnvironment.mark)=\(mark)" }
        } ?? false
        return marked ? Entry(pid: pid, zombie: parsed.state == "Z" || parsed.state == "X", ticks: parsed.ticks, name: parsed.name) : nil
    }

    static func read(_ path: String) -> String? {
        guard let data = FileManager.default.contents(atPath: path), !data.isEmpty else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// State, group, CPU ticks and the command's name: it may hold spaces and
    /// parentheses, so fields count from the last «)».
    static func parse(stat: String) -> (state: String, group: pid_t, ticks: Int, name: String)? {
        guard let open = stat.firstIndex(of: "("), let close = stat.lastIndex(of: ")"), open < close else { return nil }
        let fields = stat[stat.index(after: close)...].split(separator: " ")
        guard fields.count > 12, let group = pid_t(fields[2]), let user = Int(fields[11]), let system = Int(fields[12]) else { return nil }
        return (String(fields[0]), group, user + system, String(stat[stat.index(after: open)..<close]))
    }

    /// Bytes read and written, from `/proc/<pid>/io`.
    static func parse(io: String) -> Int {
        io.split(separator: "\n").reduce(0) { sum, line in
            let parts = line.split(separator: " ")
            guard parts.count == 2, parts[0] == "read_bytes:" || parts[0] == "write_bytes:" else { return sum }
            return sum + (Int(parts[1]) ?? 0)
        }
    }

    /// What the run did so far; nil where it cannot be read.
    func sample() -> RunActivity.Sample? {
        guard Self.pids() != nil else { return nil }
        let entries = alive()
        guard !entries.isEmpty else { return nil }
        let bytes = entries.reduce(0) { $0 + (Self.read("/proc/\($1.pid)/io").map(Self.parse(io:)) ?? 0) }
        return RunActivity.Sample(ticks: entries.reduce(0) { $0 + $1.ticks }, bytes: bytes, pids: entries.map(\.pid).sorted())
    }
}

/// Whether a silent run works: two samples compared.
struct RunActivity {
    struct Sample: Equatable { var ticks: Int; var bytes: Int; var pids: [pid_t] }

    private var previous: Sample?
    private let minimumTicks: Int

    init(every: TimeInterval) { minimumTicks = max(1, Int(every)) }

    /// - Returns: it worked since the last sample. The first is the baseline,
    ///   and one that could not be taken starts again from the next.
    mutating func worked(_ current: Sample?) -> Bool {
        defer { previous = current }
        guard let current, let previous else { return false }
        return current.ticks - previous.ticks >= minimumTicks || current.bytes > previous.bytes || current.pids != previous.pids
    }
}
