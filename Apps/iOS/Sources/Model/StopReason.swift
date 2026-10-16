import Foundation
import LampBoardCore

/// Why a turn stopped without reaching the end: the Core's `StopFailureReason`
/// (D173), a closed set where anything unknown becomes `unknown`.
typealias StopReason = StopFailureReason
