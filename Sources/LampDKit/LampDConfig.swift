import Foundation
import LampBoardCore

/// What the person may set for `lampd`, in `~/.config/lampd/config.json`.
///
/// Small on purpose, and every key optional: a missing file is the defaults,
/// and a key this build does not know is ignored rather than refused, so a
/// configuration written by a newer `lampd` does not stop an older one.
public struct LampDConfig: Equatable, Sendable {
    /// The name the machine goes by on the phone. Never the host name: real
    /// host names carry personal data (S-P), so the default says only what it is.
    public var name: String
    /// Seconds between two looks at Claude Code's files.
    public var probeInterval: TimeInterval
    /// Whether the service asks the usage service for this machine's allowance
    /// on its own. Off by default: it is the one request `lampd` would make to
    /// anything but the push relay, and ADR-65 point 10 names only the relay.
    /// `lampd usage` asks once, when the person runs it.
    public var allowance: Bool
    /// Whether the contract timer may run the live probe with Claude Code
    /// (Q22): it starts real sessions, so it stays off until it is turned on.
    public var contractLive: Bool
    /// Whether the service sends notifications through the push relay (W4).
    public var notifications: Bool
    /// The push relay: the public one unless a check points at its own.
    public var relay: URL
    /// Whether the service keeps the Registro by itself (ADR-69, D191): the
    /// net over the transcripts and the rules of time, every two minutes. Off
    /// until the person turns it on; `lampd item` and `lampd collect` work
    /// either way.
    public var registro: Bool
    /// The minimal executor (§13 step 6): at a deadline, a frozen act the rule
    /// calls reversible runs, in the projects named in `deadlines` only. Off.
    public var executor: Bool
    public var deadlines: Set<String>
    /// The full executor's teams (§13 steps 7–8): with `executor` on, the
    /// Registro's round wakes the Org chart directors of these projects only.
    public var teams: Set<String>
    /// The executor's caps (`ExecutorCaps`), from the `caps` object.
    public var caps: ExecutorCaps.Settings
    /// The Today page's readings folder (D4): absolute, or under the home;
    /// `nil` for `~/.local/state/lampboard-readings`.
    public var readings: String?
    /// The person's own agents, offered beside the known ones when a session
    /// starts here (r5.3 §21): `"agents": [{"name": "…", "command": "…"}]`.
    public var agents: [SessionAgent]
    /// The private origins an agent may be asked at (D265), whole:
    /// `"agentOrigins": ["http://127.0.0.1:3100"]`. Public ones need no leave.
    public var agentOrigins: Set<String> = []
    /// Whether an item that lacks its kind's format is marked (`warn`) or refused
    /// (`enforce`): a warning, until the person turns it on.
    public var itemFormat: ItemFormat.Mode = .warn
    /// The hosts of pull requests besides github.com that `gh` is asked of (A-W08).
    public var pullRequestHosts: [String] = []
    /// What an agent asks the person is written in plain, short English (A-M18); off as it comes.
    public var plainWords = false
    /// Ask-first actions (A-I30): a run may ask the person to approve one call, which lampd then
    /// runs once; off as it comes, and only the person turns it on.
    public var askFirst = false
    /// Where calls from outside reach the routines (R08, `RoutineDoor`): an IPv4
    /// address and a port, `"192.0.2.7:31010"`. nil, the default: only this
    /// machine can call a routine, on lampd's loopback port.
    public var routineCalls: String?

    public static let defaultName = "Linux"
    public static let defaultProbeInterval: TimeInterval = 5

    public init(name: String = defaultName, probeInterval: TimeInterval = defaultProbeInterval,
                allowance: Bool = false, contractLive: Bool = false, notifications: Bool = true,
                relay: URL = RelayClient.production, registro: Bool = false, executor: Bool = false,
                deadlines: Set<String> = [], teams: Set<String> = [], caps: ExecutorCaps.Settings = .init(),
                agents: [SessionAgent] = []) {
        self.name = name
        self.probeInterval = probeInterval
        self.allowance = allowance
        self.contractLive = contractLive
        self.notifications = notifications
        self.relay = relay
        self.registro = registro
        self.executor = executor
        self.deadlines = deadlines
        self.teams = teams
        self.caps = caps
        self.agents = agents
    }

    /// The configuration in `path`, the defaults when there is none, and a
    /// sentence when there is one that cannot be read.
    public static func load(_ path: String) -> (config: LampDConfig, problem: String?) {
        guard let data = FileManager.default.contents(atPath: path) else { return (LampDConfig(), nil) }
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return (LampDConfig(), "\(path) is not a JSON object: the defaults are in use")
        }
        var config = LampDConfig()
        var problems: [String] = []
        if let name = object["name"] as? String {
            if let checked = validName(name) { config.name = checked } else { problems.append("name") }
        }
        if let interval = (object["probeInterval"] as? NSNumber)?.doubleValue {
            if (1...60).contains(interval) { config.probeInterval = interval } else { problems.append("probeInterval") }
        }
        if let allowance = object["allowance"] as? Bool { config.allowance = allowance }
        if let live = object["contractLive"] as? Bool { config.contractLive = live }
        if let notifications = object["notifications"] as? Bool { config.notifications = notifications }
        if let registro = object["registro"] as? Bool { config.registro = registro }
        if let executor = object["executor"] as? Bool { config.executor = executor }
        if let deadlines = object["deadlines"] as? [String] { config.deadlines = Set(deadlines) }
        if let teams = object["teams"] {
            if let list = teams as? [String] { config.teams = Set(list) } else { problems.append("teams") }
        }
        if let caps = object["caps"] {
            if let table = caps as? [String: Any] {
                let (settings, refused) = ExecutorCaps.Settings.read(table)
                config.caps = settings
                problems += refused
            } else {
                problems.append("caps")
            }
        }
        if let readings = object["readings"] {
            if let folder = readings as? String, !folder.trimmed.isEmpty, folder.count <= 1024,
               !V1Validation.hasControlCharacters(folder) {
                config.readings = folder.trimmed
            } else {
                problems.append("readings")
            }
        }
        if let origins = object["agentOrigins"] {
            let given = (origins as? [Any])?.compactMap { $0 as? String }
            config.agentOrigins = AgentAddress.origins(given ?? [])
            if given == nil || given?.count != (origins as? [Any])?.count || config.agentOrigins.count != Set(given ?? []).count { problems.append("agentOrigins") }
        }
        if let agents = object["agents"] {
            let read = Self.agents(agents)
            config.agents = read.agents
            if read.refused { problems.append("agents") }
        }
        if let door = object["routineCalls"] {
            if let text = door as? String, RoutineDoor.address(text) != nil { config.routineCalls = text.trimmingCharacters(in: .whitespaces) } else if !(door is NSNull) { problems.append("routineCalls") }
        }
        if let hosts = object["pullRequestHosts"] {
            if let named = hosts as? [String], named.allSatisfy({ !$0.isEmpty && !$0.contains("/") }) { config.pullRequestHosts = named } else { problems.append("pullRequestHosts") }
        }
        if let plain = object["plainWords"] {
            if let on = plain as? Bool { config.plainWords = on } else { problems.append("plainWords") }
        }
        if let ask = object["askFirst"] {
            if let on = ask as? Bool { config.askFirst = on } else { problems.append("askFirst") }
        }
        if let mode = object["itemFormat"] {
            if let known = (mode as? String).flatMap(ItemFormat.Mode.init(rawValue:)) { config.itemFormat = known } else { problems.append("itemFormat") }
        }
        if let relay = object["relay"] as? String {
            if let url = validRelay(relay) { config.relay = url } else { problems.append("relay") }
        }
        let problem = problems.isEmpty ? nil : "\(path): \(problems.joined(separator: ", ")) not valid, the default is in use"
        return (config, problem)
    }

    /// The person's agents in the configuration: each a name and a command
    /// line, checked as `SessionAgent.command` checks them; whether any was
    /// not one, so the problem is said rather than the entry quietly lost.
    static func agents(_ value: Any) -> (agents: [SessionAgent], refused: Bool) {
        guard let entries = value as? [Any] else { return ([], true) }
        var agents: [SessionAgent] = []
        var refused = false
        for entry in entries {
            guard let object = entry as? [String: Any], let name = object["name"] as? String,
                  let line = object["command"] as? String, let agent = SessionAgent.command(name: name, line: line),
                  !agents.contains(where: { $0.id == agent.id })
            else { refused = true; continue }
            agents.append(agent)
        }
        return (agents, refused)
    }

    /// The agents this machine offers a session started here: Claude Code,
    /// the known agents whose program is installed — along `path`, and where
    /// their installers put them under `home` — and the person's own.
    public func offeredAgents(path: String?, home: String) -> [SessionAgent] {
        let folders = AgentRoster.folders(path: path, home: home)
        return AgentRoster.offered(isInstalled: { AgentRoster.isInstalled($0, folders: folders, home: home) },
                                   commands: agents)
    }

    /// A machine's name as the phone shows it: 1 to 40 characters, no control
    /// characters, no leading or trailing space.
    public static func validName(_ name: String) -> String? {
        let trimmed = name.trimmed
        guard (1...40).contains(trimmed.count), !V1Validation.hasControlCharacters(trimmed) else { return nil }
        return trimmed
    }

    /// A relay address: `https`, or `http` only to this machine, a private
    /// network or the tailnet (a check's own relay). Never a path, a query or
    /// a user.
    public static func validRelay(_ text: String) -> URL? {
        guard let url = URL(string: text), let host = url.host, url.user == nil, url.query == nil,
              url.path.isEmpty || url.path == "/" else { return nil }
        if url.scheme == "https" { return url }
        guard url.scheme == "http" else { return nil }
        let privateHost = host == "localhost" || host.hasPrefix("127.") || host.hasPrefix("10.") || host.hasPrefix("192.168.")
            || (host.hasPrefix("172.") && (16...31).contains(Int(host.split(separator: ".").dropFirst().first ?? "") ?? 0))
            || (host.hasPrefix("100.") && (64...127).contains(Int(host.split(separator: ".").dropFirst().first ?? "") ?? 0))
        return privateHost ? url : nil
    }

    /// The client the service sends with, or `nil` when notifications are off.
    public func relayClient(transport: RelayTransport = CurlRelayTransport()) -> RelayClient? {
        notifications ? RelayClient(base: relay, transport: transport) : nil
    }

    public var identity: V1SourceIdentity { V1SourceIdentity(kind: .node, name: name) }

    /// Writes the machine's name into the configuration at `path`, keeping
    /// every other key as it was (`lampd name <name>`). The service reads it at
    /// its next start. The default stays «Linux» rather than the host name
    /// (host names carry personal data): a person names the machine once.
    public static func setName(_ name: String, at path: String) throws -> String {
        guard let checked = validName(name) else {
            throw LampDError.invalid("a name is 1 to 40 characters, with no control characters")
        }
        var object: [String: Any] = [:]
        if let data = FileManager.default.contents(atPath: path) {
            guard let existing = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                throw LampDError.invalid("\(path) is not a JSON object: nothing was changed")
            }
            object = existing
        }
        object["name"] = checked
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        try LampDPaths.makeDirectory((path as NSString).deletingLastPathComponent)
        try AtomicFile.write(data + Data("\n".utf8), to: path)
        return checked
    }
}
