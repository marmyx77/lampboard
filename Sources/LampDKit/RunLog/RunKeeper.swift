import Foundation

/// The service's own hand on the runs' files: what dead runs left of
/// themselves, and logs past their days, gone.
extension RunBoard {

    static let sweepEvery: TimeInterval = 6 * 3600

    /// On a thread of its own, at once and then four times a day.
    func keep(until stopped: @escaping @Sendable () -> Bool, log: @escaping @Sendable (String) -> Void) {
        Thread.detachNewThread {
            while !stopped() {
                let swept = sweep(now: Date())
                if !swept.logs.isEmpty { log("\(swept.logs.count) run log\(swept.logs.count == 1 ? "" : "s") past \(RunLogFiles.keptDays) days removed") }
                var waited: TimeInterval = 0
                while waited < Self.sweepEvery, !stopped() {
                    Thread.sleep(forTimeInterval: 1)
                    waited += 1
                }
            }
        }
    }
}
