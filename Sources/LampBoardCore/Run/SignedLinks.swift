// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapter-utils/src/sigv4-presigned-url.ts at dadbc495. MIT, Copyright
// (c) 2025 Paperclip AI. See Ported/PAPERCLIP.md.
import Foundation

/// A link signed for one operation on one object (AWS SigV4) is made to be used:
/// its two parameters that look like secrets are set aside while the rest is
/// redacted, and put back. Only in a complete query, and only when they hold
/// nothing that is a credential by itself.
enum SignedLinks {

    static let address = RunFailure.rx(#"https://(?:[^\s"'`<>\\]|\\{1,2}u0026)+"#)
    static let separator = RunFailure.rx(#"&|\\{1,2}u0026"#)
    static let credential = RunFailure.rx(#"^X-Amz-Credential=(?:[A-Za-z0-9._~+-]|%(?!2[Ff])[0-9A-Fa-f]{2})+(?:%2F|/)\d{8}(?:%2F|/)[A-Za-z0-9_-]+(?:%2F|/)[A-Za-z0-9_-]+(?:%2F|/)aws4_request$"#)
    static let credentialDecoded = RunFailure.rx(#"^[A-Za-z0-9._~+-]+/\d{8}/[A-Za-z0-9_-]+/[A-Za-z0-9_-]+/aws4_request$"#)
    static let sessionToken = RunFailure.rx(#"^X-Amz-Security-Token=(?:[A-Za-z0-9+/._~-]|%[0-9A-Fa-f]{2})+=*$"#)
    static let sessionTokenDecoded = RunFailure.rx(#"^[A-Za-z0-9+/._~-]+=*$"#)
    static let required = [#"^X-Amz-Algorithm=AWS4-HMAC-SHA256$"#, #"^X-Amz-Date=\d{8}T\d{6}Z$"#, #"^X-Amz-Expires=\d+$"#,
                           #"^X-Amz-SignedHeaders=[^=&\s]+$"#, #"^X-Amz-Signature=[0-9a-f]{64}$"#].map { RunFailure.rx($0) }
    static let start = "\u{E000}", end = "\u{E001}"
    static let passes = 4

    // theirs: packages/adapter-utils/src/sigv4-presigned-url.ts#decodeQueryValueVariants at dadbc495
    static func variants(_ raw: String) -> [String]? {
        var out = [raw], current = raw
        for _ in 0..<passes {
            guard current.contains("%") else { return out }
            // Malformed, or nested too deep: not kept.
            guard let decoded = current.removingPercentEncoding else { return nil }
            if decoded == current { return out }
            out.append(decoded)
            current = decoded
        }
        return current.contains("%") ? nil : out
    }

    // theirs: packages/adapter-utils/src/sigv4-presigned-url.ts#isSigV4PresignedQuery at dadbc495
    static func isSigned(_ parameters: [String]) -> Bool {
        (required + [credential]).allSatisfy { re in parameters.contains { RunFailure.matches(re, $0) } }
    }

    // theirs: packages/adapter-utils/src/sigv4-presigned-url.ts#isKeptSigV4Parameter at dadbc495
    static func isKept(_ part: String, holdsSecret: (String) -> Bool) -> Bool {
        let isCredential = RunFailure.matches(credential, part)
        guard isCredential || RunFailure.matches(sessionToken, part), let equals = part.firstIndex(of: "="),
              let all = variants(String(part[part.index(after: equals)...])), let last = all.last else { return false }
        guard RunFailure.matches(isCredential ? credentialDecoded : sessionTokenDecoded, last) else { return false }
        return !all.contains(where: holdsSecret)
    }

    /// The parts of a signed link's query, separators at odd places; nil when it is none.
    // theirs: packages/adapter-utils/src/sigv4-presigned-url.ts#splitPresignedUrlCandidate at dadbc495
    static func split(_ match: String) -> (head: String, parts: [String], tail: String)? {
        var url = match, tail = ""
        while let last = url.last, ")]}.,;".contains(last) {
            tail = String(last) + tail
            url.removeLast()
        }
        guard let question = url.firstIndex(of: "?"), let separator else { return nil }
        let query = String(url[url.index(after: question)...])
        var parts: [String] = [], from = query.startIndex
        for found in separator.matches(in: query, range: NSRange(query.startIndex..., in: query)) {
            guard let range = Range(found.range, in: query) else { continue }
            parts += [String(query[from..<range.lowerBound]), String(query[range])]
            from = range.upperBound
        }
        parts.append(String(query[from...]))
        guard isSigned(parts.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)) else { return nil }
        return (String(url[...question]), parts, tail)
    }

    // theirs: packages/adapter-utils/src/sigv4-presigned-url.ts#containsSigV4PresignedUrl at dadbc495
    static func holds(_ text: String) -> Bool {
        guard text.range(of: "X-Amz-Signature=", options: .caseInsensitive) != nil, let address else { return false }
        return address.matches(in: text, range: NSRange(text.startIndex..., in: text)).contains { match in
            Range(match.range, in: text).flatMap { split(String(text[$0])) } != nil
        }
    }

    // theirs: packages/adapter-utils/src/sigv4-presigned-url.ts#protectSigV4PresignedUrlParameters at dadbc495
    static func protect(_ text: String, holdsSecret: (String) -> Bool) -> (text: String, restore: (String) -> String) {
        guard text.range(of: "X-Amz-Signature=", options: .caseInsensitive) != nil, !text.contains(start), !text.contains(end), let address else {
            return (text, { $0 })
        }
        var kept: [String] = []
        var out = "", from = text.startIndex
        for match in address.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text), let link = split(String(text[range])) else { continue }
            out += text[from..<range.lowerBound] + link.head
            for (i, part) in link.parts.enumerated() {
                if i % 2 == 0, isKept(part, holdsSecret: holdsSecret) {
                    out += start + String(kept.count) + end
                    kept.append(part)
                } else {
                    out += part
                }
            }
            out += link.tail
            from = range.upperBound
        }
        out += text[from...]
        guard !kept.isEmpty else { return (out, { $0 }) }
        return (out, { redacted in
            var restored = redacted
            for (i, part) in kept.enumerated() { restored = restored.replacingOccurrences(of: start + String(i) + end, with: part) }
            return restored
        })
    }
}
