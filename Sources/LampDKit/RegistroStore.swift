import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// The Registro's file (ADR-69): one event per line, appended under a lock and
/// synced to disk, never rewritten. A line this version cannot read is skipped
/// and counted, never dropped from the file.
///
/// A file of appends, not the engine's SQLite (D210): agents, adapters and an
/// older `lampd` read and append its lines, and append-only is then what the
/// file is, not a trigger that guards it.
public struct RegistroStore {

    public let path: String
    public let lockPath: String

    public init(paths: LampDPaths) {
        self.init(file: paths.registroFile)
    }

    public init(file: String) {
        path = file
        lockPath = file + ".lock"
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    /// Appends events in one write, under the lock, then fsync.
    public func append(_ events: [RegistroEvent]) throws {
        guard !events.isEmpty else { return }
        var data = Data()
        for event in events {
            data.append(try Self.encoder.encode(Line(v: Registro.version, event: event)))
            data.append(0x0A)
        }
        try LampDPaths.makeDirectory((path as NSString).deletingLastPathComponent)
        try FileLock.with(lockPath) {
            let fd = open(path, O_RDWR | O_APPEND | O_CREAT, 0o600)
            guard fd >= 0 else { throw LampDError.io("could not open \(path)") }
            defer { close(fd) }
            // A write cut short before (a full disk, a killed process) left a
            // line without its end: start on a line of our own, or this event
            // would be glued to the fragment and lost with it (review, low).
            var data = data
            let size = lseek(fd, 0, SEEK_END)
            if size > 0 {
                var last: UInt8 = 0
                if pread(fd, &last, 1, size - 1) == 1, last != 0x0A { data.insert(0x0A, at: data.startIndex) }
            }
            let written = data.withUnsafeBytes { buffer -> Int in
                var offset = 0
                while offset < buffer.count {
                    let n = write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                    if n < 0 { if errno == EINTR { continue }; return -1 }
                    offset += n
                }
                return offset
            }
            guard written == data.count else { throw LampDError.io("could not write \(path)") }
            guard fsync(fd) == 0 else { throw LampDError.io("could not sync \(path)") }
        }
    }

    public func append(_ event: RegistroEvent) throws { try append([event]) }

    /// Every event, in order, and the number of lines skipped.
    public func load() -> (events: [RegistroEvent], skipped: Int) {
        guard let data = FileManager.default.contents(atPath: path) else { return ([], 0) }
        var events: [RegistroEvent] = []
        var skipped = 0
        for line in data.split(separator: 0x0A, omittingEmptySubsequences: true) {
            if let decoded = try? Self.decoder.decode(Line.self, from: Data(line)), decoded.v <= Registro.version {
                events.append(decoded.event)
            } else {
                skipped += 1
                // An item it would have made is listed all the same.
                if let standing = RegistroUnreadable.event(Data(line)), case .created(let item) = standing.change,
                   !events.contains(where: { if case .created(let known) = $0.change { return known.id == item.id } else { return false } }) {
                    events.append(standing)
                }
            }
        }
        return (events, skipped)
    }

    /// How many of the lines skipped a newer `lampd` wrote.
    public func newer() -> Int {
        guard let data = FileManager.default.contents(atPath: path) else { return 0 }
        struct Head: Decodable { var v: Int }
        return data.split(separator: 0x0A, omittingEmptySubsequences: true)
            .filter { ((try? Self.decoder.decode(Head.self, from: Data($0)))?.v ?? 0) > Registro.version }.count
    }

    public func state() -> RegistroState { RegistroState(events: load().events) }

    struct Line: Codable {
        var v: Int
        var event: RegistroEvent
    }
}

/// The small files the brake reads: STOP, «I'm away», and which projects may
/// run a proposal at its deadline. Files, so that the guard reads them even
/// when the service does not answer (§8).
public struct RegistroSwitches {
    public let paths: LampDPaths
    public init(paths: LampDPaths) { self.paths = paths }

    public var stopped: Bool { FileManager.default.fileExists(atPath: paths.stopFile) }
    public var away: Bool { FileManager.default.fileExists(atPath: paths.awayFile) }

    public func setStopped(_ on: Bool) throws { try set(paths.stopFile, on) }

    /// This project alone is stopped: a file beside the global STOP, one a project.
    public func projectStopped(_ project: String) -> Bool {
        TeamAction.isName(project) && FileManager.default.fileExists(atPath: paths.projectStopFile(project))
    }

    /// Whether nothing new may start in `project`: the global STOP wins, then its own.
    public func stopped(project: String) -> Bool { stopped || projectStopped(project) }

    public func setStopped(project: String, _ on: Bool) throws {
        guard TeamAction.isName(project) else { throw LampDError.io("not a project's name: \(project)") }
        if on { try LampDPaths.makeDirectory(paths.stateDirectory + "/stop-projects") }
        try set(paths.projectStopFile(project), on)
    }

    /// The project a working directory is in (the team whose folder holds it, the
    /// longest), stopped or not: what the guard hook reads.
    public func stopped(cwd: String?) -> Bool {
        if stopped { return true }
        guard let cwd else { return false }
        let teams = TeamsConfig.load(paths.teamsFile).projects
        let match = teams.filter { _, t in t.folder.map { cwd == $0 || cwd.hasPrefix($0 + "/") } ?? false }
            .max { ($0.value.folder ?? "").count < ($1.value.folder ?? "").count }
        return match.map { projectStopped($0.key) } ?? false
    }
    public func setAway(_ on: Bool) throws { try set(paths.awayFile, on) }

    private func set(_ path: String, _ on: Bool) throws {
        if on {
            try LampDPaths.makeDirectory(paths.stateDirectory)
            guard FileManager.default.createFile(atPath: path, contents: Data(), attributes: [.posixPermissions: 0o600]) else {
                throw LampDError.io("could not write \(path)")
            }
        } else if FileManager.default.fileExists(atPath: path) {
            try FileManager.default.removeItem(atPath: path)
        }
    }

    /// The guard's categories a project switched off, from `guard.json`:
    /// `{"<project folder>": ["secrets", …]}`; the longest folder that holds
    /// the working directory wins.
    public func guardSettings(cwd: String?) -> OnlyYouGuard.Settings {
        guard let cwd, let data = FileManager.default.contents(atPath: paths.guardFile),
              let table = try? JSONDecoder().decode([String: [OnlyYouGuard.Category]].self, from: data) else { return .init() }
        let match = table.keys.filter { cwd == $0 || cwd.hasPrefix($0 + "/") }.max { $0.count < $1.count }
        return .init(off: Set(match.flatMap { table[$0] } ?? []))
    }
}

extension LampDPaths {
    public var registroFile: String { stateDirectory + "/registro.jsonl" }
    public var stopFile: String { stateDirectory + "/stop" }
    /// One project's STOP (`lampd stop --project p`).
    public func projectStopFile(_ project: String) -> String { stateDirectory + "/stop-projects/" + project }
    public var awayFile: String { stateDirectory + "/away" }
    public var guardFile: String { configDirectory + "/guard.json" }
    public var teamsFile: String { configDirectory + "/teams.json" }
}
