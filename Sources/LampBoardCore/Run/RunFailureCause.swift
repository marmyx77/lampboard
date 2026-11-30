// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/heartbeat/run-failure-cause.ts and
// packages/shared/src/run-failure-cause.ts at dadbc495. MIT, Copyright (c) 2025
// Paperclip AI. Changed: Foundation's errors in place of JavaScript's, no
// database, the typed kind of Claude Code beside the provider's category. See
// Ported/PAPERCLIP.md.
import Foundation

/// A failed run's cause as one closed token — `provider_http_429`,
/// `provider_connection_failed`, `ECONNRESET`, `signal_SIGKILL`, `exit_code_1` —
/// so that causes are counted and grouped. From codes, statuses and exits only,
/// never from a message's words.
public enum RunFailureCause {

    public static let unknown = "unknown_error"
    static let shape = try? NSRegularExpression(pattern: "^[A-Za-z0-9_.:-]{1,80}$")

    /// The token when it has the closed shape.
    // theirs: packages/shared/src/run-failure-cause.ts#normalizeRunFailureCause at dadbc495
    public static func normalize(_ value: String?) -> String? {
        guard let value, let shape,
              shape.firstMatch(in: value, range: NSRange(value.startIndex..., in: value))?.range.length == (value as NSString).length else { return nil }
        return value
    }

    /// The provider's HTTP status, else its kind.
    public static func provider(status: Int?, kind: String?) -> String? {
        if let status, (400...599).contains(status) { return "provider_http_\(status)" }
        guard let kind, kind != "unknown" else { return nil }
        return normalize("provider_\(kind)")
    }

    /// A thrown failure: the provider's facts, else the code of the error or of
    /// its first three causes, else the error's type.
    // theirs: server/src/services/heartbeat/run-failure-cause.ts#failureCauseFromError at dadbc495
    public static func of(_ error: Error, status: Int? = nil, kind: String? = nil) -> String {
        if let said = provider(status: status, kind: kind) { return said }
        var current: NSError? = error as NSError
        for _ in 0...3 {
            guard let seen = current else { break }
            if seen.domain == NSPOSIXErrorDomain, let name = errnoName(Int32(seen.code)) { return name }
            current = seen.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return normalize(String(describing: type(of: error))) ?? unknown
    }

    /// A run that ended: its provider's facts, its family when it has one, the
    /// signal, the exit code, and last that it said something.
    // theirs: server/src/services/heartbeat/run-failure-cause.ts#failureCauseFromAdapterResult at dadbc495
    public static func of(status: Int? = nil, kind: String? = nil, family: RunErrorFamily? = nil, signal: Int32? = nil,
                          exitCode: Int32 = 0, stopFailed: Bool = false, said: Bool = false) -> String {
        if let provider = provider(status: status, kind: kind) { return provider }
        if let family, family != .unclassified, family != .process { return family.rawValue }
        if let signal { return "signal_\(signalName(signal))" }
        if stopFailed { return "process_cancellation_failed" }
        if exitCode != 0 { return "exit_code_\(exitCode)" }
        return said ? "adapter_reported_error" : unknown
    }

    static let signals: [Int32: String] = [
        1: "SIGHUP", 2: "SIGINT", 3: "SIGQUIT", 4: "SIGILL", 5: "SIGTRAP", 6: "SIGABRT", 8: "SIGFPE", 9: "SIGKILL",
        11: "SIGSEGV", 13: "SIGPIPE", 14: "SIGALRM", 15: "SIGTERM",
    ]

    /// The signal's name where every system gives it the same number.
    public static func signalName(_ signal: Int32) -> String {
        #if canImport(Darwin)
        if signal == 10 { return "SIGBUS" }
        #else
        if signal == 7 { return "SIGBUS" }
        #endif
        return signals[signal] ?? "\(signal)"
    }

    static func errnoName(_ code: Int32) -> String? {
        let names: [(POSIXErrorCode, String)] = [
            (.EPERM, "EPERM"), (.ENOENT, "ENOENT"), (.EIO, "EIO"), (.E2BIG, "E2BIG"), (.ENOEXEC, "ENOEXEC"), (.ECHILD, "ECHILD"),
            (.EAGAIN, "EAGAIN"), (.ENOMEM, "ENOMEM"), (.EACCES, "EACCES"), (.EEXIST, "EEXIST"), (.ENOTDIR, "ENOTDIR"),
            (.EISDIR, "EISDIR"), (.EINVAL, "EINVAL"), (.EMFILE, "EMFILE"), (.ENOSPC, "ENOSPC"), (.EROFS, "EROFS"), (.EPIPE, "EPIPE"),
            (.ECONNREFUSED, "ECONNREFUSED"), (.ECONNRESET, "ECONNRESET"), (.ETIMEDOUT, "ETIMEDOUT"), (.ENETUNREACH, "ENETUNREACH"),
            (.EHOSTUNREACH, "EHOSTUNREACH"),
        ]
        return names.first { $0.0.rawValue == code }?.1
    }
}
