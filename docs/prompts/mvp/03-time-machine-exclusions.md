# Time Machine exclusions

**Status:** Pending

## Goal

Add a Time Machine view to the app. It lists the cache and dependency folders that bloat backups, shows which ones Time Machine still includes and how large they are, and lets the owner exclude the ones they pick.

## Dependencies

- `mvp/01`: the package, the cache location table (`CacheLocation.standard()`), the sizing code (`measure` in `FileWalker.swift`), and the app window.

## Read first

- [Time Machine exclusions](../../architecture/project.md#time-machine-exclusions), [Safety rules](../../architecture/project.md#safety-rules), and [Known gaps](../../architecture/project.md#known-gaps) in the architecture reference.
- [reference/exclude-time-machine-cache.sh](../../../reference/exclude-time-machine-cache.sh) in full. It is 83 lines.
- `man tmutil`, for `isexcluded`, `addexclusion`, and `removeexclusion`.

## Decisions

### Candidates

Build the list from three sources, without requiring a junk scan first:

1. The fixed list in the script's `EXCLUDE_DIRS`, for the paths that exist.
2. The cache location table, `CacheLocation.standard()`. A row whose every entry is a cache of its own, such as `~/Library/Caches`, is one candidate: the folder itself. `/Library/Caches` and `/Library/Logs` are candidates. Leave out the per-user cache folder under `/private/var/folders`: `tmutil isexcluded` already reports it as excluded (checked on 2026-11-29).
3. Dependency directories found under the project roots `~/Code`, `~/Projects`, `~/Developer`, and `~/src`: `node_modules`, `.next`, and `.venv`, kept in one table so a name is one row to add. Do not descend into `.git` or into a matched directory. This closes the `~/Code`-only known gap for the app.

Show each candidate once, even when two sources name it, and drop a candidate that sits inside another candidate.

### Status

- Read status with `/usr/bin/tmutil isexcluded` and parse `[Excluded]` and `[Included]`. Show Unknown when the check fails, and never treat a failed check as excluded.
- Size each candidate with `measure` in `FileWalker.swift`.

### Applying

- Use fixed-path exclusions (`tmutil addexclusion -p`), as the script does. A fixed-path exclusion belongs to the path, so it survives a cache directory being deleted and recreated.
- Fixed-path exclusions need administrator rights. Apply the whole selected batch behind one authorization prompt. Only `tmutil` runs elevated; the app itself never runs as root.
- Directory names are untrusted text and this command runs as root. Pass each path as a separate, safely quoted argument, and reject a path that contains control characters. Never build the command by joining raw paths into a string.
- After applying, read every status again and show what changed and what failed. If `tmutil` reports that Full Disk Access is missing, show that with instructions and do not retry.
- Offer removing an exclusion (`tmutil removeexclusion -p`) for excluded rows, through the same path, so an exclusion made by mistake can be undone.
- Put the `tmutil` calls behind a command-runner protocol in the core library so tests can replace it.

### View

- A Time Machine section in the app window, beside the findings list.
- A table with location (home shown as `~`), size, and status, sorted largest first, with a checkbox per row.
- A summary of how much is already excluded and how much the current selection would add.
- An Exclude Selected control, and a Refresh control that re-reads status.

## Out of scope

- Excluding new directories automatically or on a schedule.
- Deleting backups or local snapshots, and choosing backup destinations.
- Sticky (extended-attribute) exclusions.

## Acceptance

- `swift build` and `scripts/test.sh` pass.
- Tests use the replaceable command runner and fixture trees and cover: status parsing for excluded, included, and failed checks; candidate de-duplication and nesting; dependency discovery that stops at `.git` and at matched directories; the exact arguments passed for add and remove; a path containing spaces, quotes, and `$(...)` reaches `tmutil` unchanged as a single argument; a path with a control character is rejected.
- The statuses in the view agree with `reference/exclude-time-machine-cache.sh --check` for the paths both cover.
- Excluding one test directory shows a single authorization prompt, `tmutil isexcluded` then confirms it, and removing the exclusion restores Included.

## When done

- Sync the docs with the architecture-sync skill: describe the delivered behavior in the architecture Reference, trim the Roadmap entry, and update the known gap this prompt affects.
- Record the outcome in this header, the [feature index](README.md), and the [prompt index](../README.md), then run the prompt-workflow sync for the other unfinished prompts.
