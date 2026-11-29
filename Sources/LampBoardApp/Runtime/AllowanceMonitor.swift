import LampBoardCore
import Foundation
import SwiftUI

/// Keeps the account's allowance figures fresh while the switch is on.
///
/// Small on purpose. It owns one timer and one value, and everything difficult —
/// the borrowed credential, the network, the refusal to renew a token that is not
/// ours — lives in `AccountLimitsReader`. What is decided here is only *when* to
/// ask and *whether* to ask at all.
///
/// WHY IT STOPS COMPLETELY WHEN THE SWITCH IS OFF
/// Not paused, not throttled: no timer and no request. A feature that reaches the
/// network is either off or it is on, and one that keeps a heartbeat going while
/// claiming to be off is the kind of thing that makes a privacy sentence false
/// without anybody having lied on purpose.
@MainActor
final class AllowanceMonitor: ObservableObject {

    /// One group of bars per account, local first. Empty while the switch is off,
    /// before the first ask, or when nothing could be read.
    @Published private(set) var reports: [AllowanceReport] = []
    /// Per account, "runs out ~11:40, resets 13:10" when the session window would
    /// run out before it resets at the last hour's pace (G2).
    @Published private(set) var forecasts: [String: String] = [:]
    /// The session window's readings per account, the last two hours.
    private var history: [String: [AllowanceForecast.Sample]] = [:]

    /// What the usage service answered, and the windows the companion mod
    /// reported for this Mac's default account. `reports` is the two together
    /// (D67): the mod's figures are fresher and free, and need no switch of
    /// their own — they never leave the Mac, and installing the mod was the yes.
    private var serviceReports: [AllowanceReport] = []
    private var modWindows: (limits: [ModReport.RateLimit], at: Date)?

    /// Why there is nothing, when there is nothing. Only ever the **local**
    /// machine's reason: a node that is signed out or unreachable is not something
    /// to report on a strip about allowances, and one line per silent host would
    /// turn a decoration into a status board.
    @Published private(set) var quiet: String?

    private var timer: Timer?
    private var inFlight = false

    /// Refusals in a row, and the moment before which nobody asks again. The
    /// timer keeps its ordinary beat; a tick that falls inside the wait is simply
    /// skipped (`AllowanceThrottle`).
    private var refusals = 0
    private var quietUntil = Date.distantPast

    /// The machines to ask besides this one.
    ///
    /// Set from the preferences, because the account a node is signed in as is not
    /// knowable from here: measured on 20 September 2026, this Mac is an
    /// organization account and the node most of the work happens on is a personal
    /// one, on a different plan. Reading only this Mac would draw a bar that is
    /// **wrong** for the machine the person is actually working on.
    var hosts: [String] = []

    /// Turns the polling on or off to match the preference.
    ///
    /// Safe to call on every change of anything: an `on` while already running
    /// keeps the existing timer rather than stacking a second one, which is the
    /// defect this shape exists to make impossible.
    func apply(enabled: Bool) {
        guard enabled else { return stop() }
        guard timer == nil else { return }

        // Ask at once. A strip that stayed empty for two and a half minutes after
        // the switch was flipped reads as a feature that does not work.
        refresh()
        let timer = Timer.scheduledTimer(withTimeInterval: AppConfig.usagePollInterval, repeats: true) {
            [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        // The panel's run loop spends its time in tracking mode while somebody is
        // dragging a row, and a timer on the default mode alone simply stops for
        // as long as the mouse is down.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// The person's «Read again»: held back as every other reading is.
    func readAgain() { if timer != nil { refresh() } }

    private func stop() {
        timer?.invalidate()
        timer = nil
        // Cleared, not kept: a figure left on screen after the switch went off
        // would be the panel still showing what it promised to stop asking.
        serviceReports = []
        publish()
        quiet = nil
        refusals = 0
        quietUntil = .distantPast
    }

    private func refresh() {
        // A request still open when the next tick arrives is a slow network, not a
        // reason to open a second one.
        guard !inFlight else { return }
        guard Date() >= quietUntil else { return }
        inFlight = true
        let hosts = self.hosts
        Task { @MainActor [weak self] in
            let result = await AccountLimitsReader.readAll(hosts: hosts)
            guard let self else { return }
            // Released whatever happened. Clearing it only on the path that still
            // has a timer would leave the flag stuck after a switch-off mid-flight,
            // and the feature would then never ask again once switched back on —
            // a dead monitor that looks exactly like a quiet one.
            self.inFlight = false
            // The answer to a request that outlived its own switch is discarded:
            // arriving after `stop()` it would put a figure back on a strip the
            // person has just turned off.
            guard self.timer != nil else { return }
            let now = Date()
            if result.throttled {
                // Asked too often, by everything that asks for these accounts.
                // What was read before stays, with its age, and the next ask
                // waits twice as long as the last one did.
                self.refusals += 1
                let wait = AllowanceThrottle.interval(
                    afterRefusals: self.refusals, base: AppConfig.usagePollInterval
                ) - AppConfig.usagePollInterval
                self.quietUntil = now.addingTimeInterval(max(0, wait))
                self.serviceReports = AllowanceThrottle.carriedOver(
                    previous: self.serviceReports, fresh: result.reports, now: now
                )
                self.publish()
                self.quiet = self.reports.isEmpty ? result.quiet : nil
                Diagnostics.log("allowance: answered 429, \(self.refusals) in a row; next ask in \(Int(wait + AppConfig.usagePollInterval))s")
            } else {
                self.refusals = 0
                self.quietUntil = .distantPast
                self.serviceReports = result.reports
                self.publish()
                self.quiet = self.reports.isEmpty ? result.quiet : nil
            }
            Diagnostics.log(
                "allowance: \(result.reports.count) account(s) drawn"
                    + (result.reports.isEmpty ? "" : " (" + result.reports.map(\.machine).joined(separator: ", ") + ")")
            )
        }
    }

    /// The newest windows the mod reported, from `ModReceiver`.
    func showFromMod(_ windows: (limits: [ModReport.RateLimit], at: Date)?) {
        modWindows = windows
        publish()
        if !reports.isEmpty { quiet = nil }
    }

    private func publish() {
        reports = ModAllowance.merged(serviceReports, mod: modWindows, machine: AccountLimitsReader.localMachine)
        forecasts = forecast(reports, now: Date())
    }

    /// Each account's session window, remembered and read for its pace (G2).
    private func forecast(_ reports: [AllowanceReport], now: Date) -> [String: String] {
        var said: [String: String] = [:]
        for report in reports {
            guard let session = report.limits.limits.first(where: { $0.span == .session }) else { continue }
            let kept = (history[report.label] ?? []).filter { now.timeIntervalSince($0.at) <= 2 * AllowanceForecast.window }
            let sample = AllowanceForecast.Sample(at: report.limits.readAt, percent: session.percent)
            history[report.label] = kept.contains(sample) ? kept : kept + [sample]
            said[report.label] = AllowanceForecast.warning(history[report.label] ?? [], resetsAt: session.resetsAt, now: now)
        }
        return said
    }

    /// The trial's invented line. No request is made: the trial never reaches
    /// the network, and the switch stays off.
    func showTrial(_ invented: [AllowanceReport]) {
        reports = invented
        quiet = nil
    }
}
