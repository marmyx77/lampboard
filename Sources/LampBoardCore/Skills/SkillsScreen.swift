import Foundation

/// The Skills pages (parity mock 7): the list, one skill, and what can be done
/// with it on the machine that keeps it. Pure.
public struct SkillsMachine: Sendable, Equatable {
    public var host: String
    public var wire: SkillsWire?
    public var reachable: Bool
    public init(host: String, wire: SkillsWire?, reachable: Bool) {
        self.host = host; self.wire = wire; self.reachable = reachable
    }
    public func far(_ now: Date) -> Bool { !reachable || (wire.map { now.timeIntervalSince($0.at) > RecurringMachine.staleAfter } ?? false) }
}

public enum SkillsScreen {

    public typealias Note = RecurringList.Note

    /// How a skill stands against where it came from, as far as is known now.
    public enum Standing: String, Sendable, Equatable { case fine, update, gone, missing }

    public struct Row: Sendable, Equatable, Identifiable {
        public var id: String
        public var name: String
        public var sub: String
        /// The tag on the right, or the version.
        public var tag: String?
        public var tone: RecurringWords.Tone
        public var version: String
    }

    /// - Parameter known: what asking said of each origin.
    public static func rows(_ m: SkillsMachine, query: String, known: [String: Standing] = [:]) -> [Row] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return (m.wire?.skills ?? []).filter { q.isEmpty || ($0.slug + $0.name + $0.description).lowercased().contains(q) }.map { s in
            let (tag, tone) = tag(s, known[s.id])
            return Row(id: s.id, name: s.slug, sub: s.description + (s.usedBy.isEmpty ? "" : " · used by \(roles(s).joined(separator: ", "))"),
                       tag: tag, tone: tone, version: "version \(s.version)")
        }
    }

    static func tag(_ s: SkillWire, _ standing: Standing?) -> (String?, RecurringWords.Tone) {
        if !s.available { return ("Not available", .bad) }
        switch standing {
        case .update?: return ("Update", .plain)
        case .gone?: return ("Source is gone", .bad)
        default: return (nil, .plain)
        }
    }

    /// The roles that have it, in words: their names alone when one project has them.
    public static func roles(_ s: SkillWire) -> [String] {
        let projects = Set(s.usedBy.compactMap { $0.split(separator: "/").first })
        return s.usedBy.map { projects.count > 1 ? $0 : String($0.split(separator: "/").last ?? "") }
    }

    public static func from(_ s: SkillWire) -> String {
        switch s.source {
        case "carried": return "LampBoard"
        case "made": return "you"
        case "fork": return "your copy"
        case "zip": return "a file"
        case "folder": return "a folder"
        default: return (s.locator ?? "a repository") + (s.commit.map { ", fixed at \($0.prefix(4))" } ?? "")
        }
    }

    public static func notes(_ m: SkillsMachine, now: Date, here: TimeZone) -> [Note] {
        guard let wire = m.wire else { return m.reachable ? [] : [Note(tone: .warn, icon: .off, title: "\(m.host) does not answer", text: "Its skills are there.")] }
        if wire.broken != nil { return [Note(tone: .bad, icon: .know, title: "The skills of \(m.host) could not be read", text: "Nothing in them was changed.", again: true)] }
        if m.far(now) { return [Note(tone: .warn, icon: .off, title: "As of \(RecurringWords.time(wire.at, zone: here))", text: "Changes wait until \(m.host) answers.")] }
        return []
    }

    /// What one skill's page says over its text.
    public static func notes(_ s: SkillWire, _ standing: Standing?) -> [Note] {
        var out: [Note] = []
        if !s.available {
            out.append(Note(tone: .warn, icon: .know, title: "Its files are not there, or are not what they were", text: "They can be put back from where they came."))
        }
        switch standing {
        case .update?: out.append(Note(tone: .plain, icon: .loop, title: "An update is out", text: "It is looked at again before it comes in."))
        case .gone?: out.append(Note(tone: .bad, icon: .know, title: "Its source is gone", text: "The copy here is used as it is. It cannot be updated."))
        default: break
        }
        return out
    }

    public static func why(_ m: SkillsMachine, _ verb: SkillAsk.Verb, now: Date) -> String? {
        if m.far(now) { return "\(m.host) does not answer now" }
        return m.wire?.does(verb) == true ? nil : "lampd on \(m.host) does not do this yet"
    }

    /// Why its text cannot be changed here.
    public static func fixed(_ s: SkillWire) -> String? { s.mine ? nil : "It comes from \(from(s)): make a copy of yours to change it" }

    /// The three lines of a look: text alone, no keys, nothing run from outside.
    public struct Check: Sendable, Equatable {
        public var fine: Bool
        public var words: String
        public var detail: String
        public init(fine: Bool, words: String, detail: String = "") { self.fine = fine; self.words = words; self.detail = detail }
    }
    public static func checks(_ findings: [SkillAnswer.Finding]) -> [Check] {
        if findings.isEmpty { return [Check(fine: true, words: "Nothing in it stops it")] }
        return findings.map { f in
            Check(fine: !f.stops, words: f.words, detail: (f.place ?? "") + (f.stops ? (f.place == nil ? "" : ". ") + "It cannot be added." : ""))
        }
    }
    public static func passes(_ findings: [SkillAnswer.Finding]) -> Bool { !findings.contains(where: \.stops) }

    /// «3 found in ~/work/shop»: the new ones are chosen.
    public static func chosen(_ found: [SkillAnswer.Found]) -> Set<String> { Set(found.filter { $0.state == "new" }.map(\.folder)) }
    public static func said(_ f: SkillAnswer.Found) -> String {
        switch f.state {
        case "kept": return "already kept"
        case "carried": return "comes with LampBoard"
        case "conflict": return "another has this name"
        default: return (f.folder as NSString).deletingLastPathComponent
        }
    }
}
