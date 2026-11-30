// Ported from Paperclip (github.com/paperclipai/paperclip), server/src/redaction.ts
// at dadbc495, the authorization and bearer scanners of `redactSensitiveText`. MIT,
// Copyright (c) 2025 Paperclip AI. Changed: one pass over the units of the text in
// place of its regular expressions; after the escape of a line in JSON a word begins.
// See Ported/PAPERCLIP.md.
import Foundation

/// The credentials a text says are ones: after `Authorization`, under any name that
/// holds it, with a colon or without, quoted or not, and after `Bearer` alone. A
/// quote that closes wrong closes nothing: to the end of the text.
struct AuthorizationScan {
    private let u: [UInt16]
    private static let mark = Array(SecretRedaction.redacted.utf16)

    init(_ text: String) { u = Array(text.utf16) }

    /// Nil when there is nothing to take out.
    static func redact(_ text: String) -> String {
        // Cheap to ask: neither word is there.
        guard text.range(of: "authorization", options: .caseInsensitive) != nil || text.range(of: "bearer", options: .caseInsensitive) != nil else { return text }
        let first = AuthorizationScan(text).authorization() ?? text
        return AuthorizationScan(first).bearer() ?? first
    }

    private struct Cut { var start: Int; var end: Int; var replacement: [UInt16] }

    // MARK: units

    private func at(_ i: Int) -> UInt16? { i >= 0 && i < u.count ? u[i] : nil }
    private static let space: UInt16 = 0x20, tab: UInt16 = 0x09, cr: UInt16 = 0x0D, lf: UInt16 = 0x0A, slash: UInt16 = 0x5C, dquote: UInt16 = 0x22, squote: UInt16 = 0x27
    private static func isWord(_ c: UInt16) -> Bool { (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F }
    private static func isName(_ c: UInt16) -> Bool { isWord(c) || c == 0x2D }
    private static func lower(_ c: UInt16) -> UInt16 { c >= 0x41 && c <= 0x5A ? c + 0x20 : c }
    /// JavaScript's `\s`.
    private static func isSpace(_ c: UInt16) -> Bool {
        (c >= 0x09 && c <= 0x0D) || c == 0x20 || c == 0xA0 || c == 0x1680 || (c >= 0x2000 && c <= 0x200A) || c == 0x2028 || c == 0x2029 || c == 0x202F || c == 0x205F || c == 0x3000 || c == 0xFEFF
    }
    private static func isQuote(_ c: UInt16?) -> Bool { c == dquote || c == squote }

    private func matches(_ word: StaticString, _ start: Int) -> Bool {
        let n = word.utf8CodeUnitCount
        guard start >= 0, start + n <= u.count else { return false }
        for k in 0..<n where Self.lower(u[start + k]) != UInt16(word.utf8Start[k]) { return false }
        return true
    }

    /// `Bearer` or `Basic`, with the end of a word after it: how long it is.
    private func scheme(_ start: Int) -> Int? {
        for (word, n) in [("bearer" as StaticString, 6), ("basic", 5)] where matches(word, start) {
            if let next = at(start + n), Self.isWord(next) { continue }
            return n
        }
        return nil
    }

    // theirs: server/src/redaction.ts#inlineWhitespaceEnd at dadbc495
    private func inline(_ start: Int) -> Int {
        var i = start
        while let c = at(i), c == Self.space || c == Self.tab { i += 1 }
        return i
    }

    // MARK: quotes

    private enum Boundary { case hard, line, provisional, unsafe }

    // theirs: server/src/redaction.ts#quotedValueBoundary at dadbc495
    private func boundary(_ i: Int) -> Boundary {
        guard let c = at(i) else { return .hard }
        if [0x2C, 0x3B, 0x26, 0x29, 0x7D, 0x5D].contains(c) { return .hard }
        if c == Self.cr || c == Self.lf { return .line }
        return Self.isSpace(c) ? .provisional : .unsafe
    }

    // theirs: server/src/redaction.ts#startsIndependentCredentialLine at dadbc495
    private func startsCredentialLine(_ i: Int) -> Bool {
        guard let c = at(i), c == Self.cr || c == Self.lf else { return false }
        var start = i + 1
        if c == Self.cr, at(start) == Self.lf { start += 1 }
        var end = start
        while let d = at(end), d != Self.cr, d != Self.lf { end += 1 }
        // The words it begins with are few.
        let head = String(decoding: u[start..<min(end, start + 400)], as: UTF16.self)
        var said = head.lowercased().split { $0 == " " || $0 == "\t" }.map(String.init)
        // A space after the last word is a word that is empty.
        if let last = head.last, last == " " || last == "\t", !said.isEmpty { said.append("") }
        if said.first == "bearer" { return said.count >= 2 }
        return said.count >= 5 && Array(said.prefix(4)) == ["request", "failed", "with", "bearer"]
    }

    private struct Closing {
        var provisional: Int?
        var unsafe = false
    }

    /// - Returns: the end, when this closing settles it.
    private func close(_ end: Int, _ state: inout Closing) -> Int? {
        switch boundary(end) {
        case .hard: return end
        case .provisional:
            state.provisional = end
            state.unsafe = false
        case .line where startsCredentialLine(end): return end
        case .line:
            state.provisional = nil
            state.unsafe = true
        case .unsafe: state.unsafe = true
        }
        return nil
    }

    // theirs: server/src/redaction.ts#rawQuotedValueEnd at dadbc495
    private func rawEnd(_ start: Int, _ quote: UInt16) -> Int {
        var state = Closing(), i = start + 1
        while i < u.count {
            if u[i] == Self.slash { i += 2; continue }
            if u[i] == quote, let end = close(i + 1, &state) { return end }
            i += 1
        }
        if let provisional = state.provisional, !state.unsafe { return provisional }
        return u.count
    }

    // theirs: server/src/redaction.ts#escapedQuotedValueEnd at dadbc495
    private func escapedEnd(_ start: Int, _ quote: UInt16) -> Int {
        var state = Closing(), i = start + 2
        while i < u.count {
            guard u[i] == Self.slash else { i += 1; continue }
            var after = i + 1
            while at(after) == Self.slash { after += 1 }
            guard at(after) == quote else { i = after; continue }
            // One slash closes it; three and more are a quote inside it.
            if after - i == 1, let end = close(after + 1, &state) { return end }
            i = after + 1
        }
        if let provisional = state.provisional, !state.unsafe { return provisional }
        return u.count
    }

    // theirs: server/src/redaction.ts#escapedQuoteAt at dadbc495
    private func escapedQuote(_ i: Int) -> UInt16? { at(i) == Self.slash && Self.isQuote(at(i + 1)) ? at(i + 1) : nil }

    // theirs: server/src/redaction.ts#credentialEndAfterQuotedDelimiter at dadbc495
    private func after(_ end: Int) -> Int {
        switch boundary(end) {
        case .hard, .provisional: return end
        default: return startsCredentialLine(end) ? end : u.count
        }
    }

    private func bareEnd(_ start: Int) -> Int {
        var i = start
        while let c = at(i), !Self.isSpace(c), ![0x2C, 0x3B, 0x7D, 0x5D].contains(c) { i += 1 }
        return i
    }

    // MARK: authorization

    // theirs: server/src/redaction.ts#authorizationCredentialRange at dadbc495
    private func cut(_ wordEnd: Int) -> Cut? {
        var start = wordEnd
        let width = Self.isQuote(at(start)) ? 1 : escapedQuote(start) != nil ? 2 : 0
        if width > 0 {
            let colon = inline(start + width)
            if at(colon) == 0x3A { start = colon }
        }
        start = inline(start)
        if at(start) == 0x3A || at(start) == 0x3D { start = inline(start + 1) }
        if let quote = at(start), Self.isQuote(quote) {
            let end = rawEnd(start, quote)
            guard begins(start + 1, before: end - 1) else { return nil }
            return Cut(start: start, end: after(end), replacement: [quote] + Self.mark + [quote])
        }
        if let quote = escapedQuote(start) {
            let end = escapedEnd(start, quote)
            guard begins(start + 2, before: end - 2) else { return nil }
            return Cut(start: start, end: after(end), replacement: [Self.slash, quote] + Self.mark + [Self.slash, quote])
        }
        guard let n = scheme(start) else { return nil }
        let credential = inline(start + n)
        guard credential > start + n, let c = at(credential), c != Self.cr, c != Self.lf else { return nil }
        let end: Int
        if Self.isQuote(c) { end = after(rawEnd(credential, c)) } else if let quote = escapedQuote(credential) { end = after(escapedEnd(credential, quote)) } else { end = bareEnd(credential) }
        return Cut(start: start, end: end, replacement: Self.mark)
    }

    /// What is inside a quote begins with a scheme.
    private func begins(_ from: Int, before: Int) -> Bool {
        var i = from
        while i < before, Self.isSpace(u[i]) { i += 1 }
        return i < before && scheme(i) != nil
    }

    // theirs: server/src/redaction.ts#redactAuthorizationCredentials at dadbc495
    private func authorization() -> String? {
        var cuts: [Cut] = [], i = 0
        while i < u.count {
            guard Self.isName(u[i]) else { i += 1; continue }
            var end = i
            while end < u.count, Self.isName(u[end]) { end += 1 }
            // The last of the word in it, and the word ends where letters do.
            var found: Int?, k = end - 13
            while k >= i { if matches("authorization", k) { found = k; break }; k -= 1 }
            guard let found else { i = end; continue }
            var wordEnd = end
            while wordEnd > found + 13, u[wordEnd - 1] == 0x2D { wordEnd -= 1 }
            guard let cut = cut(wordEnd) else { i = end; continue }
            cuts.append(cut)
            i = max(cut.end, end)
        }
        return made(cuts)
    }

    // MARK: bearer

    // theirs: server/src/redaction.ts#redactStandaloneBearerCredentials at dadbc495
    private func bearer() -> String? {
        var cuts: [Cut] = [], i = 0
        while i < u.count {
            guard matches("bearer", i), opens(i) else { i += 1; continue }
            let wordEnd = i + 6
            if let next = at(wordEnd), Self.isWord(next) { i += 1; continue }
            let start = inline(wordEnd)
            guard start > wordEnd, let c = at(start), c != Self.cr, c != Self.lf else { i = wordEnd; continue }
            let end: Int, replacement: [UInt16]
            if Self.isQuote(c) {
                end = after(rawEnd(start, c))
                replacement = [c] + Self.mark + [c]
            } else if let quote = escapedQuote(start) {
                end = after(escapedEnd(start, quote))
                replacement = [Self.slash, quote] + Self.mark + [Self.slash, quote]
            } else {
                end = bareEnd(start)
                replacement = Self.mark
            }
            if end - start <= 16, Self.isTerm(String(decoding: u[start..<end], as: UTF16.self)) { i = wordEnd; continue }
            cuts.append(Cut(start: start, end: end, replacement: replacement))
            i = max(end, wordEnd)
        }
        return made(cuts)
    }

    /// A word begins here: after no letter of ours, or after the escape of a line.
    private func opens(_ i: Int) -> Bool {
        guard let before = at(i - 1) else { return true }
        if !Self.isWord(before) { return true }
        return at(i - 2) == Self.slash && [0x6E, 0x72, 0x74, 0x62, 0x66].contains(before)
    }

    /// A word of the trade after «bearer», and no credential.
    private static func isTerm(_ text: String) -> Bool {
        var word = text.lowercased()
        if let last = word.last, ".,;:!?".contains(last) { word.removeLast() }
        return ["token", "tokens", "authentication", "authorization", "credential", "credentials", "scheme", "schemes", "flow", "flows"].contains(word)
    }

    private func made(_ cuts: [Cut]) -> String? {
        guard !cuts.isEmpty else { return nil }
        var out: [UInt16] = [], copied = 0
        for cut in cuts where cut.start >= copied {
            out += u[copied..<cut.start]
            out += cut.replacement
            copied = cut.end
        }
        out += u[copied...]
        return String(decoding: out, as: UTF16.self)
    }
}
