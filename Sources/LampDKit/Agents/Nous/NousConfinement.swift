// Hermes Agent, Nous Research's agent, kept by a role's grant as every agent is (E-E5,
// E-E31): what a confined run of it reads and keeps.
import Foundation
import LampBoardCore

extension GrantedProcess {

    /// Its folder (`HERMES_HOME`, else `~/.hermes`), where it keeps its sessions, memory and
    /// skills, writable; what decides what it may do and with which key (`config.yaml`, `.env`)
    /// read only; its program's whole environment (the Python one it was installed in), read only.
    static func nousPaths(tool: String, home: String, environment: [String: String?]) -> [RunConfinement.Path] {
        let given = environment.compactMapValues { $0 }
        let account = NousProvider.home(given.merging(["HOME": home]) { own, _ in own }) ?? home + "/" + NousNames.folder
        var out: [RunConfinement.Path] = [.init(account, writable: true)]
        out += ["config.yaml", ".env"].map { .init(account + "/" + $0, writable: false) }
        out.append(.init(installation(of: tool), writable: false))
        out.append(.init(home + "/.gitconfig", writable: false))
        return out
    }

    /// The folder its program was installed in: the virtual environment that holds it
    /// (`pyvenv.cfg`), else the folder it is in, where its link leads.
    static func installation(of tool: String) -> String {
        let real = URL(fileURLWithPath: tool).resolvingSymlinksInPath().path
        var at = (real as NSString).deletingLastPathComponent
        while at != "/" && !at.isEmpty {
            if FileManager.default.fileExists(atPath: at + "/pyvenv.cfg") { return at }
            at = (at as NSString).deletingLastPathComponent
        }
        return (real as NSString).deletingLastPathComponent
    }
}
