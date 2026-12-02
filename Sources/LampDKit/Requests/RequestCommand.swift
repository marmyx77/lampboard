import Foundation
import LampBoardCore

/// The requests from the command line: `item new --request`, which an agent writes, and
/// the person's `item respond`, `item skip` and `item dismiss`.
public enum RequestCommand {

    /// `--request <json>|-` read and checked, and the words `item new` is then given: what
    /// the request says of itself, where the command does not.
    public static func read(_ args: [String], input: () -> Data) -> Result<(request: ItemRequest, words: [String]), LampDError> {
        let o = Options(args)
        guard let written = o.value("request") else { return .failure(.invalid("--request is a request's JSON, or - for the standard input")) }
        guard let json = json(written, input: input) else { return .failure(.invalid("--request is not JSON")) }
        let (request, problems) = ItemRequest.read(json)
        guard let request else { return .failure(.invalid("--request is not written:\n  " + problems.map(\.description).joined(separator: "\n  "))) }
        var rest = args
        if let at = rest.firstIndex(of: "--request") { rest.removeSubrange(at...(at + 1)) }
        if let why = difference(request, rest) { return .failure(.invalid(why)) }
        return .success((request, words(request, rest)))
    }

    /// Why words given beside a request are not the ones it asks, or nil: the person says yes to
    /// what they are shown, and that is the request's own and nothing else (A-D01).
    static func difference(_ request: ItemRequest, _ args: [String]) -> String? {
        let o = Options(args)
        func differs(_ name: String, _ given: String?, _ own: String?) -> String? {
            given.flatMap { $0 == own ? nil : "--\(name) is the request's own words: leave it out, what it asks is in its JSON" }
        }
        let own = request.plainOptions
        if let why = differs("title", o.value("title"), heading(request.heading)) ?? differs("detail", o.value("detail"), RequestWords.plain(request)) { return why }
        let options = o.values("option")
        if !options.isEmpty, options != own.map({ "\($0.id)=\($0.label)" }) { return "--option is the request's own choices: leave it out, they are in its JSON" }
        for given in o.values("option-detail") where !own.contains(where: { "\($0.id)=\($0.detail ?? "")" == given }) { return "--option-detail is the request's own: leave it out" }
        if case .confirmation(let ask) = request.payload, let why = differs("link", o.value("link"), ask.href) ?? differs("link-title", o.value("link-title"), ask.hrefLabel) { return why }
        if let kind = o.value("kind"), kind != ItemKind.question.rawValue { return "--kind is question beside a request" }
        if request.kind != .requestConfirmation, let name = ["link", "link-title"].first(where: { o.value($0) != nil }) { return "--\(name) is a yes or no's own address: this request has none" }
        // Nothing else its agent writes is shown beside it: not as the request's, nor as the person's (verifier four on A-D01).
        if let name = o.names.subtracting(besideRequest).sorted().first {
            return "--\(name) is not taken beside a request: its card shows the request's own words, and whose it is"
        }
        return nil
    }

    /// What is taken beside a request: whose it is and where it belongs, and the request's own words said again.
    static let besideRequest: Set<String> = ["project", "id", "session", "role", "identity", "idempotency", "cause", "with", "prior", "account", "request", "bundle",
                                             "kind", "title", "detail", "option", "option-detail", "link", "link-title"]

    /// What the item of a request says: its title, its detail and its options, from the request alone.
    static func shown(_ request: ItemRequest, item id: String) -> (title: String, detail: String?, options: [ItemOption]) {
        let detail = [RequestWords.plain(request), RequestTerminal.words(request, item: id)].compactMap { $0 }.joined(separator: "\n\n").nilIfEmpty
        return (heading(request.heading), detail, request.plainOptions.map { option in
            var made = ItemOption(id: option.id, label: option.label)
            if let more = option.detail, !more.contains("\n") { made.detail = more }
            return made
        })
    }

    /// The words `item new` is given for a request: what it says of itself, where the command does not.
    static func words(_ request: ItemRequest, _ args: [String]) -> [String] {
        let o = Options(args)
        // A request's cause is the work it asks about, as theirs puts an interaction on its issue: beside
        // it, never joined into it as another sign of the same thing, which closes it (red 14).
        var words = args.map { $0 == "--cause" ? "--with" : $0 }
        if words.first.map({ $0.hasPrefix("--") }) ?? true { words.insert("new", at: 0) }
        words.append("--form")
        func add(_ name: String, _ value: String?) {
            guard let value, !value.isEmpty, o.value(name) == nil else { return }
            words += ["--\(name)", value.hasPrefix("--") ? " " + value : value]
        }
        add("kind", ItemKind.question.rawValue)
        add("title", heading(request.heading))
        // Said by lampd, not by its agent: a request waits for the person, and nothing is done by itself.
        add("if-nothing", "It waits for your answer: nothing of it is done without it.")
        // How it is answered, where no app draws it and no button answers: on the item itself (D279).
        if let terminal = RequestTerminal.words(request, item: o.value("id") ?? "") {
            let id = o.value("id") ?? RegistroCommand.makeId(project: o.value("project") ?? "", now: Date())
            if o.value("id") == nil { words += ["--id", id] }
            let detail = (o.value("detail") ?? RequestWords.plain(request)).map { $0 + "\n\n" } ?? ""
            if let at = words.firstIndex(of: "--detail") { words.removeSubrange(at...(at + 1)) }
            words += ["--detail", detail + (o.value("id") == nil ? RequestTerminal.words(request, item: id) ?? "" : terminal)]
        } else { add("detail", RequestWords.plain(request)) }
        if case .confirmation(let ask) = request.payload {
            add("link", ask.href)
            if ask.href != nil { add("link-title", ask.hrefLabel) }
        }
        if o.values("option").isEmpty {
            for option in request.plainOptions {
                words += ["--option", "\(option.id)=\(option.label)"]
                if let detail = option.detail, !detail.contains("\n") { words += ["--option-detail", "\(option.id)=\(detail)"] }
            }
            add("recommended", o.value("deadline") == nil ? nil : recommended(request))
        }
        return words
    }

    /// A title is one line; the whole is in the detail.
    static func heading(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.count <= 240 ? line : String(line.prefix(239)) + "…"
    }

    /// The proposal, which a deadline goes with: with none it is only said beside the option.
    private static func recommended(_ request: ItemRequest) -> String? {
        guard case .questions(let set) = request.payload, set.questions.count == 1 else { return nil }
        return set.questions.first?.options.first { $0.recommended }?.id
    }

    static func json(_ written: String, input: () -> Data) -> Engine.JSON? {
        try? JSONDecoder().decode(Engine.JSON.self, from: written == "-" ? input() : Data(written.utf8))
    }

    /// The person's verbs on a request; nil when it is another verb.
    public static func answer(_ args: [String], desk: ItemDesk, caller: Caller, now: Date, input: () -> Data) -> Result<String, LampDError>? {
        guard let verb = args.first, ["respond", "skip", "dismiss"].contains(verb) else { return nil }
        if case .agent(let why) = caller { return .failure(.invalid("item \(verb) is the person's: an agent does not answer for them (\(why))")) }
        let o = Options(Array(args.dropFirst()))
        guard let item = o.value("item") else { return .failure(.invalid("item \(verb) needs --item")) }
        let device = o.value("device") ?? "lampd item"
        do {
            var action = RegistroAction(item: item, verb: RegistroAction.Verb(rawValue: verb) ?? .respond, text: o.value("reason"), cancel: o.flag("cancel") ? true : nil)
            if verb == "respond" {
                guard let written = o.value("response"), let response = json(written, input: input) else {
                    return .failure(.invalid("item respond needs --response: its JSON, or - for the standard input"))
                }
                action.response = response
                action.version = o.value("version").flatMap(Int.init)
            }
            // The very step the phone's and the Mac's answers take.
            let answered = try desk.take(request: action, device: device, now: now).answered
            switch answered {
            case .refused(let why): return .failure(.invalid(why))
            case .already: return .success("\(item): said already")
            case .taken(let words, _, _): return .success("\(item): \(words)")
            }
        } catch {
            return .failure(.io("\(error)"))
        }
    }
}
