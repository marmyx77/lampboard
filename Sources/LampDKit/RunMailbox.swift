import Foundation
import LampBoardCore

/// The messages for one run: a folder, a file each, in the order they were said.
/// Whoever says and whoever runs take the same lock, so that a message is either
/// the run's or is told at once that the run is over.
public struct RunMailbox: Equatable, Sendable {

    public enum Said: Equatable, Sendable { case kept, over, refused(String) }

    public let folder: String
    /// Whose it is, in what each message's seal is over: a file put in another run's folder is none.
    let box: String
    let seal: RunSeal
    private var lock: String { folder + "/.lock" }
    private var closed: String { folder + "/.closed" }

    public init(paths: LampDPaths, task: String, run: Int) {
        box = "\(task)-\(run)"
        folder = "\(paths.stateDirectory)/run-mail/\(box)"
        seal = RunSeal(paths: paths)
    }

    /// A message as it lies: with lampd's seal, put on it by `say` alone (E-X5).
    /// The message's own JSON, as it was sealed, and the seal over it and the run's name.
    struct Sealed: Codable { var mail: String; var proof: String }
    func sealed(_ json: String) -> String { "\(box.utf8.count):\(box)|\(json)" }

    /// Where what nobody took is kept, for whoever starts the next run.
    static func left(_ paths: LampDPaths) -> String { paths.stateDirectory + "/run-mail/left" }

    private func name(_ mail: RunMail, _ state: String) -> String { String(format: "%020.6f-", mail.at.timeIntervalSince1970) + mail.id + "." + state }

    private func files(_ state: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix("." + state) }.sorted()
    }

    /// Only a file of this account's, a plain one, with lampd's seal on it for this run.
    private func read(_ file: String) -> RunMail? {
        var info = stat()
        guard lstat(folder + "/" + file, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_uid == getuid(),
              let data = FileManager.default.contents(atPath: folder + "/" + file),
              let kept = try? TaskContract.decoder.decode(Sealed.self, from: data), seal.holds("mail", sealed(kept.mail), kept.proof) else { return nil }
        return try? TaskContract.decoder.decode(RunMail.self, from: Data(kept.mail.utf8))
    }

    /// The folders, closed to anybody else.
    private func make() throws {
        for path in [(folder as NSString).deletingLastPathComponent, folder] {
            try LampDPaths.makeDirectory(path)
            chmod(path, 0o700)
        }
    }

    public func say(_ mail: RunMail) -> Said {
        if let problem = mail.problem { return .refused(problem) }
        do {
            try make()
            let json = String(decoding: try TaskContract.encoder.encode(mail), as: UTF8.self)
            guard let proof = seal.seal("mail", sealed(json)) else { return .refused("lampd's seal could not be made: not kept") }
            return try FileLock.with(lock) {
                if FileManager.default.fileExists(atPath: closed) { return .over }
                try AtomicFile.write(try TaskContract.encoder.encode(Sealed(mail: json, proof: proof)), to: folder + "/" + name(mail, "said"))
                return .kept
            }
        } catch { return .refused("not kept: \(error)") }
    }

    /// What waits to be written, the first said first; each is written once.
    func next() -> [RunMail] {
        files("said").compactMap { file in
            // Not lampd's: set aside, never said, and it keeps nothing open.
            guard let mail = read(file) else {
                try? FileManager.default.moveItem(atPath: folder + "/" + file, toPath: folder + "/" + String(file.dropLast(4)) + "refused")
                return nil
            }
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
        // A turn cancelled is no word to carry: it was for the turn that is over.
        let mails = (files("said") + files("sent")).sorted().compactMap { file in read(file).map { (file, $0) } }.filter { $0.1.cancel != true }
        for (file, mail) in mails { Self.keep(paths, owner: owner, mail, name: String(file.dropLast(4)) + "json") }
        try? FileManager.default.removeItem(atPath: folder)
        return mails.map(\.1)
    }

    /// Put by for whoever runs next as `owner`, sealed.
    static func keep(_ paths: LampDPaths, owner: String, _ mail: RunMail, name: String? = nil) {
        let seal = RunSeal(paths: paths)
        try? LampDPaths.makeDirectory(left(paths))
        chmod(left(paths), 0o700)
        guard let json = try? TaskContract.encoder.encode(mail), let proof = seal.seal("left", leftSealed(owner, String(decoding: json, as: UTF8.self))),
              let data = try? TaskContract.encoder.encode(LeftMail(owner: owner, mail: String(decoding: json, as: UTF8.self), proof: proof)) else { return }
        let file = name ?? String(format: "%020.6f-", mail.at.timeIntervalSince1970) + mail.id + ".json"
        try? AtomicFile.write(data, to: left(paths) + "/" + file)
    }

    /// What the next run is told of them: the person's words, in the order said.
    public static func section(_ mails: [RunMail]) -> String {
        let stamp = ISO8601DateFormatter()
        let lines = mails.map { "- \(stamp.string(from: $0.at)): " + $0.text.replacingOccurrences(of: "\n", with: "\n  ") }
        return "While your last run went, the person said this, and it was not taken then:\n" + lines.joined(separator: "\n")
    }

    /// The messages put by for an owner, the first said first: taken with it.
    public static func takeLeft(_ paths: LampDPaths, owner: String) -> [RunMail] {
        let folder = left(paths)
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".json") }.sorted().compactMap { file in
            guard let data = FileManager.default.contents(atPath: folder + "/" + file), let kept = try? TaskContract.decoder.decode(LeftMail.self, from: data), kept.owner == owner,
                  RunSeal(paths: paths).holds("left", leftSealed(owner, kept.mail), kept.proof),
                  let mail = try? TaskContract.decoder.decode(RunMail.self, from: Data(kept.mail.utf8)),
                  (try? FileManager.default.removeItem(atPath: folder + "/" + file)) != nil else { return nil }
            return mail
        }
    }
}

/// A message no run took, and whose it is: a role's, or a task's.
struct LeftMail: Codable, Equatable { var owner: String; var mail: String; var proof: String }

extension RunMailbox {
    static func leftSealed(_ owner: String, _ json: String) -> String { "\(owner.utf8.count):\(owner)|\(json)" }
}
