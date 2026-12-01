import Foundation
import LampBoardCore

/// A team's first registration, asked by an agent, is a proposal for the person (G9), as a new
/// role is: who is in a team, what each may do and spend, are theirs. Nothing is registered and
/// nothing runs until they say yes; their yes registers the folder as it was proposed.
public struct TeamRegistration {
    public let paths: LampDPaths
    public var now: () -> Date
    public init(paths: LampDPaths, now: @escaping () -> Date = Date.init) {
        self.paths = paths
        self.now = now
    }

    static let via = "team registration"
    static let register = "register", notNow = "not_now"

    /// The folder's files, as one digest: what the person says yes to.
    static func fingerprint(_ files: [String: String]) -> String {
        TeamDesk.sha(Data(files.keys.sorted().map { "\($0)\u{0}\(files[$0] ?? "")" }.joined(separator: "\u{1}").utf8))
    }

    /// The proposal for `folder`, written once for the same files; what `team apply` says.
    /// - Parameter why: how the caller was told from the person.
    public func propose(folder: String, why: String) -> TeamCommand.Output {
        let project = (folder as NSString).lastPathComponent
        let checked = TeamFolder.check(folder: folder)
        guard let team = checked.team else {
            return .init(text: (checked.problems.map { "✗ \($0)" } + ["\(checked.problems.count) problems in \(folder): nothing proposed"]).joined(separator: "\n"), code: 1)
        }
        let print = Self.fingerprint(TeamFolder.read(folder: folder).files)
        let state = RegistroStore(paths: paths).state()
        if let open = state.all.first(where: { $0.isOpen && $0.item.source.via == Self.via && $0.item.source.text == Self.source(folder, print) }) {
            return .init(text: "\(open.item.id): \(project) is proposed to the person already; nothing is registered until they say yes", code: 3)
        }
        let roles = team.roles.map(\.slug)
        let shape = [team.mode == .org ? "an Org chart" + (team.director.map { " under \($0)" } ?? "") : "a team of peers",
                     "\(roles.count) role\(roles.count == 1 ? "" : "s"): \(roles.joined(separator: ", "))",
                     "account \(team.account)"].joined(separator: "; ")
        let id = "team-register-\(project)-" + UUID().uuidString.prefix(8).lowercased()
        var item = RegistroItem(
            id: id, kind: .question, title: "Register the team \(project)?",
            detail: "An agent asked to register \(folder) as a team (\(why)): \(shape). Its roles start only as you let them, with the permissions and caps you give.",
            owner: ItemOwner(project: project), account: team.account, author: RoleProposal.maker,
            source: ItemSource(text: Self.source(folder, print), via: Self.via), createdAt: now(),
            options: [ItemOption(id: Self.register, label: "Register it"), ItemOption(id: Self.notNow, label: "Not now")],
            why: "Who is in a team, what each may do and spend, are yours: nothing is registered until you say yes.")
        item.edition = 1
        do { try RegistroStore(paths: paths).append(RegistroEvent(at: now(), .created(item))) } catch {
            return .init(text: "\(project) could not be proposed: \(error)", code: 1)
        }
        return .init(text: "\(id): \(project) is a new team, proposed to the person; nothing is registered until they say yes", code: 3)
    }

    static func source(_ folder: String, _ print: String) -> String { "\(folder)\n\(print)" }

    /// Every answer nobody carried out yet.
    public func settle() {
        for entry in RegistroStore(paths: paths).state().all where entry.item.source.via == Self.via && entry.closed?.reason == .answered && entry.settledAt == nil {
            answered(entry.item.id)
        }
    }

    /// The answer carried out: «Register it» applies the folder, as the person, only while its
    /// files are those proposed; «Not now» registers nothing. Said on the item.
    public func answered(_ id: String) {
        let registro = RegistroStore(paths: paths)
        guard let entry = registro.state()[id], entry.item.source.via == Self.via, entry.closed?.reason == .answered, entry.settledAt == nil else { return }
        let at = max(now(), entry.closed?.at ?? now())
        func settled(_ words: String) { try? registro.append(RegistroEvent(at: at, .resolved(item: id, by: RoleProposal.maker, result: words))) }
        func back(_ words: String) {
            try? registro.append(RegistroEvent(at: at, .said(item: id, message: ItemMessage(id: "\(id)-\(entry.thread.count)", by: "agent", name: RoleProposal.maker, text: words, at: at), back: true)))
        }
        let parts = entry.item.source.text.components(separatedBy: "\n")
        guard parts.count == 2 else { return back("What was proposed cannot be read: nothing was registered.") }
        switch entry.answer {
        case Self.notNow: settled("Not registered")
        case Self.register:
            let folder = parts[0]
            guard Self.fingerprint(TeamFolder.read(folder: folder).files) == parts[1] else {
                return back("Its files changed since it was proposed: nothing was registered. Ask for it again.")
            }
            let done = TeamCommand.apply(paths: paths, folder: folder, change: nil, now: at)
            if done.code == 0 { settled("Registered") } else { back("It could not be registered: \(done.text)") }
        default: back("Say Register it or Not now: nothing is registered yet.")
        }
    }
}
