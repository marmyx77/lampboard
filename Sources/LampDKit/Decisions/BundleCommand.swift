// Follows Paperclip's server/src/services/decisions.ts#createBundle at dadbc495. MIT, Copyright
// (c) 2025 Paperclip AI. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// `lampd item new --bundle -`: several decisions of one visit, all written or none (A-D11).
public enum BundleCommand {

    public static let most = 50

    // theirs: server/src/services/decisions.ts#createBundle at dadbc495
    /// - Parameter item: what `item new` makes of its words, as of any item.
    /// - Returns: the items' ids, the first line the bundle's own.
    public static func run(_ args: [String], desk: RequestDesk, asker: RequestAsker, now: Date, input: () -> Data,
                           item: ([String]) -> RegistroCommand.Outcome) -> Result<[String], LampDError> {
        let o = Options(args)
        guard let written = o.value("bundle"), case .object(let fields)? = RequestCommand.json(written, input: input) else { return .failure(.invalid("--bundle is a bundle's JSON, or - for the standard input")) }
        guard case .string(let title)? = fields["title"], !title.trimmed.isEmpty, title.utf16.count <= 240 else { return .failure(.invalid("title: is needed, at most 240 characters")) }
        guard case .string(let summary)? = fields["summary"], summary.utf16.count <= 4000 else { return .failure(.invalid("summary: is needed, at most 4000 characters")) }
        guard case .array(let list)? = fields["decisions"], (1...most).contains(list.count) else { return .failure(.invalid("decisions: one to \(most)")) }
        let id = "b-" + UUID().uuidString.lowercased().prefix(8)
        let bundle = Engine.JSON.object(["id": .string(String(id)), "title": .string(title.trimmed), "summary": .string(summary)])
        var rest = args
        if let at = rest.firstIndex(of: "--bundle") { rest.removeSubrange(at...(at + 1)) }
        var filings: [RequestDesk.Filing] = []
        for (n, json) in list.enumerated() {
            let read = ItemRequest.read(json)
            guard var request = read.request, request.kind == .decision else {
                let why = read.request == nil ? read.problems.map(\.description).joined(separator: "\n  ") : "is not a decision"
                return .failure(.invalid("decisions[\(n)] is not written:\n  \(why)"))
            }
            if let why = RequestCommand.difference(request, rest) { return .failure(.invalid("decisions[\(n)]: \(why)")) }
            request.bundle = bundle
            // Its own place in one visit: none takes another's.
            request.parallel = true
            if let run = asker.scope?.run { request.sourceRun = run }
            switch item(RequestCommand.words(request, rest + ["--id", "\(id)-\(n + 1)"])) {
            case .failed(let why): return .failure(.invalid("decisions[\(n)]: \(why)"))
            case .wrote(let events, _):
                guard case .created(let made)? = events.first?.change else { return .failure(.invalid("decisions[\(n)] makes no item")) }
                filings.append(.init(request: request, item: made, events: events))
            }
        }
        do {
            let filed = try desk.file(filings, by: asker, now: now)
            if case .refused(let why)? = filed.first(where: { if case .refused = $0 { return true }; return false }) { return .failure(.invalid("not written, none of them: \(why)")) }
            return .success([String(id)] + filings.map(\.item.id))
        } catch { return .failure(.io("not written, none of them: \(error)")) }
    }
}
