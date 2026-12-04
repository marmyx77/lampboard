import Foundation
import LampBoardCore
import LampDKit
import TestKit

/// What `lampd interview ask` reads on standard input, as an agent writes it (J2): a real
/// chief spent its whole run guessing the shape, every try refused with no shape named, and
/// the person got no questions. The forms an agent writes are taken; every refusal, the
/// usage and the first-task skill show the shape with an example, and the skill's example
/// is the one the parser takes.
enum InterviewInputSuite {

    typealias I = InterviewVerbSuite
    typealias Talk = InterviewTalkSuite

    static let expected = [InterviewWire.Question(id: "goal", text: "What first?", options: ["page", "shop"]),
                           InterviewWire.Question(id: "done", text: "Done when?", options: ["live", "tested"])]

    /// The same two questions, in each form an agent was seen to write or is likely to.
    static let forms: [(String, String)] = [
        ("the shape", #"[{"id":"goal","text":"What first?","options":["page","shop"]},{"id":"done","text":"Done when?","options":["live","tested"]}]"#),
        ("prompt for text", #"[{"id":"goal","prompt":"What first?","options":["page","shop"]},{"id":"done","prompt":"Done when?","options":["live","tested"]}]"#),
        ("options as id and label", #"[{"id":"goal","text":"What first?","options":[{"id":"a","label":"page"},{"id":"b","label":"shop"}]},{"id":"done","text":"Done when?","options":[{"id":"c","label":"live"},{"id":"d","label":"tested"}]}]"#),
        ("options as ids alone", #"[{"id":"goal","text":"What first?","options":[{"id":"page"},{"id":"shop"}]},{"id":"done","text":"Done when?","options":[{"id":"live"},{"id":"tested"}]}]"#),
        ("a questions wrapper", #"{"questions":[{"id":"goal","text":"What first?","options":["page","shop"]},{"id":"done","text":"Done when?","options":["live","tested"]}]}"#),
        ("the real chief's first try", #"{"questions":[{"id":"goal","prompt":"What first?","answerMode":"single","options":[{"id":"a","label":"page"},{"id":"b","label":"shop"}]},{"id":"done","prompt":"Done when?","answerMode":"single","options":[{"id":"c","label":"live"},{"id":"d","label":"tested"}]}]}"#),
    ]

    static func ask(_ t: Assertions, _ json: String) -> (code: Int32, text: String, questions: [InterviewWire.Question]?) {
        let p = Talk.home()
        guard let (d, task, _) = Talk.started(t, p) else { return (-1, "", nil) }
        let out = I.run(p, ["interview", "ask", "--task", task, "--questions", "-"], json, as: Talk.ceo)
        return (out.code, out.text, (try? d.wire(task))?.questions)
    }

    static func showsTheShape(_ t: Assertions, _ text: String, _ label: String) {
        t.expect(text.contains(InterviewInput.questionsShape), "\(label): the shape, in \(text)")
        t.expect(text.contains(InterviewInput.questionsExample), "\(label): an example, in \(text)")
    }

    static let suite = TestSuite("lampd: an interview's questions, as an agent writes them", [

        TestCase("each form an agent writes asks the same questions") { t in
            for (label, json) in forms {
                let out = ask(t, json)
                t.expectEqual(out.code, 0, "\(label): \(out.text)")
                t.expectEqual(out.text, "questions", label)
                t.expectEqual(out.questions, expected, label)
            }
        },
        TestCase("a bad input is refused with what is wrong and the shape, with an example") { t in
            let bad: [(String, String, String)] = [
                ("not JSON", "{questions: [", "not JSON"),
                ("empty", "  \n", "standard input is empty"),
                ("one question, unwrapped", #"{"id":"goal","text":"What first?","options":["page","shop"]}"#, "an object that is not {\"questions\": [...]}"),
                ("a list of strings", #"["What first?"]"#, "question 1 is not an object"),
                ("no words", #"[{"id":"goal","options":["page","shop"]}]"#, "question 1 (goal) has no \"text\" string"),
                ("no id", #"[{"text":"What first?","options":["page","shop"]}]"#, "question 1 has no \"id\" string"),
                ("words twice, differing", #"[{"id":"goal","text":"What first?","prompt":"What next?","options":["page","shop"]}]"#, "has both \"text\" and \"prompt\""),
                ("no options", #"[{"id":"goal","text":"What first?"}]"#, "question 1 (goal) has no \"options\" array"),
                ("an option with neither", #"[{"id":"goal","text":"What first?","options":["page",{"value":"shop"}]}]"#, "question 1 (goal), option 2"),
                ("one option", #"[{"id":"goal","text":"What first?","options":["page"]}]"#, "two to six options"),
            ]
            for (label, json, what) in bad {
                let out = ask(t, json)
                t.expect(out.code != 0, "\(label): refused")
                t.expect(out.text.contains(what), "\(label): says \(what), in \(out.text)")
                showsTheShape(t, out.text, label)
                t.expectEqual(out.questions, [], "\(label): nothing asked")
            }
            let p = Talk.home()
            guard let (_, task, _) = Talk.started(t, p) else { return }
            _ = I.run(p, ["interview", "ask", "--task", task, "--questions", "-"], forms[0].1, as: Talk.ceo)
            let wrong = I.run(p, ["interview", "answer", "--task", task, "--answers", "-"], #"{"goal":"page","done":"live"}"#)
            t.expectEqual(wrong.code, 2, wrong.text)
            t.expect(wrong.text.contains(InterviewInput.answersShape) && wrong.text.contains(InterviewInput.answersExample), wrong.text)
            t.expectEqual(I.run(p, ["interview", "answer", "--task", task, "--answers", "-"], #"{"goal":1,"done":0}"#).text, "open")
        },
        TestCase("the usage of ask and answer shows the shape and an example; of plan, say and change, that it is plain text") { t in
            let p = Talk.home()
            showsTheShape(t, I.run(p, ["interview", "ask", "--help"]).text, "ask --help")
            let answer = I.run(p, ["interview", "answer", "--help"]).text
            t.expect(answer.contains(InterviewInput.answersShape) && answer.contains(InterviewInput.answersExample), answer)
            for verb in [["interview", "plan"], ["interview", "say"], ["interview", "change"]] {
                let usage = I.run(p, verb + ["--help"]).text
                t.expect(usage.contains("plain text"), usage)
            }
        },
        TestCase("the first-task skill holds the shape and an example, and its example is asked as written") { t in
            let skill = FirstTaskSkill.markdown
            t.expect(skill.contains(InterviewInput.questionsShape), "the shape")
            t.expect(skill.contains(InterviewInput.questionsExample), "the parser's own example")
            guard let line = skill.components(separatedBy: "\n").first(where: { $0.contains("| lampd interview ask --task <task> --questions -") }),
                  let open = line.range(of: "'["), let close = line.range(of: "]' |"), open.upperBound <= close.lowerBound else {
                t.fail("no example piped into lampd interview ask")
                return
            }
            let example = "[" + String(line[open.upperBound..<close.lowerBound]) + "]"
            let out = ask(t, example)
            t.expectEqual(out.code, 0, out.text)
            t.expectEqual(out.questions?.map(\.id), ["goal"])
            t.expectEqual(out.questions?.first?.options.count, 3)
        },
    ])
}
