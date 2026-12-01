import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// What the suites of work and wakes build from: a made-up home with a team, units
/// that are real processes of this binary or nothing at all.
enum WorkF {

    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    static func home() -> LampDPaths { ExecutorSuite.home() }

    static func with(_ t: Assertions, _ body: (LampDPaths) throws -> Void) {
        let p = home()
        defer { try? FileManager.default.removeItem(atPath: p.home) }
        do { try body(p) } catch { t.fail("threw: \(error)") }
    }

    /// A team `shop`, its director `ceo`, run by lampd with a command adapter.
    static func shop(_ p: LampDPaths) {
        ExecutorSuite.config(p, #"{"executor":true,"registro":true,"teams":["shop"]}"#)
        ExecutorSuite.shop(p, adapter: ExecutorSuite.adapter(p))
    }

    static func item(_ p: LampDPaths, _ id: String, at: Date, title: String? = nil) {
        TeamSuite.write(p, ["new", "--kind", "question", "--project", "shop", "--role", "qa", "--title", title ?? "Which \(id)?", "--id", id], at: at)
    }

    static func answer(_ p: LampDPaths, _ item: String, _ text: String = "yes", at: Date) {
        try? RegistroStore(paths: p).append([RegistroEvent(at: at, .answered(item: item, option: nil, text: text, seq: nil, device: "phone"))])
    }

    /// systemd as a list: what is alive, and what it was asked to stop.
    final class Control: UnitControl {
        var states: [String: UnitState] = [:]
        var other: UnitState = .active(invocation: nil)
        var stops: [String] = []
        var stopping: (String) -> Bool = { _ in true }
        func state(_ unit: String) -> UnitState { states[unit] ?? other }
        func stop(_ unit: String) -> Bool { stops.append(unit); return stopping(unit) }
    }

    final class Machine {
        let p: LampDPaths
        let launcher: ExecutorSuite.FakeLauncher
        let control = Control()
        var executor: TaskExecutor
        init(_ p: LampDPaths) {
            self.p = p
            launcher = ExecutorSuite.FakeLauncher(paths: p)
            executor = ExecutorSuite.executor(p, launcher)
            executor.control = control
            executor.bootId = "boot-1"
            executor.dice = { 0.5 }
            launcher.onLaunch = { [control] in control.states[$0.name] = nil }
            // What recovery may take up is put by each check (D328): a lampd made in this process
            // before (TaskExecutor.live) leaves its own, which with every brake built lets all pass.
            RecoveryDesk.allowance = RecoveryDesk.noBrake
        }
        var waker: TeamWaker { TeamWaker(paths: p, executor: executor) }

        /// One look of the engine's.
        @discardableResult
        func look(_ now: Date) -> TeamWaker.Wake? {
            waker.start(now: now, enabled: ["shop"], teams: TeamsConfig.load(p.teamsFile), stopped: RegistroSwitches(paths: p).stopped,
                        projectStopped: { RegistroSwitches(paths: p).projectStopped($0) })["shop"]
        }

        /// The last unit asked for, run: what it was given to read, or nil when it ran nothing.
        func run(_ now: Date, text: String = "Done.", failure: String? = nil, during: @escaping () -> Void = {}) -> String? {
            guard let command = launcher.units.last?.command, command.count > 6, let n = Int(command[6]) else { return nil }
            let id = command[4]
            let line = failure.map { ExecutorSuite.answer(id, outcome: "fail", failure: $0) } ?? ExecutorSuite.answer(id, text: text)
            let process = Process(line: line, during: during)
            let unit = launcher.units.last!.name
            executor.exec(id: id, run: n, process: process, claude: nil, home: p.home, now: { now })
            control.states[unit] = .inactive
            return process.read
        }

        func runs() -> [Engine.Run] { (try? Store.open(p).read { try $0.all(Engine.Run.self, order: "createdAt, execution, n") }) ?? [] }
        func wakes() -> [Engine.Wake] { (try? Store.open(p).read { try $0.all(Engine.Wake.self, order: "requestedAt, rowid") }) ?? [] }
        /// `reason:item state(hold)`.
        func said() -> [String] {
            wakes().map { "\($0.reason)\($0.item.map { ":" + $0 } ?? "") \($0.state.rawValue)\($0.state == .held ? "(\($0.holdReason ?? "?"))" : "")" }
        }
        func states() -> [String] { runs().map(\.state.rawValue) }
        func registro() -> RegistroState { RegistroStore(paths: p).state() }
    }

    /// An adapter that answers with a line, and what happens while it works.
    final class Process: TaskProcess {
        let line: String
        let during: () -> Void
        private(set) var read: String?
        init(line: String, during: @escaping () -> Void) { self.line = line; self.during = during }
        func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
            read = (try? TaskContract.decoder.decode(TaskSpec.self, from: invocation.input))?.instructions
            during()
            _ = line(self.line)
            return TaskProcessOutput(status: 0, stdout: self.line + "\n", stderr: "")
        }
    }

    static let busy = #"{"category":"transient","detail":"529 overloaded","resetsAt":null}"#
    static let gone = #"{"category":"unknownSession","detail":"No conversation found","resetsAt":null}"#

    static func switchOn(_ p: LampDPaths) { try? Store.open(p).write { try $0.set(RetrySwitch.name, to: RetrySwitch.on, by: "check") } }
}
