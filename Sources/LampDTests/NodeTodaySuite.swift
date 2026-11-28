import Foundation
import LampBoardCore
import LampDKit
import TestKit

/// This machine's part of the Today page (D4): the day's readings read from
/// their folder, served over `v1`, sent on the Mac's link, printed by `lampd
/// today`. Example readings only, written here.
enum NodeTodaySuite {

    static let utc = TimeZone(identifier: "UTC")!
    /// 2027-01-15, the fixtures' day.
    static let now = F.t0

    static let file = """
    [{"title":"Morning digest","kind":"digest","text":"The harbour reopens on Monday. Two cranes are back.\\n\\nA bridge closes for a week. Detours are signed.","link":"https://example.com/digest"},
     {"title":"Daily episode","kind":"episode","text":"12 min, the day in brief","link":"https://example.com/e.mp3"},
     {"title":"Weather","kind":"weather","text":"6° clear, wind from the north","link":null},
     {"title":"Broken","kind":"digest","text":7}]
    """

    static func write(_ text: String, in folder: String, day: Date = now) {
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let path = (folder as NSString).appendingPathComponent(TodayReadings.fileName(for: day, timeZone: .current))
        _ = FileManager.default.createFile(atPath: path, contents: Data(text.utf8))
    }

    static func defaultFolder(_ paths: LampDPaths) -> String { NodeToday.folder(paths: paths, config: LampDConfig()) }

    static let suite = TestSuite("lampd: the Today page's readings", [

        TestCase("The folder is the home's .local/state/lampboard-readings, or the one the configuration names") { t in
            let paths = F.home("today-folder")
            defer { F.remove(paths) }
            t.expectEqual(defaultFolder(paths), paths.home + "/.local/state/lampboard-readings", "under LAMPBOARD_HOME")
            var config = LampDConfig()
            config.readings = "notes/readings"
            t.expectEqual(NodeToday.folder(paths: paths, config: config), paths.home + "/notes/readings", "relative: under the home")
            config.readings = "/srv/readings"
            t.expectEqual(NodeToday.folder(paths: paths, config: config), "/srv/readings", "absolute: as it is")
            try? FileManager.default.createDirectory(atPath: paths.configDirectory, withIntermediateDirectories: true)
            _ = FileManager.default.createFile(atPath: paths.configFile, contents: Data(#"{"readings":"daily"}"#.utf8))
            t.expectEqual(LampDConfig.load(paths.configFile).config.readings, "daily", "read from the configuration")
            _ = FileManager.default.createFile(atPath: paths.configFile, contents: Data(#"{"readings":42}"#.utf8))
            let bad = LampDConfig.load(paths.configFile)
            t.expectNil(bad.config.readings, "a folder that is not a path keeps the default")
            t.expect(bad.problem?.contains("readings") == true, "and is said: \(bad.problem ?? "")")
        },

        TestCase("A day without its file is no readings, never an error; a malformed entry is skipped and counted") { t in
            let paths = F.home("today-read")
            defer { F.remove(paths) }
            let source = F.source(paths)
            t.expectEqual(source.today(at: now)?.readings, [], "no file: no readings")
            t.expectEqual(source.today(at: now)?.skipped, 0, "and nothing counted")
            write("this is not JSON", in: defaultFolder(paths))
            t.expectEqual(source.today(at: now)?.readings, [], "an unreadable file: no readings")
            write(file, in: defaultFolder(paths))
            let today = source.today(at: now)
            t.expectEqual(today?.readings.map(\.kind), ["digest", "episode", "weather"], "the three readings")
            t.expectEqual(today?.skipped, 1, "the broken one counted")
            t.expectEqual(today?.day, TodayReadings.day(now, timeZone: .current), "the machine's day")
            let tomorrow = source.today(at: now + 86_400)
            t.expectEqual(tomorrow?.readings, [], "yesterday's file is not today's")
        },

        TestCase("Over v1 the read key asks for today and gets the readings, versioned") { t in
            let paths = F.home("today-v1")
            defer { F.remove(paths) }
            write(file, in: defaultFolder(paths))
            var service = V1Service(source: F.source(paths), peer: V1Peer(device: "phone", role: .read))
            func ask(_ message: V1ClientMessage) -> [V1ServerMessage] {
                let bytes = service.receive(V1Frame.encode((try? V1Codec.encode(message)) ?? []), at: now)
                var reader = V1FrameReader()
                reader.push(bytes)
                var out: [V1ServerMessage] = []
                while let frame = try? reader.next() { if let reply = try? V1Codec.decodeReply(frame) { out.append(reply) } }
                return out
            }
            _ = ask(V1ClientMessage(id: 1, .hello(protocol: V1Protocol.version, client: "test")))
            let replies = ask(V1ClientMessage(id: 2, .today))
            guard case .today(let payload)? = replies.first?.reply else { return t.fail("no today reply: \(replies)") }
            t.expectEqual(replies.first?.re, 2, "the answer to the request")
            t.expectEqual(payload.readings.count, 3, "the readings")
            t.expectEqual(payload.version, TodayJSON.version, "versioned")
        },

        TestCase("The Mac's link carries the readings once, then only when the file changes") { t in
            let paths = F.home("today-link")
            defer { F.remove(paths) }
            var lines: [String] = []
            let client = MacLinkClient(paths: paths) { line in lines.append(line); return true }
            func todays() -> [TodayJSON.Payload] {
                lines.compactMap { MacNodeLink.decode(NodeToMac.self, $0)?.today }
            }
            client.beat(at: now)
            t.expectEqual(todays().count, 1, "the first beat sends what there is")
            t.expectEqual(todays().last?.readings, [], "no file yet: no readings, said as such")
            client.beat(at: now + 1)
            t.expectEqual(todays().count, 1, "unchanged: not sent again")
            write(file, in: defaultFolder(paths))
            client.beat(at: now + 2)
            t.expectEqual(todays().count, 2, "the file came: sent")
            t.expectEqual(todays().last?.readings.count, 3, "with its readings")
            client.beat(at: now + 2 + 301)
            t.expectEqual(todays().count, 3, "unchanged for five minutes: sent again")
        },

        TestCase("lampd today prints only the sections that hold something, and counts what it skipped") { t in
            let paths = F.home("today-text")
            defer { F.remove(paths) }
            let empty = NodeToday.page(paths: paths, config: LampDConfig(), rows: [], at: now, timeZone: utc)
            let bare = NodeToday.text(empty.today, skipped: empty.skipped)
            t.expect(!bare.contains("TO READ"), "no readings: no section")
            t.expect(!bare.contains("WHERE YOU LEFT OFF"), "no sessions: no section")
            t.expect(!bare.contains("skipped"), "nothing skipped: not said")
            write(file, in: defaultFolder(paths))
            let full = NodeToday.page(paths: paths, config: LampDConfig(), rows: [], at: now, timeZone: .current)
            let text = NodeToday.text(full.today, skipped: full.skipped)
            t.expect(text.contains("TO READ (from your digest)"), text)
            t.expect(text.contains("  The harbour reopens on Monday  [Digest]"), text)
            t.expect(text.contains("Listen · 12 min: https://example.com/e.mp3"), text)
            t.expect(text.contains("6° clear, wind from the north"), text)
            t.expect(text.contains("1 reading skipped"), text)
        },
    ])
}
