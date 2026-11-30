import Foundation
import LampBoardCore
import TestKit

/// Credentials out of what a run leaves (E20): Paperclip's cases,
/// packages/adapter-utils/src/command-redaction.test.ts at dadbc495, and those of
/// server/src/__tests__/redaction.test.ts about text. Every secret is made up.
enum SecretRedactionSuite {

    static let mark = SecretRedaction.redacted
    static func url64(_ text: String) -> String {
        Data(text.utf8).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    static let jwt = "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c"
    static func c(_ text: String) -> String { SecretRedaction.command(text) }
    static func d(_ text: String) -> String { SecretRedaction.diagnostic(text) }
    static func json(_ value: Any) -> String {
        String(decoding: (try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .sortedKeys, .withoutEscapingSlashes])) ?? Data(), as: UTF8.self)
    }

    static let signature = String(repeating: "0123456789abcdef", count: 4)
    static let parts = ["X-Amz-Algorithm=AWS4-HMAC-SHA256", "X-Amz-Content-Sha256=UNSIGNED-PAYLOAD",
                        "X-Amz-Credential=ASIAEXAMPLEKEYID0001%2F20261118%2Fus-east-1%2Fs3%2Faws4_request", "X-Amz-Date=20261118T063600Z",
                        "X-Amz-Expires=900", "X-Amz-Security-Token=IQoJb3JpZ2luEXAMPLESESSION%2Ftoken%2Bvalue%3D", "X-Amz-Signature=\(signature)",
                        "X-Amz-SignedHeaders=host", "x-id=PutObject"]
    static let link = "https://uploads-example.s3.us-east-1.amazonaws.com/receipts/r-1.pdf?" + parts.joined(separator: "&")

    static let suite = TestSuite("Secrets taken out", [

        TestCase("E-E20: explicit forms and tokens (command-redaction.test.ts:4-41)") { t in
            // theirs: packages/adapter-utils/src/command-redaction.test.ts › explicit diagnostic credential forms › masks suffixed CLI options and encoded JSON headers with whitespace
            // theirs: packages/adapter-utils/src/command-redaction.test.ts › looksLikeCredentialJwt › recognizes encoded headers even with short payloads and signatures
            // theirs: packages/adapter-utils/src/command-redaction.test.ts › looksLikeCredentialJwt › recognizes direct-encryption JWTs with an empty encrypted-key segment
            // theirs: packages/adapter-utils/src/command-redaction.test.ts › looksLikeCredentialJwt › rejects empty segments outside the JWE encrypted key: %s
            // theirs: packages/adapter-utils/src/command-redaction.test.ts › looksLikeCredentialJwt › rejects public dotted identifiers: %s
            let padded = url64(#" {"alg":"HS256","typ":"JWT"}"#) + ".abcdefghijk.abcdefghijkl"
            t.expect(!c("tool --api-key-prod sensitivevalue --token-policy readable").contains("sensitivevalue"), ":4")
            t.expect(c("tool --api-key-prod sensitivevalue --token-policy readable").contains("readable"), ":4")
            t.expect(!c("provider \(padded)").contains(padded), ":4")
            t.expectEqual(c("plan.security.credentials.md"), "plan.security.credentials.md", ":4")
            t.expect(SecretRedaction.looksLikeJWT(url64(#"{"alg":"HS256"}"#) + ".e30.c2ln"), ":22")
            t.expect(SecretRedaction.looksLikeJWT(url64(#"{"alg":"dir","enc":"A256GCM"}"#) + "..abcdefghijk.abcdefghijkl.abcdefghijk"), ":27")
            for bad in ["eyJ..signature", "eyJ.key..ciphertext.tag", "eyJ.key.iv..tag", "eyJ.key.iv.ciphertext."] { t.expect(!SecretRedaction.looksLikeJWT(bad), ":32 — \(bad)") }
            for name in ["api.openai.com", "agents.staging.example.com", "deployment.credentials.example.md", "example.native-model-envelope.v3"] {
                t.expect(!SecretRedaction.looksLikeJWT(name), ":41 — \(name)")
            }
        },

        TestCase("E-E20: JSON, escaped JSON, the shell, and what is no secret (command-redaction.test.ts:52-142)") { t in
            // theirs: packages/adapter-utils/src/command-redaction.test.ts › redactDiagnosticText › preserves credential metadata and dotted identifiers
            // theirs: packages/adapter-utils/src/command-redaction.test.ts › redactDiagnosticText › redacts a JSON secret field value
            // theirs: packages/adapter-utils/src/command-redaction.test.ts › redactDiagnosticText › redacts an api_key JSON field with whitespace around the colon
            // theirs: packages/adapter-utils/src/command-redaction.test.ts › redactDiagnosticText › redacts an escaped-JSON secret field value
            // theirs: packages/adapter-utils/src/command-redaction.test.ts › redactDiagnosticText › still redacts a shell KEY=value secret
            // theirs: packages/adapter-utils/src/command-redaction.test.ts › redactDiagnosticText › redacts an escaped quoted assignment across a literal newline
            // theirs: packages/adapter-utils/src/command-redaction.test.ts › redactDiagnosticText › keeps non-secret text and non-secret JSON fields intact
            // theirs: packages/adapter-utils/src/command-redaction.test.ts › redactDiagnosticText › redacts the secret but keeps a non-secret marker in the same string
            // theirs: packages/adapter-utils/src/command-redaction.test.ts › redactDiagnosticText › redacts a JSON secret value that contains an escaped quote
            // theirs: packages/adapter-utils/src/command-redaction.test.ts › redactDiagnosticText › redacts a JSON secret value that contains an escaped backslash
            // theirs: packages/adapter-utils/src/command-redaction.test.ts › redactDiagnosticText › redacts an escaped-JSON secret value that contains an escaped quote
            // theirs: packages/adapter-utils/src/command-redaction.test.ts › redactDiagnosticText › redacts an escaped-JSON secret value that contains an escaped backslash
            for text in [#""tokenBudget":4000 --token-budget 4000 SECRET_STORAGE=vault"#, #"{"credentialHandling":"harness","authorizationRequired":true}"#,
                         "executor.customTools.integrations.list deployment.credentials.example.md api.openai.com",
                         "Use a private key and secret manager with credential handling.", "Use bearer tokens and bearer authentication."] {
                t.expectEqual(d(text), text, ":52")
            }
            let field = d(#"{"token":"opaque-value","status":"error"}"#)
            t.expectEqual(field, #"{"token":"\#(mark)","status":"error"}"#, ":62")
            t.expectEqual(d(#"{ "api_key" : "sk-secret-123" }"#), #"{ "api_key" : "\#(mark)" }"#, ":71")
            t.expectEqual(d(#"{\"token\":\"opaque-value\"}"#), #"{\"token\":\"\#(mark)\"}"#, ":78")
            t.expectEqual(d("ANTHROPIC_API_KEY=super-secret-value claude --print"), "ANTHROPIC_API_KEY=\(mark) claude --print", ":88")
            let across = #"authorization=\"Bearer first-line"# + "\n" + #"second-line\" status=401"#
            t.expectEqual(d(across), #"authorization=\"\#(mark)\" status=401"#, ":95")
            t.expectEqual(d(d(across)), d(across), ":95 — and again")
            t.expectEqual(d(#"{"status":"ok","message":"probe finished"}"#), #"{"status":"ok","message":"probe finished"}"#, ":104")
            let mixed = d(#"DIAGMARKER1234 said {"authorization":"Bearer opaque"}"#)
            t.expect(mixed.contains("DIAGMARKER1234") && !mixed.contains("opaque"), ":109 — \(mixed)")
            t.expectEqual(d(#"{"token":"pre\"MARKERQUOTE_A"}"#), #"{"token":"\#(mark)"}"#, ":116")
            t.expectEqual(d(#"{"secret":"pre\\MARKERBACKSLASH_A"}"#), #"{"secret":"\#(mark)"}"#, ":125")
            let twice = d(json(#"{"token":"pre\"MARKERQUOTE_B"}"#))
            t.expect(!twice.contains("MARKERQUOTE_B") && twice.contains(mark), ":132 — \(twice)")
            let back = d(json(#"{"password":"pre\\MARKERBACKSLASH_B"}"#))
            t.expect(!back.contains("MARKERBACKSLASH_B") && back.contains(mark), ":142 — \(back)")
        },

        TestCase("E-E20: dash-separated runs, and a long one in linear time (command-redaction.test.ts:162, :181)") { t in
            // theirs: packages/adapter-utils/src/command-redaction.test.ts › redactCommandText on long runs › keeps redacting options, assignments, and tokens inside dash-separated runs
            // theirs: packages/adapter-utils/src/command-redaction.test.ts › redactCommandText on long runs › scans long letter/digit and dash-separated runs in linear time
            for (input, expected) in [("x--token flag-secret", "x--token \(mark)"), ("--x--token flag-secret", "--x--token \(mark)"),
                                      ("a-b--api-key=assigned-secret --password 'quoted-secret'", "a-b--api-key=\(mark) --password '\(mark)'"),
                                      ("prefix-MY_API_KEY=env-secret", "prefix-MY_API_KEY=\(mark)"), ("--\(jwt)", "--\(mark)"),
                                      ("session=\(jwt)", "session=\(mark)"), ("my-token is here", "my-token is here")] {
                t.expectEqual(c(input), expected, ":162")
            }
            let bytes = Data((0..<90_000).map { UInt8(truncatingIfNeeded: $0 &* 7919) })
            let base64 = bytes.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
            for run in [String(repeating: "a", count: 120_000), String(repeating: "a-", count: 60_000), String(repeating: "a--", count: 40_000), base64] {
                let began = Date()
                t.expectEqual(c("\(run) --token run-secret"), "\(run) --token \(mark)", ":181")
                t.expectEqual(c("\(run)--token run-secret"), "\(run)--token \(mark)", ":181")
                t.expect(Date().timeIntervalSince(began) < 5, ":181 — \(Date().timeIntervalSince(began)) s")
            }
        },

        TestCase("E-E20: what an environment holds that a run must not say (command-redaction.test.ts:192-249, :357)") { t in
            // theirs: packages/adapter-utils/src/command-redaction.test.ts › diagnostic environment secret selection › does not infer secrets from ordinary configuration values
            // theirs: packages/adapter-utils/src/command-redaction.test.ts › SigV4 presigned URLs › still collects a SigV4 presigned URL as private in diagnostic environment secrets
            // theirs: packages/adapter-utils/src/command-redaction.test.ts › diagnostic environment secret selection › keeps short credentials private under %s
            // theirs: packages/adapter-utils/src/command-redaction.test.ts › diagnostic environment secret selection › recognizes credential content and declared bindings under arbitrary names
            // theirs: packages/adapter-utils/src/command-redaction.test.ts › diagnostic environment secret selection › does not treat short or bare-number host process values under unknown names as credentials
            // theirs: packages/adapter-utils/src/command-redaction.test.ts › diagnostic environment secret selection › extracts encoded URL passwords and deduplicates selected values
            t.expectEqual(SecretRedaction.secrets(of: ["FEATURE_FLAG": "1", "WORKER_COUNT": "2", "MODE": "safe", "REGION": "us-east-1", "NODE_ENV": "production",
                                                       "HOME": "/home/dev", "PORT": "3100", "MAX_TOKENS": "4096", "PUBLIC_KEY_PATH": "/workspace/key.pem",
                                                       "KEYBOARD_LAYOUT": "us", "SORT_KEY": "created_at", "CACHE_KEY": "cache-v1", "ROUTING_KEY": "jobs",
                                                       "PARTITION_KEY": "tenant_id", "IDEMPOTENCY_KEY": "operation-123", "PUBLIC_KEY": "public-material"]), [], ":192")
            t.expectEqual(SecretRedaction.secrets(of: ["MAX_TOKENS": "a-token-after-all", "OPENAI_MAX_TOKENS": "8192", "TOKENS": "4096"]), ["a-token-after-all", "4096"], "a count is a number, and only under a count's name")
            for key in ["API_KEY", "KEY", "ACCESS_TOKEN", "AWS_SECRET_ACCESS_KEY", "AWS_ACCESS_KEY_ID", "CLIENT_SECRET", "PASSWORD", "AUTHORIZATION", "PRIVATE_KEY",
                        "API_KEY_PRODUCTION", "AWS_BEARER_TOKEN_BEDROCK"] {
                t.expectEqual(SecretRedaction.secrets(of: [key: "opaque"]), ["opaque"], ":202 — \(key)")
            }
            let short = url64(#"{"alg":"HS256"}"#) + ".e30.c2ln", pem = "-----BEGIN PRIVATE KEY-----\nprivate-canary\n-----END PRIVATE KEY-----", key = "sk-fixturecredential12345"
            t.expectEqual(Set(SecretRedaction.secrets(of: ["A": short, "B": pem, "C": key, "FEATURE_FLAG": "false"])), [short, pem, key], ":209")
            // :220-:240 — every opaque value under a name nobody knows is private there. Here those are
            // folders and settings of the person's own machine: a report without them says nothing.
            t.expectEqual(SecretRedaction.secrets(of: ["CHILD_EDITOR": "vi", "XDG_RUNTIME_DIR": "/run/user/1000", "WORK": "/home/dev/work"]), [])
            let database = "postgres://user:private%20password@db.test/database"
            t.expectEqual(Set(SecretRedaction.secrets(of: ["DATABASE_URL": database, "PASSWORD": "private password"])), [database, "private%20password", "private password"], ":249")
            t.expectEqual(SecretRedaction.secrets(of: ["PUBLIC_KEY": link]), [link], ":357")
        },

        TestCase("E-E20: a link signed for one operation stays usable, and hides nothing else (command-redaction.test.ts:271-322)") { t in
            // theirs: packages/adapter-utils/src/command-redaction.test.ts › SigV4 presigned URLs › keeps an upload link from a JSON tool result, shell command, or markdown link usable
            // theirs: packages/adapter-utils/src/command-redaction.test.ts › SigV4 presigned URLs › keeps a link whose query separators are JSON-escaped or double-escaped
            // theirs: packages/adapter-utils/src/command-redaction.test.ts › SigV4 presigned URLs › still redacts other secret parameters inside a presigned URL
            // theirs: packages/adapter-utils/src/command-redaction.test.ts › SigV4 presigned URLs › still hides a presigned URL assigned to a secret name
            // theirs: packages/adapter-utils/src/command-redaction.test.ts › SigV4 presigned URLs › still redacts the credential parameters when the URL is not a complete SigV4 query or collides with placeholders
            // theirs: packages/adapter-utils/src/command-redaction.test.ts › SigV4 presigned URLs › still redacts standalone, percent-encoded, or malformed secrets smuggled inside SigV4 parameters
            let result = json(["receiptId": "r-1", "uploadUrl": link])
            t.expectEqual(c(result), result, ":271")
            t.expectEqual(d(result), result, ":271")
            t.expectEqual(c("curl -X PUT --upload-file r.pdf '\(link)'"), "curl -X PUT --upload-file r.pdf '\(link)'", ":271")
            t.expectEqual(c("[upload receipt](\(link))"), "[upload receipt](\(link))", ":271")
            for separator in [#"&"#, #"\\u0026"#] {
                let escaped = link.replacingOccurrences(of: "&", with: separator)
                t.expectEqual(c(#"{"uploadUrl":"\#(escaped)"}"#), #"{"uploadUrl":"\#(escaped)"}"#, ":281")
            }
            let extra = c(link.replacingOccurrences(of: "&X-Amz-Signature", with: "&api_token=extra-secret&X-Amz-Signature"))
            t.expect(!extra.contains("extra-secret") && extra.contains("X-Amz-Credential=ASIAEXAMPLEKEYID0001"), ":288 — \(extra)")
            for input in ["UPLOAD_TOKEN=\(link)", "tool --token \(link)"] {
                t.expect(!c(input).contains("X-Amz-Security-Token=IQoJ") && !c(input).contains(signature), ":295")
            }
            t.expectEqual(d(json(["token": link])), #"{"token":"\#(mark)"}"#, ":295")
            for (old, new) in [("&X-Amz-Signature=\(signature)", ""), ("&X-Amz-Date=20261118T063600Z", ""), ("&X-Amz-SignedHeaders=host", "")] {
                t.expect(!c(link.replacingOccurrences(of: old, with: new)).contains("X-Amz-Security-Token=IQoJ"), ":306 — \(old)")
            }
            let bad = link.replacingOccurrences(of: "ASIAEXAMPLEKEYID0001%2F20261118%2Fus-east-1%2Fs3%2Faws4_request", with: "not-a-sigv4-scope")
            t.expect(!c(bad).contains("not-a-sigv4-scope"), ":306")
            t.expect(!c("\(link) \u{E000}0\u{E001}").contains("X-Amz-Security-Token=IQoJ"), ":306")
            let smuggled = ["sk-" + "smuggledsecret123456", "%73k-smuggledsecret123456", "sk%2Dsmuggledsecret123456", "%2573k-smuggledsecret123456",
                            "ghp_" + "smuggledtoken123456789012345", "ghp%5Fsmuggledtoken123456789012345", "github_" + "pat_smuggledtoken123456789012345",
                            "sk_" + "live_smuggledstripekey12345678", "sk%5Flive%5Fsmuggledstripekey12345678", jwt, jwt.replacingOccurrences(of: ".", with: "%2E"),
                            "Authorization%3A%20Bearer%20secretvalue", "%E0%A4%A"]
            for value in smuggled {
                t.expect(!c(link.replacingOccurrences(of: "IQoJb3JpZ2luEXAMPLESESSION%2Ftoken%2Bvalue%3D", with: value)).contains(value), ":322 — \(value)")
            }
            for value in ["%73k-smuggledsecret123456", "ghp%5Fsmuggledtoken123456789012345", "%E0%A4%A"] {
                t.expect(!c(link.replacingOccurrences(of: "ASIAEXAMPLEKEYID0001", with: value)).contains(value), ":322 — \(value)")
            }
        },

        TestCase("E-E20: unstructured text, whole files and the person's own keys (redaction.test.ts:270, :544, :570, :928-1015)") { t in
            // theirs: server/src/__tests__/redaction.test.ts › redaction › redacts jwt-looking values even when key name is not sensitive
            // theirs: server/src/__tests__/redaction.test.ts › redaction › redacts common secret shapes from unstructured text
            // theirs: server/src/__tests__/redaction.test.ts › redaction › redacts authorization variants and standalone bearer credentials from diagnostic text
            // theirs: server/src/__tests__/redaction.test.ts › redaction of long letter/digit runs › redacts secret field names that carry a prefix in plain and escaped JSON
            let github = "ghp_" + "1234567890abcdefghijklmnopqrstuvwxyz"
            let text = ["Authorization: Bearer live-bearer-token-value", #"payload {"apiKey":"json-secret-value"}"#, #"example {"EXAMPLE_API_KEY":"example-json-secret"}"#,
                        #"escaped {\"apiKey\":\"escaped-json-secret\"}"#, "export EXAMPLE_API_KEY='example-shell-secret'", "GITHUB_TOKEN=\(github)", "session=\(jwt)",
                        "Authorization: Basic dXNlcjpwYXNz", "log: github_" + "pat_11ABCDEFG0123456789abcdef"].joined(separator: "\n")
            let out = d(text)
            for secret in ["live-bearer-token-value", "json-secret-value", "example-json-secret", "escaped-json-secret", "example-shell-secret", github, jwt, "dXNlcjpwYXNz", "11ABCDEFG"] {
                t.expect(!out.contains(secret), ":544, :570, :1015 — \(secret)")
            }
            t.expectEqual(d(out), out, "and again")
            let env = "# the shop\nSTRIPE_SECRET_KEY=sk_" + "live_abcdefghijklmnop1234\nDB_PASSWORD=hunter2\nPORT=3000\nSESSION_COOKIE=\"abc def\"\n"
            let cleaned = d(env)
            t.expect(!cleaned.contains("hunter2") && !cleaned.contains("abcdefghijklmnop1234") && !cleaned.contains("abc def") && cleaned.contains("PORT=3000"), cleaned)
            t.expect(!d("-----BEGIN RSA PRIVATE KEY-----\nMIIEcanary\n-----END RSA PRIVATE KEY-----\nrest").contains("canary"), "a key, whole")
            t.expect(d("-----BEGIN RSA PRIVATE KEY-----\nMIIEcanary\n-----END RSA PRIVATE KEY-----\nrest").hasSuffix("rest"), "and what follows stays")
            t.expect(!d("-----BEGIN PRIVATE KEY-----\nMIIEcanary").contains("canary"), "cut before its end")
            // The values the run was given: in any form, the longer first, before anything is cut.
            let values = ["opaque-value", "opaque-value-and-more", "a \"quoted\" one", "p@ss word"]
            let said = SecretRedaction.text(#"x opaque-value-and-more y opaque-value z {"k":"a \"quoted\" one"} https://h.example/?q=p%40ss%20word"#, known: values)
            t.expectEqual(said, #"x \#(mark) y \#(mark) z {"k":"\#(mark)"} https://h.example/?q=\#(mark)"#)
            t.expectEqual(SecretRedaction.text("the 1 and the ab stay", known: ["1", "ab"]), "the 1 and the ab stay", "a value too short to find")
        },

        TestCase("E-E20, E-E19: a token stuck to a letter of any alphabet, or after the escape of a line in JSON, is a token") { t in
            let a = String(repeating: "a1B2", count: 8)
            let tokens = ["ghp_" + a, "github_pat_" + a, "sk-" + a, "sk-ant-api03-" + a, "sk_live_" + a, "xoxb-" + a, "AKIA" + "ABCDEFGH23456789", "AIza" + a, "glpat-" + a, "hf_" + a, "npm_" + a, "dop_v1_" + String(repeating: "0a1b", count: 10),
                          "SG." + a + "." + a, "eyJhbGciOiJIUzI1NiJ9." + a + "." + a]
            for token in tokens {
                for before in ["", " ", "è", "ñ", "字", "я", "«", "\n", "x\\n", "line\\n", "\\t", "\\r\\n", "(", "=", "\""] {
                    let out = SecretRedaction.text(before + token + " after", known: [])
                    t.expect(!out.contains(String(token.suffix(20))), "\(before.debugDescription)\(token.prefix(8)): \(out)")
                    t.expect(out.hasPrefix(before) && out.hasSuffix(" after"), "and nothing else of it: \(out)")
                }
                let inside = "{\"type\":\"tool_result\",\"content\":\"one\\n\(token)\\ntwo\"}"
                t.expect(!SecretRedaction.text(inside, known: []).contains(String(token.suffix(20))), "in a tool's output: \(token.prefix(8))")
                t.expect(SecretRedaction.text(inside, known: []).contains("two"), "what follows it stays")
                let word = "my" + token
                if !token.hasPrefix("SG") && !token.hasPrefix("eyJ") { t.expectEqual(SecretRedaction.text(word, known: []), word, "inside a word of ours it is none") }
            }
            for (text, secret) in [("AWS_SECRET_ACCESS_KEY=wJalrXUtnFEMIK7MDENGbPxRfi", "wJalrXUtnFEMIK7MDENGbPxRfi"), ("postgres://app:hunter2pass@db.example.com/x", "hunter2pass"), ("x-api-key: abcdef123456", "abcdef123456"),
                                   ("Cookie: session=abcdef123456; other=1", "abcdef123456"), ("curl -s -u app:hunter2pass https://example.com", "hunter2pass"), ("curl --user 'app:hunter2pass' x", "hunter2pass"), ("one\\nAuthorization: Basic YWxhZGRpbjpvcGVu", "YWxhZGRpbjpvcGVu"),
                                   ("password: hunter2!", "hunter2!"), ("set-cookie: a=bcdefgh123; Path=/", "bcdefgh123")] {
                let out = SecretRedaction.text(text, known: [])
                t.expect(!out.contains(secret) && out.contains(SecretRedaction.redacted), "\(text) -> \(out)")
            }
            for plain in ["password: required", "The cookie: a biscuit", "https://example.com:8080/a@b", "git@github.com:acme/shop.git", "mailto:a@b.example", "curl -s https://example.com", "x-api-key: none", "npm_config_x", "a/b/c_v1_x", "The token: 12 were used"] {
                t.expectEqual(SecretRedaction.text(plain, known: []), plain)
            }
            let value = "pàss/wörd-42é"
            for form in [#"pàss\/wörd-42é"#, #"p\u00e0ss/w\u00f6rd-42\u00e9"#, #"p\u00E0ss/w\u00F6rd-42\u00E9"#, #"p\u00e0ss\/w\u00f6rd-42\u00e9"#] {
                t.expectEqual(SecretRedaction.text("is \(form).", known: [value]), "is \(SecretRedaction.redacted).", form)
            }
        },

        TestCase("E-E13: what is kept of a command line holds no secret, in any argument of it") { t in
            let secret = "sk-ant-api03-" + String(repeating: "a1B2", count: 6)
            let kept = RunInvocation.kept(["-p", "--allowedTools", "Bash(curl -H 'Authorization: Bearer \(secret)' x:*)", "--model", "m", "--mcp-config", "{\"env\":{\"API_KEY\":\"abcdef123456\"}}", "--append-system-prompt", "Use \(secret)."])
            t.expect(!kept.joined().contains(secret) && !kept.joined().contains("abcdef123456"), kept.joined(separator: "|"))
            t.expectEqual(kept.prefix(2), ["-p", "--allowedTools"])
            t.expectEqual(kept.count, 9)
        },

        TestCase("E-E20: a longer value the run was given goes before a shorter one inside it, whichever is said first") { t in
            // theirs: server/src/__tests__/run-secret-redaction.test.ts › registered run secret redaction › replaces longer registered values before overlapping shorter values
            t.expectEqual(SecretRedaction.text("token-extended token", known: ["token-extended", "token"]), "\(SecretRedaction.redacted) \(SecretRedaction.redacted)")
            for known in [["short-secret", "short-secret-long"], ["short-secret-long", "short-secret"]] {
                t.expectEqual(SecretRedaction.text("a short-secret-long b short-secret c", known: known), "a \(SecretRedaction.redacted) b \(SecretRedaction.redacted) c")
            }
        },

        TestCase("E-E20: white space is Unicode's, as JavaScript's \\s is; a name's escaped quote before its colon is the name's") { t in
            let m = SecretRedaction.redacted
            for space in ["\u{A0}", "\u{2007}", "\u{202F}", "\u{3000}", "\u{2028}", "\u{FEFF}", "\u{1680}", "\u{205F}", " ", "\t"] {
                for (name, value) in [("Password", "correct horse battery"), ("SECRET", String(repeating: "ab12", count: 16)), ("private_key", "wJalrXUtnFEMI/K7MDENG"), ("CREDENTIALS", "ghp_" + String(repeating: "a1B2", count: 6))] {
                    for text in ["\(name)\(space)=\(space)\(value.replacingOccurrences(of: " ", with: space))", "\(name)=\(space)\(value.split(separator: " ").first!)", "--\(name.lowercased())\(space)\(value.split(separator: " ").first!)"] {
                        let out = SecretRedaction.text(text, known: [])
                        t.expect(!out.contains(String(value.split(separator: " ").first!.suffix(6))), "\(text.debugDescription) -> \(out.debugDescription)")
                    }
                }
                t.expect(!SecretRedaction.text("x-api-key\(space)=\(space)hunter2hunter2", known: []).contains("hunter2hunter2"), "x-api-key with \(space.debugDescription)")
            }
            // Theirs and ours: a word after a no-break space is a word of its own.
            t.expectEqual(SecretRedaction.text("token\u{A0}count is 3", known: []), "token\u{A0}count is 3")
            // Theirs, under Node: a bare value ends at a no-break space, and what follows is kept.
            t.expectEqual(SecretRedaction.text("SECRET=abc123def\u{A0}visible words", known: []), "SECRET=\(m)\u{A0}visible words")
            t.expectEqual(SecretRedaction.text("--api-key abc123def\u{3000}visible", known: []), "--api-key \(m)\u{3000}visible")
            for (text, kept) in [(#"{\"api_key\" : \"opaque-value-1\"}"#, "opaque"), (#"\"auth_token\":\"opaque-value-2\""#, "opaque"), (#"x_api_key\":\"opaque-value-3\""#, "opaque"),
                                 (#"{\"MAX_TOKENS\":\"xoxb-a1B2a1B2a1B2a1B2\"}"#, "xoxb")] {
                let out = SecretRedaction.text(text, known: [])
                t.expect(!out.contains(kept) && out.contains(m), "\(text) -> \(out)")
            }
            t.expectEqual(SecretRedaction.text(#"{\"MAX_TOKENS\":\"4096\"}"#, known: []), #"{\"MAX_TOKENS\":\"4096\"}"#, "a count stays one")
            // Theirs (redactSensitiveText, run under Node at dadbc495) keeps this one: a count's name, and an
            // upper-case Slack shape no rule of theirs reads. Ours keeps it too.
            t.expectEqual(SecretRedaction.text(#"MAX_TOKENS\":\"XOXB-a1B2a1B2a1B2\""#, known: []), #"MAX_TOKENS\":\"XOXB-a1B2a1B2a1B2\""#)
            t.expectEqual(SecretRedaction.text(#"api_token\":\"XOXB-a1B2a1B2a1B2\""#, known: []), #"api_token\":\"\#(m)\""#, "theirs: api_token\\\":\\\"***\\\"")
        },

        TestCase("E-E20: authorization and bearer, at each of their edges") { t in
            let m = SecretRedaction.redacted
            func out(_ text: String) -> String { SecretRedaction.text(text, known: []) }
            t.expect(!out("Authorization:\u{A0}Bearer\u{A0}opaque-a1").contains("opaque"), "theirs keeps it (its inline spaces are space and tab); ours takes it out")
            t.expectEqual(out("x-authorization-authorization: Basic opaque-b2"), "x-authorization-authorization: \(m)", "the last of the word in it")
            t.expectEqual(out("x-authorization- Basic opaque-c3"), "x-authorization- Basic opaque-c3", "a dash at its end is not the word's, as theirs")
            t.expectEqual(out("authorization-header: Basic opaque-c3"), "authorization-header: \(m)", "a word that holds it")
            t.expectEqual(out("before\\nBearer opaque-d4 after"), "before\\nBearer \(m) after", "after the escape of a line")
            t.expectEqual(out("xBearer opaque-e5"), "xBearer opaque-e5", "glued to a word, it is no scheme")
            t.expectEqual(out("Bearer tokens."), "Bearer tokens.")
            t.expectEqual(out("Bearer authentication-schemes-here"), "Bearer \(m)", "a longer word is no term of the trade")
        },

        TestCase("E-E20: past theirs, a value under a secret's name in the shapes both sides let through (verifier two)") { t in
            let m = SecretRedaction.redacted
            func out(_ text: String) -> String { SecretRedaction.text(text, known: [])}
            for (text, value) in [(#""apiKey" = "opaque-v1""#, "opaque-v1"), ("token :  opaque-v2x", "opaque-v2x"), ("api_key\t=\topaque-v3", "opaque-v3"),
                                  ("secret:\topaque-v4x", "opaque-v4x"), (#"{"password" => "opaque v5"}"#, "opaque v5"), (#":api_key => 'opaque-v6'"#, "opaque-v6"),
                                  ("refresh_token='opaque-v7 more", "opaque-v7"), (#"{\\\"api_key\\\":\\\"opaque-v8\\\"}"#, "opaque-v8"),
                                  (#"auth_token = \"opaque-v9\""#, "opaque-v9")] {
                let said = out(text)
                t.expect(!said.contains(value) && said.contains(m), "\(text) -> \(said)")
            }
            // What follows an unclosed quote's first word stays.
            t.expect(out("refresh_token='opaque-v7 more").hasSuffix(" more"))
            // Prose is not a secret: a colon and a word.
            for text in ["token: the next step", "Password: required", "secret: ask them", "token count: 3", "MAX_TOKENS: 4096", "the token: renewed daily"] {
                t.expectEqual(out(text), text)
            }
        },

        TestCase("E-E20: past theirs again: an escaped JSON name with `=`, a cookie by name, full-width `=` and `:` (verifier two, 6ab327d5)") { t in
            let m = SecretRedaction.redacted
            for (text, value) in [(#"\"api_key\"=\"opaque-w1\""#, "opaque-w1"), (#"{\"Cookie\"=\"sid=opaque-w2\"}"#, "opaque-w2"), (#""Cookie"="sid=opaque-w3""#, "opaque-w3"),
                                  ("api_key＝opaque-w4", "opaque-w4"), ("api_key：opaque-w5x", "opaque-w5x"), ("password ： opaque-w6x", "opaque-w6x"),
                                  (#"{\\\"client_secret\\\"=\\\"opaque-w7\\\"}"#, "opaque-w7")] {
                let out = SecretRedaction.text(text, known: [])
                t.expect(!out.contains(value) && out.contains(m), "\(text) -> \(out)")
            }
            t.expectEqual(SecretRedaction.text("token：next step", known: []), "token：next step", "a word after a full-width colon is prose")
        },
    ])
}
