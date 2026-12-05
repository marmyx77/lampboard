import Foundation
import LampBoardCore
import TestKit

/// Items 80 and 99 (MacBook round, 5 December 2026): for a few seconds after Close, or while the
/// machine was loaded, the Hub said «Connecting to lampd…» and «minisforum does not answer».
/// The link calls `lampd` unhealthy after two seconds without a beat; a busy `lampd` misses that
/// often. One late reply is not a lost link: only a quiet that lasts is said.
enum LinkBlipSuite {

    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }

    static let suite = TestSuite("A late reply from lampd is not a lost link (items 80, 99)", [

        TestCase("a link heard once and quiet for a few seconds is still heard: nothing says connecting") { t in
            var link = LinkHearing(startedAt: at(0))
            link.heard(true, at: at(1))
            link.heard(false, at: at(10))
            t.expectEqual(link.state(now: at(12)), .heard, "two seconds of quiet after Close: still heard")
            t.expectEqual(link.state(now: at(10 + LinkHearing.blip - 1)), .heard, "just under the blip: still heard")
            t.expectEqual(link.state(now: at(10 + LinkHearing.blip + 1)), .connecting, "a quiet that lasts is said")
            t.expectEqual(link.state(now: at(10 + LinkHearing.grace + 1)), .silent)
        },

        TestCase("never heard since launch: connecting at once, as before (item 45)") { t in
            let link = LinkHearing(startedAt: at(0))
            t.expectEqual(link.state(now: at(1)), .connecting)
        },

        TestCase("the next moment to look again: the end of the blip, then the end of the minute") { t in
            var link = LinkHearing(startedAt: at(0))
            link.heard(true, at: at(1))
            t.expectNil(link.nextChange(now: at(2)), "heard: nothing to wait for")
            link.heard(false, at: at(10))
            t.expectEqual(link.nextChange(now: at(11)), at(10 + LinkHearing.blip))
            t.expectEqual(link.nextChange(now: at(10 + LinkHearing.blip + 1)), at(10 + LinkHearing.grace))
            t.expectNil(link.nextChange(now: at(10 + LinkHearing.grace + 1)), "silent: nothing more to wait for")
        },

        TestCase("what the Hub shows follows the hearing: healthy through a blip, «can't check» only past the minute, cleared when heard") { t in
            var shown = LinkShown(startedAt: at(0))
            var said = shown.settle(now: at(0))
            t.expectEqual(said.connecting, true, "launch: connecting")
            t.expectEqual(said.healthy, false)
            shown.heard(true, at: at(1))
            said = shown.settle(now: at(1))
            t.expectEqual([said.connecting, said.healthy], [false, true])
            shown.heard(false, at: at(10))
            said = shown.settle(now: at(13))
            t.expectEqual([said.connecting, said.healthy], [false, true], "a late reply: the machine still answers")
            t.expectNil(said.cantCheck, "and nothing about the Inbox changes")
            said = shown.settle(now: at(10 + LinkHearing.blip + 1))
            t.expectEqual([said.connecting, said.healthy], [true, false], "past the blip: connecting")
            said = shown.settle(now: at(10 + LinkHearing.grace + 1))
            t.expectEqual(said.cantCheck, true, "past the minute: the Inbox can't check")
            said = shown.settle(now: at(10 + LinkHearing.grace + 2))
            t.expectNil(said.cantCheck, "said once")
            shown.heard(true, at: at(80))
            said = shown.settle(now: at(80))
            t.expectEqual([said.connecting, said.healthy], [false, true])
            t.expectEqual(said.cantCheck, false, "heard again: the «can't check» this link put on the Inbox goes at once")
        },

        TestCase("an Inbox that arrives after the link went silent is its own word: hearing again does not overwrite it") { t in
            var shown = LinkShown(startedAt: at(0))
            shown.heard(true, at: at(1))
            shown.heard(false, at: at(2))
            _ = shown.settle(now: at(2 + LinkHearing.grace + 1))
            shown.inboxArrived()
            shown.heard(true, at: at(90))
            t.expectNil(shown.settle(now: at(90)).cantCheck, "the new Inbox said it; the link has nothing to take back")
        },
    ])
}
