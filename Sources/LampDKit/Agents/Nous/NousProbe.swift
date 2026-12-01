// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/hermes/src/server/test.ts at dadbc495 (`testEnvironment`: its
// program, the role's own if it names one, its version, its model, its keys in the
// role's variables, in its .env or in its config, its provider, and a hello through
// the role's environment). MIT, Copyright (c) 2025 Paperclip AI. Changed: asked as
// every agent's hello is, with its spend kept. See Ported/PAPERCLIP.md.
// E-H8.
import Foundation
import LampBoardCore

extension RoleProbe {

    // theirs: packages/adapters/hermes/src/server/command-resolution.test.ts#resolveHermesCommand at dadbc495
    /// Its program: the role's own, when its settings name one, else the hermes on the PATH.
    func nousProgram(_ config: ProbeConfig) -> (path: String?, named: String) {
        if case .string(let own)? = config.settings?["program"] {
            return (own.hasPrefix("/") && TaskRunner.isProgram(own) ? own : nil, own)
        }
        return (ProbeEnvironment.executable(NousNames.program, trusted: trusted, isExecutable: FileManager.default.isExecutableFile), NousNames.program)
    }

    // theirs: packages/adapters/hermes/src/server/test.ts#testEnvironment at dadbc495
    func nous(_ config: ProbeConfig, _ before: [EnvironmentCheck], hello: Bool) -> EnvironmentTest {
        var checks = before
        let code = NousNames.word
        let program = nousProgram(config)
        guard let path = program.path else {
            checks.append(EnvironmentCheck("\(code)_cli_not_found", .error, "\(NousNames.label) program \"\(program.named)\" not found", detail: program.named,
                                           hint: "Install \(NousNames.label) (pip install hermes-agent), or name its program in the role's settings."))
            return finish(config, checks, ran: false)
        }
        checks.append(EnvironmentCheck("\(code)_command_resolvable", .info, "Command is executable: \(path)"))
        guard !checks.contains(where: { $0.level == .error }) else { return finish(config, checks, ran: false) }
        let tool = Tool(path: path, environment: ProbeEnvironment.child(role: config.environment, trusted: trusted))
        checks.append(NousEnvironmentTest.versionCheck(run(tool, ["--version"], config, deadline: Self.versionDeadline)))
        checks.append(NousEnvironmentTest.modelCheck(config.model))
        let detected = NousProvider.detect(tool.environment)
        let given = Set(tool.environment.filter { !$0.value.isEmpty }.keys)
        let file = NousProvider.home(tool.environment).flatMap { FileManager.default.contents(atPath: $0 + "/.env") }
            .map { NousEnvironmentTest.envNames(String(decoding: $0, as: UTF8.self)) } ?? []
        checks.append(NousEnvironmentTest.keyCheck(model: config.model, given: given, file: file, detected: detected))
        var explicit: String?
        if case .string(let said)? = config.settings?["provider"] { explicit = said }
        if let check = NousEnvironmentTest.providerCheck(model: config.model, explicit: explicit, detected: detected) { checks.append(check) }
        guard hello else { return finish(config, checks, ran: false) }
        let provider = NousProvider.resolve(explicit: explicit, detected: explicit == nil ? detected : nil, model: config.model.trimmed.isEmpty ? "auto" : config.model)
        return sayHello(config, checks, run(tool, NousEnvironmentTest.arguments(model: config.model, provider: provider.provider), config, deadline: Self.helloDeadline)) {
            NousEnvironmentTest.outcome($0)
        }
    }
}
