import Foundation
@testable import LampBoardCore
import TestKit

/// What Paperclip's own cases gave its redactors, call by call, and what those
/// answered, recorded by running its suite at dadbc495 (`redactSensitiveText` in
/// server/src/redaction.ts; `redactCommandText`, `redactDiagnosticText`,
/// `collectDiagnosticEnvironmentSecrets` and `looksLikeCredentialJwt` in
/// packages/adapter-utils/src/command-redaction.ts). Each input once, with how many
/// times it was asked. Invented values, all of them. No row is left out: where ours
/// answers another thing it is named below with why, and must go on doing so.
enum RedactionRecordedSuite {

    static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Ported/paperclip/cases/redaction.jsonl").path

    struct Row { var kind: String; var calls: Int; var input: Any; var theirs: Any; var declared: Any? }

    static func text(_ value: Any) -> String {
        if let text = value as? String { return text }
        let bytes = Data((0..<90_000).map { UInt8(truncatingIfNeeded: $0 &* 7919) }).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        return (((value as? [String: Any])?["runs"] as? [Any]) ?? []).map { part in
            if let text = part as? String { return text == "@bytes" ? bytes : text }
            guard let run = part as? [Any], run.count == 2, let unit = run[0] as? String, let n = run[1] as? Int else { return "" }
            return String(repeating: unit, count: n)
        }.joined()
    }

    static func rows() -> [Row] {
        ((try? String(contentsOfFile: file, encoding: .utf8)) ?? "").split(separator: "\n").compactMap { line in
            guard let a = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [Any], a.count >= 4, let kind = a[0] as? String, let calls = a[1] as? Int else { return nil }
            return Row(kind: kind, calls: calls, input: a[2], theirs: a[3], declared: a.count > 4 ? a[4] : nil)
        }
    }

    /// The scheme's word, kept or not before what was taken out, is no difference.
    static func bare(_ text: String) -> String {
        text.replacingOccurrences(of: SecretRedaction.redacted, with: "[MARK]")
            .replacingOccurrences(of: #"(?i)(authorization[^A-Za-z0-9_]{0,3})(?:Bearer|Basic) \[MARK\]"#, with: "$1[MARK]", options: .regularExpression)
    }

    static let suite = TestSuite("Redaction, as recorded", [

        TestCase("E-E20: 671 calls of redactSensitiveText, and every other of its redactors: the same answers") { t in
            // theirs: server/src/__tests__/redaction.test.ts › redaction › redacts authorization variants and standalone bearer credentials from diagnostic text
            // theirs: server/src/__tests__/redaction.test.ts › redaction of long letter/digit runs › redacts secret field names that carry a prefix in plain and escaped JSON
            // theirs: server/src/__tests__/redaction.test.ts › redaction of long letter/digit runs › keeps base64 of source text intact and fast while redacting a secret glued to its end
            let rows = rows(), began = Date()
            defer { t.expect(Date().timeIntervalSince(began) < 120, "in linear time: \(Date().timeIntervalSince(began)) s") }
            t.expectEqual(rows.count, 715, "each input once")
            t.expectEqual(rows.reduce(0) { $0 + $1.calls }, 2272)
            t.expectEqual(rows.filter { $0.kind == "s" }.reduce(0) { $0 + $1.calls }, 671)
            var wrong = 0, known = 0
            for row in rows {
                let ours: String, theirs: String, name: String
                switch row.kind {
                case "s", "d": (ours, theirs, name) = (bare(SecretRedaction.diagnostic(text(row.input))), text(row.theirs), text(row.input))
                case "c": (ours, theirs, name) = (bare(SecretRedaction.command(text(row.input))), text(row.theirs), text(row.input))
                case "j": (ours, theirs, name) = ("\(SecretRedaction.looksLikeJWT(text(row.input)))", (row.theirs as? Bool) == true ? "true" : "false", text(row.input))
                case "e":
                    let environment = (row.input as? [String: Any] ?? [:]).compactMapValues { $0 as? String }
                    ours = SecretRedaction.secrets(of: environment).sorted().joined(separator: "\n")
                    theirs = (row.theirs as? [String] ?? []).sorted().joined(separator: "\n")
                    name = environment.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: " ")
                default: t.fail("a row of no kind"); continue
                }
                if let why = difference(row, name) {
                    known += 1
                    t.expect(ours != theirs, "no longer another answer (\(why)): \(name.prefix(120))")
                    continue
                }
                if ours != theirs {
                    wrong += 1
                    t.fail("\(row.kind) \(name.prefix(160).debugDescription): ours \(ours.suffix(160).debugDescription), theirs \(theirs.suffix(160).debugDescription)")
                }
            }
            t.expectEqual(wrong, 0)
            t.expectEqual(known, 9, "named below, and no more")
        },
    ])

    /// Where ours answers another thing, and why.
    static func difference(_ row: Row, _ name: String) -> String? {
        // A private key is a secret wherever it is; theirs leaves it to another of its redactors.
        if row.kind == "c" || row.kind == "d", name == "-----BEGIN PRIVATE KEY-----\nprivate-canary\n-----END PRIVATE KEY-----" { return "a private key is taken out" }
        // The password of an address, whatever its address says (the run's log is kept).
        if row.kind == "c" || row.kind == "d", name == "postgres://user:private%20password@db.test/database" { return "an address's password is taken out" }
        // An opaque value under a name that says nothing: here those are folders and settings.
        if row.kind == "e", name.contains("CUSTOM_BINDING=") { return "an unknown name's value is not taken for a secret" }
        // Names declared secret beside the environment: nobody declares any here.
        if row.kind == "e", row.declared != nil { return "nothing is declared beside an environment" }
        return nil
    }
}
