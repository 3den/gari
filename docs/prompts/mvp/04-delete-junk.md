# Delete junk

**Status:** Pending

## Goal

Let the owner select findings in the list and move them to the Trash, with a confirmation that matches the risk and a clear account of what moved and what stayed.

## Dependencies

- `mvp/01`: the `Finding` contract with per-item fingerprints, risk tiers, and `needsAdmin`, the `ProtectedLocations` tables, and the findings table.
- `mvp/02`: the leftover, duplicate, and malware findings, and `readFile` in `FileReader.swift`.

## Read first

- [Safety rules](../../architecture/project.md#safety-rules), [Trash move](../../architecture/project.md#trash-move), [Finding contract](../../architecture/project.md#finding-contract), [Scan scope](../../architecture/project.md#scan-scope), and [Decisions](../../architecture/project.md#decisions) in the architecture reference.
- [App window](../../architecture/project.md#app-window) in the architecture reference. The window has a sidebar with two sections, and this prompt works in Findings.
- `TimeMachineLocationCell.swift` and `TimeMachineModel.swift` in `Sources/HDJanitor/`, for the checkbox pattern the app already has: a toggle in the name cell, the checked state in the model, and cells that get the model as a value.
- In [reference/hd-janitor.py](../../../reference/hd-janitor.py): `move_item`, `apply_selection`, `file_activity`, `Activity`, `sig`, and `interact`. The script moves single verified cache files. The app moves any finding, including folders and apps, so port the order of checks rather than the cache-format checks.

## Decisions

### Selection

- A checkbox on every row whose finding the owner can move. Every such finding is selectable, whatever its risk.
- A finding with `needsAdmin` set has no checkbox and is left out of every select-all. It keeps Reveal in Finder, so the owner can remove it by hand.
- Nothing is selected after a scan. Offer a Select All Safe action, and a select-all that applies to the rows the current filter shows.
- Show a running count and total size of the selection.
- A shortcut for a select-all or for Move to Trash is also put on a button in the window, as in `TimeMachineShortcuts.swift`, because a menu item's shortcut stays off until its menu was opened. Such a shortcut uses no Shift, which a button in a window ignores. Taken already: Command-R, Command-period, Shift-Command-R, Command-1, Command-2, Command-E, Option-Command-E, Option-Command-R, and Option-Command-F.

### Confirmation

- A Move to Trash control opens a confirmation that totals the selection by risk tier.
- `review` items are listed by name. A grouped finding, such as 340 unused files in one folder, is shown as its folder and file count, not one line per file. A leftover or duplicate finding lists each item's path, because the folder its items share can be `~` or `/`.
- `caution` items need a second, explicit acknowledgement that names each one.
- For a selected launch item, say that moving the file does not stop a job that is already loaded until the next logout or restart.

### Moving

Put the move in the core library, behind a protocol for the Trash operation so tests can replace it. For each item, in order:

1. Refuse protected locations: the volume root, the home directory, `~/Library`, a top-level personal folder as a whole, the running app, and anything reached through a symbolic link. Take the never-entered and never-reported-whole tables from `ProtectedLocations`, and add `~/Library` and the running app.
2. Compare the item with its scan-time fingerprint. An item that changed since the scan is skipped.
3. Check that it is not in use: no other process has the item, or anything inside it, open, and an app bundle is not running. Port the open-file snapshot from `file_activity` and `Activity.block`. When the snapshot cannot be read, skip the item as unverified.
4. For a duplicate, compare the item again with a kept copy from `related`, through `readFile`. When no kept copy is there with the same content, skip the item. A finding has no fingerprint for `related`, so nothing else notices that the kept copy was deleted or edited after the scan.
5. Move it to the Trash with a system API that keeps Finder's Put Back working. Confirm that manually, and choose the API on that basis.

Rules that hold throughout:

- A failure never falls back to deleting. Nothing in this prompt removes a file permanently or empties the Trash.
- No elevation. An item the owner lacks permission to move is skipped with that reason. A `needsAdmin` finding cannot be selected, so this covers a permission that changed after the scan, and a folder the owner cannot write, such as an app that root owns in `/Applications`, which `needsAdmin` does not see.
- Each item succeeds or is skipped on its own. One failure does not stop the batch.
- Cancel stops after the current item.

### Results

- Report each item as moved or skipped with its reason, plus the count and size moved.
- A malware item can lie inside a cache finding. When that cache was moved in the same batch, report the item as moved with its cache.
- Remove fully moved findings from the list. A finding with some items left shows what remains.
- Say that the space is released when the Trash is emptied, and offer to open the Trash.

## Out of scope

- Permanent deletion and emptying the Trash.
- Removing anything that needs administrator rights.
- Unloading or disabling launch items.
- An undo inside the app beyond Finder's Put Back.

## Acceptance

- `swift build` and `scripts/test.sh` pass.
- Tests use fixture trees and the replaceable Trash operation and cover: a `needsAdmin` finding is not selectable and is left out of select-all; a file or folder changed since the scan is skipped; an item replaced by a symbolic link is skipped; an open file is skipped; each protected location is refused; an unreadable open-file snapshot skips everything; a duplicate whose kept copy is gone or changed is skipped; a malware item inside a cache moved in the same batch is reported as moved; a failing Trash operation leaves the item in place; a mixed batch reports per-item results; cancellation stops after the current item.
- By hand: scan, select one safe cache and one test file, and move them. Both are in the Trash, Put Back in Finder restores them, and the list and totals update.
- By hand: select a `caution` finding and confirm that the second acknowledgement is required.

## When done

- Sync the docs with the architecture-sync skill: describe the delivered behavior in the architecture Reference and trim the Roadmap entry.
- Record the outcome in this header, the [feature index](README.md), and the [prompt index](../README.md), then run the prompt-workflow sync for the other unfinished prompts.
