import Foundation
import LampBoardCore

/// `lampd item tidy …`: the person's policy, an agent's archive and its way back, a proposal
/// of up to fifty cards, and the scan a gardening agent proposes from (D420, A-A14, A-A32).
public enum TidyCommand {

    public typealias Output = TeamCommand.Output

    /// Who asks and in which run, read once by `lampd`'s main.
    public struct Who {
        public var actor: RoleAssignment.Actor
        public var asker: RequestAsker
        public var scope: RunScope?
        /// The conversation it is in, when it says.
        public var session: String?
        public init(actor: RoleAssignment.Actor, asker: RequestAsker, scope: RunScope?, session: String?) {
            self.actor = actor
            self.asker = asker
            self.scope = scope
            self.session = session
        }
    }

    /// `item tidy …`; nil for any other verb.
    public static func output(_ arguments: [String], paths: LampDPaths, who: () -> Who, input: () -> Data, now: Date = Date()) -> Output? {
        guard ["item", "voce"].contains(arguments.first ?? ""), arguments.dropFirst().first == "tidy" else { return nil }
        let verb = arguments.dropFirst(2).first ?? ""
        let o = Options(Array(arguments.dropFirst(3)))
        let desk = TidyDesk(paths: paths)
        do {
            switch verb {
            case "policy": return try policy(o, desk, now: now)
            case "candidates": return candidates(o, desk, who().scope, now: now)
            case "propose": return try propose(o, desk, paths: paths, who(), input: input, now: now)
            case "archive", "restore":
                let who = who()
                guard let id = o.value("item") else { return Output(text: "item tidy \(verb) needs --item", code: 2) }
                guard let agent = TidyDesk.agent(who.actor) else {
                    return Output(text: "item tidy \(verb) is an agent's: yours is item \(verb) --item \(id) --device <your device>, or the Mac", code: 1)
                }
                let outcome = verb == "archive" ? try desk.archive(id, why: o.value("reason"), agent: agent, scope: who.scope, now: now)
                    : try desk.restore(id, agent: agent, scope: who.scope, now: now)
                switch outcome {
                case .done(let text): return Output(text: text, code: 0)
                case .refused(let why): return Output(text: why, code: 1)
                }
            default: return Output(text: "item tidy policy|archive|restore|propose|candidates", code: 2)
            }
        } catch {
            return Output(text: "not kept: \(error)", code: 1)
        }
    }

    /// The person's word, read by anyone; said by the person alone (`PersonOnly.gate`).
    static func policy(_ o: Options, _ desk: TidyDesk, now: Date) throws -> Output {
        if let word = o.value("mode") {
            guard let mode = InboxTidy.Mode(rawValue: word) else { return Output(text: "--mode is open, allowlist or disabled", code: 2) }
            if let why = try desk.set(InboxTidy.Policy(mode: mode, allowed: o.values("allow")), by: "you", now: now) { return Output(text: why, code: 1) }
        }
        let policy = desk.policy()
        return Output(text: policy.words + "\n" + policy.json, code: 0)
    }

    // theirs: .agents/skills/garden-inbox/scripts/garden-inbox.mjs#scan at dadbc495
    static func candidates(_ o: Options, _ desk: TidyDesk, _ scope: RunScope?, now: Date) -> Output {
        let project = scope.flatMap { $0.project.nilIfEmpty } ?? o.value("project")
        let days = o.value("stale-days").flatMap(Int.init) ?? InboxGarden.staleDays
        guard days > 0 else { return Output(text: "--stale-days is a number of days", code: 2) }
        let all = desk.candidates(project: project, staleDays: days, now: now)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        encoder.dateEncodingStrategy = .iso8601
        struct Scan: Encodable {
            var project: String?
            var staleDays: Int
            var counts: [String: Int]
            var offered: [InboxGarden.Candidate]
            var keep: [InboxGarden.Candidate]
        }
        let scan = Scan(project: project, staleDays: days, counts: Dictionary(grouping: all, by: \.bucket.rawValue).mapValues(\.count),
                        offered: all.filter { InboxGarden.offered.contains($0.bucket) }, keep: all.filter { $0.bucket == .d })
        return Output(text: (try? encoder.encode(scan)).map { String(decoding: $0, as: UTF8.self) } ?? "{}", code: 0)
    }

    // theirs: server/src/routes/decisions.ts (POST /companies/:companyId/decisions/archive-proposals) at dadbc495
    static func propose(_ o: Options, _ desk: TidyDesk, paths: LampDPaths, _ who: Who, input: () -> Data, now: Date) throws -> Output {
        guard TidyDesk.agent(who.actor) != nil else { return Output(text: "a proposal is an agent's: you put cards away yourself, from the Mac or item archive --device", code: 1) }
        let own = who.scope.flatMap { $0.project.nilIfEmpty }
        guard let project = own ?? o.value("project") else { return Output(text: "item tidy propose needs --project", code: 2) }
        if let own, o.value("project").map({ $0 != own }) == true { return Output(text: InboxTidy.Denial.another.line, code: 1) }
        guard let written = o.value("cards") else { return Output(text: #"item tidy propose needs --cards '{"cards":[{"item":"…","reason":"…"}]}' or --cards - for the standard input"#, code: 2) }
        guard var cards = read(written == "-" ? input() : Data(written.utf8)) else { return Output(text: #"--cards is {"cards":[{"item":"…","reason":"…","ticked":true}]}"#, code: 2) }
        if cards.isEmpty { return Output(text: InboxTidy.Denial.empty.line, code: 1) }
        if cards.count > InboxTidy.proposalMost { return Output(text: InboxTidy.Denial.tooMany.line, code: 1) }
        let state = RegistroStore(paths: paths).state()
        for card in cards {
            guard let entry = state[card.item] else { return Output(text: "no such item: \(card.item)", code: 1) }
            if entry.item.owner.project != project { return Output(text: "\(card.item): \(InboxTidy.Denial.another.line)", code: 1) }
        }
        // What the person left out before starts left out (theirs: --unselect, «Declined in a previous pass»).
        let declined = desk.declined(project: project)
        cards = cards.map { var card = $0; card.ticked = card.ticked && !declined.contains(card.item); return card }
        let role = who.scope?.role ?? who.actor.role?.split(separator: "/").last.map(String.init)
        let (made, problems) = ItemRequest.read(TidyDesk.request(cards, project: project, run: who.scope?.run, by: role ?? "An agent"))
        guard var asked = made else { return Output(text: "not written:\n  " + problems.map(\.description).joined(separator: "\n  "), code: 1) }
        asked.sourceRun = who.scope?.run
        // Left as they are, they stay (mock 2): said here, where the words beside a request are lampd's own.
        var words = RequestCommand.words(asked, ["--project", project, "--if-nothing", "They stay."])
        if let role { words += ["--role", role] }
        else if let session = who.session { words += ["--session", session] }
        let config = LampDConfig.load(paths.configFile).config
        switch RegistroCommand.voce(words, now: now, teams: TeamsConfig.load(paths.teamsFile), inSession: true, state: state, format: config.itemFormat, language: LanguageFile.sentence(paths)) {
        case .failed(let message): return Output(text: message, code: 1)
        case .wrote(let events, _):
            guard case .created(let item)? = events.first?.change else { return Output(text: "not written: no card was made", code: 1) }
            switch try RequestDesk(paths: paths).file(asked, item: item, events: events, by: who.asker, now: now) {
            case .refused(let why): return Output(text: "not written: \(why)", code: 1)
            case .again(let id): return Output(text: "\(id)\nthe same proposal is there already", code: 0)
            case .written:
                let left = cards.filter { !$0.ticked }.count
                return Output(text: "\(item.id)\nproposed: \(cards.count) card\(cards.count == 1 ? "" : "s")" + (left > 0 ? ", \(left) starting left out" : "")
                              + ". You are told how it ends: put away, left as they are, or changed before the person chose.", code: 0)
            }
        }
    }

    /// `{"cards":[…]}`, or the list alone.
    static func read(_ data: Data) -> [DecisionEffect.Card]? {
        guard let json = try? JSONSerialization.jsonObject(with: data) else { return nil }
        let list = (json as? [String: Any])?["cards"] ?? json
        guard let rows = list as? [[String: Any]] else { return nil }
        var out: [DecisionEffect.Card] = []
        for row in rows {
            guard let item = (row["item"] as? String)?.trimmed.nilIfEmpty, let reason = (row["reason"] as? String)?.trimmed.nilIfEmpty, reason.count <= 500 else { return nil }
            out.append(DecisionEffect.Card(item: item, reason: reason, ticked: row["ticked"] as? Bool ?? true))
        }
        return out
    }
}
