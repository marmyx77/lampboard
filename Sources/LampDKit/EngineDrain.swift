import Foundation

/// lampd closing (E-Q12): told once, before its connections are let go. What is queued stays
/// queued for the next one; a unit already asked for outlives it.
public enum EngineDrain {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var on = false
    public static var isOn: Bool { lock.withLock { on } }
    public static func begin() { lock.withLock { on = true } }
}
