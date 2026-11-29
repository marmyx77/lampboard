import Foundation

/// «Language agents write to you in», as the settings offer it: the same as this
/// Mac, or a language (docs/10, The language).
public struct AgentLanguage: Sendable, Equatable {

    public struct Choice: Sendable, Equatable {
        public var value: String
        public var label: String
        public init(value: String, label: String) {
            self.value = value
            self.label = label
        }
    }

    /// The choices: this Mac's own, then the languages the person reads, English
    /// always among them, and the one chosen if it is another.
    /// - Parameter preferred: the Mac's languages, the first its own.
    public static func choices(preferred: [String], chosen: String) -> [Choice] {
        let own = preferred.first.map(base) ?? "en"
        var out = [Choice(value: ItemLanguage.system, label: "Same as this Mac (\(ItemLanguage.name(own)))")]
        for tag in preferred.map(base) + ["en"] + (chosen == ItemLanguage.system ? [] : [chosen])
        where ItemLanguage.isTag(tag) && !out.contains(where: { $0.value == tag }) {
            out.append(Choice(value: tag, label: native(tag)))
        }
        return out
    }

    /// The language without its country: «it-IT» is Italian. A script stays.
    static func base(_ tag: String) -> String {
        let parts = tag.split(separator: "-").map(String.init)
        guard let first = parts.first else { return tag }
        if parts.count > 1, parts[1].count == 4 { return first + "-" + parts[1] }
        return first
    }

    /// The language in its own words: «Italiano».
    static func native(_ tag: String) -> String {
        let name = Locale(identifier: tag).localizedString(forIdentifier: tag) ?? tag
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    /// Between this Mac's choice and a machine's, the one written last; at a tie,
    /// this Mac's. Nil when neither ever chose.
    public static func newer(_ mine: RowPreferences.Stamped<String>?, _ theirs: RowPreferences.Stamped<String>?) -> RowPreferences.Stamped<String>? {
        guard let theirs else { return mine }
        guard let mine else { return theirs }
        return theirs.at > mine.at ? theirs : mine
    }

    /// Whether a machine has to be told this Mac's choice: it has none, or an older
    /// one that says something else.
    public static func tells(_ mine: RowPreferences.Stamped<String>?, machine: RowPreferences.Stamped<String>?) -> Bool {
        guard let mine else { return false }
        guard let machine else { return true }
        return machine.at < mine.at && machine.value != mine.value
    }
}
