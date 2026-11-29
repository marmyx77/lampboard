// Follows Paperclip's server/src/services/work-products.ts at dadbc495,
// `workProductDiffSummaryFromEventPayload` and `enrichWorkProductMetadataWithDiff`. MIT,
// Copyright (c) 2025 Paperclip AI. Changed: read from git's own count, not from an event.
// See Ported/PAPERCLIP.md.
import Foundation

/// How much a commit changed (A-W09): its files, and the lines where they can be counted.
public struct DiffTotals: Sendable, Equatable {
    public var changedFiles: Int
    /// Nil where none of the files has lines to count.
    public var additions: Int?
    public var deletions: Int?

    public init(changedFiles: Int, additions: Int? = nil, deletions: Int? = nil) {
        self.changedFiles = changedFiles
        self.additions = additions
        self.deletions = deletions
    }

    // theirs: server/src/services/work-products.ts#workProductDiffSummaryFromEventPayload at dadbc495
    /// `git … --numstat -z`: one record a file, a renamed one followed by its two names.
    public static func read(numstat: String) -> DiffTotals? {
        var out = DiffTotals(changedFiles: 0)
        for record in numstat.split(separator: "\0", omittingEmptySubsequences: true) {
            let parts = record.drop { $0 == "\n" }.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            // The names of a renamed file.
            guard parts.count == 3, let added = count(parts[0]), let removed = count(parts[1]) else { continue }
            out.changedFiles += 1
            if let added = added { out.additions = (out.additions ?? 0) + added }
            if let removed = removed { out.deletions = (out.deletions ?? 0) + removed }
        }
        return out.changedFiles > 0 ? out : nil
    }

    /// A number, or `-` for a file with no lines; the outer nil is no count at all.
    private static func count(_ text: Substring) -> Int?? {
        if text == "-" { return .some(nil) }
        return Int(text).map { .some($0) }
    }

    // theirs: server/src/services/work-products.ts#enrichWorkProductMetadataWithDiff at dadbc495
    /// Over what is written of a product already, which stays.
    public func enriched(_ metadata: Engine.JSON?) -> Engine.JSON {
        var fields: [String: Engine.JSON] = [:]
        if case .object(let before)? = metadata { fields = before }
        fields["changedFiles"] = .number(Double(changedFiles))
        if let additions { fields["additions"] = .number(Double(additions)) }
        if let deletions { fields["deletions"] = .number(Double(deletions)) }
        return .object(fields)
    }

    /// «12 files +340 −58»: what is not known is not said.
    public var words: String {
        "\(changedFiles) file\(changedFiles == 1 ? "" : "s")" + (additions.map { " +\($0)" } ?? "") + (deletions.map { " −\($0)" } ?? "")
    }

    public init?(_ metadata: Engine.JSON?) {
        guard case .object(let fields)? = metadata, case .number(let files)? = fields["changedFiles"] else { return nil }
        func number(_ name: String) -> Int? { if case .number(let n)? = fields[name] { return Int(n) }; return nil }
        self.init(changedFiles: Int(files), additions: number("additions"), deletions: number("deletions"))
    }
}
