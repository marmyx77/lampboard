// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/gemini-local/src/server/execute.ts at dadbc495 (`buildArgs`,
// `buildGeminiHeadlessEnv`, `resolveGeminiBillingType`, `toResult`) and
// src/index.ts (the models). MIT, Copyright (c) 2025 Paperclip AI. Changed: the
// executor's contract; Paperclip's own prompt sections are LampBoard's run bundle.
// See Ported/PAPERCLIP.md.
// T-L10.
import Foundation

/// `gemini`'s words for a run, and what a finished run is read into. Pure.
public enum GeminiInvocation {

    /// Its own choice of model: no `--model` is given for it.
    public static let auto = "auto"
    public static let known = [auto, "gemini-3.1-pro-preview", "gemini-3.1-pro-preview-customtools", "gemini-3.8-flash", "gemini-3.7-flash",
                               "gemini-3.6-flash", "gemini-3.5-flash", "gemini-3.5-flash-lite", "gemini-3.1-flash-lite", "gemini-3-flash-preview",
                               "gemini-2.5-pro", "gemini-2.5-flash", "gemini-2.5-flash-lite"]
    /// What a spec may ask of it: never `yolo`, which only the role's grant gives (`granted`).
    public static let approvals = ["default", "auto_edit"]

    static let settings = [
        AgentSetting("sandbox", .bool, "Gemini's own sandbox"),
        AgentSetting("approvalMode", .string, "What it does without asking", values: approvals),
    ]

    static func problem(_ spec: TaskSpec) -> String? {
        if let session = spec.session, !SessionId.isWord(session) && !SessionId.isUUID(session) { return "a Gemini session is its id" }
        return nil
    }

    // theirs: packages/adapters/gemini-local/src/server/execute.ts#execute (buildArgs) at dadbc495
    /// The run's words: the prompt is the last of them, never standard input. Changed: theirs always
    /// passes `yolo`; here edits are accepted and nothing else is done without asking, as a run with
    /// no grant is everywhere, until the person's grant says more (`granted`).
    public static func arguments(_ spec: TaskSpec, prompt: String, resume: String?) -> [String] {
        var out = ["--output-format", "stream-json"]
        if let resume { out += ["--resume", resume] }
        let model = (spec.model ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !model.isEmpty, model != auto { out += ["--model", model] }
        out += ["--approval-mode", spec.text("approvalMode") ?? "auto_edit"]
        out.append(spec.flag("sandbox") == true ? "--sandbox" : "--sandbox=none")
        return out + ["--prompt", prompt]
    }

    /// Whether a command line is a Gemini run's.
    public static func isRun(tool: String, arguments: [String]) -> Bool {
        (tool as NSString).lastPathComponent == "gemini" || (arguments.starts(with: ["--output-format", "stream-json"]) && arguments.contains("--prompt"))
    }

    /// A run's words with what the person granted its role (`lampd grant`): `yolo` only with
    /// skip, edits accepted with edits, Gemini's own asking otherwise. A confined run is confined
    /// by lampd's bubblewrap, as every agent's (`GrantedProcess`), never by Gemini's own sandbox,
    /// which needs docker or podman. What the spec said of either is replaced.
    public static func granted(_ arguments: [String], _ grant: RunGrant) -> [String] {
        guard let prompt = arguments.lastIndex(of: "--prompt") else { return arguments }
        var head: [String] = [], i = 0
        let before = Array(arguments[..<prompt])
        while i < before.count {
            switch before[i] {
            case "--approval-mode" where i + 1 < before.count: i += 2
            case "--sandbox", "--sandbox=none", "--yolo", "-y": i += 1
            default:
                head.append(before[i])
                i += 1
            }
        }
        let approval: String
        switch grant.permissions {
        case .skip: approval = "yolo"
        case .edits: approval = "auto_edit"
        case .plan, .auto, .list: approval = "default"
        }
        return head + ["--approval-mode", approval, arguments.contains("--sandbox") ? "--sandbox" : "--sandbox=none"] + Array(arguments[prompt...])
    }

    // theirs: packages/adapters/gemini-local/src/server/execute.ts#buildGeminiHeadlessEnv at dadbc495
    /// What it needs to run with nobody at a terminal: no browser for a sign-in, colours it does not ask about.
    public static func headless(_ environment: [String: String]) -> [String: String?] {
        var over: [String: String?] = ["NO_BROWSER": "1", "NO_COLOR": String?.none]
        let term = (environment["TERM"] ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        if term.isEmpty || term == "dumb" || term == "vt100" { over["TERM"] = "xterm-256color" }
        if (environment["COLORTERM"] ?? "").trimmingCharacters(in: .whitespaces).isEmpty { over["COLORTERM"] = "truecolor" }
        return over
    }

    // theirs: packages/adapters/gemini-local/src/server/execute.ts#resolveGeminiBillingType at dadbc495
    public static func billing(_ environment: [String: String]) -> RunBilling {
        let key = ["GEMINI_API_KEY", "GOOGLE_API_KEY"].contains { environment[$0]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false }
        return RunBilling(provider: "google", biller: "google", kind: key ? .api : .subscription)
    }
}

/// A finished `gemini` run read into the contract. Pure.
public enum GeminiTaskRun {

    // theirs: packages/adapters/gemini-local/src/server/execute.ts#execute (toResult) at dadbc495
    public static func result(spec: TaskSpec, stream: GeminiStreamReader, stdout: String, stderr: String, exitCode: Int32, signal: Int32? = nil,
                              startedAt: Date, endedAt: Date, interruption: ClaudeTaskRun.Interruption? = nil, account: String = "default",
                              known: [String] = []) -> TaskResult {
        let verdict = AgentVerdict(spec: spec, startedAt: startedAt, endedAt: endedAt, account: account, known: known, signal: signal)
        var evidence = RunEvidence(usageComplete: stream.lines == 0 ? nil : stream.result != nil)
        let model = (spec.model ?? "").trimmingCharacters(in: .whitespaces)
        evidence.model = model.isEmpty ? GeminiInvocation.auto : model
        // A run that failed never goes on from a session it did not name (theirs: the stale one is not kept on a retry).
        func end(_ outcome: TaskOutcome, _ failure: TaskFailure? = nil) -> TaskResult {
            var result = verdict.result(outcome, text: stream.summary, session: stream.session, tokens: stream.tokens, failure: failure, evidence: evidence)
            result.costUsd = stream.costUsd
            return result
        }
        if let (outcome, failure) = AgentVerdict.stopped(interruption, spec: spec, tokens: stream.tokens) {
            var failure = failure
            if case .inactive(let seconds) = interruption { failure.detail = RunInactivity.message("gemini", elapsed: TimeInterval(seconds)) }
            if GeminiFailure.signInWanted(stream.result, stdout: stdout, stderr: stderr) { failure.code = .loginRequired; failure.category = RunErrorClass.loginRequired.category }
            return end(outcome, failure)
        }
        guard exitCode != 0 || signal != nil else {
            if let budget = spec.tokenBudget, stream.tokens.total > budget { return end(.fail, ClaudeTaskRun.overBudget(spec, stream.tokens)) }
            return stream.summary.isEmpty ? end(.fail, TaskFailure(code: .emptyResult, detail: "empty result")) : end(.pass)
        }
        let line = stderr.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
        let said = [stream.errorMessage?.trimmingCharacters(in: .whitespacesAndNewlines), stream.result.flatMap(GeminiFailure.describe), line]
            .compactMap { $0 }.first { !$0.isEmpty } ?? "Gemini exited with code \(exitCode)"
        let code: RunErrorClass
        if GeminiFailure.signInWanted(stream.result, stdout: stdout, stderr: stderr, exitCode: exitCode) { code = .loginRequired }
        else if GeminiFailure.turnLimit(stream.result, exitCode: exitCode) { code = .maxTurns }
        else if GeminiFailure.networkDown(stdout, stderr) { code = .connection }
        else if GeminiFailure.quotaSpent(stream.result, stdout: stdout, stderr: stderr) { code = .quota }
        else if spec.session != nil, GeminiFailure.sessionGone(stdout, stderr) { code = .unknownSession }
        else { code = signal != nil ? .killed : .unclassified }
        return end(.fail, TaskFailure(code: code, detail: String(verdict.clean(said).prefix(300)),
                                      cause: RunFailureCause.of(signal: signal, exitCode: exitCode)))
    }
}
