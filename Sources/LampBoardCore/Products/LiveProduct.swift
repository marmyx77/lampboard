// Follows Paperclip's server/src/services/work-products.ts at dadbc495,
// `refreshPullRequestWorkProductMetadata` and `reconcileRuntimeServiceWorkProducts`. MIT,
// Copyright (c) 2025 Paperclip AI. Changed: one machine; a service is what answers at its
// address. See Ported/PAPERCLIP.md.
import Foundation

/// A product as it is now, read beside the one that is kept, which stays as it is (A-W07, A-W08).
public enum LiveProduct {

    /// Whose pull request, on which host.
    public struct PullRequest: Sendable, Equatable, Hashable {
        public var host: String
        public var owner: String
        public var repo: String
        public var number: Int

        public init(host: String = "github.com", owner: String, repo: String, number: Int) {
            self.host = host
            self.owner = owner
            self.repo = repo
            self.number = number
        }

        public var url: String { "https://\(host)/\(owner)/\(repo)/pull/\(number)" }

        /// `https://github.com/o/r/pull/7`, with what a browser adds, or `o/r#7`.
        public init?(_ text: String?) {
            guard let text = text?.trimmed else { return nil }
            func name(_ part: Substring) -> Bool { !part.isEmpty && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) } && part != "." && part != ".." }
            if let url = URLComponents(string: text), let scheme = url.scheme, ["http", "https"].contains(scheme.lowercased()), let host = url.host {
                let parts = url.path.split(separator: "/")
                guard parts.count >= 4, parts[2] == "pull", name(parts[0]), name(parts[1]), let number = Int(parts[3]), number > 0 else { return nil }
                self.init(host: host.lowercased(), owner: String(parts[0]), repo: String(parts[1]), number: number)
                return
            }
            let parts = text.split(separator: "#", omittingEmptySubsequences: false), path = parts.first?.split(separator: "/", omittingEmptySubsequences: false) ?? []
            guard parts.count == 2, path.count == 2, name(path[0]), name(path[1]), let number = Int(parts[1]), number > 0 else { return nil }
            self.init(owner: String(path[0]), repo: String(path[1]), number: number)
        }

        /// Of a product: its address, what its metadata says, its external id.
        public static func of(_ row: Engine.Product) -> PullRequest? {
            guard row.type == .pullRequest else { return nil }
            var fields: [String: Engine.JSON] = [:]
            if case .object(let kept)? = row.metadata { fields = kept }
            func text(_ name: String) -> String? { if case .string(let value)? = fields[name] { return value }; return nil }
            var pair: String?
            if let repo = text("repo") ?? text("repository"), case .number(let n)? = fields["number"], n.rounded() == n { pair = "\(repo)#\(Int(n))" }
            return [row.url, text("url"), pair, row.externalId].lazy.compactMap { PullRequest($0) }.first
        }
    }

    /// What its host says of it.
    public struct Details: Sendable, Equatable {
        /// `open`, `draft`, `merged`, `closed`.
        public var state: String
        public var draft: Bool
        public var base: String?
        public var head: String?
        public var additions: Int?
        public var deletions: Int?
        public var changedFiles: Int?

        public init(state: String, draft: Bool = false, base: String? = nil, head: String? = nil, additions: Int? = nil, deletions: Int? = nil, changedFiles: Int? = nil) {
            self.state = state
            self.draft = draft
            self.base = base
            self.head = head
            self.additions = additions
            self.deletions = deletions
            self.changedFiles = changedFiles
        }

        /// `gh pr view --json state,isDraft,baseRefName,headRefName,additions,deletions,changedFiles`.
        public init?(gh data: Data) {
            struct Read: Decodable { var state: String; var isDraft: Bool?; var baseRefName: String?; var headRefName: String?; var additions: Int?; var deletions: Int?; var changedFiles: Int? }
            guard let read = try? JSONDecoder().decode(Read.self, from: data), ["OPEN", "MERGED", "CLOSED"].contains(read.state) else { return nil }
            let draft = read.isDraft == true && read.state == "OPEN"
            self.init(state: draft ? "draft" : read.state.lowercased(), draft: draft, base: read.baseRefName, head: read.headRefName, additions: read.additions, deletions: read.deletions, changedFiles: read.changedFiles)
        }
    }

    // theirs: server/src/services/work-products.ts#refreshPullRequestWorkProductMetadata at dadbc495
    /// With what its host says, over what is kept; as it is kept where it says nothing.
    public static func refreshed(_ row: Engine.Product, _ details: (PullRequest) -> Details?) -> Engine.Product {
        guard let reference = PullRequest.of(row), let details = details(reference) else { return row }
        var out = row, fields: [String: Engine.JSON] = [:]
        if case .object(let kept)? = row.metadata { fields = kept }
        if fields["repo"] == nil { fields["repo"] = .string("\(reference.owner)/\(reference.repo)") }
        if fields["number"] == nil { fields["number"] = .number(Double(reference.number)) }
        for (name, value) in [("baseRef", details.base), ("headRef", details.head)] { if let value { fields[name] = .string(value) } }
        for (name, value) in [("additions", details.additions), ("deletions", details.deletions), ("changedFiles", details.changedFiles)] { if let value, value >= 0 { fields[name] = .number(Double(value)) } }
        fields["state"] = .string(details.state)
        fields["draft"] = .bool(details.state == "draft" || details.draft)
        out.metadata = .object(fields)
        return out
    }

    /// What answers at a service's address.
    public struct Service: Sendable, Equatable {
        public var isRunning: Bool
        public var isHealthy: Bool
        /// Where it is now, when it moved.
        public var url: String?
        public init(isRunning: Bool, isHealthy: Bool, url: String? = nil) {
            self.isRunning = isRunning
            self.isHealthy = isHealthy
            self.url = url
        }
    }

    // theirs: server/src/services/work-products.ts#reconcileRuntimeServiceWorkProducts at dadbc495
    /// Nothing there: closed and unhealthy, its address kept. One that cannot be looked at stays as it is kept.
    public static func reconciled(_ row: Engine.Product, _ service: (Engine.Product) -> Service??) -> Engine.Product {
        guard row.type == .runtimeService || row.type == .previewUrl, let looked = service(row) else { return row }
        var out = row
        guard let live = looked else {
            out.state = .closed
            out.health = "unhealthy"
            return out
        }
        out.url = live.url ?? row.url
        if !live.isRunning { out.state = .closed }
        out.health = live.isRunning && live.isHealthy ? "healthy" : "unhealthy"
        return out
    }
}
