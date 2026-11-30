// Skills adapted from Paperclip's catalog (packages/skills-catalog/catalog at dadbc495, MIT,
// Copyright (c) 2025 Paperclip AI; see Tests/skills/README.md and Ported/PAPERCLIP.md).
// Written by Scripts/carry-skills.py from Tests/skills; CatalogSuite fails when they differ.
import Foundation

/// The skills LampBoard carries: the ones its team templates cite, by the path of each file.
public enum CarriedSkills {

    public static let files: [String: String] = [
        "catalog/bundled/docs/doc-maintenance/SKILL.md": ##"""
        ---
        name: doc-maintenance
        description: Keep project docs aligned with recent code and feature changes — detect drift, update affected pages, and add release-relevant notes without rewriting unchanged sections.
        key: lampboard/bundled/docs/doc-maintenance
        recommendedForRoles:
          - engineer
          - product
          - devrel
        tags:
          - docs
          - documentation
          - release-notes
        ---

        # Doc Maintenance

        Keep the documentation honest with minimum churn. The goal is alignment between docs and behavior, not stylistic rewrites or cosmetic re-organization. Reviewers should be able to read a diff and see "this updates docs to match recent behavior changes".

        ## When to use

        - A PR or recent set of merges changed user-visible behavior: CLI flags, API shapes, default values, configuration keys, endpoints, environment variables, supported versions.
        - A user-reported bug traced back to outdated documentation.
        - A release is being cut and the docs need a pass against the merged commits.
        - A new feature shipped but only the engineer's PR description describes how to use it.

        ## When not to use

        - The change is internal-only (private helper rename, refactor) with no user-visible impact.
        - You want to "improve the docs" without a behavior anchor. That is a separate scoped project, not maintenance — make a plan first.

        ## The pass

        1. **Establish the baseline.** Get the commit range you are documenting against (since last release tag, since last merged-doc commit, or since a specific PR).
        2. **Enumerate user-visible changes.** Read commits and PR descriptions. List, for each change, what a user can now do differently.
        3. **Map changes to docs.** For each change, find every page that mentions the affected concept. Common targets: README, CLI reference, API reference, configuration reference, migration guide, FAQ, examples.
        4. **Update precisely.** Edit only the lines that need to change. Do not rewrap paragraphs you did not modify — it pollutes the diff.
        5. **Add new entries where needed.** New CLI flag → CLI reference entry. New env var → configuration reference entry. New endpoint → API reference entry. Don't only add it to the changelog.
        6. **Update examples and snippets.** Code blocks in docs are wrong faster than prose. Re-run any example that touches new behavior.
        7. **Write the release note.** One sentence per user-visible change. Group by Added / Changed / Fixed / Deprecated / Removed. Link to the relevant PRs and docs section.
        8. **Cross-check.** Search the docs for the old behavior wording and remove or update stragglers.

        ## Style baseline

        - Voice: second person ("you can pass `--json` to ..."). Avoid "we" except in narrative pages.
        - Tense: present, not future. The behavior exists once shipped.
        - Headings: imperative ("Configure the cache") or noun-phrase ("Cache configuration"), match the surrounding page.
        - Code blocks: include the language tag so syntax highlighting works.
        - Cross-links: link the first mention of a concept on each page; do not link every occurrence.
        - Avoid promising future behavior. If something is unreleased, mark it `experimental` or omit it.

        ## Drift detection

        A doc page is drifting if any of these are true:

        - It documents a flag, key, or endpoint that no longer exists.
        - An example does not run as written.
        - A default value in the docs does not match the code.
        - A supported-versions list excludes a version the project actually supports, or includes one it dropped.
        - A "Coming soon" section references a feature that shipped or was cancelled.

        When you find drift, fix it in the same pass and note it in the release note's `Fixed` group.

        ## Release-note rules

        - One sentence per item. If two sentences are needed, the item is likely two items.
        - User impact first, internal cause second. `Faster cold start (avoid full bundle download on first run)` beats `Refactor bootstrap loader`.
        - Link the PR for engineering readers and the docs page for users.
        - Mark breaking changes explicitly: `**Breaking:**` prefix. Include migration steps inline or via link.

        ## Anti-patterns

        - Massive doc PRs that bundle stylistic rewrites with real updates. Reviewers cannot tell which lines reflect actual behavior changes.
        - "Updated docs" commit messages with no detail. Make the commit say what changed and why.
        - Adding to the changelog without updating the reference docs the changelog points to.
        - Marking a feature as available before its code lands. Documentation must follow behavior, not promise it.

        """##,
        "catalog/bundled/operations/issue-triage/SKILL.md": ##"""
        ---
        name: issue-triage
        description: Go through the open items that are stale, blocked or waiting, and decide one next action for each - leave, remind, hand on, unblock, ask the person, or withdraw.
        key: lampboard/bundled/operations/issue-triage
        recommendedForRoles:
          - manager
          - ceo
          - engineer
        tags:
          - triage
          - inbox
          - workflow
        ---

        # Item triage

        Turn a noisy list into a small set of clear next actions. Each item touched leaves with
        an owner and the one concrete action that moves it.

        ## When to use

        - At the start of a manager's turn, over what waits for it.
        - Many items are open and none is clearly first.
        - A message suggests that something old stalled.

        ## When not to use

        - You were woken for one item. Work that one.
        - An item is a question the person has not answered yet. Wait: asking again is noise.

        ## Inputs

        - `lampd item list --project <folder> --open` for the list; `--kind blocked` for what came up to you.
        - `lampd item show --item <id>` for one: its answer, and how far the answer got.
        - `lampd item prior --project <folder> <words>` before asking anything.

        ## The decision, one for each item

        1. **Leave.** Somebody is on it. Write nothing.
        2. **Remind.** It stalled. Write one note with the exact next action: `lampd item note --item <id> --text "..."`.
        3. **Hand on.** It is another role's. Say so in a note: the person or the director gives it.
        4. **Unblock.** What it waited for is done. Say what changed in a note.
        5. **Ask.** It needs the person. Write one item with your proposal and a deadline.
        6. **Withdraw.** It is yours and no longer needed: `lampd item withdraw --item <id>`.

        If you cannot decide in under a minute of reading, ask rather than guess.

        ## Signs that something is stuck

        - Open for a day with no note and nobody's session running.
        - Blocked on something that is closed.
        - Blocked on words only, with nothing anybody could check.

        ## Do not

        - Close a problem on your word: only its check closes it.
        - Answer for the person, or write as them.
        - Write a second note that says what your last one said.

        ## The result

        For each item touched: its title, the decision, and the one thing you did or asked.

        """##,
        "catalog/bundled/operations/task-planning/SKILL.md": ##"""
        ---
        name: task-planning
        description: Write or revise a useful plan with a clear outcome and verification. Use when a plan is requested or uncertainty needs resolving before execution.
        key: lampboard/bundled/operations/task-planning
        recommendedForRoles:
          - manager
          - engineer
          - product
        tags:
          - planning
          - delegation
        ---

        # Task planning

        Plan only as much as the work needs. If execution is authorized and the next step
        is small and clear, do it. A request for a plan alone does not need other people's
        work or a new yes.

        Describe the intended outcome, the constraints that matter, the chosen approach, and
        how success is verified. Include the uncertainties and the decisions that affect the
        work. Use the format the person prefers. Keep the steps within one owner's work unless
        another owner, useful parallel output, a dependency, or an independent review warrants
        work of its own.

        Save a plan that was asked for in the project, in one file. Revise that file instead of
        writing a second one, and say its path in your reply.

        When the person has to approve it, ask with one item and wait:

        ```sh
        lampd item new --kind question --project <folder name> --identity plan-<what> \
          --title "Go ahead with the plan for <what>?" --detail "<the path of the plan>" \
          --option go="Go ahead" --option change="Change it" --recommended go --deadline +60m
        ```

        A plan that changed after the answer is another question: write it again with the same
        `--identity` and the new words, and wait for that answer.

        """##,
        "catalog/bundled/product/wireframe/SKILL.md": ##"""
        ---
        name: wireframe
        description: Produce low-fidelity black-and-white UI wireframes as SVG files. Use when asked to wireframe, sketch a screen, draft a layout, or make a low-fi mockup.
        key: lampboard/bundled/product/wireframe
        recommendedForRoles:
          - designer
          - product
          - engineer
        tags:
          - design
          - wireframe
          - ux
          - svg
        ---

        # Wireframe

        Produce low-fidelity, black-and-white UI wireframes as **standalone SVG files**. The goal
        is to communicate **structure** - what goes where, in what order, at roughly what size -
        without committing to colour, brand, or polish.

        Leave out brand, real components, colour palettes and production code: that is another job.

        ## House style

        | Token | Value | Notes |
        | --- | --- | --- |
        | Stroke | `#000` width `1.5` | All borders, dividers, outlines |
        | Fill (boxes) | `#fff` | Default for cards and containers |
        | Placeholder fill | `#e6e6e6` | Image, avatar and empty regions |
        | Text colour | `#000` labels, `#666` placeholder text | No other colours |
        | Accent | `#d33` (dashed) | The annotation layer only, never inside the screen |
        | Type scale | `12` caption, `14` body, `20` heading, `28` title | No other sizes |
        | Grid | 8px snap, 24px gutter | Every x, y, width and height is a multiple of 8 |
        | Canvas | `1280x800` desktop, `375x812` phone, `768x1024` tablet | Say which in a comment |

        ## Workflow

        1. **Confirm scope.** Which screens, which viewport, one screen or a flow. If it is unclear,
           ask one question, then go on with the likeliest answer.
        2. **Compose from primitives**: a rectangle with a label for a button or a field, a box with
           rows for a list, a grey box with a diagonal for an image, a numbered circle for a callout.
        3. **Write the file**: `wireframes/<slug>.svg` in the project, the slug describing the screen.
        4. **List the annotations** in your reply: each number in the drawing, with one line.
        5. **For a flow**, one SVG a screen and a `flow.svg` with the screens left to right.

        ## The smallest one

        ```svg
        <svg xmlns="http://www.w3.org/2000/svg" width="1280" height="800" viewBox="0 0 1280 800"
             font-family="-apple-system, system-ui, sans-serif" fill="#fff" stroke="#000" stroke-width="1.5">
          <rect x="0" y="0" width="1280" height="800" />
          <g transform="translate(48, 48)">
            <rect width="120" height="40" rx="4" />
            <text x="60" y="24" font-size="14" text-anchor="middle" stroke="none" fill="#000">Continue</text>
          </g>
        </svg>
        ```

        Two things to remember: `stroke="none"` on every text, or it inherits a halo; and an explicit
        fill on every text, because the boxes' fill is white.

        ## The reply

        The file's path, the numbered annotations, and each assumption you made (viewport, signed in or
        not, empty or full).

        """##,
        "catalog/bundled/quality/qa-acceptance/SKILL.md": ##"""
        ---
        name: qa-acceptance
        description: Produce QA acceptance criteria and a manual validation plan for a feature change — golden path, edge cases, error states, performance limits, and explicit pass/fail evidence.
        key: lampboard/bundled/quality/qa-acceptance
        recommendedForRoles:
          - qa
          - engineer
          - product
        tags:
          - qa
          - acceptance
          - validation
          - testing
        ---

        # QA Acceptance

        Write acceptance criteria that a reviewer can run against the running app and decide pass or fail without asking the author. The criteria are the contract — automated tests cover correctness, QA covers feature-level behavior.

        ## When to use

        - A feature change is heading to QA and needs a written validation plan.
        - A reviewer is asked to verify a PR that touches user-visible behavior.
        - An incident postmortem requires a regression check before reopen-prevention.
        - A release candidate needs a pre-cut smoke pass.

        ## When not to use

        - The change is unit-test-only (utility refactor, internal naming). Acceptance criteria are unnecessary churn.
        - You are asked to write tests against API contracts. Use contract testing, not feature QA.

        ## Acceptance criteria format

        Each criterion is a single, independently-verifiable statement:

        ```md
        - **Given** <starting state>, **when** <action>, **then** <observable outcome>.
        ```

        Example:

        ```md
        - **Given** a CSV export with 0 rows, **when** the user clicks Export, **then** the file downloads with only the header row and the UI shows "Exported 0 rows".
        ```

        Avoid criteria that combine multiple `when`s or `then`s. Split them.

        ## What every plan must cover

        1. **Golden path.** The most common successful flow, end to end.
        2. **Empty and minimum states.** Zero items, one item, missing optional inputs.
        3. **Boundary inputs.** Max length strings, max numeric values, unicode, RTL text where applicable.
        4. **Error states.** Network failure, permission denied, validation failures, conflict (409), not found (404).
        5. **Concurrency and ordering.** Two users acting at once, race against background jobs, refresh during mutation.
        6. **Performance envelope.** The largest realistic input the change must handle without UI hangs or timeouts.
        7. **Backward compatibility.** Existing data, existing URLs, persisted user preferences continue to work.
        8. **Telemetry and audit.** Events, logs, or activity entries the change is supposed to emit.

        If a section is genuinely not applicable, write "N/A: <why>" — do not silently omit.

        ## Evidence

        Each criterion needs evidence on the verification pass:

        - Screenshot or short clip for UI behavior.
        - Copied console / network output for API behavior.
        - Log snippet or activity row for telemetry.
        - Timing measurement for performance criteria.

        "Looks good to me" without evidence is not a pass.

        ## Quarantine and follow-up

        - A failing criterion blocks acceptance unless explicitly waived by the person, with an open item for the follow-up.
        - "Known issue" without an open item is not a waiver.
        - If you add a new criterion mid-pass, restart the pass — partial coverage hides regressions.

        ## Handoff back to the author

        Return the validation plan with three sections:

        - **Pass.** Criteria that passed, with one-line evidence summaries.
        - **Fail.** Criteria that failed, with the exact reproduction.
        - **Blocked.** Criteria you could not run, with why.

        The author owns turning failures into either fixes or accepted deferrals.

        ## Anti-patterns

        - Acceptance phrased as test plan ("write a Cypress test for X"). Acceptance is what is true after the change ships; tests are how you check.
        - Criteria that depend on inspecting implementation details (selectors, query plans). Stay observable.
        - Long checklists with no priority. Mark must-pass criteria distinctly from nice-to-have.
        - Validation reports that say "passed" with no evidence. Reviewers cannot audit those.

        """##,
        "catalog/bundled/software-development/github-pr-workflow/SKILL.md": ##"""
        ---
        name: github-pr-workflow
        description: Prepare a GitHub pull request from a feature branch — branch hygiene, commit shape, title/body, verification notes, screenshots for UI work, and replies to review comments.
        key: lampboard/bundled/software-development/github-pr-workflow
        recommendedForRoles:
          - engineer
        tags:
          - github
          - pull-requests
          - code-review
          - release
        ---

        # GitHub Pull Request Workflow

        Ship a PR a reviewer can land without follow-up clarifying questions. The aim is high signal in the title and body, evidence the change works, and clean replies when feedback comes in.

        ## When to use

        - You are about to open a PR for a change that is functionally complete.
        - A reviewer left comments and you need to respond and push fixes.
        - A PR has been open more than a day and needs to be brought back into shape (stale conflicts, missing description, missing verification).

        ## When not to use

        - The change is not yet functionally complete. Finish the work first; draft PRs that bounce on review are noise.
        - The repository uses a non-GitHub forge. Adjust to that forge's conventions; do not force GitHub-isms.

        ## Branch hygiene before opening

        - Rebase or merge from the target base so the diff is current.
        - Squash WIP commits into reviewable units. Prefer one commit per logical change; do not force one-commit-per-PR if the work is genuinely multi-step.
        - Confirm tests, typecheck, and lint pass locally. Note any deliberate skips in the PR body.
        - Remove debug prints, commented-out code, and `TODO` markers that are not tracked.

        ## PR title

        - Imperative mood, under 70 characters.
        - Lead with the user-visible change, not the file touched. `Allow CSV export from reports table` beats `Update reports.tsx`.
        - If the repository uses a prefix convention (`ABC-1234:`, `[security]`), follow it.
        - No trailing period.

        ## PR body

        Use this structure:

        ```md
        ## Summary
        - 1–3 bullets describing what changed and why.

        ## Implementation notes
        - Anything non-obvious in the diff: trade-offs, dropped alternatives, gotchas.
        - Migration or config implications.

        ## Verification
        - The exact commands or steps you ran.
        - Screenshots or short clips for UI changes (required if pixels moved).
        - Edge cases you exercised by hand.

        ## Risk and rollback
        - What breaks if this is reverted, and how to revert cleanly.
        ```

        Skip the `Risk and rollback` section only for clearly trivial PRs (typos, docs).

        ## Verification evidence

        - Tests passing in CI is necessary, not sufficient. Reviewers also need to know the change behaves correctly end to end.
        - For UI work, include screenshots of the golden path and one edge case. Tag dark and light mode if the project supports both.
        - For migrations, include a dry-run plan and reversal steps.
        - For performance changes, include a before/after measurement, not adjectives.

        ## Replying to review comments

        - Reply on every comment, even with just "fixed in <commit-sha>" — silent fixes leave the reviewer guessing.
        - Push fixes as new commits while review is active; do not amend during review unless the reviewer agrees.
        - If you disagree with feedback, say so with one sentence of rationale and let the reviewer decide. Don't escalate over comments.
        - Re-request review explicitly after pushing changes.

        ## Merge checklist

        - All required checks green.
        - All review comments resolved.
        - PR title/body still accurate (update if scope changed mid-review).
        - A pull request only the person can merge is an item of kind `step`, with its link and its check (`gh pr view <n> --json state`), not a line in your reply.
        - Delete the branch after merge unless it is a long-lived integration branch.

        ## Anti-patterns

        - PR description that says "see commits". Reviewers should not need to read the log.
        - Mixing refactor and behavior change in the same PR with no separation in the body.
        - "Address feedback" commits that bundle unrelated edits. One commit per round of feedback is fine; one commit for everything in flight is not.
        - Force-pushing during active review without telling the reviewer.

        """##,
        "catalog/optional/product/design-critique/SKILL.md": ##"""
        ---
        name: design-critique
        description: Give a structured product design critique — user job clarity, hierarchy, affordance, error states, accessibility, and consistency — focused on what to change, in what order, and why.
        key: lampboard/optional/product/design-critique
        recommendedForRoles:
          - designer
          - product
          - engineer
        tags:
          - design
          - product
          - ux
          - review
        ---

        # Product Design Critique

        A structured critique pass for a screen, flow, or component. The output is a prioritized list of changes a designer or engineer can act on — not adjectives. Critique is not redesign; recommend, do not rebuild.

        ## When to use

        - A designer or engineer asks for feedback on a screen, mock, or live UI.
        - A feature is shipping and someone wants a final UX read.
        - A flow is suspected of causing user drop-off and you want a pre-research read before instrumentation.

        ## When not to use

        - The user wants a redesign. That is a design project, not a critique.
        - The work is so early that no concrete artifact exists. Sketch with them instead of critiquing air.
        - You have no context on the user job. Ask for it first; design critique without user context devolves into taste.

        ## Pre-critique context

        Before opening a screen, get:

        - **Who is the user.** Specific role and competence, not "users".
        - **What job they are doing on this screen.** One sentence.
        - **What success looks like.** What the user can do after this screen that they could not before.
        - **Where this screen sits in the larger flow.** What precedes and follows.

        If any of these is missing, ask. Critique without these is opinion.

        ## The pass (in order)

        1. **Clarity of the user job.**
           - Within 3 seconds of opening, is it obvious what this screen is for?
           - Does the primary action match the user's actual job, or a designer's preferred path?

        2. **Visual hierarchy.**
           - The most important thing on the screen should be the most prominent (size, weight, position, color).
           - Secondary actions should look secondary. Tertiary should be findable but not loud.
           - Headings should chunk content into the right groups for the task.

        3. **Affordance and signifiers.**
           - Clickable things look clickable.
           - Disabled things look disabled and explain why on hover/focus.
           - Drag, scroll, or swipe interactions are discoverable, not hidden.

        4. **States.**
           - Empty state (no data) is designed, not a blank rectangle.
           - Loading state communicates progress, not just spins.
           - Error states say what went wrong and what to do next, in the user's words.
           - Success state confirms without celebrating banal actions.

        5. **Inputs and forms.**
           - Labels visible, not just placeholders.
           - Validation runs at the right time (on blur, not on every keystroke unless the user is in a known-format field).
           - Required fields marked.
           - Field order matches the user's mental order, not the database order.

        6. **Accessibility.**
           - Sufficient color contrast (WCAG AA at minimum; AAA where reasonable).
           - Focus order is logical for keyboard navigation.
           - Interactive elements are reachable without a mouse.
           - Critical information is not color-only (icons, text, position back it up).
           - Touch targets at least 44×44 px on mobile.

        7. **Consistency.**
           - Tokens, components, and patterns match the rest of the product.
           - "Borrowed" patterns from other products are intentional, not accidental drift.

        8. **Copy.**
           - Buttons are verbs that name the outcome ("Save changes" beats "Submit").
           - Microcopy explains, does not decorate.
           - Tone matches the product voice.

        9. **Edge cases.**
           - Long content (long names, many items, RTL languages).
           - Tiny content (one item, zero items).
           - Slow network and offline behavior.
           - Permissions denied.

        ## Output format

        Group findings by severity, then by category. Each finding is one issue and one suggested fix.

        ```md
        ## Design critique: <screen name>

        ### Must-fix (blocks ship)
        - **<category>:** <one-line issue>. **Try:** <one-line suggestion>.

        ### Should-fix (before broader rollout)
        - **<category>:** <one-line issue>. **Try:** <one-line suggestion>.

        ### Nice-to-fix (when there's room)
        - **<category>:** <one-line issue>. **Try:** <one-line suggestion>.

        ### Strengths to keep
        - <one-line thing the design got right>
        ```

        Always include the "strengths to keep" section. It is not flattery — it is signal to the designer about what not to change in the next round.

        ## Anti-patterns

        - "I would do it differently" without saying what or why. That is preference, not critique.
        - Long critiques that bury must-fix items under nice-to-haves.
        - Suggesting net-new features under the guise of a critique.
        - Ignoring user context and grading on taste.
        - Treating a critique as approval. State approval explicitly if asked; otherwise critique is feedback, not sign-off.

        """##,
    ]
}
