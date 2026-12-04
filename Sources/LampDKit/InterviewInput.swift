import Foundation
import LampBoardCore

/// What `lampd interview ask` and `answer` read on standard input, and every refusal of it
/// naming the shape with an example (J2: a chief spent a whole run guessing it).
///
/// Questions take the forms an agent writes: a bare array or `{"questions": [...]}`; a
/// question's words as `text` or `prompt`; an option as a string, or `{"id","label"}` (its
/// label, else its id). Other fields are passed over. Anything else is refused with the shape.
public enum InterviewInput {

    public struct Refusal: Error, CustomStringConvertible {
        public let description: String
    }

    /// The shape of `--questions -`, and an example that parses.
    public static let questionsShape = #"[{"id": string, "text": string, "options": [string, …]}]"#
    public static let questionsExample = #"[{"id":"goal","text":"What should the project do first?","options":["A landing page","A shop","Not sure yet"]}]"#
    /// The shape of `--answers -`, and an example: each question's id, the index of its chosen option from 0.
    public static let answersShape = #"{"<question id>": <option index from 0>, …}"#
    public static let answersExample = #"{"goal":1}"#

    static let questionsTakes = "it takes \(questionsShape): one to six questions, two to six options each; also {\"questions\": [...]}, \"prompt\" for \"text\", options as {\"id\",\"label\"}\ne.g. \(questionsExample)"
    static let answersTakes = "it takes \(answersShape)\ne.g. \(answersExample)"

    public static func questions(_ data: Data) throws -> [InterviewWire.Question] {
        func no(_ what: String) -> Refusal { Refusal(description: "--questions: \(what)\n\(questionsTakes)") }
        let any = try json(data, no)
        let list: [Any]
        if let array = any as? [Any] { list = array }
        else if let object = any as? [String: Any], object.count == 1, let inner = object["questions"] as? [Any] { list = inner }
        else if any is [String: Any] { throw no("an object that is not {\"questions\": [...]}") }
        else { throw no("not an array of questions") }
        return try list.enumerated().map { n, raw in
            let at = "question \(n + 1)"
            guard let q = raw as? [String: Any] else { throw no("\(at) is not an object") }
            guard let id = q["id"] as? String, !id.isEmpty else { throw no("\(at) has no \"id\" string") }
            let text = q["text"] as? String, prompt = q["prompt"] as? String
            if let text, let prompt, text != prompt { throw no("\(at) (\(id)) has both \"text\" and \"prompt\", and they differ") }
            guard let words = text ?? prompt, !words.isEmpty else { throw no("\(at) (\(id)) has no \"text\" string") }
            guard let options = q["options"] as? [Any] else { throw no("\(at) (\(id)) has no \"options\" array") }
            let labels = try options.enumerated().map { k, o -> String in
                if let s = o as? String { return s }
                if let o = o as? [String: Any], let label = (o["label"] as? String) ?? (o["id"] as? String) { return label }
                throw no("\(at) (\(id)), option \(k + 1): a string, or {\"id\",\"label\"}")
            }
            return InterviewWire.Question(id: id, text: words, options: labels)
        }
    }

    public static func answers(_ data: Data) throws -> [String: Int] {
        func no(_ what: String) -> Refusal { Refusal(description: "--answers: \(what)\n\(answersTakes)") }
        guard try json(data, no) is [String: Any] else { throw no("not an object") }
        guard let read = try? JSONDecoder().decode([String: Int].self, from: data) else { throw no("every value is an option's index, a whole number") }
        return read
    }

    private static func json(_ data: Data, _ no: (String) -> Refusal) throws -> Any {
        guard !data.allSatisfy({ [0x20, 0x0a, 0x0d, 0x09].contains($0) }) else { throw no("standard input is empty") }
        do { return try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) }
        catch {
            let why = (error as NSError).userInfo[NSDebugDescriptionErrorKey] as? String
            throw no("not JSON" + (why.map { " (\($0))" } ?? ""))
        }
    }
}
