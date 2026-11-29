import Foundation
import LampBoardCore

/// The messages for one run: a folder, a file each, in the order they were said.
/// Whoever says and whoever runs take the same lock, so that a message is either
/// the run's or is told at once that the run is over.
public struct RunMailbox: Equatable, Sendable {

    public enum Said: Equatable, Sendable { case kept, over, refused(String) }

    public let folder: String
    private var lock: String { folder + "/.lock" }
    private var closed: String { folder + "/.closed" }

    public init(paths: LampDPaths, task: String, run: Int) { folder = "\(paths.stateDirectory)/run-mail/\(task)-\(run)" }

    /// Where what nobody took is kept, for whoever starts the next run.
    static func left(_ paths: LampDPaths) -> String { paths.stateDirectory + "/run-mail/left" }

    private func name(_ mail: RunMail, _ state: String) -> String { String(format: "%020.6f-", mail.at.timeIntervalSince1970) + mail.id + "." + state }

    private func files(_ state: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix("." + state) }.sorted()
    }

    private func read(_ file: String) -> RunMail? {
        FileManager.default.contents(atPath: folder + "/" + file).flatMap { try? TaskContract.decoder.decode(RunMail.self, from: $0) }
    }

    public func say(_ mail: RunMail) -> Said {
        if let problem = mail.problem { return .refused(problem) }
        do {
            try LampDPaths.makeDirectory(folder)
            return try FileLock.with(lock) {
                if FileManager.default.fileExists(atPath: closed) { return .over }
                try AtomicFile.write(try TaskContract.encoder.encode(mail), to: folder + "/" + name(mail, "said"))
                return .kept
            }
        } catch { return .refused("not kept: \(error)") }
    }

    /// What waits to be written, the first said first; each is written once.
    func next() -> [RunMail] {
        files("said").compactMap { file in
            guard let mail = read(file) else { return nil }
            let sent = folder + "/" + String(file.dropLast(4)) + "sent"
            guard (try? FileManager.default.moveItem(atPath: folder + "/" + file, toPath: sent)) != nil else { return nil }
            return mail
        }
    }

    /// The agent said it has it.
    func took(_ id: String) {
        for file in files("sent") where file.contains("-" + id + ".") { try? FileManager.default.removeItem(atPath: folder + "/" + file) }
    }

    /// Written and not yet said to be taken.
    var pending: Int { files("sent").count }

    /// Closes it when nothing waits. From here on a message is told the run is over.
    func close(force: Bool = false) -> Bool {
        (try? FileLock.with(lock) { () -> Bool in
            guard force || files("said").isEmpty else { return false }
            return FileManager.default.createFile(atPath: closed, contents: Data(), attributes: [.posixPermissions: 0o600])
        }) ?? true
    }

    /// At the run's end: what nobody took is put by, and the folder goes.
    /// - Returns: what was not taken, the first said first.
    func settle(_ paths: LampDPaths, owner: String) -> [RunMail] {
        guard FileManager.default.fileExists(atPath: folder) else { return [] }
        _ = close(force: true)
        // By their names, which say the moment finer than what is inside.
        let mails = (files("said") + files("sent")).sorted().compactMap { file in read(file).map { (file, $0) } }
        for (file, mail) in mails {
            try? LampDPaths.makeDirectory(Self.left(paths))
            if let data = try? TaskContract.encoder.encode(LeftMail(owner: owner, mail: mail)) { try? AtomicFile.write(data, to: Self.left(paths) + "/" + String(file.dropLast(4)) + "json") }
        }
        try? FileManager.default.removeItem(atPath: folder)
        return mails.map(\.1)
    }

    /// The messages put by for an owner, the first said first: taken with it.
    public static func takeLeft(_ paths: LampDPaths, owner: String) -> [RunMail] {
        let folder = left(paths)
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".json") }.sorted().compactMap { file in
            guard let data = FileManager.default.contents(atPath: folder + "/" + file), let kept = try? TaskContract.decoder.decode(LeftMail.self, from: data), kept.owner == owner,
                  (try? FileManager.default.removeItem(atPath: folder + "/" + file)) != nil else { return nil }
            return kept.mail
        }
    }
}

/// A message no run took, and whose it is: a role's, or a task's.
struct LeftMail: Codable, Equatable { var owner: String; var mail: RunMail }
