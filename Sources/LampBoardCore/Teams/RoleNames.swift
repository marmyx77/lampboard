// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/lib/agent-records.ts (`hasAgentShortnameCollision`, `deduplicateAgentName`)
// and packages/shared/src/validators/text.ts (`normalizeEscapedLineBreaks`) at dadbc495.
// MIT, Copyright (c) 2025 Paperclip AI. Changed: a slug is a role's folder, so the name's
// collision is the folder's; no clock's number after the hundredth. See Ported/PAPERCLIP.md.
import Foundation

/// A role's name among those there are (T-H07).
public enum RoleNames {

    /// The cap of a copy whose original says none: what the person sees before their yes.
    public static let copyTokens = 1_000_000

    // theirs: server/src/lib/agent-records.ts#hasAgentShortnameCollision at dadbc495
    /// Whether the name's slug is one of those taken. A name with no slug collides with nothing.
    public static func collides(_ name: String, taken: Set<String>) -> Bool {
        let slug = TeamFormat.slugify(name)
        return !slug.isEmpty && taken.contains(slug)
    }

    // theirs: server/src/lib/agent-records.ts#deduplicateAgentName at dadbc495
    /// The name, or the name with the first free number from 2 after it, and its slug.
    /// - Parameter taken: the slugs of the roles that stand; one that is over leaves its own free.
    public static func free(_ name: String, taken: Set<String>) -> (name: String, slug: String) {
        guard collides(name, taken: taken) else { return (name, TeamFormat.slugify(name)) }
        var n = 2
        while collides("\(name) \(n)", taken: taken) { n += 1 }
        return ("\(name) \(n)", TeamFormat.slugify("\(name) \(n)"))
    }
}

/// Words that came on one line with their line breaks written out.
public enum LineBreaks {

    // theirs: packages/shared/src/validators/text.ts#normalizeEscapedLineBreaks at dadbc495
    /// Read as breaks, unless the words have a real one: those were decoded already.
    public static func read(_ text: String) -> String {
        guard !text.unicodeScalars.contains(where: { $0 == "\n" || $0 == "\r" }) else { return text }
        return text.replacingOccurrences(of: "\\r\\n", with: "\n").replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\r", with: "\n")
    }
}
