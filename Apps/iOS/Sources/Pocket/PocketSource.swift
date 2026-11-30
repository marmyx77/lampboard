import Foundation
import LampBoardCore

// What a phone reads of a project's team and does to it (mock 8, D310–D314). The
// machines' own road (`crew` and routines over v1) is not there yet: the demo is the
// only source, and where there is none no way into these pages is drawn.

/// A thing read from a machine: not yet, not at all, or here.
enum PocketRead<Value> {
    case loading, failed
    case ready(Value)

    var value: Value? { if case .ready(let value) = self { return value }; return nil }
    var isLoading: Bool { if case .loading = self { return true }; return false }
    var isFailed: Bool { if case .failed = self { return true }; return false }
}

/// A project that has a page: over which row its name is drawn, and its goal's share.
struct PocketHead: Equatable, Identifiable {
    var id: String { name }
    let name: String
    /// The column's row (`LightRow.id`).
    let row: String
    let percent: String?
}

/// A conversation of a project that has no team.
struct PocketConversation: Equatable, Identifiable {
    let id: String
    let name: String
    let text: String
    let lamp: Pocket.Lamp
    let mark: String
    let session: String?
}

struct PocketTeam {
    var roles: [Pocket.Role]
    var conversations: [PocketConversation] = []
}

struct PocketProject {
    var name: String
    /// «two machines», «account work@example.com».
    var about: [String]
    var machines: [Pocket.Machine]
    var goal: Pocket.Goal?
    var team: PocketRead<PocketTeam>
    var usage: PocketRead<Pocket.Usage>
    var routines: PocketRead<[Pocket.Routine]>
}

struct PocketLogLine: Equatable, Identifiable {
    enum Kind: Equatable { case tool, error, words }
    let id: Int
    let time: String
    let kind: Kind
    let text: String
}

struct PocketLog: Equatable {
    var lines: [PocketLogLine]
    var earlier: Bool
    /// «Live.», «As of 09:24.»
    var state: String
}

/// A line of a list that is only read: a past run, a change, a routine's history.
struct PocketEntry: Equatable, Identifiable {
    enum Tone: Equatable { case plain, good, warn, bad }
    let id: Int
    let title: String
    let text: String
    var tag: String?
    var tone: Tone = .plain
}

struct PocketFile: Equatable {
    var text: String
    /// «style.md, examples/checkout.md. Changed on the Mac.»
    var note: String
}

/// Why it was not done, in words for the person.
struct PocketRefusal: Error, Equatable { let words: String }

@MainActor
protocol PocketSource: AnyObject {
    /// Something moved: what is on screen is read again.
    var changed: (() -> Void)? { get set }
    var now: Date { get }
    var heads: [PocketHead] { get }
    func project(_ name: String) async -> PocketProject?
    func usage(_ period: Pocket.Period) async -> PocketRead<Pocket.Usage>
    func log(_ run: String, earlier: Bool) async -> PocketLog?
    func instructions(_ role: String, in project: String) async -> PocketFile?
    func runs(_ role: String, in project: String) async -> [PocketEntry]?
    func changes(_ role: String, in project: String) async -> [PocketEntry]?
    func history(_ routine: String, in project: String) async -> [PocketEntry]?
    /// Done, or why not. `words`: what the person wrote with it.
    func act(_ verb: Pocket.Verb, words: String, in project: String) async throws
    func save(_ goal: Pocket.GoalDraft, revision: Int, in project: String) async throws
    /// The person's own face, asked now and not remembered.
    func face() async -> Bool
    /// Why a verb has no road to this source; nil when it has one.
    func cannot(_ verb: Pocket.Verb) -> String?
}

extension PocketSource {
    func cannot(_ verb: Pocket.Verb) -> String? { nil }
}
