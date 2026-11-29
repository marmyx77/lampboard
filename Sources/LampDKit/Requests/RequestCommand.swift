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
        var words = args
        if let at = words.firstIndex(of: "--request") { words.removeSubrange(at...(at + 1)) }
        if words.first.map({ $0.hasPrefix("--") }) ?? true { words.insert("new", at: 0) }
        func add(_ name: String, _ value: String?) {
            guard let value, !value.isEmpty, o.value(name) == nil else { return }
            words += ["--\(name)", value.hasPrefix("--") ? " " + value : value]
        }
        add("kind", ItemKind.question.rawValue)
        add("title", heading(request.heading))
        add("detail", RequestWords.plain(request))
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
        return .success((request, words))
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
    public static func answer(_ args: [String], desk: RequestDesk, caller: Caller, now: Date, input: () -> Data) -> Result<String, LampDError>? {
        guard let verb = args.first, ["respond", "skip", "dismiss"].contains(verb) else { return nil }
        if case .agent(let why) = caller { return .failure(.invalid("item \(verb) is the person's: an agent does not answer for them (\(why))")) }
        let o = Options(Array(args.dropFirst()))
        guard let item = o.value("item") else { return .failure(.invalid("item \(verb) needs --item")) }
        let device = o.value("device") ?? "lampd item"
        do {
            let answered: RequestDesk.Answered
            switch verb {
            case "respond":
                guard let written = o.value("response"), let response = json(written, input: input) else {
                    return .failure(.invalid("item respond needs --response: its JSON, or - for the standard input"))
                }
                answered = try desk.respond(item, response, device: device, now: now)
            case "skip": answered = try desk.leave(item, o.flag("cancel") ? .cancel : .skip, reason: o.value("reason"), device: device, now: now)
            default: answered = try desk.leave(item, .dismiss, reason: o.value("reason"), device: device, now: now)
            }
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
