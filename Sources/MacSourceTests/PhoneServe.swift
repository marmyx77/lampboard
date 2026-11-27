#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import LampBoardCore
@preconcurrency import LampBoardMacSource

/// `MacSourceTests serve-phone <dir> <code>`: a Mac's server for the iOS app's
/// own checks (W5, «solo Mac»), on loopback, with no device paired yet. The
/// pairing window is open with `code` and the person's yes is given at once;
/// the invitation the QR code would carry is written to `<dir>/invite.url`,
/// and the window opens again after each pairing so both simulators can pair.
/// Its column: two of the Mac's own sessions (one green to read, one waiting
/// in tmux) and one row it relays for a node. A device's `markSeen` reads the
/// green row, as the panel does; «Terminal and actions» stays off (Q17), so a
/// terminal is refused and the phone must say so. No tmux, no `~/.lampboard`.
@available(macOS 15.0, *)
enum PhoneServe {
    static func run(_ dir: String, code: String) -> Int32 {
        guard MacPairingCode.isWellFormed(code) else { return 2 }
        let home = MacFixtures.temporaryDirectory("phone")
        let devices = MacDevices(directory: home + "/.lampboard/mobile")
        let pairing = MacPairingWindow(lasts: 3600)
        let column = Column()
        let source = MacV1Source(
            identity: MacFixtures.mac, version: "2.4.0-test", startedAt: Date(),
            actions: MacSourceActions(
                perform: { command, _ in column.perform(command); return nil },
                devices: { _ in .success(devices.v1Devices) }
            ),
            retention: 100
        )
        column.source = source
        column.publish()
        guard let key = try? MacHostKey.loadOrMake(MacHostKey.FileStore(path: home + "/.lampboard/mobile/host_key")) else { return 1 }
        let runner = MacRunner(tmux: ["/usr/bin/false"], environment: ["PATH": "/usr/bin:/bin", "HOME": home], home: home)
        let server = MacSSHServer(
            configuration: MacSSHServer.Configuration(hostKey: key, hosts: ["127.0.0.1"], keepaliveIdle: 10),
            services: MacSSHServer.Services(
                source: source, devices: devices, pairing: pairing, runner: runner,
                terminalsOn: { false }, confirmPairing: { _ in true }, macName: "Example Mac",
                log: { line in FileHandle.standardError.write(Data((line + "\n").utf8)) }
            )
        )
        guard let port = try? server.start() else { return 1 }
        _ = pairing.open(at: Date(), code: code)
        let invitation = MacPairingInvitation(name: "Example Mac", hostKey: MacHostKey.openSSH(key),
                                              addresses: ["127.0.0.1"], port: port, code: code)
        _ = FileManager.default.createFile(atPath: dir + "/invite.url", contents: Data(invitation.url.utf8))
        print("serving for a phone on port \(port)")
        // The iPhone and then the iPad pair with the same code: a window a
        // pairing closed is opened again (a check's server only, on loopback).
        while true {
            sleep(1)
            if !pairing.isOpen(at: Date()) {
                _ = pairing.open(at: Date(), code: code)
                // A new device paired: its check starts from a green row to read.
                column.reset()
            }
        }
    }

    /// The column, and what a device's actions do to it.
    final class Column: @unchecked Sendable {
        private let lock = NSLock()
        var source: MacV1Source?
        private var readAt: Date?
        private let answeredAt = Date()

        func perform(_ command: V1Command) {
            guard command.action == .markSeen, command.session == MacFixtures.sid(1) else { return }
            lock.lock(); readAt = Date(); lock.unlock()
            publish()
        }

        func reset() {
            lock.lock(); readAt = nil; lock.unlock()
            publish()
        }

        func publish() {
            lock.lock(); let read = readAt; lock.unlock()
            let green = MacFixtures.snapshot(1, status: read == nil ? "ready" : "idle", at: answeredAt)
            let waiting = SessionSnapshot(
                id: MacFixtures.sid(2), status: "awaiting", workspace: "project-2", path: "/work/project-2",
                updatedAt: answeredAt, statusSince: answeredAt, pendingAsk: "Bash: npm publish", entrypoint: "cli",
                origin: "terminal", title: "Example 2"
            )
            let relayed = MacFixtures.snapshot(3, status: "working", host: "example-node", at: answeredAt)
            let facts = [
                MacFixtures.sid(1): MacRows.Facts(readAt: read, terminal: "tmux:project-1"),
                MacFixtures.sid(2): MacRows.Facts(terminal: "tmux:project-2"),
            ]
            source?.update(MacRows.rows([green, waiting, relayed], mac: MacFixtures.mac, facts: facts), at: Date())
        }
    }
}
