import Foundation

/// How the person arranged the column: kept on the device.
///
/// W1: the v1 sources keep `order`, `hidden`, names and the quiet settings too
/// (`cmd order`, `hide`, `rename`, `mute`, `calmBlink`, `focus`); the store sends
/// each change to the source as well, and the merge between the two is W6's to decide.
struct RowPrefs: Codable, Equatable, Sendable {
    var order: [String] = []
    var names: [String: String] = [:]
    var hidden: Set<String> = []
    var muted: Set<String> = []
    var calm: Set<String> = []
    var focus: String?
    var conversationOrder: [String: [String]] = [:]
    var onlyWaiting = false
    var showsResting = false
    var groupByMachine = false

    static let demo = RowPrefs(order: DemoTimeline.initialOrder, hidden: DemoTimeline.initiallyHidden)

    init(order: [String] = [], names: [String: String] = [:], hidden: Set<String> = [], muted: Set<String> = [],
         calm: Set<String> = [], focus: String? = nil, conversationOrder: [String: [String]] = [:],
         onlyWaiting: Bool = false, showsResting: Bool = false, groupByMachine: Bool = false) {
        self.order = order
        self.names = names
        self.hidden = hidden
        self.muted = muted
        self.calm = calm
        self.focus = focus
        self.conversationOrder = conversationOrder
        self.onlyWaiting = onlyWaiting
        self.showsResting = showsResting
        self.groupByMachine = groupByMachine
    }

    private enum CodingKeys: String, CodingKey {
        case order, names, hidden, muted, calm, focus, conversationOrder, onlyWaiting, showsResting, groupByMachine
    }

    /// Every field optional on the way in: a version that adds a setting must not
    /// throw away the order and the names a person saved with the version before.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        order = (try? c.decodeIfPresent([String].self, forKey: .order)) ?? []
        names = (try? c.decodeIfPresent([String: String].self, forKey: .names)) ?? [:]
        hidden = (try? c.decodeIfPresent(Set<String>.self, forKey: .hidden)) ?? []
        muted = (try? c.decodeIfPresent(Set<String>.self, forKey: .muted)) ?? []
        calm = (try? c.decodeIfPresent(Set<String>.self, forKey: .calm)) ?? []
        focus = try? c.decodeIfPresent(String.self, forKey: .focus)
        conversationOrder = (try? c.decodeIfPresent([String: [String]].self, forKey: .conversationOrder)) ?? [:]
        onlyWaiting = (try? c.decodeIfPresent(Bool.self, forKey: .onlyWaiting)) ?? false
        showsResting = (try? c.decodeIfPresent(Bool.self, forKey: .showsResting)) ?? false
        groupByMachine = (try? c.decodeIfPresent(Bool.self, forKey: .groupByMachine)) ?? false
    }

    var layoutOptions: LayoutOptions {
        LayoutOptions(onlyWaiting: onlyWaiting, order: order, hidden: hidden, names: names,
                      conversationOrder: conversationOrder, showsResting: showsResting)
    }
}

/// Where the preferences and the machines are saved. Every read survives a missing
/// or broken value: the app then starts from the defaults, never from a crash.
struct PreferenceStore {
    let defaults: UserDefaults

    static let prefsKey = "lampboard.prefs.v1"
    static let demoPrefsKey = "lampboard.prefs.demo.v1"
    static let machinesKey = "lampboard.machines.v1"
    static let demoKey = "lampboard.demo.v1"

    func prefs(demo: Bool) -> RowPrefs {
        read(RowPrefs.self, demo ? Self.demoPrefsKey : Self.prefsKey) ?? (demo ? .demo : RowPrefs())
    }

    func save(_ prefs: RowPrefs, demo: Bool) {
        write(prefs, demo ? Self.demoPrefsKey : Self.prefsKey)
    }

    var machines: [Machine] { read([Machine].self, Self.machinesKey) ?? [] }

    func save(machines: [Machine]) { write(machines, Self.machinesKey) }

    /// The demo is on until the person turns it off or adds a machine.
    var demoEnabled: Bool { defaults.object(forKey: Self.demoKey) as? Bool ?? machines.isEmpty }

    func save(demoEnabled: Bool) { defaults.set(demoEnabled, forKey: Self.demoKey) }

    func reset() {
        for key in [Self.prefsKey, Self.demoPrefsKey, Self.machinesKey, Self.demoKey, Self.terminalLookKey, Self.languageKey] {
            defaults.removeObject(forKey: key)
        }
    }

    static let languageKey = "lampboard.agentLanguage.v1"

    var agentLanguage: String? { defaults.string(forKey: Self.languageKey) }

    func save(agentLanguage: String) { defaults.set(agentLanguage, forKey: Self.languageKey) }

    static let terminalLookKey = "lampboard.terminalLook.v1"

    /// How the terminal looks: one for the device, demo or not.
    func terminalLook() -> TerminalLook { read(TerminalLook.self, Self.terminalLookKey) ?? TerminalLook() }

    func save(_ look: TerminalLook) { write(look, Self.terminalLookKey) }

    private func read<Value: Decodable>(_ type: Value.Type, _ key: String) -> Value? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func write<Value: Encodable>(_ value: Value, _ key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key)
    }
}
