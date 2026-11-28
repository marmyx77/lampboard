import Foundation

/// One reading a machine leaves for the person's day (D4): a digest, an
/// episode, the weather. Not an item: it asks nothing, never rings, and is gone
/// at midnight with the file of its day.
///
/// A node writes them, as a JSON array of `{title, kind, text, link|null}`, to
/// `<readings folder>/<YYYY-MM-DD>.json`. The text may be in any language; the
/// page shows it as it came.
public struct TodayReading: Codable, Sendable, Equatable, Hashable {
    public var title: String
    /// `digest`, `episode`, `weather`, or any other word: an unknown kind is a
    /// thing to read.
    public var kind: String
    public var text: String
    /// `https` or `http` only; `nil` while there is none (an episode not ready yet).
    public var link: String?

    public init(title: String, kind: String, text: String, link: String? = nil) {
        self.title = title
        self.kind = kind
        self.text = text
        self.link = link
    }
}

/// The readings file of a day, read: what it holds, and how many entries it
/// skipped. A missing or unreadable file is no readings at all, never an error
/// line on the page.
public enum TodayReadings {

    public struct Parsed: Sendable, Equatable {
        public var readings: [TodayReading]
        /// Entries that were not a `{title, kind, text, link}`, passed over.
        public var skipped: Int
        public init(readings: [TodayReading] = [], skipped: Int = 0) {
            self.readings = readings
            self.skipped = skipped
        }
    }

    /// A file larger than this is not read: a reading is a page, not a book,
    /// and the whole of it travels on one line of the Mac's link.
    public static let maxFileBytes = 256 * 1024
    /// Entries past this many are skipped and counted.
    public static let maxEntries = 30
    public static let maxTitle = 200
    public static let maxText = 8_000

    /// The folder's default, under the home: `~/.local/state/lampboard-readings`.
    public static let defaultFolder = ".local/state/lampboard-readings"

    /// `2026-11-28.json` for a moment, in the machine's time zone: the day's file.
    public static func fileName(for date: Date, timeZone: TimeZone) -> String {
        day(date, timeZone: timeZone) + ".json"
    }

    /// `2026-11-28`, with the Gregorian calendar whatever the person's.
    public static func day(_ date: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// The day's readings in `folder`, or none when the file is not there or
    /// cannot be read.
    public static func read(folder: String, at now: Date, timeZone: TimeZone) -> Parsed {
        let path = (folder as NSString).appendingPathComponent(fileName(for: now, timeZone: timeZone))
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              (attributes[.type] as? FileAttributeType) == .typeRegular,
              let size = (attributes[.size] as? NSNumber)?.intValue, size <= maxFileBytes,
              let data = FileManager.default.contents(atPath: path) else { return Parsed() }
        return parse(data)
    }

    /// The entries of a file's bytes. Not a JSON array: nothing, uncounted (the
    /// file is unreadable, not its entries). An entry that is not a reading is
    /// skipped and counted.
    public static func parse(_ data: Data) -> Parsed {
        guard data.count <= maxFileBytes,
              let array = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else { return Parsed() }
        var out = Parsed()
        for element in array {
            guard out.readings.count < maxEntries, let reading = entry(element) else {
                out.skipped += 1
                continue
            }
            out.readings.append(reading)
        }
        return out
    }

    /// One entry, checked: a title and a kind that are words, a text, and a
    /// link that is a web address or null.
    static func entry(_ element: Any) -> TodayReading? {
        guard let object = element as? [String: Any],
              let title = (object["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let kind = (object["kind"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              let text = object["text"] as? String,
              !title.isEmpty, title.count <= maxTitle, text.count <= maxText,
              !kind.isEmpty, kind.count <= 32, kind.allSatisfy({ $0.isLetter || $0 == "-" || $0 == "_" }) else { return nil }
        var link: String?
        switch object["link"] {
        case nil, is NSNull: link = nil
        case let text as String:
            guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
                  url.host?.isEmpty == false else { return nil }
            link = text
        default: return nil
        }
        return TodayReading(title: title, kind: kind, text: text, link: link)
    }
}

/// The day's readings as they travel, from a machine to the Mac and the phone:
/// over `v1` (`today`) and on the Mac's link, as the Inbox does. Versioned: a
/// reader skips a payload of a newer version rather than misread it.
public enum TodayJSON {

    public static let version = 1

    public struct Payload: Codable, Sendable, Equatable {
        public var version: Int
        /// The machine's day, `YYYY-MM-DD`: the readings are that day's.
        public var day: String
        public var readings: [TodayReading]
        public var skipped: Int

        public init(version: Int = TodayJSON.version, day: String, readings: [TodayReading], skipped: Int = 0) {
            self.version = version
            self.day = day
            self.readings = readings
            self.skipped = skipped
        }
    }

    public static func payload(_ parsed: TodayReadings.Parsed, at now: Date, timeZone: TimeZone) -> Payload {
        Payload(day: TodayReadings.day(now, timeZone: timeZone), readings: parsed.readings, skipped: parsed.skipped)
    }

    /// Several machines' readings as one: each machine's in the order of its
    /// name, the skipped added. A payload of a newer version, or of a day that
    /// is not the latest one, is left out: yesterday's readings are gone.
    public static func merge(_ payloads: [String: Payload]) -> Payload? {
        let known = payloads.filter { $0.value.version <= version }
        guard let day = known.values.map(\.day).max() else { return nil }
        var merged = Payload(day: day, readings: [], skipped: 0)
        for host in known.keys.sorted() where known[host]!.day == day {
            merged.readings += known[host]!.readings
            merged.skipped += known[host]!.skipped
        }
        return merged
    }

    public static func encode(_ payload: Payload) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(payload) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}
