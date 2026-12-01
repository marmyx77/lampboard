import Foundation
@testable import LampBoardCore
import TestKit

/// T-S14: a try's words, its pure part. Paperclip's cases at dadbc495
/// (server/src/__tests__/company-skill-test-runs-service.test.ts) named in each.
enum SkillTrialSuite {

    static let values = ["skillName": "Review Skill", "skillKey": "local/review", "skillInvocation": "review", "skillVersion": "1",
                         "runId": "r1", "issueId": "skilltry-r1", "outputDocumentKey": "output"]

    static let suite = TestSuite("A skill's try: its template and its words (T-S14)", [
        // theirs: server/src/__tests__/company-skill-test-runs-service.test.ts › companySkillService skill test runs › manages custom templates and renders only explicit placeholders
        TestCase(":214 a template renders only its explicit placeholders; an unknown one, or a malformed one, is refused") { t in
            let body = "Run {{skillName}} v{{skillVersion}} for {{runId}} on {{issueId}} into {{ outputDocumentKey }}."
            t.expectEqual(try? SkillTrialTemplate.render(body, values), "Run Review Skill v1 for r1 on skilltry-r1 into output.")
            do { _ = try SkillTrialTemplate.render("Use {{unknownPlaceholder}}.", values); t.fail("taken") } catch {
                t.expectEqual("\(error)", "Unknown template placeholder: unknownPlaceholder")
            }
            do { try SkillTrialTemplate.check("Use {{skillName}."); t.fail("taken") } catch {
                t.expectEqual("\(error)", "Malformed template placeholder. Use explicit placeholders like {{skillName}}.")
            }
            t.expectNil(try? SkillTrialTemplate.check("{{a}} {{b}}"))
        },
        // theirs: server/src/__tests__/company-skill-test-runs-service.test.ts › companySkillService skill test runs › appends the built-in default template while keeping the input snapshot clean
        // theirs: server/src/__tests__/company-skill-test-runs-service.test.ts › companySkillService skill test runs › honors No template without weakening the clean run snapshot
        TestCase(":162, :189 the input is kept clean; the template follows it under a rule, or nothing does") { t in
            var trial = SkillTrial(id: "r1", skill: "s", slug: "review", version: 1, hash: "h", role: "shop/qa", input: " test this skill \n",
                                   template: try? SkillTrialTemplate.render(SkillTrialTemplate.builtIn, values), task: "skilltry-r1", folder: "/w", at: Date())
            t.expect(trial.template?.contains("`Review Skill` (`local/review`), version 1") == true, trial.template ?? "")
            t.expectEqual(trial.instructions, "test this skill\n\n---\n\n" + (trial.template ?? ""))
            trial.template = nil
            t.expectEqual(trial.instructions, "test this skill")
        },
        TestCase("its box: how it stands and what it took, as the mock says them") { t in
            let at = Date(timeIntervalSince1970: 1_800_000_000)
            var trial = SkillTrial(id: "r1", skill: "s", slug: "review", version: 3, hash: "h", role: "shop/qa", input: "x", template: nil, task: "t", folder: "/w", at: at)
            t.expectEqual(SkillTrialWords.title(trial), "Waiting to start")
            trial.state = .running
            t.expectEqual(SkillTrialWords.title(trial), "Trying…")
            (trial.state, trial.endedAt, trial.tokens, trial.costUsd) = (.succeeded, at.addingTimeInterval(48), TaskTokens(input: 11_000, output: 1_500), 0.021)
            t.expectEqual(SkillTrialWords.title(trial), "Finished in 48 s")
            t.expectEqual(SkillTrialWords.footer(trial), "12k tokens, $0.02, version 3, as shop/qa")
            (trial.state, trial.error) = (.cancelled, "Superseded by newer run")
            t.expectEqual(SkillTrialWords.title(trial), "Replaced by a newer try")
            t.expectEqual(SkillAsk(verb: .try, skill: "s", mode: "nonsense").problem, "a try names its skill, and start, list, cancel, delete, again")
            t.expectEqual(SkillAsk(verb: .try, skill: "s", mode: "delete").problem, "which try?")
            t.expectNil(SkillAsk(verb: .try, skill: "s", text: "do it", role: "shop/qa", mode: "start").problem)
        },
    ])
}
