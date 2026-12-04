// Follows Paperclip's skills/paperclip/scripts, the upload helper of an agent's deliverable,
// at dadbc495: a receipt of what is kept, no duplicate of a lost answer, and an exit code that
// is the truth. MIT, Copyright (c) 2025 Paperclip AI. Changed: there is no upload, a file of
// the run's own folder is summed, kept and written in one transaction. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// `lampd item deliver`: a file an agent made, on its item, once for its bytes (A-W12).
extension ProductDesk {

    /// What was written, read back from where it is kept.
    public struct Receipt: Sendable, Equatable {
        public var product: String
        public var path: String
        public var sha256: String
        public var bytes: Int
        /// Its bytes can be read later, whatever the file becomes.
        public var isKept: Bool

        public var line: String { "\(product)  \(path)  sha256:\(sha256)  \(bytes) bytes\(isKept ? "" : "  (not kept: over \(TargetCopies.maxBytes / 1024 / 1024) MB)")" }
    }

    public enum Delivered: Sendable, Equatable {
        case written(Receipt)
        case refused(path: String, why: String)
    }

    // theirs: skills/paperclip/scripts/paperclip-upload-artifact.sh at dadbc495
    /// - Parameters:
    ///   - folder: the run's own: a file outside it, links followed, is not its to deliver.
    ///   - run: which run it is of, when it is known.
    public func deliver(_ path: String, title: String?, summary: String?, item: String, folder: String, run: String?, by asker: RequestAsker, now: Date) throws -> Delivered {
        guard let owner = RegistroStore(paths: paths).state()[item]?.item.owner else { return .refused(path: path, why: "no such item: \(item)") }
        if let why = WorkFolder(paths: paths, asker: asker, project: owner.project).refusal(folder) { return .refused(path: path, why: why) }
        let inside = path.hasPrefix(folder + "/") ? String(path.dropFirst(folder.count + 1)) : path
        if let why = FileRef.problem(inside) { return .refused(path: path, why: why) }
        if let why = WorkFolder(paths: paths, asker: asker, project: owner.project).fileRefusal(folder: folder, inside: inside) { return .refused(path: path, why: why) }
        guard let data = TargetReader.file(folder, inside) else { return .refused(path: path, why: "is not a file of this folder with one name only, or is over \(TargetReader.maxBytes / 1024 / 1024) MB") }
        let sha = TargetReader.sha256(data), name = (inside as NSString).lastPathComponent
        let isKept = (try? TargetCopies(paths: paths).keep(data)) ?? false
        let type: Engine.ProductType = name.lowercased().hasSuffix(".md") ? .document : .artifact
        let metadata: [String: Engine.JSON] = ["resourceRef": FileRef(workspace: .project, folder: folder, path: inside).json, "sha256": .string(sha),
                                               "bytes": .number(Double(data.count)), "kept": .bool(isKept)]
        var fields: [String: Engine.JSON] = ["type": .string(type.rawValue), "provider": .string("agent"), "externalId": .string("sha256:" + sha),
                                             "title": .string(title?.trimmed.nilIfEmpty ?? name), "metadata": .object(metadata)]
        if let summary = summary?.trimmed.nilIfEmpty { fields["summary"] = .string(summary) }
        let read = ProductDraft.read(.object(fields))
        guard let draft = read.draft else { return .refused(path: path, why: read.problems.map(\.description).joined(separator: "; ")) }
        let known = try run.map { run in try Store.open(paths).read { try $0.get(Engine.Run.self, run) } != nil } ?? false
        switch try add(draft, item: item, run: known ? run : nil, now: now) {
        case .refused(let why): return .refused(path: path, why: why)
        case .written(let row), .again(let row):
            guard let kept = try receipt(row.id), kept.sha256 == sha else { return .refused(path: path, why: "what is kept is not this file") }
            return .written(kept)
        }
    }

    /// Of a product that was delivered, as the store has it.
    public func receipt(_ product: String) throws -> Receipt? {
        guard let row = try Store.open(paths).read({ try $0.get(Engine.Product.self, product) }), case .object(let fields)? = row.metadata,
              case .string(let sha)? = fields["sha256"], case .number(let bytes)? = fields["bytes"] else { return nil }
        var path = row.title
        if case .object(let ref)? = fields["resourceRef"], case .string(let shown)? = ref["displayPath"] { path = shown }
        return Receipt(product: row.id, path: path, sha256: sha, bytes: Int(bytes), isKept: fields["kept"] == .bool(true))
    }
}

extension ProductCommand {
    /// Each file by itself: one refused takes none of the others away, and the exit code is 0
    /// only when every one is written.
    public static func deliver(_ args: [String], desk: ProductDesk, folder: String, asker: RequestAsker, now: Date) -> (lines: [String], problems: [String]) {
        let o = Options(args), files = o.values("file")
        guard let item = o.value("item"), !files.isEmpty else { return ([], ["item deliver needs --item and --file"]) }
        if files.count > 1, o.value("title") != nil { return ([], ["--title goes with one --file"]) }
        var lines: [String] = [], problems: [String] = []
        for file in files {
            do {
                switch try desk.deliver(file, title: o.value("title"), summary: o.value("summary"), item: item, folder: folder, run: asker.scope?.run, by: asker, now: now) {
                case .written(let receipt): lines.append(receipt.line)
                case .refused(let path, let why): problems.append("\(path): \(why)")
                }
            } catch {
                problems.append("\(file): not written: \(error)")
            }
        }
        return (lines, problems)
    }

    private static func asker(_ environment: [String: String], _ paths: LampDPaths) -> RequestAsker {
        RequestAsker.current(environment: environment, scope: RunScope.current(environment: environment, task: { RunScope.of(task: $0, paths: paths) }))
    }

    /// `item deliver` and `item revision`; nil when it is another verb.
    public static func files(_ arguments: [String], paths: LampDPaths, environment: [String: String], folder: String = FileManager.default.currentDirectoryPath,
                             now: Date = Date()) -> (output: Data, problem: String?)? {
        let rest = Array(arguments.dropFirst(2))
        switch arguments.dropFirst().first {
        case "deliver":
            let scope = RunScope.current(environment: environment, task: { RunScope.of(task: $0, paths: paths) })
            let out = deliver(rest, desk: ProductDesk(paths: paths), folder: folder, asker: RequestAsker.current(environment: environment, scope: scope), now: now)
            return (Data(out.lines.map { $0 + "\n" }.joined().utf8), out.problems.isEmpty ? nil : out.problems.joined(separator: "\nlampd: "))
        case "revision":
            // What a request was asked of, as it was: never what the file is now.
            let o = Options(rest)
            switch Result(catching: { try RequestDesk(paths: paths).revision(o.value("item") ?? "", sha: o.value("sha")) }) {
            case .failure(let error): return (Data(), "\(error)")
            case .success(.refused(let why)): return (Data(), why)
            case .success(.bytes(let data)): return (data, nil)
            }
        case "require": return RequiredReviewCommand.run(rest, paths: paths, asker: asker(environment, paths), now: now)
        case "resolve":
            let item = Options(rest).value("item"), asker = asker(environment, paths)
            // What comes of the person's yes is done when they have looked at it (J4), whatever its role says.
            guard let why = item.flatMap({ PersonsYes.refusal($0, paths: paths, asker: asker) }) ?? RequiredReviewCommand.settleRefusal(item, paths: paths, asker: asker) else { return nil }
            return (Data(), why)
        case "close":
            // Nor closed as done by another verb.
            let o = Options(rest)
            guard let item = o.value("item"), let reason = o.value("reason").flatMap(CloseReason.init(rawValue:)), [.done, .resolved, .answered, .verified].contains(reason),
                  let why = PersonsYes.refusal(item, paths: paths, asker: asker(environment, paths)) else { return nil }
            return (Data(), why)
        case "review": return review(rest, paths: paths, caller: Caller.current(environment: environment), now: now)
        case "withdraw":
            let o = Options(rest)
            let asker = RequestAsker.current(environment: environment, scope: RunScope.current(environment: environment, task: { RunScope.of(task: $0, paths: paths) }))
            if let why = asker.refusal(session: nil, role: nil, author: o.value("by")) { return (Data(), why) }
            guard let item = o.value("item"), let done = try? RequestDesk(paths: paths).withdraw(item, reason: o.value("reason"), by: asker, name: o.value("by") ?? asker.scope?.role ?? "agent", now: now) else { return nil }
            if case .refused(let why) = done { return (Data(), why) }
            return (Data("\(item)\n".utf8), nil)
        case "resubmit":
            let o = Options(rest), desk = RequestDesk(paths: paths)
            var request: ItemRequest?
            if let written = o.value("request") {
                let read = ItemRequest.read(RequestCommand.json(written, input: { FileHandle.standardInput.readDataToEndOfFile() }) ?? .null)
                guard let made = read.request else { return (Data(), "--request is not written:\n  " + read.problems.map(\.description).joined(separator: "\n  ")) }
                request = made
            }
            let asker = RequestAsker.current(environment: environment, scope: RunScope.current(environment: environment, task: { RunScope.of(task: $0, paths: paths) }))
            switch Result(catching: { try desk.resubmit(o.value("item") ?? "", request, by: asker, now: now) }) {
            case .failure(let error): return (Data(), "\(error)")
            case .success(.refused(let why)): return (Data(), why)
            case .success(.sent(let id)): return (Data("\(id)\n".utf8), nil)
            }
        default: return nil
        }
    }
}
