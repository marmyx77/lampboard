import Foundation

/// The last notifications the extension dressed, in the App Group: what the
/// checks read from outside the simulator (`simctl get_app_container … groups`)
/// and what Settings › Notifications shows as «last received». Only the
/// verdict, the event's category and the time: never a title or a body.
enum PushLog {
    struct Entry: Codable, Equatable {
        let verdict: String
        let category: String
        let level: String
        let badge: Int?
        let quiet: Bool
        let at: Date
    }

    static let limit = 50

    static func url(_ vault: PushVault = .shared()) -> URL { vault.directory.appendingPathComponent("push-log.json") }

    static func write(_ dressing: PushDressing, vault: PushVault = .shared(), at now: Date = Date()) {
        var entries = read(vault)
        entries.append(Entry(verdict: dressing.verdict, category: dressing.category, level: dressing.level.rawValue,
                             badge: dressing.badge, quiet: !dressing.sound, at: now))
        if entries.count > limit { entries.removeFirst(entries.count - limit) }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try? FileManager.default.createDirectory(at: vault.directory, withIntermediateDirectories: true)
        try? encoder.encode(entries).write(to: url(vault), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func read(_ vault: PushVault = .shared()) -> [Entry] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? Data(contentsOf: url(vault))).flatMap { try? decoder.decode([Entry].self, from: $0) } ?? []
    }
}
