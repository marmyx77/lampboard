// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495:
// packages/paperclip-runner/src/drivers/acpx/antigravity-installation.ts
// (`antigravityNativeDistributionSpec`: the pinned closure, its executable and fixed
// words), native-distribution-integrity.ts (each file checked against the inventory
// before it is started) and live/runnerd-codex-transport.ts (the hello: a session, one
// turn, an answer before the deadline). MIT, Copyright (c) 2025 Paperclip AI. Changed:
// the hello is spoken by lampd's own ACP channel; a permission it asks is refused, as
// on the ACP engine. See Ported/PAPERCLIP.md.
// T-L10, the Antigravity hello.
import Crypto
import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// Antigravity's own ACP server where lampd's installer puts it, checked against its pin.
public struct AntigravityServer: Equatable, Sendable {
    public var executable: String
    public var arguments: [String]

    // theirs: packages/paperclip-runner/src/drivers/acpx/antigravity-installation.ts#verifyAntigravityInstallation at dadbc495
    /// - Parameter pin: the inventory's digest; Paperclip's for this machine, unless a test gives another.
    public static func find(home: String?, platform: String = AntigravityClosure.platform,
                            pin: String? = nil) -> Result<AntigravityServer, AntigravityClosure.Refusal> {
        guard let home, home.hasPrefix("/") else { return .failure(.init("there is no home to look in")) }
        guard let pinned = AntigravityClosure.pins[platform] else { return .failure(.init("Antigravity \(AntigravityClosure.version) has no pinned server for \(platform)")) }
        let root = "\(home)/\(AntigravityClosure.folder)/\(platform)"
        let manifest = root + "/" + AntigravityClosure.manifest
        guard let data = regular(manifest, limit: 8 << 20) else {
            return .failure(.init("Antigravity's ACP server \(AntigravityClosure.version) is not installed in \(root)"))
        }
        do {
            let entries = try AntigravityClosure.entries(data, pin: pin ?? pinned.sha256)
            let entry = entries.first { $0.path == AntigravityClosure.executable }!
            let path = root + "/" + entry.path
            guard let size = fileSize(path), size == entry.size, FileManager.default.isExecutableFile(atPath: path),
                  digest(path) == entry.sha256 else {
                return .failure(.init("\(AntigravityClosure.executable) is not the file its inventory names"))
            }
            return .success(AntigravityServer(executable: path, arguments: pinned.arguments))
        } catch let refusal as AntigravityClosure.Refusal {
            return .failure(refusal)
        } catch { return .failure(.init("\(error)")) }
    }

    /// A regular file, not a link, read whole when it is not too big.
    static func regular(_ path: String, limit: Int) -> Data? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: path), a[.type] as? FileAttributeType == .typeRegular,
              ((a[.size] as? NSNumber)?.intValue ?? .max) <= limit else { return nil }
        return FileManager.default.contents(atPath: path)
    }

    static func fileSize(_ path: String) -> Int? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: path), a[.type] as? FileAttributeType == .typeRegular else { return nil }
        return (a[.size] as? NSNumber)?.intValue
    }

    /// Read a piece at a time: the server is hundreds of megabytes.
    static func digest(_ path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        var hash = SHA256()
        while true {
            let piece = handle.readData(ofLength: 1 << 20)
            if piece.isEmpty { break }
            hash.update(data: piece)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// One turn of Antigravity over ACP, said hello to: a session in the role's folder, the
/// prompt, its words gathered until the turn ends or the deadline does.
enum AntigravityHello {

    static func ask(_ server: AntigravityServer, folder: String, environment: [String: String], deadline: TimeInterval) -> AcpHelloAnswer {
        var answer = AcpHelloAnswer()
        let until = Date().addingTimeInterval(deadline)
        func left() -> TimeInterval { max(0.1, until.timeIntervalSinceNow) }
        let child: RunSpawn
        do {
            child = try RunSpawn.start(server.executable, server.arguments, directory: folder, environment: environment)
        } catch {
            answer.error = "it could not be started"
            return answer
        }
        let channel = AcpChannel(input: child.input)
        let words = Words()
        channel.onRequest = { request in
            guard let id = request["id"], let method = request["method"] as? String else { return }
            if method == "session/request_permission" {
                channel.answer(id, result: AcpPermission.refusal(request["params"] as? [String: Any] ?? [:]))
            } else {
                channel.answer(id, code: -32601, message: "lampd does not offer \(method)")
            }
        }
        channel.onNotification = { note in
            guard note["method"] as? String == "session/update", let update = (note["params"] as? [String: Any])?["update"] as? [String: Any],
                  update["sessionUpdate"] as? String == "agent_message_chunk",
                  let text = (update["content"] as? [String: Any])?["text"] as? String else { return }
            words.add(text)
        }
        let reading = Thread { channel.read(child.output, lineLimit: RunLimits().lineLimit) }
        reading.stackSize = 1 << 20
        reading.start()
        let draining = Thread { drain(child.errors) }
        draining.stackSize = 1 << 20
        draining.start()
        defer {
            close(child.input)
            stop(child)
        }
        func asked(_ step: String, _ method: String, _ params: [String: Any]) -> [String: Any]? {
            answer.step = step
            guard let said = channel.call(method, params, timeout: left()) else {
                answer.timedOut = true
                return nil
            }
            if let error = said["error"] as? [String: Any] {
                answer.code = (error["code"] as? NSNumber)?.intValue
                answer.error = AcpDriver.words(said).isEmpty ? "error \(answer.code ?? 0)" : AcpDriver.words(said)
                return nil
            }
            return said["result"] as? [String: Any] ?? [:]
        }
        let hello: [String: Any] = ["protocolVersion": 1, "clientInfo": ["name": "lampd", "version": LampDVersion.current],
                                    "clientCapabilities": ["fs": ["readTextFile": false, "writeTextFile": false], "terminal": false]]
        guard asked("initialize", "initialize", hello) != nil,
              let session = asked("session", "session/new", ["cwd": folder, "mcpServers": [Any]()]) else { return answer }
        answer.model = ((session["models"] as? [String: Any])?["currentModelId"] as? String)
        guard let id = session["sessionId"] as? String else {
            answer.error = "it named no session"
            return answer
        }
        guard let ended = asked("prompt", "session/prompt", ["sessionId": id, "prompt": [["type": "text", "text": AntigravityEnvironmentTest.prompt]]]) else {
            if answer.timedOut { channel.notify("session/cancel", ["sessionId": id]) }
            answer.text = words.text
            return answer
        }
        answer.stop = ended["stopReason"] as? String
        answer.text = words.text
        return answer
    }

    /// What it writes on standard error is its own, and read away so it never blocks.
    static func drain(_ fd: Int32) {
        var buffer = [UInt8](repeating: 0, count: 1 << 14)
        while buffer.withUnsafeMutableBytes({ AcpIO.read(fd, $0.baseAddress!, $0.count) }) > 0 {}
    }

    /// Its group, asked to end, then made to.
    static func stop(_ child: RunSpawn) {
        let until = Date().addingTimeInterval(2)
        while !child.hasEnded(), Date() < until { usleep(50_000) }
        if !child.hasEnded() {
            kill(-child.pid, SIGTERM)
            let grace = Date().addingTimeInterval(2)
            while !child.hasEnded(), Date() < grace { usleep(50_000) }
            if !child.hasEnded() { kill(-child.pid, SIGKILL) }
        }
        _ = child.reap()
    }

    final class Words: @unchecked Sendable {
        private let lock = NSLock()
        private var all = ""
        func add(_ text: String) { lock.lock(); all += text; lock.unlock() }
        var text: String { lock.lock(); defer { lock.unlock() }; return all }
    }
}
