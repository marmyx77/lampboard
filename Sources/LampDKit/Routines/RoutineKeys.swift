import Foundation
import LampBoardCore

/// The key of a webhook, shown once when it is made.
public struct NewKey: Equatable, Sendable {
    public var trigger: String
    public var publicId: String
    /// Empty for one that anybody who has the address may call.
    public var key: String
}

/// The keys of the webhooks: a file each, in lampd's own state, read by this
/// account alone. Never in the store, in a revision, in a list.
struct RoutineKeys {
    let paths: LampDPaths
    var folder: String { paths.stateDirectory + "/routine-keys" }

    static func random(_ count: Int) -> String {
        (0..<count).map { _ in let s = String(UInt8.random(in: 0...255), radix: 16); return s.count == 1 ? "0" + s : s }.joined()
    }
    static func make() -> String { random(24) }
    static func address() -> String { random(12) }
    static func isAddress(_ s: String) -> Bool { s.range(of: #"^[0-9a-f]{24}\z"#, options: .regularExpression) != nil }

    func write(_ trigger: String, _ key: String) throws {
        try LampDPaths.makeDirectory(paths.stateDirectory)
        try LampDPaths.makeDirectory(folder)
        try AtomicFile.write(Data(key.utf8), to: folder + "/" + trigger)
    }

    func read(_ trigger: String) -> String? {
        guard RoutineID.isOne(trigger, "trigger") else { return nil }
        return FileManager.default.contents(atPath: folder + "/" + trigger).map { String(decoding: $0, as: UTF8.self) }.flatMap { $0.isEmpty ? nil : $0 }
    }
}
