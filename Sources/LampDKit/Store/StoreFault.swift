import Foundation

/// The points of a write where a check may stop the process (`kill -9`), to
/// prove what is left behind. Nothing sets it outside the checks: `package`,
/// no environment variable, no option.
package enum StoreFault: String, CaseIterable, Sendable {
    case begun, firstStatement, beforeCommit, committed
    case outboxBeforeAppend, outboxHalfLine, outboxAppended, outboxForgotten
    case migrationBackedUp, migrationApplied, migrationBeforeCommit, migrationCommitted
    case importHalf

    nonisolated(unsafe) package static var at: ((StoreFault) -> Void)?
    @inline(__always) static func reach(_ point: StoreFault) { at?(point) }
}
