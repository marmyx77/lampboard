import Foundation
import LampBoardCore

/// What waits for a limit or a brake (lane A).
enum RetryDesk {
    /// The next moment something held by one is due.
    static func next(_ tx: StoreTransaction, after: Date) throws -> Date? { nil }
}

/// `lampd task retry|cap` (lane A).
public struct RetryCommand {
    public init(paths: LampDPaths, environment: [String: String]) {}
    public func run(_ verb: String, _ arguments: [String], executor: () -> TaskExecutor) -> Int32 {
        FileHandle.standardError.write(Data("lampd: task \(verb): nothing here yet\n".utf8))
        return 2
    }
}
