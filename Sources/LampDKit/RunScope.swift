import Foundation
import LampBoardCore

/// What a run started by the executor may say and read in the Registro (D239): its own
/// project's items, and what is addressed to its role. The person at a terminal, the Mac
/// and the phone carry no scope, and keep all of it.
///
/// The executor says it to the run's process; a command that is none of an agent's is
/// refused whole, whatever the permission mode the run was given.
public struct RunScope: Sendable, Equatable {
    public static let projectVariable = "LAMPBOARD_RUN_PROJECT"
    public static let roleVariable = "LAMPBOARD_RUN_ROLE"

    public var project: String
    public var role: String?

    public init(project: String, role: String? = nil) {
        self.project = project
        self.role = role
    }

    public init?(environment: [String: String]) {
        guard let project = environment[Self.projectVariable], !project.isEmpty else { return nil }
        self.init(project: project, role: environment[Self.roleVariable]?.nilIfEmpty)
    }

    public var variables: [String: String?] { [Self.projectVariable: project, Self.roleVariable: role] }

    /// What an agent's commands must name: an item, a project, a product.
    static let byItem: Set<String> = ["say", "resolve", "withdraw", "note", "show"]
    static let byProject: Set<String> = ["new", "probe", "list", "prior", "stats"]

    /// Why this command is not the run's, or nil. Looks at nothing it does not have to.
    /// - Parameters:
    ///   - state: the Registro, read only for a command that names an item.
    ///   - product: a product's item, by the product's id.
    public func refusal(_ arguments: [String], state: () -> RegistroState, product: (String) -> String?) -> String? {
        guard let (verb, rest) = LampDArguments.find(arguments) else { return nil }
        let name = verb.path.joined(separator: " ")
        if AgentCommands.notTheirs.contains(name) { return "\(name) is not a run's: it is the person's, or the machine's" }
        guard verb.path.first == "item" else { return nil }
        let o = Options(rest), what = verb.path.dropFirst().first ?? ""
        if what == "product" {
            let item = o.value("item") ?? o.value("product").flatMap(product)
            return item.flatMap { refusal(item: $0, state()) }
        }
        if Self.byProject.contains(what) { return refusal(project: o.value("project"), name, o, state) }
        if Self.byItem.contains(what) { return o.value("item").flatMap { refusal(item: $0, state()) } }
        return "\(name) is not one a run uses"
    }

    private func refusal(project named: String?, _ name: String, _ o: Options, _ state: () -> RegistroState) -> String? {
        guard let named else { return "a run reads its own project's: say --project \(project)" }
        if named != project { return "this run is \(project)'s: \(named) is another project" }
        // Another sign of an item, and the visit it joins, are its project's too.
        for id in o.values("cause") + o.values("with") + o.values("prior") {
            if let why = refusal(item: id, state()) { return why }
        }
        return nil
    }

    /// One that is not there is the command's own to refuse.
    private func refusal(item id: String, _ state: RegistroState) -> String? {
        guard let entry = state[id] else { return nil }
        if entry.item.owner.project == project || addressed(entry) { return nil }
        return "this run is \(project)'s: \(id) is an item of another project"
    }

    /// Given to its role, or passed to it when its owner was gone.
    private func addressed(_ entry: RegistroState.Entry) -> Bool {
        guard let role else { return false }
        return entry.givenTo == "\(project)/\(role)" || entry.ownerGoneTo == "\(project)/\(role)"
    }
}
