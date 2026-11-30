import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// docs/11-engine-contract.md against the code: every table with its columns,
/// every state with what it takes, every lane's numbers. A document that says
/// something else is red.
enum EngineContractSuite {

    static let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("docs/11-engine-contract.md").path

    /// What is between a heading and the next.
    static func section(_ text: String, _ heading: String) -> String {
        guard let from = text.range(of: "\n\(heading)\n") else { return "" }
        let rest = text[from.upperBound...]
        return String(rest[..<(rest.range(of: "\n#")?.lowerBound ?? rest.endIndex)])
    }

    static func ticked(_ text: some StringProtocol) -> [String] {
        text.components(separatedBy: "`").enumerated().filter { $0.offset % 2 == 1 }.map(\.element)
    }

    /// The states' table after its mark: state → «event>state» or «event=».
    static func states(_ text: String, _ name: String) -> [String: Set<String>] {
        guard let from = text.range(of: "<!-- states \(name) -->\n") else { return [:] }
        var out: [String: Set<String>] = [:]
        for line in text[from.upperBound...].components(separatedBy: "\n").prefix(while: { $0.hasPrefix("|") }) {
            let cells = line.components(separatedBy: "|")
            guard cells.count > 3, let state = ticked(cells[1]).first else { continue }
            out[state] = Set(cells[2].components(separatedBy: "·").compactMap { piece in
                let words = ticked(piece)
                if words.count == 2, piece.contains("→") { return words.joined(separator: ">") }
                if words.count == 1, piece.contains("no change") { return words[0] + "=" }
                return nil
            })
        }
        return out
    }

    static func coded<S: EngineState>(_ type: S.Type) -> [String: Set<String>] {
        Dictionary(uniqueKeysWithValues: S.allCases.map { state in
            (state.rawValue, Set(S.Event.allCases.compactMap { event in
                switch state.after(event) {
                case .to(let next): return "\(event.rawValue)>\(next.rawValue)"
                case .same: return event.rawValue + "="
                case .refused: return nil
                }
            }))
        })
    }

    static let suite = TestSuite("lampd: the engine's contract and its document", [

        TestCase("every state in the document takes what the code lets it take") { t in
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return t.fail("docs/11 is not there") }
            func same<S: EngineState>(_ type: S.Type) { t.expectEqual(states(text, "\(type)"), coded(type), "\(type)") }
            same(RunState.self); same(WakeState.self); same(WorkState.self); same(DeliveryState.self); same(RequestState.self)
            same(ProductState.self); same(CostState.self); same(RoutineState.self); same(RoutineRunState.self)
            let roles: [String: Set<String>] = Dictionary(uniqueKeysWithValues: RoleState.allCases.map { state in
                (state.rawValue, Set(RoleState.Command.allCases.compactMap { command in
                    switch state.after(command) {
                    case .to(let next): return "\(command.rawValue)>\(next.rawValue)"
                    case .same: return command.rawValue + "="
                    case .refused: return nil
                    }
                }))
            })
            t.expectEqual(states(text, "RoleState"), roles, "RoleState")
        },

        TestCase("every table in the document has the columns of the file, each with who writes it") { t in
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return t.fail("docs/11 is not there") }
            StoreSuite.with(t) { p in
                let store = try Store.open(p, migrations: StoreMigrations.contract)
                let own: Set<String> = ["migrations", "imports", "outbox", "casLosses", "sqlite_sequence"]
                let tables = try store.read { try $0.query("SELECT name FROM sqlite_schema WHERE type = 'table'") }.compactMap { $0["name"]?.text }
                for table in tables where !own.contains(table) {
                    let body = section(text, "### `\(table)`")
                    var said: [String] = []
                    var inTable = false
                    for line in body.components(separatedBy: "\n") {
                        if line.hasPrefix("| columns |") { inTable = true } else if !line.hasPrefix("|") { inTable = false }
                        guard inTable, !line.hasPrefix("| columns |") else { continue }
                        let cells = line.components(separatedBy: "|")
                        guard cells.count > 3 else { continue }
                        said += ticked(cells[1])
                        t.expect(line.hasPrefix("|--") || !cells[2].trimmingCharacters(in: .whitespaces).isEmpty, "\(table): somebody writes \(cells[1])")
                    }
                    t.expectEqual(said.sorted(), try store.read { try $0.columns(table) }.sorted(), "\(table): each column once")
                }
            }
        },

        TestCase("the run's events in the document are the contract's, and each lane's steps have its numbers") { t in
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return t.fail("docs/11 is not there") }
            let kinds = Set(ticked(section(text, "### `runEvents`")).filter { $0.hasPrefix("run.") })
            t.expectEqual(kinds, Set(Engine.RunEvent.Kind.allCases.map(\.rawValue)), "kinds")
            for (steps, range) in [(StoreMigrations.contract, 1...9), (StoreMigrations.run, 10...19), (StoreMigrations.queue, 20...20), (StoreMigrations.retry, 21...23), (StoreMigrations.recovery, 24...26), (StoreMigrations.checkout, 27...29), (StoreMigrations.roles, 30...39),
                                   (StoreMigrations.costs, 40...49), (StoreMigrations.schedules, 50...59), (StoreMigrations.requests, 60...69), (StoreMigrations.folders, 70...79), (StoreMigrations.agents, 80...84), (StoreMigrations.attention, 85...89)] {
                t.expect(steps.allSatisfy { range.contains($0.number) }, "\(steps.map(\.number)) are in \(range)")
                t.expect(text.contains(range.count == 1 ? "| \(range.lowerBound) |" : "| \(range.lowerBound)–\(range.upperBound) |"), "the document names \(range)")
            }
            t.expectEqual(Set(StoreMigrations.all.map(\.number)).count, StoreMigrations.all.count, "no number twice")
        },
    ])
}
