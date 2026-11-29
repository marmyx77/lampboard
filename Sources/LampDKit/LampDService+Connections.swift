import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// The connections the Unix socket brings in.
extension LampDService {

    // MARK: - Connections

    func acceptLoop() {
        while let fd = UnixSocket.accept(listener) {
            Thread.detachNewThread { [self] in handle(fd) }
        }
    }

    func handle(_ fd: Int32) {
        // A line from the Mac can carry the panel's choices for a thousand rows.
        guard let header = UnixSocket.readLine(fd, limit: MacNodeLink.maxLine * 2) else { close(fd); return }
        let words = header.split(separator: " ").map(String.init)
        switch words.first {
        case "v1":
            guard words.count >= 3, let role = V1Role(rawValue: words[2]) else { close(fd); return }
            let asked = words.count >= 4 ? String(decoding: Data(base64Encoded: words[3]) ?? Data(), as: UTF8.self) : ""
            serve(fd, peer: V1Peer(device: words[1], role: role), asked: asked)
        case "look":
            let done = requestLook(timeout: 20)
            UnixSocket.sendAll(fd, Array("\(done ? "ok" : "late") \(source.status(at: Date()).seq)\n".utf8))
            close(fd)
        case "mac-ping":
            // `lampd mac-link`'s beat: the Mac's link is up, and the answer
            // says whether this service is serving from a fresh state, and
            // whether the hooks' port is lampd's (the Mac's tunnel moves next
            // to it only then).
            let now = Date()
            source.macLinkSeen(at: now)
            let status = source.status(at: now)
            let age = status.lastProbeAt.map { now.timeIntervalSince($0) } ?? .infinity
            let line = age <= max(3 * config.probeInterval, 15)
                ? "ok \(status.journal) \(status.seq)\(wantsHookPort ? " hooks" : "")" : "stale the last look was \(age.isFinite ? "\(Int(age)) s ago" : "never")"
            UnixSocket.sendAll(fd, Array((line + "\n").utf8))
            close(fd)
        case "mac":
            let now = Date()
            let text = words.count >= 2 ? String(decoding: Data(base64Encoded: words[1]) ?? Data(), as: UTF8.self) : ""
            let answer: String
            if let line = MacNodeLink.decode(MacToNode.self, text) {
                switch source.takeFromMac(line, at: now) {
                case .success: answer = "ok"
                case .failure(let error): answer = "refused \(error)"
                }
            } else {
                answer = "refused not a line from the Mac"
            }
            UnixSocket.sendAll(fd, Array((answer + "\n").utf8))
            close(fd)
        case "rows":
            // The rows as the phone has them, for the checks and for a person
            // asking why a lamp is what it is.
            let data = (try? V1Codec.encoder().encode(source.currentRows)) ?? Data("[]".utf8)
            UnixSocket.sendAll(fd, Array(data) + [0x0A])
            close(fd)
        case "release":
            releaseHookPort()
            UnixSocket.sendAll(fd, Array("ok\n".utf8))
            close(fd)
        case "status":
            let report = LampDStatus.report(source: source, config: config, paths: paths, at: Date(), service: self)
            UnixSocket.sendAll(fd, Array(((try? report.json()) ?? "{}").utf8) + [0x0A])
            close(fd)
        default:
            close(fd)
        }
    }

    func serve(_ fd: Int32, peer: V1Peer, asked: String) {
        // What the client asked to run, when sshd forced this command instead:
        // a datum, logged and never run (E10).
        log.write("connection device=\(peer.device) role=\(peer.role.rawValue) asked=\(asked.isEmpty ? "-" : asked)")
        DevicesStore(paths: paths).seen(peer.device, at: Date())
        let connection = Connection(fd: fd, service: V1Service(source: source, peer: peer))
        let key = ObjectIdentifier(connection)
        let accepted: Bool = state.synchronized {
            guard !stopping else { return false }
            connections[key] = connection
            return true
        }
        guard accepted else {
            connection.close(reason: "lampd is stopping")
            connection.waitUntilWritten(before: Date().addingTimeInterval(1))
            close(fd)
            return
        }
        Thread.detachNewThread { connection.writeLoop() }
        while let bytes = UnixSocket.readSome(fd) {
            connection.receive(bytes)
            if connection.isClosed { break }
        }
        connection.finish()
        state.synchronized { connections[key] = nil }
        connection.waitUntilWritten(before: Date().addingTimeInterval(1))
        close(fd)
    }

    func wakePoller() { pollSignal.signal() }

    /// New events and pings for every connection, ten times a second and at
    /// once after a look.
    func pollLoop() {
        while !state.synchronized({ stopping }) {
            _ = pollSignal.wait(timeout: .now() + 0.1)
            for connection in state.synchronized({ Array(connections.values) }) { connection.poll() }
        }
    }
}
