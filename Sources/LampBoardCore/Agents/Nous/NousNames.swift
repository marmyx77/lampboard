// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/hermes/src/shared/constants.ts and src/index.ts at dadbc495
// (its type, label, program, providers, model hints; its session management).
// MIT, Copyright (c) 2025 Paperclip AI. Changed: the names the rest of LampBoard
// says it by live here alone. See Ported/PAPERCLIP.md.
import Foundation

/// Hermes Agent, Nous Research's agent (github.com/NousResearch/hermes-agent). Its
/// name is said in its own files and its help page: every other file says `.nous`
/// and reads the words from here.
public enum NousNames {
    /// Its word in a role's file, a task's adapter, a grant and its test's codes.
    public static let word = "hermes"
    public static let label = "Hermes Agent"
    // theirs: packages/adapters/hermes/src/shared/constants.ts#HERMES_CLI at dadbc495
    public static let program = "hermes"
    /// Its own folder: where its config.yaml, .env, sessions and skills are.
    public static let home = "HERMES_HOME"
    /// The system words it applies at each call, compaction included, and never stores.
    public static let overlay = "HERMES_EPHEMERAL_SYSTEM_PROMPT"
    /// Its folder when `HERMES_HOME` says none.
    public static let folder = ".hermes"
}

extension TaskAdapter {
    /// Hermes Agent (E-H1…E-H8).
    public static let nous = TaskAdapter(rawValue: NousNames.word)
}

extension AgentRegistry {
    // theirs: packages/adapters/hermes/src/index.ts#createServerAdapter at dadbc495
    /// Its prompt is one word of its command line; its system words its overlay; its
    /// sessions dated ids it compacts by itself.
    static let nous = AgentDescriptor(.nous, NousNames.label, program: NousNames.program,
        capabilities: [.resume, .model, .maxTurns, .tokenBudget, .systemPrompt, .configDir], settings: NousInvocation.settings,
        session: .dated, sessionManagement: .init(resumes: true, compacts: true), manual: .prompt, test: .hello)
}
