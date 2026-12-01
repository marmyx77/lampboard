// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495:
// packages/paperclip-runner/src/drivers/acpx/generated-profiles.ts
// (`ANTIGRAVITY_DISTRIBUTION_PINS`, `ANTIGRAVITY_RUNTIME_VERSION`),
// native-distribution-integrity.ts (`parseNativeAcpxDistributionEntries`: a closed,
// sorted inventory whose digest is the pin) and live/runnerd-codex-transport.ts (the
// native hello: one turn that must end with an answer). MIT, Copyright (c) 2025
// Paperclip AI. Changed: the server is verified where lampd's installer puts it,
// never copied to a sealed store; nothing the agent printed reaches a check. See
// Ported/PAPERCLIP.md.
// T-L10, the Antigravity hello.
import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// Antigravity's own ACP server, pinned as Paperclip pins it: the inventory of its files,
/// whose digest is the pin, and the executable in it.
public enum AntigravityClosure {
    public static let version = "1.5.2"
    public static let executable = "agy_acp_server.par"
    /// Where lampd's installer puts it, beside the ACP bridge: `<folder>/<platform>/`.
    public static let folder = ".local/lib/lampd/antigravity"
    public static let manifest = "closure.json"

    // theirs: packages/paperclip-runner/src/drivers/acpx/generated-profiles.ts#ANTIGRAVITY_DISTRIBUTION_PINS at dadbc495
    public static let pins: [String: (sha256: String, arguments: [String])] = [
        "darwin-arm64": ("ab9df40a64806a8e1812234ce5331e04d1c6b5f8c7e5bdbb456cd645e58c5aad", []),
        "linux-x64": ("be35d65a32667550b5474588d705e6987a813e2fa619cf5db7d82d141c3c05fb", ["--uid="]),
        "linux-arm64": ("46c36293779283c1f933eb438a143d116421a331f614601c754f1b94d9dc171a", ["--uid="]),
    ]

    /// This machine's, as Paperclip names it: `linux-x64`, `darwin-arm64`.
    public static var platform: String {
        #if os(macOS)
        let os = "darwin"
        #else
        let os = "linux"
        #endif
        #if arch(arm64)
        return os + "-arm64"
        #else
        return os + "-x64"
        #endif
    }

    public struct Entry: Equatable, Sendable {
        public var path: String, sha256: String, size: Int, executable: Bool
    }

    public struct Refusal: Error, Equatable, CustomStringConvertible {
        public var description: String
        public init(_ why: String) { description = why }
    }

    static func safe(_ path: String) -> Bool {
        !path.isEmpty && path.utf8.count <= 4096 && !path.hasPrefix("/") && !path.contains("\\")
            && !path.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F }
            && path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    static func hex64(_ text: String) -> Bool { text.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil }

    /// The inventory as JavaScript's `JSON.stringify` writes it, the bytes the pin is the digest of.
    static func canonical(_ entries: [Entry]) -> String {
        func quoted(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
        return "[" + entries.map { #"{"path":\#(quoted($0.path)),"sha256":"\#($0.sha256)","size":\#($0.size),"executable":\#($0.executable)}"# }
            .joined(separator: ",") + "]"
    }

    // theirs: packages/paperclip-runner/src/drivers/acpx/native-distribution-integrity.ts#parseNativeAcpxDistributionEntries at dadbc495
    /// The inventory, only when its digest is the pin and the executable is in it.
    public static func entries(_ data: Data, pin: String) throws -> [Entry] {
        guard hex64(pin) else { throw Refusal("its pin is not a digest") }
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let raw = root["entries"] as? [Any],
              (1...30_000).contains(raw.count) else { throw Refusal("its inventory is not one") }
        var previous = "", out: [Entry] = []
        for item in raw {
            guard let e = item as? [String: Any], Set(e.keys).isSubset(of: ["path", "sha256", "size", "executable"]),
                  let path = e["path"] as? String, safe(path), path > previous, path != "manifest.json", !path.hasPrefix(".paperclip-"),
                  let sha = e["sha256"] as? String, hex64(sha), let size = (e["size"] as? NSNumber)?.intValue, size >= 0,
                  let executable = e["executable"] as? Bool else { throw Refusal("its inventory's paths must be safe, unique and sorted, each with its digest and size") }
            previous = path
            out.append(Entry(path: path, sha256: sha, size: size, executable: executable))
        }
        guard CatalogInventory.sha256(Data(canonical(out).utf8)) == pin else { throw Refusal("its inventory is not the pinned \(version)'s") }
        guard out.contains(where: { $0.path == executable && $0.executable && $0.size > 0 }) else { throw Refusal("\(executable) is not in its inventory") }
        return out
    }
}

/// What the hello's one turn came to: the agent's words, how its turn ended, or why it did not.
public struct AcpHelloAnswer: Codable, Equatable, Sendable {
    public var text = ""
    /// `end_turn`, `cancelled`, `refusal`…; nil when the turn did not end.
    public var stop: String?
    /// The error the protocol answered with, its code and words.
    public var code: Int?
    public var error: String?
    public var model: String?
    public var timedOut = false
    /// Where it was when it stopped: `start`, `initialize`, `session`, `prompt`.
    public var step = "start"
    public init() {}
}

/// Antigravity's environment test, its pure part (T-L10).
public enum AntigravityEnvironmentTest {
    /// Theirs: «Respond only with hello. Do not use tools or inspect files.»
    public static let prompt = "Respond only with hello. Do not use tools or inspect files."

    public static func authCheck(role: [String: String], host: [String: String]) -> EnvironmentCheck {
        if !ProbeEnvironment.blank(role["GEMINI_API_KEY"]) || (role["GEMINI_API_KEY"] == nil && !ProbeEnvironment.blank(host["GEMINI_API_KEY"])) {
            return EnvironmentCheck("antigravity_api_key_present", .info, "A Gemini API key is set for Antigravity.")
        }
        return EnvironmentCheck("antigravity_api_key_missing", .info, "No GEMINI_API_KEY: Antigravity may still use the Google account it is signed in with.",
                                hint: "If the hello fails with a sign-in error, sign in with `agy` on this machine or give the role a GEMINI_API_KEY.")
    }

    static let signIn = RunFailure.rx(#"auth(?:entication)?\s+required|not\s+(?:signed|logged)\s+in|sign\s*in|login\s+required|unauthori[sz]ed|credentials?\s+(?:missing|invalid)"#)

    // theirs: packages/paperclip-runner/src/live/runnerd-codex-transport.ts#probeNativeProviderHello at dadbc495
    public static func outcome(_ answer: AcpHelloAnswer) -> (check: EnvironmentCheck, log: ProbeDiagnostic?) {
        if answer.timedOut {
            return (EnvironmentCheck("antigravity_hello_probe_timed_out", .warn, "Antigravity hello probe timed out.",
                                     hint: "Retry the probe. If this persists, start `agy` in a terminal of LampBoard to see what it waits for."),
                    ProbeDiagnostic("Antigravity hello probe did not finish", .timeout))
        }
        if let error = answer.error {
            if answer.code == -32000 || RunFailure.matches(signIn, error) {
                return (EnvironmentCheck("antigravity_hello_probe_auth_required", .warn, "Antigravity is installed, but it is not signed in.",
                                         hint: "Sign in with `agy` on this machine, or give the role a GEMINI_API_KEY, then retry the probe."),
                        ProbeDiagnostic("Antigravity hello probe failed", .authRequired))
            }
            return (EnvironmentCheck("antigravity_hello_probe_failed", .error, "Antigravity hello probe failed at its \(answer.step).",
                                     hint: "Start `agy` in a terminal of LampBoard in this directory to see why."),
                    ProbeDiagnostic("Antigravity hello probe failed", .nonzeroExit))
        }
        guard answer.stop == "end_turn", Probe.saysHello(answer.text) else {
            return (EnvironmentCheck("antigravity_hello_probe_unexpected_output", .warn, "Antigravity's turn ended without the hello it was asked for.",
                                     hint: "Start `agy` in a terminal of LampBoard and ask it to say hello."),
                    ProbeDiagnostic("Antigravity hello probe returned unexpected output", answer.text.isEmpty ? .emptyOutput : .unexpectedOutput))
        }
        return (EnvironmentCheck("antigravity_hello_probe_passed", .info, "Antigravity hello probe succeeded."), nil)
    }
}
