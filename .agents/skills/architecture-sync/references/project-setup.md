# Project setup

Use this workflow when asked to initialize a project or adopt the standard layout in an existing project.

## 1. Inspect the target

Use the named project root, or locate it from repository metadata and project entry points. Inspect existing architecture docs, agent instructions, and the types and targets of relevant filesystem entries. Identify project-specific policies and keep them with the project. Check destination paths and permissions before moving files.

## 2. Set up the docs and instructions

- Default to `docs/architecture/project.md` as the main reference. Reuse existing docs and migrate them when standardizing their layout is authorized. Preserve current edits and repair existing references to moved paths and section anchors. Use an approved local path when the project has a layout exception.
- Follow the [architecture document format](architecture-docs.md). During adoption, map existing material to its owning section, check implementation claims against source and configuration, and preserve approved decisions. Identify any content or incoming links the migration would lose.
- Use a real `.agents/` directory. Keep existing skills and rules. If this skill is available outside the project and absent locally, copy its folder with its references to `.agents/skills/architecture-sync/`. Respect existing local skill changes when updating an installed copy.
- Use a concise root `AGENTS.md` as the shared entry point. Preserve existing instructions and require agents to start project work at the main architecture map before inspecting or editing implementation. Link the map and applicable shared rules from this entry point. Keep Claude-specific instructions in `CLAUDE.md` after one `@AGENTS.md` import. Reconcile contradictory instructions with the user before editing the affected guidance.

## 3. Set up Claude Code

Use the relative directory symlink `.claude -> .agents`. If `.claude` is absent, create it from the project root with `ln -s .agents .claude`. If already correct, leave it in place.

Before converting a real `.claude/` directory, inventory the entries and confirm which settings, instructions, and skills Claude will load from the merged directory. Resolve collisions, unexpected links, and active runtime state before moving entries. When settings conflict, preserve both files and ask which settings should take effect. Keep ignored or private files excluded at their resolved paths, including local settings such as `.agents/settings.local.json` and scheduler state such as `.agents/scheduled_tasks.lock`. Use path and ignore checks for private files.

Once the layout is safe, move the entries to preserve to their counterparts under `.agents/`. Remove the old `.claude/skills` link if it already points at the shared skills directory. Remove the emptied directory and create the relative symlink. Preserve the earlier layout if a step fails. If an incompatible entry, active lock, or platform limitation prevents conversion, leave the current Claude layout intact and report the conflict. Complete the independent setup work.

## 4. Verify

Check local links and anchors, both entry points, Claude's symlink target and shared skill path, and the ignore status of local-only files. Review the resulting diff for unintended changes. Repeating setup on a conforming layout should make no changes.
