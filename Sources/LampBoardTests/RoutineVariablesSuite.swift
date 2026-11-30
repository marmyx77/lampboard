import Foundation
import LampBoardCore
import TestKit

/// A routine's variables (R11).
enum RoutineVariablesSuite {

    typealias V = RoutineVariables
    static let now = Date(timeIntervalSince1970: 1_777_378_620) // 28 April 2026, 12:17 UTC

    static func v(_ name: String, _ type: RoutineVariable.Kind = .text, _ d: RoutineValue? = nil, required: Bool = true,
                  _ options: [String] = [], label: String? = nil) -> RoutineVariable {
        RoutineVariable(name: name, label: label, type: type, defaultValue: d, required: required, options: options)
    }

    static func why(_ body: () throws -> Void) -> String? {
        do { try body(); return nil } catch { return "\(error)" }
    }

    static let suite = TestSuite("Routine variables", [

        // MARK: packages/shared/src/routine-variables.test.ts (Paperclip, MIT)

        TestCase("routine-variables :14 extracts placeholder names in first-appearance order") { t in
            t.expectEqual(V.names(in: ["Review {{repo}} and {{priority}} for {{repo}}"]), ["repo", "priority"])
        },
        TestCase("routine-variables :20 deduplicates placeholder names across the routine title and description") { t in
            t.expectEqual(V.names(in: ["Triage {{repo}}", nil, "Review {{repo}} for {{priority}} bugs"]), ["repo", "priority"])
        },
        TestCase("routine-variables :29 preserves existing metadata when syncing variables from a template") { t in
            let had = [v("repo", .text, .text("shop"), label: "Repository"), v("startDate", .text, .text("soon"), required: false, label: "Start")]
            t.expectEqual(V.synced(["Triage {{repo}}", "Review {{repo}} and {{startDate}}"], existing: had), had)
        },
        TestCase("routine-variables :41 identifies routine date variable names by strict capital-Date suffix") { t in
            for yes in ["startDate", "endDate", "fooDate"] { t.expect(V.isDateName(yes), yes) }
            for no in ["date", "startdate", "candidate", "Date"] { t.expect(!V.isDateName(no), no) }
        },
        TestCase("routine-variables :51 defaults newly synced capital-Date variables to date type") { t in
            t.expectEqual(V.synced(["Compare {{startDate}} to {{endDate}} with {{date}}"]), [v("startDate", .date), v("endDate", .date)])
        },
        TestCase("routine-variables :60 validates YYYY-MM-DD routine date strings as real calendar dates") { t in
            t.expect(V.isDate("2024-02-29"), "leap day")
            for no in ["2024-02-30", "2023-02-29", "2024-13-01", "2024-1-01", "2024-02-29\n", "٢٠٢٤-02-29"] { t.expect(!V.isDate(no), no) }
        },
        TestCase("routine-variables :68 interpolates provided variable values into the routine template") { t in
            t.expectEqual(V.filled("Review {{repo}} for {{ priority }}", ["repo": .text("shop"), "priority": .text("high")]), "Review shop for high")
        },
        TestCase("routine-variables :77 identifies built-in variable names") { t in
            t.expectEqual(V.builtins, ["date", "timestamp"])
        },
        TestCase("routine-variables :85 the built-in date is YYYY-MM-DD") { t in
            t.expectEqual(V.builtinValues(now: now)["date"], .text("2026-04-28"))
        },
        TestCase("routine-variables :91 the built-in timestamp has year, time, and UTC") { t in
            t.expectEqual(V.builtinValues(now: now)["timestamp"], .text("April 28, 2026 at 12:17 PM UTC"))
        },
        TestCase("routine-variables :99 excludes built-in variables from the sync") { t in
            t.expectEqual(V.synced(["Daily report for {{date}} at {{timestamp}} — {{repo}}"]), [v("repo")])
        },
        TestCase("routine-variables :109 extracts snake_case variable names") { t in
            t.expectEqual(V.names(in: ["Open {{pr_url}} for review"]), ["pr_url"])
        },
        TestCase("routine-variables :113 extracts names whose underscores were markdown-escaped") { t in
            t.expectEqual(V.names(in: ["Open {{pr\\_url}} for review"]), ["pr_url"])
            t.expectEqual(V.names(in: ["{{pr\\_url\\_v2}}"]), ["pr_url_v2"])
        },
        TestCase("routine-variables :120 the sync handles markdown-escaped underscores") { t in
            t.expectEqual(V.synced(["Open {{pr\\_url}}"]), [v("pr_url")])
        },
        TestCase("routine-variables :128 interpolates variables that appear with markdown-escaped underscores") { t in
            t.expectEqual(V.filled("Open {{pr\\_url}}", ["pr_url": .text("https://example.com")]), "Open https://example.com")
        },
        TestCase("routine-variables :134 interpolates built-in variables alongside user variables") { t in
            let run = try? V.run(title: "Report for {{date}} ({{timestamp}}) on {{repo}}", text: nil, variables: [v("repo")],
                                 given: ["repo": .text("shop")], now: now)
            t.expectEqual(run?.title, "Report for 2026-04-28 (April 28, 2026 at 12:17 PM UTC) on shop")
        },
        TestCase("a name nobody gave a value stays as written, and so do braces that are no name") { t in
            t.expectEqual(V.filled("{{repo}} {{other}} {{1x}} {{}}", ["repo": .text("a{{other}}b")]), "a{{other}}b {{other}} {{1x}} {{}}")
            t.expectEqual(V.filled("{{n}} {{m}} {{b}}", ["n": .number(3), "m": .number(2.5), "b": .bool(true)]), "3 2.5 true")
            t.expectNil(V.filled(nil, ["a": .text("b")]))
        },

        TestCase("a number is written as JSON writes it") { t in
            for (n, said) in [(3.0, "3"), (2.5, "2.5"), (1e15, "1000000000000000"), (1e20, "100000000000000000000"), (1e21, "1e+21"), (1e-6, "0.000001"),
                              (1e-7, "1e-7"), (123_456_789.12345679, "123456789.12345679"), (0.1 + 0.2, "0.30000000000000004"), (-1.5e-10, "-1.5e-10"),
                              (1.2345678901234568e20, "123456789012345680000"), (0, "0"), (-0.0, "0"), (100, "100"), (Double.leastNonzeroMagnitude, "5e-324")] {
                t.expectEqual(V.filled("{{n}}", ["n": .number(n)]), said)
            }
        },
        TestCase("a name ends where it ends; spaces of any kind around it are read") { t in
            for no in ["a\n", "a b", "", "1a", "é"] { t.expect(!V.isName(no), no.debugDescription) }
            t.expectEqual(V.names(in: ["{{\u{B}a\u{B}}} {{\u{FEFF}b }} {{\u{A0}c\t}}"]), ["a", "b", "c"])
        },

        // MARK: packages/shared/src/validators/routine.test.ts

        TestCase("validators/routine :109 accepts date variables with valid YYYY-MM-DD defaults") { t in
            // Their input, as it is written: a name, a type and a default.
            let parsed = try? JSONDecoder().decode(RoutineVariable.self, from: Data(#"{"name":"startDate","type":"date","defaultValue":"2024-02-29"}"#.utf8))
            t.expectEqual(parsed, v("startDate", .date, .text("2024-02-29")))
            t.expectNil(why { try V.check([parsed ?? v("?")]) })
        },
        TestCase("validators/routine :121 rejects date variables with non-calendar or non-string defaults") { t in
            t.expectEqual(why { try V.check([v("startDate", .date, .text("2024-02-30"))]) }, "Variable \"startDate\" must be a valid YYYY-MM-DD date")
            t.expectEqual(why { try V.check([v("startDate", .date, .number(20_240_229))]) }, "Variable \"startDate\" must be a YYYY-MM-DD date")
        },

        // MARK: server/src/__tests__/routines-service.test.ts and routines-e2e.test.ts

        TestCase("routines-service :2121 and routines-e2e :855 interpolates into the run and stores resolved values") { t in
            let run = try? V.run(title: "repo triage for {{repo}}", text: "Review {{repo}} for {{priority}} bugs",
                                 variables: [v("repo"), v("priority", .select, .text("high"), ["high", "low"])],
                                 given: ["repo": .text("shop")], now: now)
            t.expectEqual(run?.title, "repo triage for shop")
            t.expectEqual(run?.text, "Review shop for high bugs")
            t.expectEqual(run?.values, ["repo": .text("shop"), "priority": .text("high")])
        },
        TestCase("routines-e2e :855 runs routines with variable inputs as they are sent") { t in
            let sent = #"[{"name":"repo","type":"text","required":true},{"name":"priority","type":"select","required":true,"defaultValue":"high","options":["high","low"]}]"#
            guard let variables = try? JSONDecoder().decode([RoutineVariable].self, from: Data(sent.utf8)) else { return t.fail("their input is not read") }
            let run = try? V.run(title: "Repository triage", text: "Review {{repo}} for {{priority}} bugs", variables: variables,
                                 given: ["repo": .text("shop")], now: now)
            t.expectEqual(run?.text, "Review shop for high bugs")
            t.expectEqual(run?.values, ["repo": .text("shop"), "priority": .text("high")])
            t.expectEqual(try? JSONDecoder().decode(RoutineVariable.self, from: Data(#"{"name":"x"}"#.utf8)), v("x"))
        },
        TestCase("routines.ts:1836 what the person gave beats the default, and a declared variable a built-in of its name") { t in
            t.expectEqual(try? V.resolved([v("a", .text, .text("default"))], given: ["a": .text("given")]), ["a": .text("given")])
            t.expectEqual(try? V.run(title: "{{date}}", text: nil, variables: [v("date", .text, .text("someday"))], now: now).title, "someday")
            t.expectEqual(why { _ = try V.resolved([v("a", .text, .text("default"))], given: ["a": .text("  ")]) }, "Missing routine variables: a")
            t.expectEqual(try? V.resolved([v("a", .textarea)], given: ["a": .text("two\nlines")]), ["a": .text("two\nlines")])
            t.expectEqual(V.synced(["{{repository}}"], existing: [v("repo", label: "Short")]), [v("repository")])
        },
        TestCase("validators/routine.ts: options only of a select, a select's default a text of them, a name once") { t in
            t.expectEqual(why { try V.check([v("a", .text, nil, ["x"])]) }, "Variable \"a\": only a select has options")
            t.expectEqual(why { try V.check([v("a", .select, .number(1), ["1"])]) }, "Variable \"a\" must match one of: 1")
            t.expectEqual(why { try V.check([v("a", .select, .text("z"), ["x"])]) }, "Variable \"a\" must match one of: x")
            t.expectEqual(why { try V.check([v("a"), v("b"), v("a", .number)]) }, "Variable \"a\" is declared twice")
        },
        TestCase("routines-service :2171 infers capital-Date variables, preserves builtin date, and validates submitted date values") { t in
            let title = "date check {{startDate}} on {{date}}", text = "Range {{startDate}} to {{endDate}}"
            let variables = V.synced([title, text])
            t.expectEqual(variables, [v("startDate", .date), v("endDate", .date)])
            t.expectEqual(why { _ = try V.run(title: title, text: text, variables: variables,
                                              given: ["startDate": .text("2024-02-30"), "endDate": .text("2024-03-01")], now: now) },
                          "Variable \"startDate\" must be a valid YYYY-MM-DD date")
            let run = try? V.run(title: title, text: text, variables: variables,
                                 given: ["startDate": .text(" 2024-02-29 "), "endDate": .text("2024-03-01")], now: now)
            t.expectEqual(run?.title, "date check 2024-02-29 on 2026-04-28")
            t.expectEqual(run?.text, "Range 2024-02-29 to 2024-03-01")
            t.expectEqual(run?.values, ["startDate": .text("2024-02-29"), "endDate": .text("2024-03-01")])
        },
        TestCase("routines-service :2444 blocks schedules when required variables do not have defaults") { t in
            t.expectEqual(why { try V.checkForSchedule([v("repo"), v("x", .text, .text("  ")), v("free", required: false), v("ok", .text, .text("a"))]) },
                          "Scheduled routines require defaults for required variables: repo, x")
        },
        TestCase("routines-service :2477 treats malformed stored defaults as missing when validating schedules") { t in
            t.expectNil(why { try V.checkForSchedule([v("approved", .boolean, .bool(true))]) })
            t.expectEqual(why { try V.checkForSchedule([v("approved", .boolean, .text("definitely"))]) },
                          "Scheduled routines require defaults for required variables: approved")
        },
        TestCase("routines-service :2526 rejects invalid date defaults before persisting routine variables") { t in
            t.expectEqual(why { try V.check([v("startDate", .date, .text("2024-02-30"))]) }, "Variable \"startDate\" must be a valid YYYY-MM-DD date")
        },
        TestCase("routines.ts: yes and no in their spellings, numbers, a choice, and what is refused") { t in
            let b = v("b", .boolean), n = v("n", .number), s = v("s", .select, nil, ["a", "1"])
            for yes in ["true", "1", "Yes", " y ", "ON"] { t.expectEqual(try? b.normalized(.text(yes)), .bool(true)) }
            for no in ["false", "0", "no", "N", "off"] { t.expectEqual(try? b.normalized(.text(no)), .bool(false)) }
            t.expectEqual(try? b.normalized(.number(0)), .bool(false))
            t.expectEqual(why { _ = try b.normalized(.number(2)) }, "Variable \"b\" must be a boolean")
            t.expectEqual(try? n.normalized(.text(" 2.5 ")), .number(2.5))
            for (raw, n) in [("0x10", 16.0), ("1e3", 1000), (" .5 ", 0.5), ("5.", 5)] { t.expectEqual(try? v("n", .number).normalized(.text(raw)), .number(n), raw) }
            for bad in ["", "nan", "inf", "x", "0x1p4", "1_000", "١"] { t.expectEqual(why { _ = try n.normalized(.text(bad)) }, "Variable \"n\" must be a number", bad) }
            t.expectEqual(try? s.normalized(.number(1)), .text("1"))
            t.expectEqual(why { _ = try s.normalized(.text("b")) }, "Variable \"s\" must match one of: a, 1")
            t.expectEqual(why { try V.check([v("s", .select)]) }, "Variable \"s\" must define at least one option")
            t.expectEqual(why { try V.check([v("not a name")]) }, "Variable \"not a name\" is not a name: letters, digits and _")
            t.expectEqual(why { _ = try V.resolved([v("a"), v("b", required: false), v("c", .boolean, .bool(false))]) }, "Missing routine variables: a")
            t.expectEqual(try? V.resolved([v("b", required: false), v("c", .boolean, .bool(false))]), ["c": .bool(false)])
        },
        TestCase("a variable is kept as it is written: text, a number and yes/no go through JSON unchanged") { t in
            let all = [v("a", .text, .text("1")), v("b", .number, .number(1)), v("c", .boolean, .bool(true))]
            let back = (try? JSONEncoder().encode(all)).flatMap { try? JSONDecoder().decode([RoutineVariable].self, from: $0) }
            t.expectEqual(back, all)
        },
    ])
}
