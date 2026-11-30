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
