import Foundation

/// What a role may do and what it may spend, as the sidecar says them: an older sidecar is
/// put back with those of now (D270).
public enum TeamLimits {

    public struct Unkept: Error, CustomStringConvertible {
        public let description = "what the team's roles may do and may spend could not be kept as they are now, and a restore does not change it: mend the team first, or put back one path at a time (--path)"
    }

    /// The sidecar with each role's permissions and cap, and the team's budget, as they are
    /// in the team of now; a role the team does not have now comes back denied.
    /// - Parameter read: the team as it would be with a sidecar.
    public static func kept(of now: TeamPackage?, in sidecar: String, read: (String) -> TeamPackage?) throws -> String {
        guard let then = read(sidecar) else { return sidecar }
        // Nothing says what they are now: none is said to be more than nothing.
        guard let now else { throw Unkept() }
        var wanted = then
        wanted.budget = now.budget
        wanted.roles = then.roles.map { role in
            var role = role
            role.settings.permissions = now.role(role.slug)?.settings.permissions ?? .deny
            if let there = now.role(role.slug) { role.settings.tokens = there.settings.tokens }
            // One that only checks now stays so; one that works does not become one by it (D383).
            if let there = now.role(role.slug) { role.settings.check = there.settings.check }
            return role
        }
        if wanted == then { return sidecar }
        for text in [edited(sidecar, from: then, to: wanted), TeamWriter.sidecar(wanted)] {
            if let text, read(text) == wanted { return text }
        }
        throw Unkept()
    }

    /// The same lines, with those that differ: what a person wrote in it stays.
    static func edited(_ sidecar: String, from: TeamPackage, to: TeamPackage) -> String? {
        var lines = sidecar.components(separatedBy: "\n")
        func set(_ key: String, _ value: String?, in range: Range<Int>, indent: String) -> Int {
            let at = range.first { lines[$0].hasPrefix(indent + key + ":") }
            switch (at, value) {
            case (let at?, let value?): lines[at] = "\(indent)\(key): \(value)"; return 0
            case (let at?, nil): lines.remove(at: at); return -1
            case (nil, let value?): lines.insert("\(indent)\(key): \(value)", at: range.upperBound); return 1
            case (nil, nil): return 0
            }
        }
        if from.budget != to.budget {
            let end = lines.firstIndex { $0.hasPrefix("roles:") } ?? lines.count
            _ = set("budget", to.budget.map(String.init), in: 0..<end, indent: "")
        }
        for role in to.roles {
            guard let was = from.role(role.slug), was.settings != role.settings else { continue }
            guard let head = lines.firstIndex(of: "  \(role.slug):") else { return nil }
            var end = head + 1
            while end < lines.count, lines[end].hasPrefix("    ") { end += 1 }
            if was.settings.permissions != role.settings.permissions {
                end += set("permissions", role.settings.permissions == .deny ? nil : role.settings.permissions.rawValue, in: (head + 1)..<end, indent: "    ")
            }
            if was.settings.tokens != role.settings.tokens { end += set("tokens", role.settings.tokens.map(String.init), in: (head + 1)..<end, indent: "    ") }
            if was.settings.check != role.settings.check { _ = set("check", role.settings.check ? "true" : nil, in: (head + 1)..<end, indent: "    ") }
        }
        return lines.joined(separator: "\n")
    }
}
