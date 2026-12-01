// Follows Paperclip (github.com/paperclipai/paperclip), server/src/services/workspace-runtime-lease-settlement.ts
// at dadbc495 (`settleExecutionWorkspaceRuntimeLease`: a lease released only once its run is proven
// gone, who held it kept) and workspace-runtime.ts (`reconcilePersistedRuntimeServicesOnStartup`).
// MIT, Copyright (c) 2025 Paperclip AI. Changed: a service of a run that is gone is never adopted,
// it is stopped; each such end is a fault, red. E-K7. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// After a crash (D411): the ports whose run is over and that were never given back, and what of
/// their services is still alive. The sweep stops it, gives the port back, and says each, red.
public enum WorkspaceSweep {

    /// - Parameter live: whether a run (`<task>#<n>`) still goes.
    /// - Returns: what it found, a line each.
    @discardableResult
    public static func sweep(_ paths: LampDPaths, live: (String) -> Bool, now: Date) -> [String] {
        let log = WorkspaceLog(paths: paths)
        var said: [String] = []
        for lease in log.open() where !live(lease.run) {
            func fault(_ f: WorkspaceLog.Fault, _ words: String) {
                log.fault(project: lease.project, run: lease.run, f, words, now: now)
                said.append(words)
            }
            if let pid = lease.pid.map(pid_t.init) {
                let table = RunProcessTable(group: pid, mark: lease.mark, proven: true)
                if !table.alive().isEmpty {
                    table.signal(SIGTERM)
                    for _ in 0..<40 where !table.alive().isEmpty { usleep(50_000) }
                    if !table.alive().isEmpty { table.signal(SIGKILL); usleep(200_000) }
                    fault(.leftRunning, "\(lease.service) of \(lease.run) was still running after its run ended: stopped by the sweep")
                }
            }
            if WorkspacePorts.answers(lease.port) {
                let ours = WorkspacePorts.holders(lease.port).filter { WorkspacePorts.ours($0, mark: lease.mark) }
                ours.forEach { kill($0, SIGKILL) }
                if !ours.isEmpty { fault(.leftRunning, "\(lease.service) of \(lease.run) still answered on port \(lease.port): pid \(ours.map(String.init).joined(separator: ", ")) stopped by the sweep") }
            }
            log.release(port: lease.port, run: lease.run, now: now)
            fault(.portLeaked, "port \(lease.port) (\(lease.service)) was never given back by \(lease.run): given back by the sweep"
                  + (WorkspacePorts.answers(lease.port) ? ", and something not of that run still holds it" : ""))
        }
        return said
    }
}
