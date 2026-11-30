import Foundation
import LampBoardCore
import TestKit

/// When a spent window comes back, from the provider's words (E-F7): Paperclip's
/// cases, server/src/services/provider-quota-reset.test.ts and
/// packages/adapters/claude-local/src/server/parse.test.ts at dadbc495.
enum QuotaResetSuite {

    static let iso = ISO8601DateFormatter()
    static func at(_ text: String) -> Date { iso.date(from: text) ?? .distantPast }
    static func reset(_ words: String, _ now: String) -> String? { QuotaReset.parse(words, now: at(now)).map(iso.string) }
    static let weekly = "ACP agent reported a terminal limit failure.\nYou've hit your weekly limit · resets Nov 10, 3pm (UTC)"

    static let suite = TestSuite("Quota resets", [

        TestCase("E-F7: the Claude adapter's own reader (parse.test.ts:470-488)") { t in
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › extractClaudeRetryNotBefore › parses the 'resets 4pm' hint in its explicit timezone
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › extractClaudeRetryNotBefore › rolls forward past midnight when the reset time has already passed today
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › extractClaudeRetryNotBefore › returns null when no reset hint is present
            t.expectEqual(reset("You're out of extra usage · resets 4pm (America/Chicago)", "2026-04-22T15:15:00Z"), "2026-04-22T21:00:00Z", ":470")
            t.expectEqual(reset("Usage limit reached. Resets at 3:15 AM (UTC).", "2026-04-22T23:30:00Z"), "2026-04-23T03:15:00Z", ":479")
            t.expectNil(reset("Overloaded. Try again later.", "2026-04-22T15:15:00Z"), ":488")
        },

        TestCase("E-F7: parseProviderQuotaClockReset (provider-quota-reset.test.ts:20-49)") { t in
            // theirs: server/src/services/provider-quota-reset.test.ts › parseProviderQuotaClockReset › reads a weekly limit's calendar reset, as Claude's ACP agent reports it
            // theirs: server/src/services/provider-quota-reset.test.ts › parseProviderQuotaClockReset › reads a calendar reset in a named time zone, with minutes and an ordinal
            // theirs: server/src/services/provider-quota-reset.test.ts › parseProviderQuotaClockReset › rolls a calendar reset that already passed into next year, and rejects impossible dates
            // theirs: server/src/services/provider-quota-reset.test.ts › parseProviderQuotaClockReset › reads a calendar reset that already passed as expired, never as a year away
            // theirs: server/src/services/provider-quota-reset.test.ts › parseProviderQuotaClockReset › keeps reading a clock-only reset as the next matching time
            t.expectEqual(reset("ACP agent reported a terminal limit failure.\nYou've hit your weekly limit · resets Nov 12, 6pm (UTC)", "2026-11-10T20:06:33Z"), "2026-11-12T18:00:00Z", ":20")
            t.expectEqual(reset("resets Jul 17th at 4:30 PM (America/Chicago)", "2026-07-15T20:00:00Z"), "2026-07-17T21:30:00Z", ":27")
            t.expectEqual(reset("Resets on August 2, 9am (UTC)", "2026-07-15T20:00:00Z"), "2026-08-02T09:00:00Z", ":27")
            t.expectEqual(reset("resets Jan 2, 6pm (UTC)", "2026-12-30T10:00:00Z"), "2027-01-02T18:00:00Z", ":35")
            t.expectNil(reset("resets Nov 31, 6pm (UTC)", "2026-11-10T10:00:00Z"), ":35")
            t.expectEqual(reset("resets Nov 12, 6pm (UTC)", "2026-11-14T10:00:00Z"), "2026-11-12T18:00:00Z", ":41")
            t.expectEqual(reset("resets Dec 30, 6pm (UTC)", "2027-01-03T10:00:00Z"), "2026-12-30T18:00:00Z", ":41")
            t.expectEqual(reset("You've hit your session limit · resets 2am (UTC)", "2026-07-15T20:00:00Z"), "2026-07-16T02:00:00Z", ":49")
            t.expectEqual(reset("Try again at 4:30 PM (America/Chicago).", "2026-07-15T20:00:00Z"), "2026-07-15T21:30:00Z", ":49")
            t.expectEqual(reset("resets 9pm", "2026-07-15T20:00:00Z"), "2026-07-15T21:00:00Z", ":49")
            t.expectNil(reset("Provider quota exceeded for this model.", "2026-07-15T20:00:00Z"), ":49")
        },

        TestCase("E-F7: dated resets (provider-quota-reset.test.ts:63-120)") { t in
            // theirs: server/src/services/provider-quota-reset.test.ts › dated provider quota reset compatibility › reads a dated reset as that day, not as an unparsed limit
            // theirs: server/src/services/provider-quota-reset.test.ts › dated provider quota reset compatibility › reads %s
            // theirs: server/src/services/provider-quota-reset.test.ts › dated provider quota reset compatibility › rolls a dated reset without a year into the next year at the year boundary
            // theirs: server/src/services/provider-quota-reset.test.ts › dated provider quota reset compatibility › keeps a recently passed dated reset in the past instead of a year later
            // theirs: server/src/services/provider-quota-reset.test.ts › dated provider quota reset compatibility › keeps stale calendar dates expired and rejects a far-future explicit year
            // theirs: server/src/services/provider-quota-reset.test.ts › dated provider quota reset compatibility › rejects the invalid dated reset %s
            // theirs: server/src/services/provider-quota-reset.test.ts › dated provider quota reset compatibility › keeps clock-only resets on the next matching wall clock
            // theirs: server/src/services/provider-quota-reset.test.ts › dated provider quota reset compatibility › returns null when no reset is stated
            let now = "2026-11-07T00:50:37Z"
            t.expectEqual(reset(weekly, now), "2026-11-10T15:00:00Z", ":63")
            for (words, expected) in [("resets Nov 10 at 3:30pm (UTC)", "2026-11-10T15:30:00Z"), ("resets November 10, 3 PM UTC", "2026-11-10T15:00:00Z"),
                                      ("resets Dec. 1, 9am (UTC)", "2026-12-01T09:00:00Z"), ("resets Nov 10th, 2026 3pm", "2026-11-10T15:00:00Z"),
                                      ("try again at Nov 10th, 2026 2:04 AM.", "2026-11-10T02:04:00Z"), ("resets Nov 10, 15:00 (UTC)", "2026-11-10T15:00:00Z"),
                                      ("resets Nov 10, 3pm (America/Chicago)", "2026-11-10T21:00:00Z")] {
                t.expectEqual(reset("You've hit your weekly limit · " + words, now), expected, ":68 — \(words)")
            }
            t.expectEqual(reset("resets Jan 2, 3pm (UTC)", "2026-12-30T12:00:00Z"), "2027-01-02T15:00:00Z", ":81")
            t.expectEqual(reset("resets Nov 6, 3pm (UTC)", now), "2026-11-06T15:00:00Z", ":86")
            t.expectEqual(reset("resets Sept 1, 9am (UTC)", now), "2026-09-01T09:00:00Z", ":91")
            t.expectNil(reset("resets Nov 10, 2027 3pm (UTC)", now), ":91")
            for words in ["resets Apr 31, 3pm (UTC)", "resets Feb 29, 2027 3pm (UTC)", "resets Nov 10, 2026", "resets Nov 10, 2026 25pm (UTC)",
                          "resets Nov 0, 3pm (UTC)", "resets Nov 10, 13pm (UTC)", "resets Nov 10, 3:60pm (UTC)", "resets Novembork 10, 3pm (UTC)",
                          "resets Nov 10, 3pm (Not/AZone)"] {
                t.expectNil(reset(words, now), ":97 — \(words)")
            }
            t.expectEqual(reset("You've hit your session limit · resets 2am (UTC)", now), "2026-11-07T02:00:00Z", ":111")
            t.expectEqual(reset("try again at 4:30 PM (America/Chicago)", now), "2026-11-07T22:30:00Z", ":111")
            t.expectEqual(reset("resets 12am", now), "2026-11-08T00:00:00Z", ":111")
            t.expectNil(reset("ACP agent reported a terminal limit failure.", now), ":120")
        },

        TestCase("E-F7: a zone in any case, the machine's own form, and 12am and 12pm") { t in
            t.expectEqual(reset("resets Dec 1, 8am (Europe/Paris)", "2026-11-27T10:00:00Z"), "2026-12-01T07:00:00Z")
            for zone in ["europe/paris", "EUROPE/PARIS", "Europe/Paris"] {
                t.expectEqual(reset("resets 9:10pm (\(zone))", "2026-11-18T15:35:15Z"), "2026-11-18T20:10:00Z", zone)
            }
            t.expectEqual(reset("resets 9:10pm (america/new_york)", "2026-11-18T15:35:15Z"), "2026-11-19T02:10:00Z")
            t.expectEqual(reset("resets 9:10pm (utc)", "2026-11-18T15:35:15Z"), "2026-11-18T21:10:00Z")
            t.expectEqual(reset("resets 12pm (UTC)", "2026-11-18T10:00:00Z"), "2026-11-18T12:00:00Z")
        },

        TestCase("E-F7: no zone beside it is the caller's, whatever word follows; said twice it is the same; and the edges") { t in
            let rome = TimeZone(identifier: "Europe/Rome")!, now = "2026-07-15T10:00:00Z"
            func local(_ words: String) -> String? { QuotaReset.parse(words, now: at(now), local: rome).map(iso.string) }
            for words in ["resets 9pm", "You've hit your limit · resets 9pm\nYou've hit your limit · resets 9pm", "resets 9pm or sooner", "resets 9pm You can wait", "resets 9pm OK"] {
                t.expectEqual(local(words), "2026-07-15T19:00:00Z", words)
                t.expectEqual(reset(words, now), "2026-07-15T21:00:00Z", "UTC when nobody says: \(words)")
            }
            t.expectEqual(local("resets 9pm\nUTC is the first word of another line"), "2026-07-15T19:00:00Z")
            t.expectEqual(local("resets 9pm (UTC)"), "2026-07-15T21:00:00Z")
            t.expectEqual(local("resets 9pm UTC"), "2026-07-15T21:00:00Z")
            t.expectEqual(local("resets Jul 17, 6am"), "2026-07-17T04:00:00Z")
            t.expectNil(local("resets 9pm (Not/AZone)"), "named and unknown is no date")
            t.expectEqual(local("resets 9pm est"), "2026-07-15T19:00:00Z", "a zone is written as one")
            t.expectEqual(local("resets\n9pm (UTC)\nYou can wait"), "2026-07-15T21:00:00Z", "its clock on the next line")
            // A run's words are read in the zone of the machine it ran on.
            let twice = RunTrace(result: ["type": "result", "subtype": "success", "is_error": true, "result": "You've hit your limit · resets 9pm"],
                                 error: ClaudeErrorEvidence(text: "You've hit your limit · resets 9pm"), exitCode: 1)
            let read = RunFailure.diagnose(twice, now: at(now), local: rome)
            t.expectEqual(read?.cls, .quota)
            t.expectEqual(read?.resetsAt.map(iso.string), "2026-07-15T19:00:00Z")
            t.expectEqual(reset("resets 10am", now), "2026-07-16T10:00:00Z", "now itself is the next day's")
            t.expectEqual(reset("resets 0:00", now), "2026-07-16T00:00:00Z")
            for words in ["resets 24:00", "resets Jul 0, 6pm", "resets Jul 32, 6pm"] { t.expectNil(reset(words, now), words) }
            t.expectEqual(reset("resets Aug 29, 10am", now), "2026-08-29T10:00:00Z", "45 days")
            t.expectNil(reset("resets Aug 29, 11am", now), "and an hour more")
            t.expectNil(reset("resets Aug 30, 10am", now), "46")
        },

        TestCase("a reset said by the clock, across the zone's own changes: the hour the clocks go back over is the one still ahead; the hour they skip, the moment after it") { t in
            let rome = TimeZone(identifier: "Europe/Rome")!
            // 25 October 2026: 03:00 CEST becomes 02:00 CET at 01:00Z. At 02:40 the first time (00:40Z), 02:30 comes again.
            t.expectEqual(reset("resets 2:30am (Europe/Rome)", "2026-10-25T00:40:00Z"), "2026-10-25T01:30:00Z", "the second 02:30, not tomorrow's")
            t.expectEqual(reset("resets 2:30am (Europe/Rome)", "2026-10-25T01:40:00Z"), "2026-10-26T01:30:00Z", "at 02:40 the second time it has gone by")
            t.expectEqual(reset("resets 1:30am (Europe/Rome)", "2026-10-24T22:00:00Z"), "2026-10-24T23:30:00Z")
            // 29 March 2026: 02:00 CET becomes 03:00 CEST at 01:00Z; 02:30 is never read on a clock.
            t.expectEqual(reset("resets 2:30am (Europe/Rome)", "2026-03-29T00:50:00Z"), "2026-03-29T01:30:00Z", "the moment the clocks jump to, 03:30")
            t.expectEqual(reset("resets 4am (Europe/Rome)", "2026-03-29T00:50:00Z"), "2026-03-29T02:00:00Z", "after the change, its new offset")
            _ = rome
        },
    ])
}
