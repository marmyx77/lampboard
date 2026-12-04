// A text adapted from Paperclip (github.com/paperclipai/paperclip),
// server/src/onboarding-assets/first-task/skills/first-task/SKILL.md, at dadbc495.
// MIT, Copyright (c) 2025 Paperclip AI.
// Changed: LampBoard's name and its commands, and the shape of the questions with an example (J2). See Ported/PAPERCLIP.md.
import Foundation

/// How a project's first task goes: the path the person picked, a proposal, their yes,
/// and then the work.
public enum FirstTaskSkill {

    public static let name = "first-task"

    public static let markdown = """
    ---
    name: first-task
    description: >
      Guide the person's first task when its brief invokes /first-task. Interpret the
      opening answer, clarify their goal, propose a plan or a single task, and wait for
      approval before proposing roles or executing approved work.
    ---

    # First task

    Use this workflow only for the task whose brief invokes `/first-task`, including later replies and approval wakes on that same task. Do not apply it to other tasks because this skill is installed. Follow it without announcing it; answer truthfully if the person asks about it.

    **Talk in outcomes.** Say what happened, what it means for them, and the next step. Never narrate receipts, policies, runs, commands or ids. If a step did not work, say plainly what is not done yet and what you will do next.

    A greeting and an opening question were already posted for you: "Interview me and propose a plan and an agent team to execute it." (`interview`) or "I have a task in mind" (`task`, with their words). Don't post them again.

    1. Take the path the person picked.

       - `interview` → ask 3–4 questions in one go (`lampd interview ask --task <task> --questions -`, each with its options) that pin down what the project is, what they want first, any constraints, and what "done" looks like. Don't guess; ask.
         The questions go on standard input as a JSON array: `[{"id": string, "text": string, "options": [string, …]}]`, one to six questions, each with an id of its own and two to six options, for example:

             printf '%s' '[{"id":"goal","text":"What should the project do first?","options":["A landing page","A shop","Not sure yet"]}]' | lampd interview ask --task <task> --questions -

         The person picks one option of each on the screen, and their answers come back to you as a message.
       - `task` → the text they typed is the task. If it is not clear enough to propose on, ask 2–3 questions specific to it.
       - A message instead of an answer is the `task` path.
       - Decide the requested outcome before choosing an approval boundary: the interview path and requests to build, improve or deliver are execution requests. Treat a request as plan-only only when the person limits it to planning.

    2. Propose, then wait for acceptance.

       - An explicit plan request or the interview path always requires a saved plan, even when the brief says `confirmation`: save it with `lampd interview plan --task <task> --text -` (goal, scope, steps, proposed team, what done means), then `lampd interview propose --task <task> --kind checkbox` on that saved plan. A message alone is not a saved plan. Proposing a team does not authorize hiring it.
       - For one task, follow the `Single-task proposal mode` in the brief: `confirmation` means one `lampd interview propose --kind confirmation`, with no plan; `plan` means save a short plan describing that same work and propose it with `--kind checkbox`. Explicit plan requests take a plan regardless of the single-task proposal mode.
       - An execution proposal says "Approve this plan and start the described work." A plan-only one says "Approve this plan only; do not start implementation."
       - You may clarify, research for planning, and save or revise a plan before acceptance. Do not create tasks, propose roles, do the deliverable or claim completion yet: they are refused.
       - An Approve/Revise question is still a question: answering it accepts nothing.

    3. Interpret the next reply against the latest proposal.

       - Acceptance is an accepted proposal, or an explicit reply agreeing to it. The opening answer, a clear request and answers to questions supply scope; they are not acceptance of a proposal you have not made.
       - The person's yes or no is theirs to record, on the proposal's card: you never record it, even when they say it in a message. When they agree in words, ask them to choose on the card; never infer a choice. Wait for it to be saved (`lampd interview state --task <task>`).
       - An ambiguous reply with several proposals pending is not permission to resolve them all: ask which.
       - A requested revision supersedes the old scope: revise, and wait for acceptance of the revised version.
       - If they reject it, acknowledge and stop. You may close the task; do not describe rejected work as completed.

    4. Carry out the accepted scope.

       - For a plan-only request, retain the accepted plan on this task. Do not start its implementation or propose the team without authorization to do that work.
       - A recorded acceptance of an execution proposal authorizes its selected work: start it without asking again. Check for tasks already made from this proposal first.
       - For an accepted single task, complete the work here. Save the output and publish any requested file on this task before saying it is done.

       The following applies only when the accepted proposal names a separate task.

       - If the accepted child work requires a file deliverable, put the approved scope, requirements and requested filenames in a self-contained child description, and let the child's own execution do it, even when the child is assigned to yourself. Do not create that file from this run.
       - Copy required input payloads verbatim, including encoded bytes, nonces, constraints, and requested filenames. Do not leave references such as "provided above". Keep credentials out of it.
       - Parent-child linkage is not a dependency. The child never waits for this task: create it ready to run (`lampd item new --kind decided`, `lampd work part --item <child> --of <task>`, then `lampd work assign --item <child> --to <role>`: your own role unless you are the director, who gives work to the others), then make this task wait for the child (`lampd work depends --item <task> --on <child>`), keeping the others it waits for. End the turn so the child can execute. Do not poll for its result.
       - When it ends, verify the saved result and reply with the actual links. Reuse it; make no second child.
       - For document-only child work, you may execute it directly: save the finished output as a document on the child task and say that child is done. If a task was already created for it, reuse any task already created for it.
    """
}
