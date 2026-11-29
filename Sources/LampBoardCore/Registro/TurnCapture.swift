#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

/// The net over the transcripts (§6.2 of the plan): what an agent wrote at the
/// end of its turn that the person must see, read from the words, so that a
/// question at the bottom of a long answer does not vanish when the row turns
/// grey.
///
/// Three shapes, from the surest to the least:
/// - the fixed blocks the project's directives ask for (`DOMANDA PER <NAME>`,
///   `QUESTION FOR <NAME>`, `PROBLEMA` / `PROBLEM`, `RIENTRATO` / `RECOVERED`):
///   items as the agent meant them;
/// - a question in the last paragraph of the turn, addressed to the person:
///   an item marked `net`, which the Inbox holds back thirty minutes for the
///   agent to ask properly (I5);
/// - nothing else. A fixed set of shapes, like `PermissionImpact`: what it does
///   not know it does not guess. A local model may come second (§6.2); it is
///   not here.
public enum TurnCapture {

    public struct Turn: Sendable, Equatable {
        public var session: String
        public var project: String
        public var account: String
        /// The id of the assistant's last message: the turn's identity.
        public var messageId: String
        /// The provider's own id of that message, the same on every road the turn
        /// is read by: a run's stream and the conversation's file (D206).
        public var providerId: String?
        public var text: String
        public var at: Date
        /// The person wrote after this turn: its questions were seen, and
        /// whatever was said answers or not — the net does not ask again.
        /// A problem it announced is still a state.
        public var replied: Bool
        /// The agent asked properly in this turn (`lampd item new`): the net
        /// does not ask the same thing a second time.
        public var askedProperly: Bool
        /// What it asked that way, when the turn was said (`normal`): the same
        /// words in a block are not a second question.
        public var asked: Set<String>

        public init(session: String, project: String, account: String, messageId: String, text: String, at: Date,
                    replied: Bool = false, askedProperly: Bool = false, asked: Set<String> = [], providerId: String? = nil) {
            self.session = session
            self.project = project
            self.account = account
            self.messageId = messageId
            self.text = text
            self.at = at
            self.replied = replied
            self.askedProperly = askedProperly
            self.asked = asked
            self.providerId = providerId
        }
    }

    /// The events the turn makes: new items, and probes for problems the
    /// agent says came back.
    /// - Parameter open: the open problems of the project, identity key and
    ///   title, so that «RECOVERED: the feed» finds «PROBLEM: the live feed is
    ///   down» by its words.
    public static func events(from turn: Turn, open: [(key: String, title: String)] = []) -> [RegistroEvent] {
        var out: [RegistroEvent] = []
        var turn = turn
        turn.text = SecretRedaction.text(turn.text, known: [])
        let blocks = fields(in: turn.text)
        var declared = false

        if let question = blocks["question"], !question.isEmpty, turn.asked.contains(normal(question)) {
            declared = true
        } else if let question = blocks["question"], !question.isEmpty, !turn.replied {
            declared = true
            var options: [ItemOption] = []
            if let proposal = blocks["proposal"], !proposal.isEmpty {
                options.append(ItemOption(id: "proposal", label: proposal, recommended: true))
            }
            let deadline = blocks["deadline"].flatMap { parseDeadline($0, now: turn.at) }
            out.append(RegistroEvent(at: turn.at, .created(RegistroItem(
                id: id("q", turn), kind: .question, title: PlainText.line(question), detail: blocks["proposal"].map { "Proposal: \($0)" },
                owner: ItemOwner(project: turn.project, chain: [turn.session]), account: turn.account,
                author: "agent", source: ItemSource(session: turn.session, turn: turn.messageId, text: excerpt(turn.text), via: "block"),
                createdAt: turn.at, identityKey: "q:\(turn.project):\(normal(question))",
                idempotencyKey: key("q", question, turn), options: deadline == nil ? [] : options, deadline: deadline))))
        }
        if let problem = blocks["problem"], !problem.isEmpty {
            declared = true
            out.append(RegistroEvent(at: turn.at, .created(RegistroItem(
                id: id("p", turn), kind: .problem, title: PlainText.line(problem), detail: blocks["check"].map { "Checked by: \($0)" },
                owner: ItemOwner(project: turn.project, chain: [turn.session]), account: turn.account,
                author: "agent", source: ItemSource(session: turn.session, turn: turn.messageId, text: excerpt(turn.text), via: "block"),
                createdAt: turn.at, identityKey: problemKey(turn.project, problem),
                idempotencyKey: key("p", problem, turn)))))
        }
        if let recovered = blocks["recovered"], !recovered.isEmpty {
            // The agent's word does not close a problem (§3.3): it is a probe
            // run, and the item still needs two passing runs to leave.
            if let key = match(recovered, in: open) {
                out.append(RegistroEvent(at: turn.at, .probe(identityKey: key, ok: true)))
            }
        }
        let caught = declared || turn.replied || turn.askedProperly ? [] : trailingQuestions(turn.text)
        for (index, question) in caught.enumerated() {
            // The first keeps the id and the key one question always had.
            let tail = index == 0 ? "" : "-\(index + 1)"
            out.append(RegistroEvent(at: turn.at, .created(RegistroItem(
                id: id("n", turn) + tail, kind: .question, title: question,
                owner: ItemOwner(project: turn.project, chain: [turn.session]), account: turn.account,
                author: "agent", source: ItemSource(session: turn.session, turn: turn.messageId, text: excerpt(turn.text), via: "net"),
                // A question from the text belongs to its conversation: two
                // sessions' «Procedo?» are two questions.
                createdAt: turn.at, identityKey: "q:\(turn.project):\(turn.session):\(normal(question))",
                idempotencyKey: key("n" + tail, question, turn)))))
        }
        return out
    }

    // MARK: - The blocks

    /// A label ending in `*` takes whoever the directives address, in capitals:
    /// `QUESTION FOR YOU`, `QUESTION FOR THE PERSON`, or the person's own name.
    static let labels: [(key: String, words: [String])] = [
        ("question", ["DOMANDA PER *", "QUESTION FOR *"]),
        ("proposal", ["PROPOSTA", "PROPOSAL"]),
        ("deadline", ["SCADENZA", "DEADLINE"]),
        ("problem", ["PROBLEMA", "PROBLEM"]),
        ("check", ["COME SI VERIFICA", "HOW IT IS CHECKED"]),
        ("recovered", ["RIENTRATO", "RECOVERED"]),
    ]

    /// `LABEL: value` lines, first occurrence of each, outside nothing: the
    /// directives write them at the start of a line.
    static func fields(in text: String) -> [String: String] {
        var out: [String: String] = [:]
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = raw.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "*`> "))
            for (key, words) in labels where out[key] == nil {
                // The label as the directives write it, in capitals: «Problema:
                // il build non passa» in a sentence is prose, not a block.
                for word in words {
                    guard let length = labelLength(word, in: line) else { continue }
                    let value = line.dropFirst(length).trimmingCharacters(in: .whitespaces)
                        .trimmingCharacters(in: CharacterSet(charactersIn: "*`"))
                    out[key] = value
                }
            }
        }
        return out
    }

    /// How much of the line the label and its colon take, or nil when the line
    /// does not start with it. A `*` is one to three words of capitals.
    static func labelLength(_ word: String, in line: String) -> Int? {
        guard word.hasSuffix(" *") else { return line.hasPrefix(word + ":") ? word.count + 1 : nil }
        let stem = String(word.dropLast())
        guard line.hasPrefix(stem), let colon = line.firstIndex(of: ":") else { return nil }
        let start = line.index(line.startIndex, offsetBy: stem.count)
        guard start < colon else { return nil }
        let names = line[start..<colon].split(separator: " ", omittingEmptySubsequences: false)
        guard (1...3).contains(names.count),
              names.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isUppercase && $0.isLetter } }) else { return nil }
        return line.distance(from: line.startIndex, to: colon) + 1
    }

    // MARK: - A question at the end

    /// Words that address the person, in the languages the agents write.
    static let addressed = [
        "vuoi", "preferisci", "devo", "posso", "procedo", "confermi", "va bene", "mi dici", "decidi", "scegli",
        "should i", "do you want", "would you like", "shall i", "can you", "do you prefer", "which one", "ok to",
    ]

    /// What the turn's end asks the person: every question of a list that
    /// closes it, when one of them is addressed to the person, or the last
    /// paragraph's own question. Plain words: a title draws no Markdown.
    static func trailingQuestions(_ text: String) -> [String] {
        let list = closingList(text).map(PlainText.line).filter { $0.hasSuffix("?") }
        if list.count > 1, list.contains(where: isAddressed) { return list.map(short) }
        return trailingQuestion(text).map { [$0] } ?? []
    }

    /// A long item's own question: its last sentence.
    private static func short(_ text: String) -> String {
        guard text.count > 240 else { return text }
        let sentence = text.split(whereSeparator: { ".!".contains($0) }).last.map { $0.trimmingCharacters(in: .whitespaces) } ?? text
        return String(sentence.prefix(240))
    }

    /// The items of the list the text ends on: numbered or with dashes, one per
    /// line or per paragraph, a line that is not an item going on with the last.
    static func closingList(_ text: String) -> [String] {
        let lines = text.components(separatedBy: "\n")
        guard let start = lines.lastIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !isItem($0) && !$0.hasPrefix(" ") && !$0.hasPrefix("\t") })
            .map({ $0 + 1 }) ?? (lines.isEmpty ? nil : 0) else { return [] }
        var items: [String] = []
        for line in lines[start...] {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if isItem(line) { items.append(trimmed) } else if !items.isEmpty { items[items.count - 1] += " " + trimmed }
        }
        return items
    }

    private static func isItem(_ line: String) -> Bool {
        line.range(of: #"^\s*(\*\*)?(\d{1,2}[.)]|[-*•])\s+\S|^\s*\*\*\d{1,2}[.)]\*\*\s+\S"#, options: .regularExpression) != nil
    }

    /// The last paragraph's question, when it asks the person something.
    static func trailingQuestion(_ text: String) -> String? {
        let paragraphs = text.components(separatedBy: "\n\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("```") }
        // Plain first: a sentence cut inside a bold would keep half its marks.
        guard let last = paragraphs.last.map({ $0.components(separatedBy: "\n").map(PlainText.line).joined(separator: "\n") }) else { return nil }
        let sentences = last.split(whereSeparator: { ".!\n".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let question = sentences.last(where: { $0.hasSuffix("?") }) ?? (last.hasSuffix("?") ? last : nil),
              isAddressed(question) else { return nil }
        return String(question.prefix(240))
    }

    static func isAddressed(_ question: String) -> Bool {
        let lower = question.lowercased()
        return addressed.contains { lower.contains($0) }
    }

    // MARK: - Helpers

    /// The open problem a «recovered» line names: most words in common, at
    /// least half of the problem's own.
    static func match(_ said: String, in open: [(key: String, title: String)]) -> String? {
        let words = Set(normal(said).split(separator: " ").filter { $0.count > 2 })
        var best: (key: String, score: Double)?
        for problem in open {
            let own = Set(normal(problem.title).split(separator: " ").filter { $0.count > 2 })
            guard !own.isEmpty else { continue }
            let score = Double(own.intersection(words).count) / Double(own.count)
            if score >= 0.5, score > (best?.score ?? 0) { best = (problem.key, score) }
        }
        return best?.key
    }

    static func parseDeadline(_ text: String, now: Date) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        for format in ["yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text.trimmingCharacters(in: .whitespaces)) { return date }
        }
        return ISO8601DateFormatter().date(from: text)
    }

    public static func normal(_ text: String) -> String {
        let words = text.lowercased().unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        return String(words).split(separator: " ").joined(separator: " ").prefix(120).description
    }

    static func problemKey(_ project: String, _ text: String) -> String {
        "p:\(project):" + SHA256.hash(data: Data(normal(text).utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    static func id(_ prefix: String, _ turn: Turn) -> String {
        "\(prefix)-" + SHA256.hash(data: Data("\(turn.session)\u{1F}\(turn.messageId)".utf8)).prefix(10)
            .map { String(format: "%02x", $0) }.joined()
    }

    /// One per turn and words, whatever road the turn was read by; without the
    /// provider's id, the road's own.
    static func key(_ prefix: String, _ words: String, _ turn: Turn) -> String {
        guard let id = turn.providerId else { return "turn:\(turn.messageId):\(prefix)" }
        return "said:\(id):\(prefix):" + SHA256.hash(data: Data(normal(words).utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    static func excerpt(_ text: String) -> String {
        text.count <= 2000 ? text : "…" + text.suffix(2000)
    }
}
