import Foundation
import LampBoardCore

/// What each run says it is doing, a small file each, replaced whole while the
/// run goes and gone when it ends (E-Q18).
public struct RunLiveFiles: Sendable {
    let folder: String

    public init(paths: LampDPaths) { folder = paths.stateDirectory + "/task-live" }

    func path(_ run: RunName) -> String { "\(folder)/\(run.execution)-\(run.n).json" }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var c = encoder.singleValueContainer()
            try c.encode(RunLogStamp.text(date))
        }
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let c = try decoder.singleValueContainer()
            guard let date = RunLogStamp.date(try c.decode(String.self)) else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "not a moment")
            }
            return date
        }
        return decoder
    }()

    public func save(_ live: RunLive, _ run: RunName) throws {
        try LampDPaths.makeDirectory(folder)
        try AtomicFile.write(try Self.encoder.encode(live), to: path(run))
    }

    /// As it is, however old: who asks says what is too old for what.
    public func load(_ run: RunName) -> RunLive? {
        guard let data = FileManager.default.contents(atPath: path(run)),
              let live = try? Self.decoder.decode(RunLive.self, from: data), live.run == run.text else { return nil }
        return live
    }

    /// Nothing of it is kept.
    @discardableResult
    public func clear(_ run: RunName) -> Bool { (try? FileManager.default.removeItem(atPath: path(run))) != nil }

    /// What runs that died left: gone, when nothing of it is fresh and the run is not live.
    @discardableResult
    public func sweep(now: Date, live: Set<String>) -> Int {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        return names.filter { $0.hasSuffix(".json") && !$0.hasPrefix(".") }.reduce(0) { swept, name in
            let path = folder + "/" + name
            guard let data = FileManager.default.contents(atPath: path) else { return swept }
            if let read = try? Self.decoder.decode(RunLive.self, from: data) {
                if live.contains(read.run) || !read.isExpired(at: now) { return swept }
            }
            return (try? FileManager.default.removeItem(atPath: path)) == nil ? swept : swept + 1
        }
    }
}
