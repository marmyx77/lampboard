import Foundation
import LampBoardCore
import TestKit

/// The list does not move under the hand (A-U09): Paperclip's cases,
/// ui/src/lib/inboxOrderPin.test.ts and ui/src/hooks/useInboxSortAttention.test.tsx.
enum OrderPinSuite {
    typealias F = OrderPin.Fresh
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static func s(_ key: String, _ rows: [String]) -> F { F(key: key, rows: rows) }

    static let suite = TestSuite("The list's order", [

        TestCase("inboxOrderPin.test.ts:59-186") { t in
            // theirs: ui/src/lib/inboxOrderPin.test.ts › inboxOrderPin › keeps a parent, its group, and neighboring groups in place when a child is archived
            // theirs: ui/src/lib/inboxOrderPin.test.ts › inboxOrderPin › removes a group in place when its last row is archived
            // theirs: ui/src/lib/inboxOrderPin.test.ts › inboxOrderPin › restores an archived row to its original position within the tombstone grace window
            // theirs: ui/src/lib/inboxOrderPin.test.ts › inboxOrderPin › treats a row restored after the grace window as a new algorithmic insertion
            // theirs: ui/src/lib/inboxOrderPin.test.ts › inboxOrderPin › inserts new rows and groups algorithmically without reordering existing entries
            // theirs: ui/src/lib/inboxOrderPin.test.ts › inboxOrderPin › uses fresh row content while retaining the pinned order
            // theirs: ui/src/lib/inboxOrderPin.test.ts › inboxOrderPin › pins approval, failed-run, and join-request rows by their stable keys
            // :59 — keeps a parent, its group, and neighboring groups in place when a child is archived. No children of a row here: the row and the groups.
            var pin = OrderPin.capture([s("parent-group", ["parent", "child"]), s("neighbor-group", ["neighbor"])])
            t.expectEqual(pin.reconcile([s("neighbor-group", ["neighbor"]), s("parent-group", ["parent"])], now: t0).shown,
                          [s("parent-group", ["parent"]), s("neighbor-group", ["neighbor"])], ":59")
            // :80 — removes a group in place when its last row is archived
            pin = .capture([s("archived-group", ["archived"]), s("neighbor-group", ["neighbor"])])
            let removed = pin.reconcile([s("neighbor-group", ["neighbor"])], now: t0)
            t.expectEqual(removed.shown, [s("neighbor-group", ["neighbor"])], ":80")
            t.expectEqual(removed.pin.sections.map(\.key), ["archived-group", "neighbor-group"], ":80")
            t.expectEqual(removed.pin.sections.map(\.missingSince), [t0, nil], ":80")
            t.expectEqual(removed.pin.reconcile([s("neighbor-group", ["neighbor"]), s("archived-group", ["archived"])], now: t0 + 1).shown.map(\.key),
                          ["archived-group", "neighbor-group"], "and back in its place")
            // :102 — restores an archived row to its original position within the tombstone grace window
            pin = .capture([s("group", ["first", "restored", "last"])])
            let archived = pin.reconcile([s("group", ["last", "first"])], now: t0)
            t.expectEqual(archived.shown, [s("group", ["first", "last"])], ":102")
            let undone = archived.pin.reconcile([s("group", ["last", "restored", "first"])], now: t0 + OrderPin.grace - 0.001)
            t.expectEqual(undone.shown, [s("group", ["first", "restored", "last"])], ":102")
            t.expect(undone.pin.sections[0].rows.allSatisfy { $0.missingSince == nil }, ":102")
            // :121 — treats a row restored after the grace window as a new algorithmic insertion
            pin = .capture([s("group", ["first", "expired", "last"])])
            let gone = pin.reconcile([s("group", ["last", "first"])], now: t0)
            t.expectEqual(gone.pin.reconcile([s("group", ["last", "first", "expired"])], now: t0 + OrderPin.grace).shown, [s("group", ["first", "last", "expired"])], ":121")
            t.expectEqual(gone.pin.reconcile([s("group", ["last", "first"])], now: t0 + OrderPin.grace).pin.sections[0].rows.map(\.key), ["first", "last"], "its place is given up")
            let still = gone.pin.reconcile([s("group", ["last", "first"])], now: t0 + 3)
            t.expectEqual(still.pin.sections[0].rows[1].missingSince, t0, "since it went, not since it was last looked at")
            // :137 — inserts new rows and groups algorithmically without reordering existing entries
            pin = .capture([s("existing", ["first", "last"]), s("neighbor", ["neighbor"])])
            let inserted = pin.reconcile([s("neighbor", ["neighbor"]), s("new-group", ["new"]), s("existing", ["last", "inserted", "first"])], now: t0)
            t.expectEqual(inserted.shown, [s("existing", ["first", "inserted", "last"]), s("new-group", ["new"]), s("neighbor", ["neighbor"])], ":137")
            // :162 — uses fresh row content while retaining the pinned order: keys only here, the content is the payload's.
            pin = .capture([s("group", ["first", "last"])])
            t.expectEqual(pin.reconcile([s("group", ["last", "first"])], now: t0).shown, [s("group", ["first", "last"])], ":162")
            // :186 — pins approval, failed-run, and join-request rows by their stable keys
            pin = .capture([s("mixed", ["approval:approval", "run:run", "join:join"])])
            t.expectEqual(pin.reconcile([s("mixed", ["join:join", "run:run", "approval:approval"])], now: t0).shown[0].rows, ["approval:approval", "run:run", "join:join"], ":186")
        },

        TestCase("Thirty payloads in a minute in any order: the row under the hand is the same row") { t in
            var rows = (0..<40).map { "r\($0)" }
            var pin = OrderPin.capture([s("needs", rows)])
            var shown = rows
            var generator = SystemRandomNumberGenerator()
            for i in 0..<30 {
                rows.shuffle(using: &generator)
                if i % 5 == 2 { rows.insert("new\(i)", at: Int.random(in: 0...rows.count)) }
                let before = shown
                let now = pin.reconcile([s("needs", rows)], now: t0 + Double(i) * 2)
                pin = now.pin
                shown = now.shown[0].rows
                t.expectEqual(shown.filter { before.contains($0) }, before, "payload \(i): nothing moved")
                t.expectEqual(Set(shown), Set(rows), "and nothing missing")
            }
        },

        TestCase("useInboxSortAttention.test.tsx:79-164") { t in
            // theirs: ui/src/hooks/useInboxSortAttention.test.tsx › useInboxSortAttention › commits after the visible inbox is idle for the threshold
            // theirs: ui/src/hooks/useInboxSortAttention.test.tsx › useInboxSortAttention › keeps committing every interval while the inbox stays idle
            // theirs: ui/src/hooks/useInboxSortAttention.test.tsx › useInboxSortAttention › resets the idle threshold on inbox interaction
            // theirs: ui/src/hooks/useInboxSortAttention.test.tsx › useInboxSortAttention › commits after a long hide but not after a brief hide
            // theirs: ui/src/hooks/useInboxSortAttention.test.tsx › useInboxSortAttention › always commits when remounted
            // theirs: ui/src/hooks/useInboxSortAttention.test.tsx › useInboxSortAttention › commits for tab, filter, and group-by identity changes
            // theirs: ui/src/hooks/useInboxSortAttention.test.tsx › useInboxSortAttention › always commits on manual refresh
            func fresh() -> OrderAttention { OrderAttention(view: "a", now: t0) }
            // :79 — commits after the visible inbox is idle for the threshold
            var a = fresh()
            t.expectNil(a.tick(now: t0 + OrderAttention.idle - 0.001), ":79")
            t.expectEqual(a.tick(now: t0 + OrderAttention.idle), .idle, ":79")
            // :91 — keeps committing every interval while the inbox stays idle
            t.expectNil(a.tick(now: t0 + OrderAttention.idle * 2 - 1), ":91")
            t.expectEqual(a.tick(now: t0 + OrderAttention.idle * 2), .idle, ":91")
            t.expectEqual(a.tick(now: t0 + OrderAttention.idle * 3), .idle, ":91")
            // :105 — resets the idle threshold on inbox interaction
            a = fresh()
            a.touched(now: t0 + OrderAttention.idle - 1)
            t.expectNil(a.tick(now: t0 + OrderAttention.idle), ":105")
            t.expectEqual(a.tick(now: t0 + OrderAttention.idle * 2 - 1), .idle, ":105")
            // :119 — commits after a long hide but not after a brief hide
            a = fresh()
            t.expectNil(a.visibility(false, now: t0))
            a.touched(now: t0 + 5)
            t.expectNil(a.tick(now: t0 + 1000), "hidden, nothing ticks, not even touched")
            t.expectNil(a.visibility(true, now: t0 + OrderAttention.hidden - 0.001), ":119")
            t.expectNil(a.visibility(false, now: t0 + 100))
            t.expectEqual(a.visibility(true, now: t0 + 100 + OrderAttention.hidden), .visibility, ":119")
            t.expectNil(a.visibility(true, now: t0 + 900), "seen already")
            t.expectNil(a.tick(now: t0 + 900 + OrderAttention.idle - 1), "and idle counts from there")
            // :140 — always commits when remounted: a new clock is a new list (its first order is captured).
            t.expectEqual(OrderAttention.Commit.mount.rawValue, "mount", ":140")
            // :150 — commits for tab, filter, and group-by identity changes
            a = fresh()
            for view in ["b", "c", "d"] { t.expectEqual(a.show(view, now: t0 + 1), .view, ":150") }
            t.expectNil(a.show("d", now: t0 + 2), ":150 — the same is no change")
            // :164 — always commits on manual refresh
            t.expectEqual(a.refreshed(now: t0 + 3), .refresh, ":164")
            t.expectEqual(a.refreshed(now: t0 + 3), .refresh, ":164")
            var hidden = OrderAttention(view: "a", visible: false, now: t0)
            t.expectNil(hidden.tick(now: t0 + 10_000), "born hidden")
            t.expectEqual(hidden.visibility(true, now: t0 + 40), .visibility)
            t.expectEqual([OrderAttention.idle, OrderAttention.hidden], [150, 30])
        },
    ])
}
