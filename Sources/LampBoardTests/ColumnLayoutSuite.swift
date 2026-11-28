import LampBoardCore
import Foundation
import TestKit

/// Computing the rows: grouping, ordering, filtering, summary.
enum ColumnLayoutSuite {

    private static let t0 = Date(timeIntervalSince1970: 1_760_000_000)

    private static func session(
        _ id: String,
        _ status: SessionStatus,
        path: String,
        since: TimeInterval = 0,
        subagents: Int = 0,
        harness: Harness = .claudeCode
    ) -> SessionState {
        SessionState(
            id: id,
            status: status,
            workspace: Workspace(path: path),
            updatedAt: t0.addingTimeInterval(since),
            statusSince: t0.addingTimeInterval(since),
            harness: harness,
            activeAgentIds: Set((0..<subagents).map { "agent-\($0)" })
        )
    }

    private static func state(_ sessions: [SessionState]) -> TrafficLightState {
        TrafficLightState(sessions: Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) }))
    }

    static let suite = TestSuite("Column composition", [

        // MARK: The Hub's rows

        TestCase("A click in the Hub's column: the page, the session on the second of two, and the panel row's own modifiers") { t in
            func click(_ clicks: Int = 1, command: Bool = false, option: Bool = false, shift: Bool = false,
                       sample: Bool = false, remote: Bool = false) -> HubRows.Click {
                HubRows.click(clicks: clicks, command: command, option: option, shift: shift, isSample: sample, isRemote: remote)
            }
            t.expectEqual(click(), .page)
            t.expectEqual(click(2), .open)
            t.expectEqual(click(command: true), .openInHub)
            t.expectEqual(click(option: true), .peek)
            t.expectEqual(click(shift: true), .folder)
            t.expectEqual(click(shift: true, remote: true), .page, "no folder of this Mac to show")
            t.expectEqual(click(2, command: true, sample: true), .sample, "an invented row is only read (U4)")
        },

        TestCase("Lines moved as the Hub shows them, the director first wherever it is stored") { t in
            let stored = ["a", "b", "boss", "c"]
            t.expectEqual(HubRows.offset(of: "c", step: -1, stored: stored, director: "boss"), -2, "past the director, onto b")
            t.expectEqual(HubRows.offset(of: "b", step: 1, stored: stored, director: "boss"), 2)
            t.expectEqual(HubRows.offset(of: "a", step: -1, stored: stored, director: "boss"), nil, "already first of the rest")
            t.expectEqual(HubRows.offset(of: "boss", step: 1, stored: stored, director: "boss"), nil, "the director is not moved")
            t.expectEqual(HubRows.offset(of: "a", toPlaceOf: "c", stored: stored), 3)
            t.expectEqual(HubRows.offset(of: "a", toPlaceOf: "a", stored: stored), nil)
        },

        TestCase("The Hub lists every project: filtered and at rest too; a hidden one only under its line") { t in
            let old: TimeInterval = -13 * 3_600
            let lights = state([session("w", .awaiting, path: "/p/waits"), session("k", .working, path: "/p/works"),
                               session("r", .idle, path: "/p/rests", since: old), session("h", .ready, path: "/p/hides")])
            let options = ColumnOptions(onlyWaiting: true, hidden: ["/p/hides"])
            let drawn = ColumnLayout.render(lights, options: options, now: t0)
            t.expectEqual(drawn.rows.map(\.workspace.path), ["/p/waits"])
            let out = HubRows.leftOut(drawn, everything: ColumnLayout.render(lights, options: options.everything), hidden: options.hidden)
            t.expectEqual(Set(out.filtered.map(\.workspace.path)), ["/p/works", "/p/rests"])
            t.expectEqual(out.hidden.map(\.workspace.path), ["/p/hides"])
            let resting = ColumnLayout.render(lights, options: ColumnOptions(), now: t0)
            t.expectEqual(resting.resting?.rows.map(\.workspace.path), ["/p/rests"], "at rest: a row of its own in the Hub")
        },

        TestCase("The context's ring: read, or not read yet on a session at work; none at rest with nothing read") { t in
            t.expect(HubRows.showsRing(session("a", .working, path: "/p")), "dashed: nothing read yet")
            t.expect(!HubRows.showsRing(session("a", .idle, path: "/p")), "nothing at rest")
            t.expect(!HubRows.showsRing(session("a", .working, path: "/p", harness: .command)), "a watched command has none")
        },

        // MARK: Two agents in one project

        TestCase("Two agents in one project are one block, and it says so") { t in
            // This reverses an earlier correction, and the reason it is safe now is
            // the only thing that changed. Claude working, Codex finished: `ready`
            // outranks `working`, so the dot goes green while Claude is still
            // going. Green is not wrong about Codex; it is wrong about the project,
            // and the half it hides is the half that says do not start anything
            // here yet.
            //
            // The first fix was two rows, because one dot could not say two things.
            // A row can say four now: the dominant state, the state that state is
            // covering, how many are inside, and the whole list when it is opened.
            // So the folder goes back to being one place, which is what it is.
            let rendering = ColumnLayout.render(
                state([
                    session("codex-done", .ready, path: "/dev/project", harness: .codex),
                    session("claude-busy", .working, path: "/dev/project"),
                ]),
                options: ColumnOptions()
            )
            t.expectEqual(rendering.rows.count, 1, "one project, one block")
            let row = rendering.rows[0]
            t.expectEqual(row.count, 2, "holding both agents")
            t.expectEqual(row.status, .ready, "the most urgent still wins the dot")
            t.expectEqual(row.recalledStatus, .working,
                          "and the row still says something in here is working")
        },

        TestCase("Nothing is recalled when the block agrees with itself") { t in
            let rendering = ColumnLayout.render(
                state([
                    session("a", .working, path: "/dev/project"),
                    session("b", .working, path: "/dev/project"),
                ]),
                options: ColumnOptions()
            )
            t.expectEqual(rendering.rows.first?.recalledStatus, nil, "one state, nothing to recall")
        },

        TestCase("A session at rest is not worth recalling") { t in
            // The recall exists to say "something in here still needs you". An idle
            // session needs nobody, and a dot for it would spend the one mark the
            // row has on the least useful thing it could carry.
            let rendering = ColumnLayout.render(
                state([
                    session("busy", .working, path: "/dev/project"),
                    session("done", .idle, path: "/dev/project"),
                ]),
                options: ColumnOptions()
            )
            t.expectEqual(rendering.rows.first?.recalledStatus, nil, "idle is not a recall")
        },

        TestCase("The recall names the most urgent of what the dot is covering") { t in
            let rendering = ColumnLayout.render(
                state([
                    session("a", .working, path: "/dev/project"),
                    session("b", .ready, path: "/dev/project"),
                    session("c", .awaiting, path: "/dev/project"),
                ]),
                options: ColumnOptions()
            )
            let row = rendering.rows[0]
            t.expectEqual(row.status, .awaiting, "amber leads")
            t.expectEqual(row.recalledStatus, .ready,
                          "and of the two it covers, the answer waiting beats the work in progress")
        },

        TestCase("Two sessions of the same agent still share one row") { t in
            // The original case is untouched: two Claude sessions in one folder are
            // two ways into the same window, and one dot for them is the whole
            // point of grouping.
            let rendering = ColumnLayout.render(
                state([
                    session("a", .ready, path: "/dev/project"),
                    session("b", .working, path: "/dev/project"),
                ]),
                options: ColumnOptions()
            )
            t.expectEqual(rendering.rows.count, 1, "one row")
            t.expectEqual(rendering.rows.first?.count, 2, "holding both")
        },

        // MARK: Grouping

        TestCase("Sessions from the same project share a row") { t in
            let result = ColumnLayout.render(
                state([
                    session("a", .idle, path: "/dev/alfa"),
                    session("b", .idle, path: "/dev/alfa"),
                    session("c", .idle, path: "/dev/beta"),
                ]),
                options: ColumnOptions()
            )
            t.expectEqual(result.rows.count, 2, "rows")
            // By path and not by id: the row is the project, and every session in
            // that folder lives inside it whichever agent it belongs to.
            t.expectEqual(
                result.rows.first { $0.workspace.path == "/dev/alfa" }?.count, 2,
                "sessions in alfa"
            )
        },

        TestCase("The group's dot shows the most urgent state") { t in
            let result = ColumnLayout.render(
                state([
                    session("a", .idle, path: "/dev/alfa"),
                    session("b", .awaiting, path: "/dev/alfa"),
                    session("c", .working, path: "/dev/alfa"),
                ]),
                options: ColumnOptions()
            )
            t.expectEqual(result.rows.first?.status, .awaiting, "row status")
        },

        TestCase("Clicking a group opens the most urgent session") { t in
            let result = ColumnLayout.render(
                state([
                    session("idle-one", .idle, path: "/dev/alfa"),
                    session("blocked", .awaiting, path: "/dev/alfa"),
                ]),
                options: ColumnOptions()
            )
            t.expectEqual(result.rows.first?.primary.id, "blocked", "session opened")
        },

        TestCase("The click clears only the sessions in the most urgent state") { t in
            let result = ColumnLayout.render(
                state([
                    session("green", .ready, path: "/dev/alfa"),
                    session("blocked", .awaiting, path: "/dev/alfa"),
                ]),
                options: ColumnOptions()
            )
            // The green has to survive the click: were it to vanish, grouping
            // would lose an answer nobody ever read.
            t.expectEqual(result.rows.first?.sessionIdsToClear, ["blocked"], "to clear")
        },

        TestCase("The group's subagents add up") { t in
            let result = ColumnLayout.render(
                state([
                    session("a", .working, path: "/dev/alfa", subagents: 2),
                    session("b", .working, path: "/dev/alfa", subagents: 3),
                ]),
                options: ColumnOptions()
            )
            t.expectEqual(result.rows.first?.activeSubagents, 5, "subagents")
        },

        // MARK: Ordering

        // D23: the column does not sort itself. A row that needs you lights up
        // where it always is; nothing jumps to the top and nothing sinks.
        TestCase("The rows come out in the user's order, whatever their state") { t in
            let result = ColumnLayout.render(
                state([
                    session("a", .idle, path: "/dev/one"),
                    session("b", .ready, path: "/dev/two"),
                    session("c", .awaiting, path: "/dev/three"),
                    session("d", .working, path: "/dev/four"),
                ]),
                options: ColumnOptions(order: ["/dev/one", "/dev/two", "/dev/three", "/dev/four"])
            )
            t.expectEqual(result.rows.map(\.workspace.name), ["one", "two", "three", "four"], "order")
            t.expectEqual(result.rows.map(\.status), [.idle, .ready, .awaiting, .working], "states, where they are")
        },

        TestCase("A red row does not drop below a green one") { t in
            let result = ColumnLayout.render(
                state([
                    session("a", .idle, path: "/dev/alfa"),
                    session("b", .ready, path: "/dev/beta"),
                ]),
                options: ColumnOptions(order: ["/dev/alfa", "/dev/beta"])
            )
            t.expectEqual(result.rows.map(\.workspace.name), ["alfa", "beta"], "order")
        },

        // Possible for one render, before the store gives the newcomer a place.
        TestCase("Projects not yet in the order follow the known ones, by name") { t in
            let result = ColumnLayout.render(
                state([
                    session("a", .idle, path: "/dev/zulu"),
                    session("b", .idle, path: "/dev/alfa"),
                    session("c", .idle, path: "/dev/mike"),
                ]),
                options: ColumnOptions(order: ["/dev/zulu"])
            )
            t.expectEqual(result.rows.map(\.workspace.name), ["zulu", "alfa", "mike"], "order")
        },

        // MARK: Filter

        TestCase("The filter leaves only what's waiting for something") { t in
            let result = ColumnLayout.render(
                state([
                    session("a", .idle, path: "/dev/one"),
                    session("b", .working, path: "/dev/two"),
                    session("c", .ready, path: "/dev/three"),
                    session("d", .awaiting, path: "/dev/four"),
                    session("e", .failed, path: "/dev/five"),
                ]),
                options: ColumnOptions(onlyWaiting: true)
            )
            t.expectEqual(result.rows.count, 3, "rows left")
            t.expect(
                result.rows.allSatisfy { $0.status.clearsOnFocus },
                "rows that are waiting for nothing were left in"
            )
        },

        TestCase("The filter says how many sessions it set aside") { t in
            let result = ColumnLayout.render(
                state([
                    session("a", .idle, path: "/dev/one"),
                    session("b", .idle, path: "/dev/one"),
                    session("c", .ready, path: "/dev/two"),
                ]),
                options: ColumnOptions(onlyWaiting: true)
            )
            // Keeping quiet about the number would suggest there's nothing else.
            t.expectEqual(result.filteredOut, 2, "sessions filtered out")
        },

        TestCase("The filter keeps the user's order") { t in
            let result = ColumnLayout.render(
                state([
                    session("a", .ready, path: "/dev/alfa"),
                    session("b", .idle, path: "/dev/beta"),
                    session("c", .awaiting, path: "/dev/gamma"),
                ]),
                options: ColumnOptions(onlyWaiting: true, order: ["/dev/alfa", "/dev/beta", "/dev/gamma"])
            )
            t.expectEqual(result.rows.map(\.workspace.name), ["alfa", "gamma"], "order")
        },

        // MARK: Hidden

        TestCase("A hidden project leaves the rows") { t in
            let result = ColumnLayout.render(
                state([
                    session("a", .idle, path: "/dev/alfa"),
                    session("b", .idle, path: "/dev/beta"),
                ]),
                options: ColumnOptions(hidden: ["/dev/beta"])
            )
            t.expectEqual(result.rows.count, 1, "rows")
            t.expectEqual(result.rows.first?.workspace.name, "alfa", "row left")
        },

        TestCase("The summary counts the hidden sessions") { t in
            let result = ColumnLayout.render(
                state([
                    session("a", .idle, path: "/dev/beta"),
                    session("b", .idle, path: "/dev/beta"),
                    session("c", .idle, path: "/dev/gamma"),
                ]),
                options: ColumnOptions(hidden: ["/dev/beta", "/dev/gamma"])
            )
            t.expectEqual(result.hidden?.sessionCount, 3, "hidden sessions")
            t.expectEqual(result.hidden?.workspaceNames, ["beta", "gamma"], "projects")
        },

        TestCase("The summary lights up when a hidden one asks for attention") { t in
            let result = ColumnLayout.render(
                state([
                    session("a", .idle, path: "/dev/beta"),
                    session("b", .awaiting, path: "/dev/beta"),
                ]),
                options: ColumnOptions(hidden: ["/dev/beta"])
            )
            // This is what stops "hide" from turning into "forget".
            t.expectEqual(result.hidden?.status, .awaiting, "summary status")
            t.expectEqual(result.hidden?.needsAttention, true, "needs attention")
        },

        TestCase("With nothing hidden there is no summary row") { t in
            let result = ColumnLayout.render(
                state([session("a", .idle, path: "/dev/alfa")]),
                options: ColumnOptions()
            )
            t.expectNil(result.hidden, "summary")
        },

        TestCase("An empty column produces nothing") { t in
            let result = ColumnLayout.render(.empty, options: ColumnOptions())
            t.expectEqual(result.rows.count, 0, "rows")
            t.expectNil(result.hidden, "summary")
        },

        // MARK: Stability

        TestCase("The row identifier does not jitter between two computations") { t in
            let sessions = state([
                session("a", .idle, path: "/dev/alfa"),
                session("b", .working, path: "/dev/alfa"),
            ])
            let first = ColumnLayout.render(sessions, options: ColumnOptions())
            let second = ColumnLayout.render(sessions, options: ColumnOptions())
            // An unstable id would rebuild the rows on every update, and the
            // panel would flicker.
            t.expectEqual(first.rows.map(\.id), second.rows.map(\.id), "identifiers")
        },
    ])
}
