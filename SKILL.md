---
name: architecture-sync
description: Initialize or adopt a project's architecture docs and agent instructions, assess changes against project conventions, and keep affected docs current when behavior, contracts, commands, or decisions change.
---

# Architecture sync

Find the target project root and read the instructions that apply there. In a monorepo, check the affected packages for more specific guidance. Find the architecture reference and documentation owners through those instructions, the README, or existing docs. Use the existing layout for routine work. Default to `docs/architecture/project.md` when setting up the standard layout.

For explicit requests to initialize, adopt, or standardize a project, follow [Project setup](references/project-setup.md). For a review, assess the evidence and report findings within the requested scope.

During project setup or when asked to register this skill, add an entry for `architecture-sync` covering architecture guidance and changes to documented contracts, commands, or decisions. Use the project's skill-routing section (such as `.agents/rules/rules.md`), or root `AGENTS.md` if the project has no routing section. Keep an equivalent entry and repair a stale link in place. Link to the project's copy of the skill when present, otherwise identify it by name.

## Assess a change

1. Before inspecting implementation, follow the project's architecture map to the section that owns the behavior. For a boundary change, read the shared contract and the affected sides. Then inspect the relevant source, callers, tests, manifests, or CI to verify ownership and constraints.
2. Look for an existing implementation, extension point, installed library, or platform feature that fits the responsibility and contract. Prefer the smallest approach that preserves applicable boundaries, compatibility, and verification.
3. Check the request and the proposed approach against the project's documented conventions and established practices relevant to the change. Cite the project evidence for each material conflict. Apply these defaults where the project has no guidance: give facts a canonical home, link to source or configuration for implementation details, and distinguish current behavior, intended behavior, and plans. Keep examples and compatibility notes where readers need them.

## Resolve drift

Correct verified, mechanical drift within the authorized scope. When a request would break a convention, an existing decision, or a requirement, report the conflicting request, the rule and its location, the practical impact, and a conforming option. Before taking the conflicting step, ask whether to use that option, approve a scoped exception, or revise the governing decision, unless the user has already decided this specific conflict. Continue independent work while that decision is pending.

Handle disagreements between implementation and stated intent the same way when the intended behavior is unclear. Source establishes what runs. Project requirements establish what should run. Record approved recurring exceptions in the owning project guidance with scope and rationale. Document an approved change to the governing decision in its owning reference. Report one-time exceptions with the result.

## Sync affected docs

1. Identify changed behavior, decisions, contracts, reuse points, commands, names, paths, and anchors from the authorized work or named diff. Check the affected docs and repair existing entry-point or task links whose targets moved. Follow the documentation map to the owning sections and any shared contract the change crosses. When creating or maintaining architecture sections, use the [architecture document format](references/architecture-docs.md).
2. Update verified stale facts in every reference doc the documentation map lists, requirements included, as [Resolve drift](#resolve-drift) allows. Search them for each statement of a changed fact or rule and update every one. Link to the canonical explanation where duplication would drift. Document new boundaries, contracts, and operational constraints where readers need them. Move implemented items out of plans and keep any remaining gaps visible. Remove statements of absence, removal history, and justifications for what doesn't exist (see the format). Follow the project's rules for related workflows.
3. Check that the map reaches each changed owner without a return link from a detailed doc, source file, test, or configuration. Remove any such backlinks introduced by the change. Check changed claims, links, anchors, and commands against source and run the checks appropriate to the change. In the report, cite the changed files and decisions so readers can trace each finding. Flag known effects on work tracked elsewhere, unresolved drift, and approved exceptions. A second sync over the same inputs should yield no edits.

For an explicitly requested full pass, read the architecture reference and the docs it identifies, find their claims and owners, and apply the same sync and drift rules.
