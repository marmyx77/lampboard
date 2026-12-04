import Foundation
import LampBoardCore

/// The person's word a piece of work comes from (J4): the first task they gave a role, or a task
/// they made of a proposal. What a role makes under it comes back to them to look at: it is
/// written on the work when a run of theirs makes it (`RegistroItem.origin`), traced through the
/// work it is part of, and no agent says it is done before the person has looked.
///
/// Upstream (Paperclip at dadbc495, onboarding-assets/first-task SKILL.md and
/// chat-completion-delivery.ts) the child's own execution marks it done, and the onboarding task,
/// woken by `issue_children_completed`, replies in the person's conversation with the child and its
/// download links. Here the person asked that the result itself come back to them: the child
/// waits in review for their look, with what it made, and its role may not close it alone.
public enum PersonsYes {

    /// The person's own task: one they gave a role, the first task or a proposal they made a task.
    /// The chat is talk, never work (T-O08): what is made from it is not theirs until they accept it.
    static func isTheirs(_ entry: RegistroState.Entry?) -> Bool {
        guard let item = entry?.item else { return false }
        return item.author == "you" && item.owner.role != nil && item.kind == .question
            && !(item.source.via == PersonsWords.chat && item.id.hasPrefix(PersonsWords.chatItem))
    }

    /// The person's word `item` comes from, or nil: written on it, else the first of the work it is
    /// part of that is theirs or says it. The person's own task itself comes from nothing.
    static func origin(_ item: String, state: RegistroState, parent: (String) -> String?) -> String? {
        var id = item, seen: Set<String> = []
        while seen.insert(id).inserted, seen.count <= 32 {
            guard let entry = state[id] else { return nil }
            if let origin = entry.item.origin { return origin }
            if id != item, isTheirs(entry) { return id }
            guard let up = parent(id) else { return nil }
            id = up
        }
        return nil
    }

    static func origin(_ tx: StoreTransaction, _ item: String, state: RegistroState) -> String? {
        origin(item, state: state) { id in
            (try? tx.query("SELECT other FROM workLinks WHERE item = ? AND kind = 'child_of' LIMIT 1", [.text(id)]).first?["other"]?.text) ?? nil
        }
    }

    /// Whether a wake is about the person's own work: a project's first task, or work that comes
    /// of their yes, read from lampd's own records (the interview's task, the origin written on
    /// the item, the work it is part of), never from a name. Such work is not held by «roles do
    /// not start by themselves»: the person started it (J2, J4).
    static func wakes(_ tx: StoreTransaction, _ wake: Engine.Wake, state: RegistroState? = nil) -> Bool {
        guard let item = wake.item else { return false }
        return chat(wake) || isPersons(tx, item, state: state ?? RegistroStore(paths: tx.paths).state())
    }

    /// The person talking to the team's top role in the project's chat (T-O08, J4): the welcome they
    /// asked for and each thing they write there, by them, on the chat's own item. Talk, never work:
    /// what is made of it is not theirs until they accept it (`isTheirs`); but their words go, as on
    /// the first task, though the team's roles do not start by themselves.
    static func chat(_ wake: Engine.Wake) -> Bool {
        wake.item == ChatDesk.item(wake.project) && wake.actorKind == RewakeThrottle.Actor.person.rawValue
    }

    /// The person's own work: a project's first task, or what comes of their yes.
    static func isPersons(_ tx: StoreTransaction, _ item: String, state: RegistroState) -> Bool {
        firstTask(tx, item) || origin(tx, item, state: state) != nil
    }

    /// A project's first task: the item of the execution lampd recorded as its interview, of
    /// that interview's project and role (J2).
    static func firstTask(_ tx: StoreTransaction, _ item: String) -> Bool {
        let sql = "SELECT 1 FROM interviews i JOIN executions e ON e.id = i.task AND e.project = i.project AND e.role = i.role WHERE e.item = ? LIMIT 1"
        return (try? tx.query(sql, [.text(item)]).isEmpty == false) ?? false
    }

    public static func origin(_ item: String, paths: LampDPaths) -> String? {
        let state = RegistroStore(paths: paths).state()
        guard Store.exists(paths), let store = try? Store.open(paths) else { return origin(item, state: state) { _ in nil } }
        return (try? store.read { tx in origin(tx, item, state: state) }) ?? nil
    }

    /// What a run's new item comes from: the person's word its own work comes from, or that work
    /// itself when it is the person's task. Read from lampd's own record of the run, never from
    /// what the run says.
    /// - Parameter run: `<execution>#<n>`.
    public static func origin(ofRun run: String, paths: LampDPaths) -> String? {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return nil }
        let state = RegistroStore(paths: paths).state()
        let execution = InterviewDesk.execution(ofRun: run)
        return (try? store.read { tx -> String? in
            guard let item = try tx.get(Engine.Execution.self, execution)?.item else { return nil }
            return isTheirs(state[item]) ? item : origin(tx, item, state: state)
        }) ?? nil
    }

    /// What `lampd item new` from a run carries: the person's yes its run works under, read from
    /// lampd's record of the run it proves it is, never from what it says.
    public static func origin(of words: [String], environment: [String: String], paths: LampDPaths) -> String? {
        guard words.first == "new" || words.first?.hasPrefix("--") == true else { return nil }
        return RunScope.proved(environment: environment, paths: paths)?.run.flatMap { origin(ofRun: $0, paths: paths) }
    }

    /// Why an agent may not say it is done, or nil: what comes of the person's yes is done when
    /// they have looked at it. Said as the person would say it, with the way that is open.
    public static func refusal(_ item: String, paths: LampDPaths, asker: RequestAsker) -> String? {
        guard !asker.isPerson, let root = origin(item, paths: paths) else { return nil }
        return words(item, root: root)
    }

    static func words(_ item: String, root: String) -> String {
        "\(item) comes from what the person said yes to (\(root)): it is done when they have looked at what it made, not on its role's word. "
            + "Put what it made on it (lampd item deliver --item \(item) --file …), then hand it to them for that look: lampd work review --item \(item), "
            + "or ask them on a card. They approve it, or ask for changes."
    }
}
