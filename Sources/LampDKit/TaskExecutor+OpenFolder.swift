import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

extension TaskExecutor {

    /// A run's folder opened once, and every rule asked of that open folder by the name the kernel
    /// gives it (the folder-race seam: E-C1's protected places and an agent's folder, part D's
    /// device and inode): the spawn starts in this descriptor, and nothing reads the path again.
    /// Nil when there is nothing to open: a folder that is not there is the run's to say.
    enum OpenedFolder { case opened(fd: Int32, name: String), nothing, refused(String) }

    func openFolder(_ run: Engine.Run, _ record: TaskRecord, _ folder: String) -> OpenedFolder {
        let fd: Int32
        if let given = folderRow(run)?.given {
            switch FolderGate.open(given) {
            case .failure(let why): return .refused(why.words)
            case .success(let opened): fd = opened
            }
        } else {
            guard let real = SpecGate.real(folder) else { return .nothing }
            guard let opened = FolderGate.open(real) else { return .refused("\(folder) changed while it was opened: a link stands in its way") }
            fd = opened
        }
        guard let name = RunFolder.name(of: fd) else { close(fd); return .refused("\(folder) was opened and cannot be named") }
        if let why = SpecGate.protectedRefusal(opened: name, paths: paths) ?? (isAgents(record) ? SpecGate.agentRefusal(opened: name, paths: paths) : nil) {
            close(fd)
            return .refused("\(why) (asked of the folder opened to start in)")
        }
        return .opened(fd: fd, name: name)
    }
}
