import Foundation
import LampBoardCore

/// The accounts' windows as they were last read, for a cap in percent: from the
/// file the reading is kept in, never asked of the provider inside a transaction.
/// A reading too old is no reading.
public enum BudgetWindows {
    public static let stale: TimeInterval = 30 * 60

    public static func cached(_ paths: LampDPaths, now: @escaping () -> Date = Date.init) -> BudgetBook.Windows {
        { account, window in
            guard let kept = ExecutorWindows.load(ExecutorWindows.file(paths, account: account)), abs(now().timeIntervalSince(kept.at)) < stale,
                  case .read(let session, let week) = kept.windows else { return nil }
            let read = window == .fiveHours ? session : window == .sevenDays ? week : nil
            return read.map { ($0.percent, $0.resetsAt) }
        }
    }
}
