import Foundation

/// The process could not be started: what of, and the system's code under it,
/// so that the cause is the code (`RunFailureCause`) and never the sentence.
public struct RunStartFailure: CustomNSError, CustomStringConvertible {
    public let tool: String
    public let code: Int32
    /// Where it was to run, and the PATH it would have had (E-E17).
    public var directory: String? = nil
    public var path: String? = nil

    public static var errorDomain: String { "lampd.run-start" }
    public var errorUserInfo: [String: Any] {
        [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(code)), NSLocalizedDescriptionKey: description]
    }
    public var description: String {
        "\(tool) could not be started: \(String(cString: strerror(code)))" + (directory.map { " (in \($0), PATH \(path ?? "not set"))" } ?? "")
    }
}
