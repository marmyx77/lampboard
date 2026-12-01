// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/hermes/src/server/execute.ts at dadbc495 (`execute`: the
// arguments of `hermes chat`, the overlay in HERMES_EPHEMERAL_SYSTEM_PROMPT with
// the operator's first, `resolveHermesCommand`). MIT, Copyright (c) 2025 Paperclip
// AI. Changed: `--yolo` only under the person's skip grant (`lampd grant`), never
// from a spec, as every agent's approvals follow the grant; no `-m auto`; no extra words of a spec's own (D263);
// the guidance is LampBoard's manual, not Paperclip's API. See Ported/PAPERCLIP.md.
// E-H1, E-H2.
import Foundation

/// The command line and the environment of a `hermes chat` run. Pure.
public enum NousInvocation {

    /// The longest prompt given as one word: Linux refuses a word past 128 KiB.
    public static let promptLimit = 120_000

    static let settings = [
        AgentSetting("program", .string, "Its program, when it is not the hermes on the PATH"),
        AgentSetting("provider", .string, "Its provider", values: NousProvider.valid),
        AgentSetting("toolsets", .list, "Its toolsets, all when none is named"),
        AgentSetting("worktree", .bool, "A worktree of its own"),
        AgentSetting("checkpoints", .bool, "Checkpoints of the files"),
        AgentSetting("quiet", .bool, "Only the answer and the session"),
        AgentSetting("verbose", .bool, "Its own log too"),
        AgentSetting("persistSession", .bool, "Its session kept from run to run"),
        AgentSetting("gateway", .string, "The address of its API server: runs go there, not to its program"),
        AgentSetting("gatewayKeyFile", .string, "The file that holds its API server's key"),
        AgentSetting("sessionKey", .string, "Which conversation of its API server a run goes on", values: NousGateway.strategies),
    ]

    static func problem(_ spec: TaskSpec) -> String? {
        if let session = spec.session, !NextSession.Form.dated.accepts(session) { return "a \(NousNames.label) session is its dated id" }
        if let program = spec.text("program"), !program.hasPrefix("/") { return "settings.program is an absolute path" }
        if let toolset = spec.list("toolsets").first(where: { $0.range(of: "^[a-z][a-z0-9_-]{0,39}$", options: .regularExpression) == nil }) {
            return "settings.toolsets: «\(toolset)» is no toolset's name"
        }
        if let gateway = spec.text("gateway") {
            if case .failure(let refusal) = AgentAddress.endpoint(gateway) { return "settings.gateway: \(refusal.rawValue)" }
            guard spec.text("gatewayKeyFile")?.hasPrefix("/") == true else { return "settings.gateway needs gatewayKeyFile, an absolute path" }
        } else if spec.text("gatewayKeyFile") != nil || spec.text("sessionKey") != nil {
            return "settings.gatewayKeyFile and sessionKey are its API server's: give settings.gateway"
        }
        return nil
    }

    /// The model it is told; none when it is its own choice.
    public static func model(_ spec: TaskSpec) -> String? {
        let model = (spec.model ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return model.isEmpty || model == "auto" ? nil : model
    }

    // theirs: packages/adapters/hermes/src/server/execute.ts#execute at dadbc495
    /// `hermes chat -q <prompt> …`: the prompt is the second word; the session last but for
    /// nothing, so a failed resume is never told to begin again.
    public static func arguments(_ spec: TaskSpec, prompt: String, provider: String, resume: String?) -> [String] {
        var out = ["chat", "-q", prompt]
        if spec.flag("quiet") == true { out.append("-Q") }
        if let model = model(spec) { out += ["-m", model] }
        // `auto` is its own choice: it is not said.
        if provider != "auto" { out += ["--provider", provider] }
        let toolsets = spec.list("toolsets")
        if !toolsets.isEmpty { out += ["-t", toolsets.joined(separator: ",")] }
        if let turns = spec.maxTurns, turns > 0 { out += ["--max-turns", String(turns)] }
        if spec.flag("worktree") == true { out.append("-w") }
        if spec.flag("checkpoints") == true { out.append("--checkpoints") }
        if spec.flag("verbose") == true { out.append("-v") }
        // Its sessions are kept apart from the person's own.
        out += ["--source", "tool"]
        if let resume, spec.flag("persistSession") != false { out += ["--resume", resume] }
        return out
    }

    /// A run's words with what the person granted its role (`lampd grant`): `--yolo` with skip
    /// and with nothing else. Theirs always passes it; here a run nobody granted skip asks, and
    /// with nobody at its terminal what it would ask about is refused. What the words said of it is
    /// replaced; the prompt and the session stay where they are.
    public static func granted(_ arguments: [String], _ grant: RunGrant) -> [String] {
        var out = arguments.enumerated().filter { $0.offset == 2 || $0.element != "--yolo" }.map(\.element)
        guard grant.permissions == .skip else { return out }
        let at = out.firstIndex(of: "--resume") ?? out.count
        out.insert("--yolo", at: at)
        return out
    }

    /// What its system words begin with, after the role's own: how it reaches LampBoard.
    public static let guidance = """
    LampBoard's commands:
    - You reach LampBoard with `lampd`, from the terminal: `lampd item …` and `lampd work …` read and change the work, as your manual says.
    - Your manual is in the folder `$LAMPBOARD_SKILL`: read its SKILL.md before you use a command you do not know.
    - Your run is said by `$LAMPBOARD_RUN_TOKEN` and `$LAMPBOARD_RUN_ID`, which `lampd` reads by itself: never copy them into what you write.
    - For words of many lines, give them through a file or a heredoc, never by escaping them by hand.
    """

    // theirs: packages/adapters/hermes/src/server/execute.ts#execute (HERMES_EPHEMERAL_SYSTEM_PROMPT) at dadbc495
    /// The overlay: the operator's own first, then the role's words, then the guidance and
    /// the manual's contract. Made at every call, resumed or not: it is never kept by it.
    public static func overlay(operator own: String?, system: String?, contract: String) -> String {
        [own, system, guidance, contract].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// Why the prompt cannot be given as one word, or nil.
    public static func tooLong(_ prompt: String) -> String? {
        prompt.utf8.count > promptLimit ? "the prompt is \(prompt.utf8.count) bytes: \(NousNames.label) takes it as one word, \(promptLimit) at most" : nil
    }
}
