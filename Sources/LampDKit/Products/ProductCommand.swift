import Foundation
import LampBoardCore

/// `lampd item product add|update|move|remove|list|preview`: the agent's verb for what it made;
/// `star` is the person's.
public enum ProductCommand {

    /// - Parameter run: the run that says it, `<task>#<n>`: what it adds is written as its own (A-W15).
    public static func run(_ args: [String], desk: ProductDesk, run: String? = nil, now: Date) -> Result<String, LampDError> {
        let o = Options(Array(args.dropFirst()))
        do {
            switch args.first {
            case "add": return try add(o, desk: desk, run: run, now: now)
            case "update":
                guard let id = o.value("product") else { return .failure(.invalid("item product update needs --product")) }
                let read = ProductPatch.read(json(o, ["title": "title", "url": "url", "summary": "summary", "health": "healthStatus"], clears: ["url", "summary"]))
                guard let patch = read.patch else { return .failure(problems(read.problems)) }
                return said(try desk.update(id, patch, now: now))
            case "move":
                guard let id = o.value("product"), let event = o.value("to").flatMap(event) else {
                    return .failure(.invalid("item product move needs --product and --to: \(Self.events.keys.sorted().joined(separator: ", "))"))
                }
                return said(try desk.move(id, event, by: o.value("by") ?? "agent"))
            case "remove":
                guard let id = o.value("product") else { return .failure(.invalid("item product remove needs --product")) }
                return said(try desk.remove(id))
            case "list":
                guard let item = o.value("item") else { return .failure(.invalid("item product list needs --item")) }
                let rows = try desk.list(item: item)
                return .success(json((o.flag("live") ? LiveProductReader(hosts: LampDConfig.load(desk.paths.configFile).config.pullRequestHosts).read(rows) : rows).map(plain)))
            case "preview":
                guard let id = o.value("product") else { return .failure(.invalid("item product preview needs --product")) }
                return try preview(id, desk: desk)
            case "star":
                guard let item = o.value("item") else { return .failure(.invalid("item product star needs --item")) }
                let off = o.flag("off")
                let product = o.value("product")
                if let refused = try ItemDesk(paths: desk.paths).take(RegistroAction(item: item, verb: .star, option: product, on: !off), device: "lampd item", now: now) {
                    return .failure(.invalid(refused.why))
                }
                let what = product.map { "\($0) of \(item)" } ?? item
                return .success(off ? "\(what) unstarred" : "\(what) starred")
            default:
                return .failure(.invalid("item product add | update | move | remove | list | preview | star"))
            }
        } catch {
            return .failure(.io("\(error)"))
        }
    }

    /// What an agent may say of its own product; a verdict is the person's.
    static let events: [String: ProductState.Event] = [
        "active": .activate, "ready_for_review": .askReview, "merged": .merge, "closed": .close, "failed": .fail, "archived": .archive, "reopened": .reopen,
    ]

    static func event(_ name: String) -> ProductState.Event? { events[name] }

    private static func add(_ o: Options, desk: ProductDesk, run: String?, now: Date) throws -> Result<String, LampDError> {
        guard let item = o.value("item") else { return .failure(.invalid("item product add needs --item")) }
        var fields = json(o, ["type": "type", "provider": "provider", "external": "externalId", "title": "title", "url": "url", "summary": "summary",
                              "status": "status", "health": "healthStatus"], clears: [])
        guard case .object(var object) = fields else { return .failure(.invalid("item product add")) }
        if object["provider"] == nil { object["provider"] = .string("agent") }
        if o.flag("primary") { object["isPrimary"] = .bool(true) }
        if let file = o.value("file") {
            var ref: [String: Engine.JSON] = ["kind": .string(FileRef.kind), "workspaceKind": .string(FileRef.Workspace.project.rawValue),
                                              "folder": .string(o.value("folder") ?? FileManager.default.currentDirectoryPath), "relativePath": .string(file)]
            for name in ["line", "column"] {
                guard let text = o.value(name) else { continue }
                ref[name] = Double(text).map(Engine.JSON.number) ?? .string(text)
            }
            object["metadata"] = .object(["resourceRef": .object(ref)])
        }
        fields = .object(object)
        let read = ProductDraft.read(fields)
        guard var draft = read.draft else { return .failure(problems(read.problems)) }
        // A commit carries how much it changed, counted here and never as it is said.
        if draft.type == .commit, let sha = draft.externalId, let totals = DiffReader.totals(of: sha, in: o.value("folder") ?? FileManager.default.currentDirectoryPath) {
            draft.metadata = totals.enriched(draft.metadata)
        }
        return said(try desk.add(draft, item: item, run: run, now: now))
    }

    private static func json(_ o: Options, _ names: [String: String], clears: [String]) -> Engine.JSON {
        var out: [String: Engine.JSON] = [:]
        for (option, field) in names { if let value = o.value(option) { out[field] = .string(value) } }
        for name in clears where o.flag("no-\(name)") { out[name] = .null }
        if o.flag("primary") { out["isPrimary"] = .bool(true) }
        if o.flag("not-primary") { out["isPrimary"] = .bool(false) }
        return .object(out)
    }

    private static func problems(_ list: [RequestProblem]) -> LampDError {
        .invalid("not written:\n  " + list.map(\.description).joined(separator: "\n  "))
    }

    private static func said(_ wrote: ProductDesk.Wrote) -> Result<String, LampDError> {
        switch wrote {
        case .written(let row), .again(let row): return .success(row.id)
        case .refused(let why): return .failure(.invalid(why))
        }
    }

    /// As `item show` and `item product list` say it.
    public static func plain(_ row: Engine.Product) -> [String: Any] {
        var out: [String: Any] = ["id": row.id, "type": row.type.rawValue, "provider": row.provider, "title": row.title, "status": row.state.rawValue,
                                  "reviewState": row.state.review, "healthStatus": row.health, "isPrimary": row.isPrimary,
                                  "createdAt": ISO8601DateFormatter().string(from: row.createdAt)]
        if let external = row.externalId { out["externalId"] = external }
        if let url = row.url { out["url"] = url }
        if let summary = row.summary { out["summary"] = summary }
        if let run = row.run { out["run"] = run }
        if case .object(let fields)? = row.metadata, case .object(let ref)? = fields["resourceRef"], case .string(let shown)? = ref["displayPath"] ?? ref["relativePath"] {
            out["file"] = shown
        }
        out["card"] = card(row)
        if let totals = DiffTotals(row.metadata) { out["diff"] = totals.words }
        // Of a pull request, what its host said of it.
        if row.type == .pullRequest, case .object(let fields)? = row.metadata, case .string(let state)? = fields["state"] { out["pullRequest"] = state }
        return out
    }

    /// What its card is drawn from (A-W13).
    static func card(_ row: Engine.Product) -> [String: Any] {
        let art = ProductArt(row)
        var out: [String: Any] = ["kind": art.kind.rawValue, "label": art.label, "treatment": art.treatment.rawValue, "media": art.media.rawValue]
        if let name = art.filename { out["filename"] = name }
        if let source = art.source { out["picture"] = source }
        if let link = ProductWords.link(row) { out["link"] = link }
        if let size = ProductWords.size(ProductWords.number(row.metadata, "bytes").flatMap { Int(exactly: $0) }) { out["size"] = size }
        return out
    }

    // theirs: ui/src/lib/artifact-card-data.ts#loadArtifactCsv at dadbc495
    /// The first rows of a delivered table, of the bytes that were delivered: no path and no
    /// address is read.
    private static func preview(_ id: String, desk: ProductDesk) throws -> Result<String, LampDError> {
        guard Store.exists(desk.paths), let row = try Store.open(desk.paths).read({ try $0.get(Engine.Product.self, id) }) else { return .failure(.invalid("no such product: \(id)")) }
        guard let file = MarkdownProduct.file(row), CsvPreview.isCsv(name: file.path, type: file.type) else { return .failure(.invalid("\(id) is not a table an agent delivered")) }
        guard let sum = ProductFiles.sum(row), let data = TargetCopies(paths: desk.paths).read(sum) else { return .failure(.invalid("the bytes of \(file.path) are not kept here")) }
        do {
            let table = try CsvPreview(data)
            let out: [String: Any] = ["columns": table.columns, "rows": table.rows, "truncated": table.isTruncated]
            return .success(String(decoding: try JSONSerialization.data(withJSONObject: out, options: [.sortedKeys, .withoutEscapingSlashes]), as: UTF8.self))
        } catch let refusal as CsvPreview.Refusal { return .failure(.invalid(refusal.description)) }
    }

    private static func json(_ rows: [[String: Any]]) -> String {
        (try? JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }
}

/// How much a commit changed, from git on this machine.
enum DiffReader {
    static func totals(of sha: String, in folder: String) -> DiffTotals? {
        guard (7...64).contains(sha.utf8.count), sha.utf8.allSatisfy({ (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }) else { return nil }
        let words = ["git", "-C", folder, "show", "--numstat", "-z", "--format=", "--first-parent", "-m", sha, "--"]
        guard let out = try? Command.run("/usr/bin/env", words, deadline: TargetReader.deadline, capturingStandardError: false), out.succeeded else { return nil }
        return DiffTotals.read(numstat: out.output)
    }
}
