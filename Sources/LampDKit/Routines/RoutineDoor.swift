import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// The road for calls from outside (R08), as Paperclip has it: the address is heard
/// where the service listens, and only there. lampd's own port is loopback and stays
/// so (§6.2); this one is off until the person names, in lampd's configuration, the
/// address it listens on (`"routineCalls": "192.0.2.7:31010"`, one address of this machine,
/// its private network's; every network at once is refused). Open, it hears
/// `POST /r/<address>` and nothing else of lampd's; each call is judged by its
/// trigger's trust (key, signature, none) and the routine clock, as on loopback.
public final class RoutineDoor {

    public let host: String
    public let port: UInt16
    let paths: LampDPaths
    let log: (String) -> Void
    private var listener: Int32 = -1
    private let lock = NSLock()

    /// What is read of a call at most: its body's limit and its head.
    static let longest = 256 * 1024 + 16 * 1024

    public init(host: String, port: UInt16, paths: LampDPaths, log: @escaping (String) -> Void = { _ in }) {
        (self.host, self.port, self.paths, self.log) = (host, port, paths, log)
    }

    /// `"<IPv4>:<port>"`, one address of this machine and a port of a user's (1024 and on);
    /// nil for anything else, every network at once (`0.0.0.0`, `::`) included.
    public static func address(_ text: String) -> (host: String, port: UInt16)? {
        refusal(text) == nil ? parts(text) : nil
    }

    /// Why an address is not one the road may listen on, in the person's words; nil when it is.
    public static func refusal(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("0.0.0.0") || trimmed.hasPrefix("::") || trimmed.hasPrefix("[::]") || trimmed.hasPrefix("*") {
            return "routineCalls names every network at once: write one address of this machine, its tailnet's, and a port (\"192.0.2.7:31010\")"
        }
        guard let (_, port) = parts(trimmed) else { return "routineCalls is an IPv4 address of this machine and a port: \"192.0.2.7:31010\"" }
        return port >= 1024 ? nil : "routineCalls takes a port from 1024 up"
    }

    private static func parts(_ text: String) -> (host: String, port: UInt16)? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, let port = UInt16(parts[1]) else { return nil }
        var raw = in_addr()
        guard inet_pton(AF_INET, parts[0], &raw) == 1 else { return nil }
        return (parts[0], port)
    }

    /// Listens; false when the address cannot be taken.
    public func open() -> Bool {
        let fd = socket(AF_INET, UnixSocket.stream, 0)
        guard fd >= 0 else { return false }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr(host)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0, listen(fd, 64) == 0 else {
            close(fd)
            return false
        }
        lock.lock(); listener = fd; lock.unlock()
        LampDThread.start { [self] in
            while let connection = UnixSocket.accept(fd) {
                LampDThread.start { [self] in handle(connection) }
            }
        }
        return true
    }

    public func shut() {
        lock.lock(); let fd = listener; listener = -1; lock.unlock()
        guard fd >= 0 else { return }
        shutdown(fd, Int32(SHUT_RDWR))
        close(fd)
    }

    func handle(_ fd: Int32) {
        LoopbackTCP.setTimeouts(fd, seconds: 5)
        UnixSocket.sendAll(fd, Array(Self.answer(Self.read(fd), paths: paths)))
        close(fd)
    }

    /// A call read whole, within its limit; nil for one that is not a request, or too long.
    static func read(_ fd: Int32) -> HTTPRequest? {
        var buffer = Data()
        while buffer.count <= longest {
            switch HTTPRequestParser.parse(buffer) {
            case .complete(let request, _): return request
            case .malformed: return nil
            case .incomplete:
                guard let bytes = UnixSocket.readSome(fd) else { return nil }
                buffer.append(contentsOf: bytes)
            }
        }
        return nil
    }

    /// What is answered: a routine's call, or nothing at all of lampd's.
    static func answer(_ request: HTTPRequest?, paths: LampDPaths) -> Data {
        guard let request else { return HTTPRequestParser.response(status: 400, reason: "Bad Request") }
        return RoutineCalls.answer(request, paths: paths) ?? HTTPRequestParser.response(status: 404, reason: "Not Found")
    }
}
