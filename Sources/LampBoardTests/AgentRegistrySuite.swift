import Foundation
@testable import LampBoardCore
import TestKit

/// The agents the executor runs (E-P4). The cases are Paperclip's at dadbc495
/// (server/src/__tests__/adapter-registry.test.ts and server/src/adapters/registry.test.ts),
/// named in each. Theirs of plugins that replace one of its own adapters have no counterpart:
/// here a folder never takes one of `lampd`'s names.
enum AgentRegistrySuite {

    static func agent(_ type: String, folder: String? = "/agents/mine", capabilities: [AgentDescriptor.Capability] = [],
                      management: AgentDescriptor.SessionManagement? = nil) -> AgentDescriptor {
        AgentDescriptor(TaskAdapter(rawValue: type), type, capabilities: capabilities, sessionManagement: management, folder: folder, command: "/agents/mine/run")
    }

    static func spec(_ adapter: TaskAdapter = .codex) -> TaskSpec { TaskSpec(id: "t", adapter: adapter, folder: "/w", instructions: "x") }

    static func manifest(_ fields: String, folder: String = "/agents/mine") -> Result<AgentDescriptor, TaskSpecError> {
        AgentManifest.read(Data("{\(fields)}".utf8), folder: folder)
    }

    static let good = #""type":"mine","label":"Mine","contract":1,"command":"bin/run""#

    static let suite = TestSuite("The agents' registry", [
        // theirs: server/src/__tests__/adapter-registry.test.ts › server adapter registry › registers external adapters and exposes them through lookup helpers
        // theirs: server/src/__tests__/adapter-registry.test.ts › server adapter registry › removes external adapters when unregistered
        TestCase("adapter-registry.test.ts:80, :91 an agent added is found by its name; taken away, it is not") { t in
            var registry = AgentRegistry()
            t.expectNil(registry.find(TaskAdapter(rawValue: "mine")))
            t.expectNil(registry.add(agent("mine")))
            t.expectEqual(registry.find(TaskAdapter(rawValue: "mine"))?.label, "mine")
            t.expectEqual(registry.all.map(\.type.rawValue), ["claude", "command", "process", "http", "codex", "gemini", NousNames.word, "mine"])
            t.expect(registry.remove(TaskAdapter(rawValue: "mine")))
            t.expect(!registry.remove(TaskAdapter(rawValue: "mine")), "it was not there")
            guard case .failure(let error) = registry.require(TaskAdapter(rawValue: "mine")) else { return t.fail("found") }
            t.expectEqual(error.message, "no agent called «mine» here: there are claude, command, process, http, codex, gemini, \(NousNames.word)")
        },
        // theirs: server/src/__tests__/adapter-registry.test.ts › server adapter registry › ships … adapters as built-ins and still accepts external overrides
        TestCase("adapter-registry.test.ts:134 lampd's own are there, and no folder takes a name of theirs, or one already taken") { t in
            var registry = AgentRegistry()
            t.expectEqual(registry.add(agent("claude")), "claude is one of lampd's own agents")
            t.expectEqual(registry.add(agent("codex", folder: nil)), "codex is one of lampd's own agents")
            t.expect(!registry.remove(.claude), "one of its own is not taken away")
            t.expectNil(registry.add(agent("mine")))
            t.expectEqual(registry.add(agent("mine", folder: "/agents/other")), "mine is already there, from /agents/mine")
            for bad in ["", "Mine", "a/b", "../x", "1a", "-a", "a b", String(repeating: "a", count: 41), "mine\n"] {
                t.expectEqual(registry.add(agent(bad)), "«\(bad)» is no agent's name")
            }
            t.expectNil(registry.add(agent(String(repeating: "a", count: 40))))
        },
        // theirs: server/src/__tests__/adapter-registry.test.ts › server adapter registry › exposes capability flags from registered adapters
        // theirs: server/src/__tests__/adapter-registry.test.ts › server adapter registry › returns undefined for capability flags on adapters that do not set them
        // theirs: server/src/__tests__/adapter-registry.test.ts › server adapter registry › built-in claude_local adapter declares capability flags
        TestCase("adapter-registry.test.ts:216, :242, :252 what an agent takes is what it says; what it does not say it does not take") { t in
            for capability in AgentDescriptor.Capability.allCases {
                t.expect(agent("mine", capabilities: [capability]).has(capability), capability.rawValue)
                t.expect(!agent("mine").has(capability), capability.rawValue)
                t.expect(AgentRegistry.claude.has(capability), "Claude Code takes \(capability.rawValue)")
            }
            t.expectEqual(AgentRegistry.codex.capabilities, [.resume, .model, .effort, .tokenBudget, .systemPrompt, .configDir])
            t.expectEqual(AgentRegistry.process.capabilities + AgentRegistry.http.capabilities, [])
        },
        // theirs: server/src/adapters/registry.test.ts › built-in runtime connection tool delivery › requires every built-in adapter to declare its expected delivery strategy
        TestCase("registry.test.ts:93 every one of lampd's own says how the manual reaches it, how it is tested, what it streams") { t in
            let want: [(TaskAdapter, AgentDescriptor.Manual, AgentDescriptor.Test, Bool, AgentDescriptor.Session)] = [
                (.claude, .flag, .hello, true, .uuid), (.command, .folder, .lookup, false, .word), (.process, .folder, .lookup, false, .none),
                (.http, .prompt, .address, false, .none), (.codex, .prompt, .hello, true, .uuid), (.gemini, .prompt, .hello, true, .uuid), (.nous, .prompt, .hello, false, .dated),
            ]
            t.expectEqual(AgentRegistry.builtIn.map(\.type), want.map(\.0))
            for (type, manual, test, streams, session) in want {
                let found = AgentRegistry().find(type)
                t.expectEqual(found?.manual, manual, type.rawValue)
                t.expectEqual(found?.test, test, type.rawValue)
                t.expectEqual(found?.streams, streams, type.rawValue)
                t.expectEqual(found?.session, session, type.rawValue)
            }
        },
        // theirs: server/src/__tests__/adapter-registry.test.ts › resolveExternalAdapterRegistration › preserves module-provided sessionManagement
        // theirs: server/src/__tests__/adapter-registry.test.ts › resolveExternalAdapterRegistration › falls back to the hardcoded registry when the module omits sessionManagement
        // theirs: server/src/__tests__/adapter-registry.test.ts › resolveExternalAdapterRegistration › leaves sessionManagement undefined when neither module nor registry provides one
        TestCase("adapter-registry.test.ts:499, :527, :548 the session management it says is its own; lampd's own have theirs; one that says none has none") { t in
            let own = AgentDescriptor.SessionManagement(resumes: true, compacts: false, rotates: true)
            var registry = AgentRegistry()
            t.expectNil(registry.add(agent("says", management: own)))
            t.expectNil(registry.add(agent("silent")))
            t.expectEqual(registry.find(TaskAdapter(rawValue: "says"))?.sessionManagement, own)
            t.expectNil(registry.find(TaskAdapter(rawValue: "silent"))?.sessionManagement)
            t.expectEqual(registry.find(.claude)?.sessionManagement, .init(resumes: true, compacts: true, rotates: true))
            t.expectEqual(registry.find(.codex)?.sessionManagement?.rotates, false)
            t.expectNil(registry.find(.process)?.sessionManagement)
            guard case .success(let read) = manifest(good + #","session":"word","capabilities":["resume"],"sessionManagement":{"resumes":true,"rotates":false}"#) else { return t.fail("refused") }
            t.expectEqual(read.sessionManagement, .init(resumes: true))
        },
        TestCase("what an agent does not take is refused with its field's name, and left out only by who asks the same of any agent") { t in
            let asked: [(String, (inout TaskSpec) -> Void)] = [
                ("session", { $0.session = "11111111-1111-4111-8111-111111111111" }), ("model", { $0.model = "m" }), ("effort", { $0.effort = "high" }),
                ("maxTurns", { $0.maxTurns = 1 }), ("tokenBudget", { $0.tokenBudget = 1 }), ("appendSystemPrompt", { $0.appendSystemPrompt = "x" }),
                ("configDir", { $0.configDir = "/c" }),
            ]
            for (field, ask) in asked {
                var one = spec(.process)
                one.command = "/bin/x"
                ask(&one)
                t.expectEqual(one.problem, "A program takes no \(field)")
                t.expectNil(AgentRegistry.process.fitted(one).problem, field)
                var claude = spec(.claude)
                ask(&claude)
                t.expectNil(claude.problem, field)
                t.expectEqual(AgentRegistry.claude.fitted(claude), claude, "Claude Code is given all of it")
            }
            var effort = spec(.claude)
            effort.effort = "a lot"
            t.expectEqual(effort.problem, "effort is one of low, medium, high, xhigh, max")
            t.expectEqual(AgentRegistry.claude.fitted(effort).effort, "a lot", "a wrong one is refused, never dropped")
        },
        TestCase("its settings by its schema: an unknown one, one missing, one of another kind, a value not of its own") { t in
            let schema = [AgentSetting("url", .string, "u", required: true), AgentSetting("way", .string, "w", values: ["a", "b"]), AgentSetting("n", .number, "n"),
                          AgentSetting("on", .bool, "o"), AgentSetting("all", .list, "l"), AgentSetting("env", .map, "m"), AgentSetting("body", .object, "b")]
            func problem(_ given: [String: Engine.JSON]) -> String? { AgentSetting.problem(given, schema: schema, of: "Mine") }
            t.expectNil(problem(["url": .string("u")]))
            t.expectEqual(problem([:]), "Mine needs the setting url")
            t.expectEqual(problem(["url": .null]), "Mine needs the setting url")
            t.expectNil(problem(["url": .string("u"), "way": .null]))
            t.expectEqual(problem(["url": .string("u"), "zeta": .null, "other": .null]), "Mine has no setting other")
            t.expectEqual(problem(["url": .string("u"), "way": .string("c")]), "settings.way is one of a, b")
            for (name, kind, wrong, right) in [("url", "string", Engine.JSON.number(1), Engine.JSON.string("u")), ("n", "number", .string("1"), .number(1)), ("on", "bool", .number(1), .bool(true)),
                                               ("all", "list", .array([.number(1)]), .array([.string("a")])), ("env", "map", .object(["a": .number(1)]), .object(["a": .string("b")])),
                                               ("body", "object", .array([]), .object(["a": .number(1)]))] {
                t.expectEqual(problem(["url": .string("u")].merging([name: wrong]) { $1 }), "settings.\(name) is a \(kind)")
                t.expectNil(problem(["url": .string("u")].merging([name: right]) { $1 }), name)
            }
            var one = spec(.codex)
            one.settings = ["searc": .bool(true)]
            t.expectEqual(one.problem, "Codex has no setting searc")
            let read = TaskSpec(id: "t", adapter: .codex, folder: "/w", instructions: "x",
                                settings: ["s": .string("a"), "b": .bool(true), "n": .number(2), "l": .array([.string("x"), .number(1)]), "m": .object(["k": .string("v"), "j": .bool(true)])])
            t.expectEqual([read.text("s") ?? "", "\(read.flag("b") ?? false)", "\(read.number("n") ?? 0)", read.list("l").joined(), "\(read.map("m"))"], ["a", "true", "2.0", "x", "[\"k\": \"v\"]"])
            t.expect(read.text("b") == nil && read.flag("s") == nil && read.number("s") == nil && read.list("s").isEmpty && read.map("s").isEmpty)
        },
        TestCase("plugin-loader.ts: a folder's manifest: its name, its contract, its executable inside it; whatever is wrong is said") { t in
            guard case .success(let read) = manifest(good + #","capabilities":["resume","model"],"session":"uuid","models":["m1"],"efforts":["low"],"settings":[{"name":"a","kind":"bool"}]"#) else {
                return t.fail("refused")
            }
            t.expectEqual([read.type.rawValue, read.label, read.command ?? "", read.folder ?? ""], ["mine", "Mine", "/agents/mine/bin/run", "/agents/mine"])
            t.expectEqual(read.capabilities, [.resume, .model])
            t.expectEqual([read.session.rawValue, read.models.joined(), read.efforts.joined()], ["uuid", "m1", "low"])
            t.expectEqual(read.settings, [AgentSetting("a", .bool, "a")])
            t.expect(!read.isBuiltIn && !read.streams)
            t.expectEqual(read.test, .lookup)
            func why(_ fields: String, folder: String = "/agents/mine") -> String {
                if case .failure(let error) = manifest(fields, folder: folder) { return error.message }
                return "taken"
            }
            let file = "/agents/mine/agent.json: "
            t.expectEqual(why(#""type":"mine","label":"Mine","contract":2,"command":"run""#), file + "it speaks contract 2, this lampd 1")
            t.expectEqual(why(#""type":"Mine","label":"Mine","contract":1,"command":"run""#), file + "«Mine» is no agent's name")
            t.expectEqual(why(good, folder: "/agents/other"), "/agents/other/agent.json: its type is not its folder's name")
            t.expectEqual(why(#""type":"mine","label":" ","contract":1,"command":"run""#), file + "label is 1 to 40 characters on a line")
            t.expectEqual(why(#""type":"mine","label":"\#(String(repeating: "x", count: 41))","contract":1,"command":"run""#), file + "label is 1 to 40 characters on a line")
            t.expectEqual(why(#""type":"mine","label":"a\nb","contract":1,"command":"run""#), file + "label is 1 to 40 characters on a line")
            for label in ["Claude Code", "opencode (Claude Code)", "evil CLAUDE CODE", "Codex", "My Antigravity"] {
                t.expectEqual(why(#""type":"mine","label":"\#(label)","contract":1,"command":"run""#), file + "«\(label)» is another agent's name")
            }
            t.expectEqual(why(#""type":"opencode","label":"opencode","contract":1,"command":"run""#, folder: "/agents/opencode"), "taken", "its own name is its own")
            for path in ["/bin/sh", "../run", "a/../../run", "./run", "a//b", "", "a/"] {
                t.expectEqual(why(#""type":"mine","label":"Mine","contract":1,"command":"\#(path)""#), file + "command is a file inside its folder", path)
            }
            t.expectEqual(why(#""type":"mine","contract":1,"command":"run""#), file + "label is missing")
            t.expectEqual(why(good + #","settings":[{"name":"a","kind":"bool"},{"name":"a","kind":"list"}]"#), file + "a setting is there twice")
            t.expectEqual(why(good + #","capabilities":["resume"]"#), file + "resume and a session's shape go together")
            t.expectEqual(why(good + #","session":"word""#), file + "resume and a session's shape go together")
            t.expect(why(good + #","capabilities":["fly"]"#).hasPrefix(file), "a word nobody knows")
            t.expectEqual(why(good), "taken")
        },
        TestCase("a spec of an agent's: lampd's own rules, the folder's, and a name nobody has") { t in
            var registry = AgentRegistry()
            t.expectNil(registry.add(agent("mine", capabilities: [.model])))
            var one = spec(TaskAdapter(rawValue: "mine"))
            t.expectNil(one.problem, "whether there is one is the machine's to say")
            t.expectNil(registry.problem(one))
            one.model = "m"
            t.expectNil(registry.problem(one))
            one.maxTurns = 2
            t.expectEqual(registry.problem(one), "mine takes no maxTurns")
            t.expectEqual(AgentRegistry().problem(spec(TaskAdapter(rawValue: "mine"))), "no agent called «mine» here: there are claude, command, process, http, codex, gemini, \(NousNames.word)")
            t.expectEqual(spec(TaskAdapter(rawValue: "No Such")).problem, "adapter is an agent's name")
            one = spec(TaskAdapter(rawValue: "mine"))
            one.command = "/bin/sh"
            t.expectEqual(registry.problem(one), "command is for the command adapter only", "its executable is its folder's")
            t.expectEqual(spec(.process).problem, "the process adapter needs command, an absolute path")
        },
        TestCase("a session of another shape is never resumed (S4): a UUID's, a word's, none's") { t in
            let uuid = "11111111-1111-4111-8111-111111111111"
            t.expectEqual(AgentRegistry.codex.resumable(" \(uuid) "), uuid)
            for bad in ["thread-123", uuid + "0", "--last", ""] { t.expectNil(AgentRegistry.codex.resumable(bad), bad) }
            t.expectEqual(AgentRegistry.command.resumable("any-word_1"), "any-word_1")
            for bad in ["-x", "two words", "a\u{7}", String(repeating: "a", count: 513)] { t.expectNil(AgentRegistry.command.resumable(bad), bad) }
            t.expectEqual(AgentRegistry.command.resumable(String(repeating: "a", count: 512))?.count, 512)
            t.expectNil(AgentRegistry.process.resumable(uuid))
            var said = AgentRegistry.codex
            said.capabilities = []
            t.expectNil(said.resumable(uuid), "what does not resume has none")
        },
        TestCase("a role's agent by its file's word: the executor's, or none it runs") { t in
            let registry = AgentRegistry()
            t.expectEqual(registry.find(role: RoleSettings.Agent.claude)?.type, .claude)
            t.expectEqual(registry.find(role: RoleSettings.Agent.consult)?.type, .claude)
            t.expectEqual(registry.find(role: RoleSettings.Agent.codex)?.type, .codex)
            t.expectEqual(registry.find(role: RoleSettings.Agent.command)?.type, .command)
            t.expectNil(registry.find(role: RoleSettings.Agent.opencode))
            t.expectNil(registry.find(role: RoleSettings.Agent.antigravity))
            var more = registry
            t.expectNil(more.add(agent("opencode")))
            t.expectEqual(more.find(role: RoleSettings.Agent.opencode)?.type.rawValue, "opencode", "a folder's, by the same name")
        },
        TestCase("an adapter nobody knows is read and kept, and written as it was; a line of it is not lost") { t in
            let json = #"{"id":"t","adapter":"later","folder":"/w","instructions":"x"}"#
            let read = try! TaskContract.decoder.decode(TaskSpec.self, from: Data(json.utf8))
            t.expectEqual(read.adapter.rawValue, "later")
            let again = try! TaskContract.decoder.decode(TaskSpec.self, from: try! TaskContract.encoder.encode(read))
            t.expectEqual(again, read)
        },
    ])

    static let grants = TestSuite("What the person lets run", [
        TestCase("a grant is of all of it: another agent, executable, content, setting or account is another; Claude Code as it always was needs none") { t in
            let base = AgentGrant(adapter: .command, command: "/a", digest: "1", settings: ["x": .bool(true)], configDir: "/c")
            let others = [AgentGrant(adapter: .process, command: "/a", digest: "1", settings: ["x": .bool(true)], configDir: "/c"), AgentGrant(adapter: .command, command: "/b", digest: "1", settings: ["x": .bool(true)], configDir: "/c"),
                          AgentGrant(adapter: .command, command: "/a", digest: "2", settings: ["x": .bool(true)], configDir: "/c"), AgentGrant(adapter: .command, command: "/a", digest: "1", settings: ["x": .bool(false)], configDir: "/c"),
                          AgentGrant(adapter: .command, command: "/a", digest: "1", settings: [:], configDir: "/c"), AgentGrant(adapter: .command, command: "/a", digest: "1", settings: ["x": .bool(true)], configDir: "/d"),
                          AgentGrant(adapter: .command, command: "/a", digest: nil, settings: ["x": .bool(true)], configDir: "/c")]
            t.expectEqual(Set(([base] + others).map(\.fingerprint)).count, 8)
            let kept = (fingerprint: base.fingerprint, words: base.words)
            t.expectNil(base.refusal(kept: kept, who: "ceo"))
            for other in others { t.expectEqual(other.refusal(kept: kept, who: "ceo"), "ceo would be run by \(other.words); you let it be run by \(base.words)") }
            t.expectEqual(base.refusal(kept: nil, who: "ceo"), "ceo is not yours to be run by command, /a, as it is (1), settings {\"x\":true}, account /c yet")
            let claude = AgentGrant(adapter: .claude)
            t.expectNil(claude.refusal(kept: nil, who: "ceo"))
            t.expect(claude.refusal(kept: (AgentGrant(adapter: .codex).fingerprint, "codex"), who: "ceo") != nil, "a role let to Codex's sandbox does not leave it by its file")
            t.expect(AgentGrant(adapter: .codex).refusal(kept: nil, who: "ceo") != nil)
            t.expect(!AgentGrant(adapter: .claude, settings: ["x": .bool(true)]).isOrdinary)
        },
    ])

    static let wake = TestSuite("A wake, as any agent reads it", [
        TestCase("server-utils.ts:1758 a payload goes round whole; an entry that cannot be read is left out, the wake is not; it is bounded") { t in
            let payload = WakePayload(project: "shop", role: "director", items: [.init(id: "a", kind: "blocked", title: "A", why: "blocked"), .init(id: "b", kind: "question", title: "B", why: "answered", answer: "yes")],
                                      digest: ["Blocked, waiting for you (1):", "- a"])
            t.expectEqual(payload.version, 1)
            let spec = TaskSpec(id: "t", adapter: .command, folder: "/w", instructions: "x", command: "/bin/x", wake: payload)
            let again = try! TaskContract.decoder.decode(TaskSpec.self, from: try! TaskContract.encoder.encode(spec))
            t.expectEqual(again.wake, payload)
            let odd = #"{"version":7,"project":"p","role":"r","items":[{"id":"a","kind":"k","title":"t","why":"w"},3,{"id":"x"},{"id":"","kind":"k","title":"t","why":"w"}],"digest":["l",2],"new":true}"#
            let read = try! JSONDecoder().decode(WakePayload.self, from: Data(odd.utf8))
            t.expectEqual([read.version, read.items.count, read.digest.count], [7, 1, 1])
            t.expectEqual(read.items.first?.id, "a")
            let many = WakePayload(project: "p", role: "r", items: (0..<150).map { .init(id: "\($0)", kind: "k", title: String(repeating: "x", count: 3000), why: "w", answer: String(repeating: "y", count: 2001)) })
            t.expectEqual([many.items.count, many.items[0].title.count, many.items[0].answer?.count ?? 0], [100, 2000, 2000])
            let bare = try! JSONDecoder().decode(WakePayload.self, from: Data(#"{"version":1,"project":"p","role":"r"}"#.utf8))
            t.expectEqual(bare.items.count + bare.digest.count, 0)
        },
        TestCase("what a director's digest says is in the payload, each item once, with why; another project's is not") { t in
            let at = Date(timeIntervalSince1970: 1_800_000_000)
            func item(_ id: String, _ kind: ItemKind, project: String = "shop") -> RegistroItem {
                RegistroItem(id: id, kind: kind, title: "Title\n\(id)", owner: ItemOwner(project: project, role: "builder"), account: "default", author: "builder",
                             source: ItemSource(text: "x", via: "t"), createdAt: at)
            }
            let events = [RegistroEvent(at: at, .created(item("a", .blocked))), RegistroEvent(at: at, .created(item("b", .blocked, project: "blog"))),
                          RegistroEvent(at: at, .created(item("c", .question))), RegistroEvent(at: at.addingTimeInterval(5), .given(item: "c", to: "shop/director"))]
            let state = RegistroState(events: events)
            let payload = WakePayload.of(state, project: "shop", role: "director", since: nil, digest: ["line"])
            t.expectEqual(payload.items.first { $0.id == "a" }.map { [$0.kind, $0.why, $0.title] }, ["blocked", "blocked", "Title a"])
            t.expectEqual(payload.items.map(\.id), ["a", "c"])
            t.expectEqual(payload.items.last?.why, "given")
            t.expectEqual([payload.project, payload.role, payload.digest.joined()], ["shop", "director", "line"])
            let both = WakePayload.of(RegistroState(events: events + [RegistroEvent(at: at.addingTimeInterval(9), .given(item: "a", to: "shop/director"))]), project: "shop", role: "director", since: nil, digest: [])
            t.expectEqual(both.items.map(\.id), ["a", "c"], "blocked and given too, and here once")
            t.expectEqual(WakePayload.of(state, project: "shop", role: "other", since: nil, digest: []).items.map(\.id), ["a"], "given to another role")
        },
    ])
}
