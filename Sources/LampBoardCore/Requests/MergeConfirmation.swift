// Ported from Paperclip (github.com/paperclipai/paperclip), server/src/services/
// issue-thread-interactions.ts (`getMergeConfirmationPullRequestReferences`,
// `isMergeConfirmationOnlyText`) and server/src/services/github-pull-request-merge.ts
// (`extractGitHubPullRequestReferences`) at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: a file or a commit target stands for their document and attachment, and a review
// binding is the person's as a governed card is. See Ported/PAPERCLIP.md.
import Foundation

/// A confirmation that asks only to merge pull requests (A-I29): lampd says yes to it by itself
/// when every pull request it names is merged, and to no other.
public enum MergeConfirmation {

    static let url = pattern(#"https://(?:www\.)?github\.com/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)/pull/([1-9][0-9]*)"#, caseless: true)
    static let shorthand = pattern(#"(^|[^A-Za-z0-9_.-])([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)#([1-9][0-9]*)\b"#)
    static let intent = pattern(#"^(?:please\s+)?(?:confirm(?:\s+that)?\s+.{0,80}\s+)?(?:merge|merged)\b|\bready\s+to\s+merge\b"#, caseless: true)
    static let numbered = pattern(#"\b(?:github-)?pr-[1-9][0-9]*\b"#, caseless: true)
    static let punctuation = pattern(#"[`*_\[\]{}()<>:;,.!?"'=+&|\\/-]+"#)

    // theirs: server/src/services/issue-thread-interactions.ts#MERGE_CONFIRMATION_ALLOWED_WORDS at dadbc495
    static let allowed: Set<String> = [
        "all", "and", "approved", "are", "both", "checks", "ci", "confirm", "github", "green", "is", "it", "link", "linked", "links",
        "merge", "merged", "merging", "passed", "passing", "please", "pr", "primary", "prs", "pull", "ready", "reference", "references",
        "request", "requests", "review", "secondary", "tests", "that", "the", "these", "this", "to", "url",
    ]

    static func pattern(_ text: String, caseless: Bool = false) -> NSRegularExpression {
        // swiftlint:disable:next force_try
        try! NSRegularExpression(pattern: text, options: caseless ? [.caseInsensitive] : [])
    }

    static func replace(_ text: String, _ regex: NSRegularExpression, _ template: String) -> String {
        regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }

    // theirs: server/src/services/issue-thread-interactions.ts#isMergeConfirmationOnlyText at dadbc495
    /// Every word, once each pull request is taken out, is one a merge is said with.
    static func isMergeOnly(_ value: String) -> Bool {
        var text = replace(value, url, " pr_reference ")
        text = replace(text, shorthand, "$1 pr_reference ")
        text = replace(text, numbered, " pr_reference ")
        let normalized = replace(text, punctuation, " ").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalized.isEmpty { return true }
        return normalized.split(whereSeparator: \.isWhitespace).allSatisfy { $0 == "pr_reference" || allowed.contains(String($0)) }
    }

    // theirs: server/src/services/github-pull-request-merge.ts#extractGitHubPullRequestReferences at dadbc495
    /// The pull requests named, each once, as first named.
    public static func references(in values: [String?]) -> [LiveProduct.PullRequest] {
        var out: [LiveProduct.PullRequest] = [], seen: Set<String> = []
        func add(_ owner: String, _ repo: String, _ number: String) {
            guard let n = Int(number), n > 0 else { return }
            let key = "\(owner.lowercased())/\(repo.lowercased())#\(n)"
            if seen.insert(key).inserted { out.append(LiveProduct.PullRequest(owner: owner, repo: repo, number: n)) }
        }
        for value in values.compactMap({ $0 }) where !value.isEmpty {
            let range = NSRange(value.startIndex..., in: value)
            func group(_ match: NSTextCheckingResult, _ i: Int) -> String { Range(match.range(at: i), in: value).map { String(value[$0]) } ?? "" }
            for match in url.matches(in: value, range: range) { add(group(match, 1), group(match, 2), group(match, 3)) }
            for match in shorthand.matches(in: value, range: range) { add(group(match, 2), group(match, 3), group(match, 4)) }
        }
        return out
    }

    // theirs: server/src/services/issue-thread-interactions.ts#getMergeConfirmationPullRequestReferences at dadbc495
    /// The pull requests a confirmation asks to merge, when that is all it asks; none otherwise.
    public static func references(_ request: ItemRequest) -> [LiveProduct.PullRequest] {
        guard case .confirmation(let ask) = request.payload else { return [] }
        if case .object(let fields) = request.json, case .object(let payload)? = fields["payload"],
           payload["toolAction"] != nil || payload["secretProposal"] != nil { return [] }
        // A file, a commit, or a deliverable under review never takes a merge's leave from its words.
        if ask.review != nil { return [] }
        if let target = ask.target, target.kind == .file || target.kind == .commit { return [] }
        let intentValues = [request.title, request.summary, ask.prompt, ask.acceptLabel]
        let intentText = intentValues.compactMap { $0 }.joined(separator: "\n")
        guard intent.firstMatch(in: intentText, range: NSRange(intentText.startIndex..., in: intentText)) != nil else { return [] }
        let trusted = intentValues + [ask.details, ask.target?.key, ask.target?.label, ask.target?.href]
        guard trusted.allSatisfy({ $0.map(isMergeOnly) ?? true }) else { return [] }
        return references(in: trusted)
    }

    /// Who says yes for lampd, as the item's history and the wake say it.
    public static let actor = "system:pr-merged"
}
