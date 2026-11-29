import Foundation
import LampBoardCore

/// A role being thought of (T-L26): its name and settings, saved on this Mac as they
/// are written, in no team until it is finished.
struct CrewDraft: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var project: String
    var host: String?
    var name = ""
    /// `RoleTemplate`'s raw value; empty is none.
    var template = ""
    var boss = ""
    var agent = RoleSettings.Agent.claude.rawValue
    var cap = ""
    var at = Date()
}

/// `~/.lampboard/role-drafts.json`.
@MainActor
final class CrewDrafts: ObservableObject {
    @Published private(set) var all: [CrewDraft] = []
    private let file: URL

    init(file: URL = AppConfig.homeDirectory.appendingPathComponent(".lampboard/role-drafts.json")) {
        self.file = file
        all = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([CrewDraft].self, from: $0) } ?? []
    }

    func of(_ ref: HubProjectRef) -> [CrewDraft] { all.filter { $0.project == ref.root && $0.host == ref.host } }
    func draft(_ id: String) -> CrewDraft? { all.first { $0.id == id } }

    func keep(_ draft: CrewDraft) {
        var next = all
        if let at = next.firstIndex(where: { $0.id == draft.id }) { next[at] = draft } else { next.append(draft) }
        write(next)
    }

    func drop(_ id: String) { write(all.filter { $0.id != id }) }

    private func write(_ next: [CrewDraft]) {
        all = next
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(next).write(to: file, options: .atomic)
        } catch { Diagnostics.log("drafts not saved: \(error.localizedDescription)") }
    }
}
