import Foundation
import LampBoardCore

/// This machine's part of the Today page (D4): the day's readings, read from
/// the folder a node's own jobs write into, for `v1` (`today`), the Mac's link
/// and `lampd today`. Nothing here rings or writes: the readings are read where
/// they lie, and a day without a file is a page without readings.
public enum NodeToday {

    /// The readings folder: the configuration's `readings` (absolute, or under
    /// the home), else `~/.local/state/lampboard-readings` under the home —
    /// `LAMPBOARD_HOME`'s in the checks.
    public static func folder(paths: LampDPaths, config: LampDConfig) -> String {
        guard let configured = config.readings else { return paths.home + "/" + TodayReadings.defaultFolder }
        return configured.hasPrefix("/") ? configured : paths.home + "/" + configured
    }

    /// The day's readings as they travel.
    public static func payload(folder: String, at now: Date, timeZone: TimeZone = .current) -> TodayJSON.Payload {
        TodayJSON.payload(TodayReadings.read(folder: folder, at: now, timeZone: timeZone), at: now, timeZone: timeZone)
    }

    /// What changes when the readings do: the day, and the file's size and age.
    public static func signature(folder: String, at now: Date, timeZone: TimeZone = .current) -> String {
        let name = TodayReadings.fileName(for: now, timeZone: timeZone)
        let attributes = try? FileManager.default.attributesOfItem(atPath: (folder as NSString).appendingPathComponent(name))
        let size = (attributes?[.size] as? NSNumber)?.intValue ?? -1
        let modified = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(name):\(size):\(modified)"
    }

    /// The whole page as `lampd today` prints it: the readings, this machine's
    /// Inbox and its sessions. Only the sections that have something.
    public static func page(paths: LampDPaths, config: LampDConfig, rows: [V1Row], at now: Date,
                            timeZone: TimeZone = .current) -> (today: Today, skipped: Int) {
        let readings = TodayReadings.read(folder: folder(paths: paths, config: config), at: now, timeZone: timeZone)
        let beat = (try? FileManager.default.attributesOfItem(atPath: paths.rowsFile)[.modificationDate]) as? Date
        let inbox = RegistroInboxJSON.payload(RegistroInbox(state: RegistroStore(paths: paths).state(),
                                                            context: .init(now: now, heartbeat: beat)))
        let today = Today(.init(now: now, timeZone: timeZone, readings: readings.readings, inbox: inbox,
                                sessions: rows.map { Today.Session($0.session) }))
        return (today, readings.skipped)
    }

    /// `lampd today`: one line each, the sections only when they hold something.
    public static func text(_ today: Today, skipped: Int) -> String {
        var lines = [today.date, today.headline]
        if let weather = today.weather { lines.append(weather.text) }
        if !today.toRead.isEmpty || today.listen != nil {
            lines.append("")
            lines.append("TO READ (\(today.toReadSource))")
            for line in today.toRead { lines.append("  \(line.text)" + (line.meta.map { "  [\($0)]" } ?? "")) }
            if let link = today.digestLink { lines.append("  Open the digest: \(link)") }
            if let listen = today.listen, let link = listen.link { lines.append("  \(listen.text): \(link)") }
        }
        if !today.sinceYesterday.isEmpty {
            lines.append("")
            lines.append("SINCE YESTERDAY (from your agents)")
            for line in today.sinceYesterday { lines.append("  \(line.text)" + (line.meta.map { "  [\($0)]" } ?? "")) }
        }
        if !today.leftOff.isEmpty {
            lines.append("")
            lines.append("WHERE YOU LEFT OFF (from your sessions)")
            for left in today.leftOff { lines.append("  \(left.name)  \(left.time)  \(left.words)") }
        }
        if skipped > 0 {
            lines.append("")
            lines.append("\(skipped) reading\(skipped == 1 ? "" : "s") skipped: not a {title, kind, text, link}")
        }
        return lines.joined(separator: "\n")
    }
}
