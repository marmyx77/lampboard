import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// The hooks' port.
extension LampDService {

    // MARK: - The hooks' port (W5, §2.3)

    /// Takes the hooks' port: the socket `lampd.socket` passed (E1), or, for the
    /// checks only, one bound here. Without either the service still serves the
    /// phone from the files, and says why the hooks are not heard.
    func takeHookPort() {
        let primary = HookPortFile.primary(paths: paths)
        var fd: Int32?
        if let passed = LoopbackTCP.passedBySystemd() {
            if FileManager.default.fileExists(atPath: paths.releasedFile) {
                close(passed)
                hookPortProblem = "released with lampd release: the hooks' port is the Mac's"
            } else {
                fd = passed
            }
        } else if let port = hookPortOverride {
            fd = LoopbackTCP.listen(port: port)
            if fd == nil { hookPortProblem = "127.0.0.1:\(port) is taken: the Mac's tunnel or another lampd holds it" }
        } else {
            hookPortProblem = "lampd.socket passed no port: \(primary) is the Mac's tunnel's (lampd in the shade)"
        }
        guard let fd, let bound = LoopbackTCP.boundAddress(fd) else { return }
        guard bound.host == "127.0.0.1" else {
            // §6.2, the hooks' port on loopback: anything else is refused, never served.
            close(fd)
            hookPortProblem = "the hooks' port came bound on \(bound.host), not 127.0.0.1: refused"
            log.write(hookPortProblem ?? "")
            return
        }
        let tee = HookTee(hooks: source.hooks, macPort: MacNodeLink.secondaryPort(of: bound.port), tokenFile: paths.hookTokenFile,
                          log: { [log] in log.write($0) }, changed: { [source] in source.changed(at: $0) })
        tee.routines = { [paths] in RoutineCalls.answer($0, paths: paths) }
        // A session's own question, in the Inbox too (A-I40, D403).
        tee.keepQuestions(in: paths, log: { [log] in log.write($0) })
        self.tee = tee
        hookPort = bound.port
        hookPortProblem = nil
        tee.serve(fd)
        log.write("hooks heard on 127.0.0.1:\(bound.port), passed on to the Mac on \(tee.macPort)\(tee.adoptedToken == nil ? "; no token on this machine yet" : ", with the token the hooks already send")")
    }

    /// The hooks' port is lampd's: held in tee, or wanted — `lampd.socket`
    /// enabled by `--tee` and never released — while the Mac's tunnel still
    /// holds it, so the tunnel steps aside and the socket's retry takes it.
    /// In the shade, or after `lampd release`, the port stays the Mac's.
    var wantsHookPort: Bool {
        if tee != nil { return true }
        let files = FileManager.default
        return !files.fileExists(atPath: paths.releasedFile) && files.fileExists(atPath: paths.socketEnabledLink)
    }

    /// `lampd release`: the hooks' port goes back to the Mac, and stays its
    /// own until the file is removed (§2.15, the way back).
    func releaseHookPort() {
        try? LampDPaths.makeDirectory(paths.stateDirectory)
        _ = FileManager.default.createFile(atPath: paths.releasedFile, contents: Data(), attributes: [.posixPermissions: 0o600])
        tee?.stop()
        tee = nil
        hookPort = nil
        hookPortProblem = "released with lampd release: the hooks' port is the Mac's"
        log.write("the hooks' port released")
    }

    /// The routines' road from outside: off unless the configuration names its address (R08).
    func openRoutineDoor() {
        guard let named = config.routineCalls else { return }
        guard let address = RoutineDoor.address(named) else {
            return log.write("routines' calls: not opened: \(RoutineDoor.refusal(named) ?? named)")
        }
        let door = RoutineDoor(host: address.host, port: address.port, paths: paths, log: { [log] in log.write($0) })
        if door.open() {
            routineDoor = door
            log.write("routines' calls heard on \(named): POST /r/<address> and nothing else")
        } else {
            log.write("routines' calls: \(named) cannot be taken (\(String(cString: strerror(errno)))): only this machine can call a routine")
        }
    }
}
