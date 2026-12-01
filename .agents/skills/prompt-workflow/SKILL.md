---
name: prompt-workflow
description: Write, run, and track executable project prompts in docs/prompts/. Adopt an existing collection or review unfinished prompts for drift after repository changes.
---

# Prompt workflow

Start prompt work at the project's architecture map. When writing, running, resuming, adopting, or syncing a prompt, identify the owning sections there before inspecting implementation. Read the shared contract and the affected sides of a boundary change. Load only the sections or child documents the task touches. Cite those sections in new prompts so the executor can follow the same route. If a project has no architecture map, use its instructions to locate the owning docs and source.

When setting up or adopting a prompt collection, or when asked to register this skill, add an entry for `prompt-workflow` covering writing, running, tracking, and syncing project prompts. Use the project's skill-routing section (such as `.agents/rules/rules.md`), or root `AGENTS.md` if the project has no routing section. Keep an equivalent entry and repair a stale link in place. Link to the project's copy of the skill when present, otherwise identify it by name.

## Layout and status

Keep standalone tasks in `docs/prompts/01-task.md` and related tasks in `docs/prompts/feature/01-task.md`. Use a descriptive kebab-case name and the next unused zero-padded number in each folder. Use the number alone for a standalone ID (`01`) and include the folder for a feature task (`feature/01`). Keep IDs stable across runs and use them for dependencies and sync proposals. Give supporting documents descriptive unnumbered names.

A feature's prompts run in number order, and a prompt depends only on lower-numbered prompts in its feature: `09` may depend on `02` and `06`, and `02` never depends on `09`. When a follow-up must run between two existing prompts, give it the earlier number with a decimal suffix (`02.1-task.md`, then `02.2-task.md`) and the matching ID (`feature/02.1`). Give any other new prompt the next number. This order holds inside a folder; `docs/prompts/README.md` keeps the order across features.

The prompt header owns its status. Start a new prompt like this:

```markdown
# Task title

**Status:** Pending
```

Keep the header, its row, and its feature summary in sync whenever recording progress.

- In `docs/prompts/README.md`, link each standalone task and each feature README once. Give each row a status and a brief description of what is done and what remains. Preserve project-wide execution order here when it matters.
- In each feature's `README.md`, list its tasks in number order with ID, linked title, description, dependencies, status, last run, and outcome or remaining work. Keep useful notes and run history.
- Derive the feature status from the task headers. Use `Canceled` if all tasks are canceled. Otherwise ignore canceled tasks and take the first matching rule below. Mention individual blockers in the summary even if another task can proceed.

| Feature condition | Status |
| --- | --- |
| All tasks are done | Done |
| Any task is in progress | In Progress |
| Every unfinished task is blocked | Blocked |
| Any task is done or partial | Partial |
| Otherwise | Pending |

## Write and run

Write a prompt an executor can follow without the original conversation. State the goal, scope, dependencies, relevant sources, decisions, and how to verify completion. Use project-specific conventions where they apply. Resolve consequential open questions with the user or explicitly leave them for the run. Save the prompt as `Pending` and index it. Execute only when asked.

Write the fewest prompts that do the work well: one when one is enough, three when three are needed. Split only where a single prompt would be too broad to finish and verify well. Settle a name, contract, or structure in the first prompt that needs it, so that no later prompt renames or rewrites what an earlier one produced.

Before a run, read the prompt and check the headers of its dependencies and of the earlier prompts in its feature. Ask how to proceed if any of them is unfinished. Reopen a `Done` or `Canceled` prompt only on an explicit request. Preserve earlier outcomes on a rerun.

### Decisions during a run

1. Before starting or resuming implementation, compare the prompt with the project's documented decisions, ownership boundaries, and contracts. Repeat the check when the user changes the approach.
2. If there is a conflict, cite the prompt requirement and the architecture section, explain the practical consequence, and ask the user to choose among the applicable options: adapt the prompt, grant a bounded exception, or change the architecture decision. If a requirement is missing or instructions leave the intended behavior ambiguous, ask the user what to build. Pause the affected step until the choice is clear. Use a decision the user has already made about that specific issue.
3. As soon as the user decides, edit the active prompt itself. Move answered questions into its decisions, replace superseded instructions, and revise the affected scope, dependencies, contracts, steps, and acceptance criteria. State the boundary of an approved exception in the prompt. For an approved architecture change, update the owning architecture document, distinguishing the decision from what is implemented.
4. Before marking the run `Done`, verify the implementation against the revised prompt and the agreed architecture. If the implementation differs, bring it into line or ask whether the user wants to revise the specification. Keep confirmed decisions in the prompt even if the run stops early.

Record `In Progress` when work starts and `Done` once verification passes. Use `Blocked` when all remaining work depends on resolving a specific issue. Use `Partial` when the run stops with some work complete and an actionable next step. Record the run date, outcome, and remaining work in the indexes. Use `Canceled` when the user retires a task, and record why.

## Sync after a repository change

1. Use the actual changes and confirmed decisions from the run or named diff. If an existing review identifies affected paths or contracts, use those findings to focus the check. Check once per change, including after partial runs. If the project has no prompt collection, there is nothing to sync.
2. Inspect the other unfinished prompts across all feature groups and at the root. Identify affected references, work now delivered or reassigned, and changes to contracts, dependencies, or acceptance criteria. Skip `Done` and `Canceled`. If nothing is affected, report that and finish.
3. Carry through specific downstream edits the user already approved. For the rest, present one batch keyed by prompt ID. Give the evidence, proposed edit (including simple path fixes), and any effect on status, dependencies, or summaries. Ask the user to accept, revise, or skip each proposal.
4. Apply confirmed changes to the affected prompt text and refresh its index entry and feature summary. Verify acceptance criteria before recording completion. Report deferred or unanswered proposals so the user can revisit them.

## Adopt existing prompts

When asked to bring a collection into this layout, inventory the working tree first. Identify executable prompts, supporting documents, IDs, groupings, dependencies, status records, run dates, notes, and inbound links. Surface missing or conflicting status records, ambiguous groupings, ID collisions, or a dependency on a later-numbered prompt in the same feature for a decision before changing the affected items.

Move the current files and preserve local edits, established IDs, dependency order, run history, and user notes. Translate `Not started` to `Pending`, `In progress` to `In Progress`, and `Superseded` to `Canceled`, carrying over the replacement reference or reason. Add headers even to closed prompts during adoption. Preserve their historical instructions apart from layout references.

Build the indexes from the reconciled records. Repair existing links, anchors, project instructions, and commands that use a moved path. Verify that each task appears once in its owning index, that header and index statuses agree, and that feature summaries match their tasks. Repeating adoption on a conforming collection should yield no edits.
