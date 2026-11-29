import Foundation

/// Runs the suites and prints a report readable from a terminal.
///
/// It exists because the macOS Command Line Tools toolchain, without Xcode,
/// provides neither XCTest nor the complete swift-testing. The trade-off is
/// acceptable: what's needed here is running pure assertions, not profiling or
/// parallelizing.
public enum TestRunner {

    /// The exit code of a run that had no case to run: neither passed nor failed, and not
    /// the 2 of a run that could not start.
    public static let nothingRan: Int32 = 66

    /// Runs every suite and returns the report. It prints nothing: separating
    /// execution from presentation keeps the runner itself testable.
    public static func run(_ suites: [TestSuite]) -> TestReport {
        let outcomes = suites.flatMap { suite in
            suite.cases.map { testCase -> TestOutcome in
                let assertions = Assertions()
                testCase.body(assertions)
                return TestOutcome(
                    suite: suite.name,
                    name: testCase.name,
                    failures: assertions.failures
                )
            }
        }
        return TestReport(outcomes: outcomes)
    }

    /// What to run, off the command line: every argument that is neither an option nor the
    /// value of one. `valued` are the options that take a value.
    ///
    /// Every one: the first alone was read, and `A B` ran A and was green for both.
    public static func filters(in arguments: [String], valued: Set<String> = []) -> [String] {
        var found: [String] = [], isValue = false
        for argument in arguments {
            if isValue { isValue = false; continue }
            if argument.hasPrefix("--") { isValue = valued.contains(argument); continue }
            found.append(argument)
        }
        return found
    }

    /// Runs the suites, prints the report and returns the exit code.
    ///
    /// - Parameter filters: a suite or a case whose name holds any of them runs. One that
    ///   selects nothing is red on its own, whatever the others select: misspelled, it ran
    ///   nothing, said «0 tests passed» and was green.
    /// - Parameter printing: where the report goes. Injected so that the
    ///   calibration in `Instrument` can prove this function returns a non-zero
    ///   code on a failing run without printing a fabricated red suite into the
    ///   middle of a real one.
    @discardableResult
    public static func runAndReport(
        _ suites: [TestSuite],
        filters: [String] = [],
        printing: (String) -> Void = { print($0) }
    ) -> Int32 {
        func named(_ name: String, by filter: String) -> Bool { name.localizedCaseInsensitiveContains(filter) }
        let nothing = filters.filter { filter in
            !suites.contains { suite in
                !suite.cases.isEmpty && (named(suite.name, by: filter) || suite.cases.contains { named($0.name, by: filter) })
            }
        }
        guard nothing.isEmpty, suites.contains(where: { !$0.cases.isEmpty }) else {
            let why = nothing.map { "nothing is called “\($0)”" }.joined(separator: ", ")
            printing("✗ no test ran: " + (why.isEmpty ? "there is no case" : why) + ".")
            return nothingRan
        }
        let selected = filters.isEmpty ? suites : suites.compactMap { suite -> TestSuite? in
            if filters.contains(where: { named(suite.name, by: $0) }) { return suite }
            let matching = suite.cases.filter { testCase in filters.contains { named(testCase.name, by: $0) } }
            return matching.isEmpty ? nil : TestSuite(suite.name, matching)
        }

        let report = run(selected)
        printing(format(report))
        return report.allPassed ? 0 : 1
    }

    /// Formats the report. Pure: no I/O, so it can be verified.
    public static func format(_ report: TestReport) -> String {
        var lines: [String] = []
        var currentSuite: String?

        for outcome in report.outcomes {
            if outcome.suite != currentSuite {
                lines.append("")
                lines.append("\(outcome.suite)")
                currentSuite = outcome.suite
            }
            let mark = outcome.passed ? "  ✓" : "  ✗"
            lines.append("\(mark) \(outcome.name)")
            for failure in outcome.failures {
                lines.append("      \(failure)")
            }
        }

        lines.append("")
        lines.append(String(repeating: "─", count: 56))
        if report.allPassed {
            lines.append("\(report.total) tests passed.")
        } else {
            lines.append("\(report.passedCount)/\(report.total) passed — \(report.failed.count) failed:")
            for outcome in report.failed {
                lines.append("  · \(outcome.suite) › \(outcome.name)")
            }
        }
        return lines.joined(separator: "\n")
    }
}
