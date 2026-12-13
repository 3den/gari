# Delete junk

**Status:** Done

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
- A finding with `needsAdmin` set has no checkbox and is left out of Select All. It keeps Reveal in Finder, so the owner can remove it by hand.
- A Risk filter follows the Category filter, and the two combine.
- Nothing is selected after a scan. One Select All checkbox checks or unchecks the rows the filters show. With Risk set to Safe it selects everything safe, so there is no separate Select All Safe action.
- Move to Trash takes only the rows that are checked and shown. A check on a row the filters hide stays, and is neither counted nor moved.
- Show a running count and total size of the checked rows that are shown.
- Move to Trash has the shortcut Command-Delete, on its menu item and on its button in the window, as in `TimeMachineShortcuts.swift`, because a menu item's shortcut stays off until its menu was opened. Select All has no shortcut.

### Listing

- In use means: another process has the item, or anything inside it, open; a program inside it is running; or a launch agent or daemon names it, or something inside it, as its program or an argument.
- A finding with an item in use is left off the list, unless it is possible malware. A leftover is left off whole. A group of files or copies loses only the items in use. The scan reads the open-file snapshot and the launch items once, before the detectors start.
- When the snapshot cannot be read, everything is listed and a note says that in-use items could not be told apart. The move checks again either way.

### Apps and their leftovers

The owner added this on 2026-11-30, after the first run: an unused app goes to the Trash with what it leaves behind.

- An unused app's finding holds the app first, then its data and the launch items that name it. The scan finds apps in a detector of its own, so the cache detector can leave out what an app claims without waiting for the walk.
- The data is every entry named after the app's bundle ID in the app-data folders, which gain `~/Library/WebKit`, `Application Scripts`, `Cookies`, and `Logs`. An entry belongs to the installed app with the longest ID that covers it. An ID that two apps in the Applications folders share goes with neither.
- Only data that was read in full, has gone unused since the cutoff, and is the owner's to move joins. The rest stays behind, and the reason counts it.
- A launch item joins when it names the app, or something inside it, as its program or an argument, its program exists, it is no possible malware, and it is the owner's to move. This is the in-use test, so a launch item that stays keeps the app off the list. The owner approved this wider test in place of "its program lies inside the app", which joined nothing on the development Mac.
- A launch item that names something inside a leftover's data joins that leftover, also when root owns it.
- The app in use, or a launch item of its finding in use, leaves the whole finding off the list. Data in use only leaves the finding.

### Confirmation

- A Move to Trash control opens a confirmation that totals the selection by risk tier.
- `review` items are listed by name. A grouped finding, such as 340 unused files in one folder, is shown as its folder and file count, not one line per file. A leftover, a duplicate, or an unused app with its leftovers lists each item's path, because the folder its items share can be `~` or `/`.
- `caution` items need a second, explicit acknowledgement that names each one.
- For a selected launch item, say that moving the file does not stop a job that is already loaded until the next logout or restart.

### Moving

Put the move in the core library, behind a protocol for the Trash operation so tests can replace it. For each item, in order:

1. Refuse protected locations: the volume root, the home directory, `~/Library`, a top-level personal folder as a whole, the running app, and anything reached through a symbolic link. Take the never-entered and never-reported-whole tables from `ProtectedLocations`, and add `~/Library` and the running app.
2. Compare the item with its scan-time fingerprint. An item that changed since the scan is skipped. So is a folder that cannot be read in full, as unverified, and the results then offer Full Disk Access.
3. Check that it is not in use, as Listing defines it. Port the open-file snapshot from `file_activity`, and the path and file checks of `Activity.block`. The script's table of tool names is not ported. Possible malware that is in use stays in place like anything else. When the snapshot cannot be read, skip the item as unverified.
4. For a duplicate, compare the item again with a kept copy from `related`, through `readFile`. When no kept copy is there with the same content, skip the item. A finding has no fingerprint for `related`, so nothing else notices that the kept copy was deleted or edited after the scan.
5. Move it to the Trash with a system API that keeps Finder's Put Back working. Confirm that manually, and choose the API on that basis.

Rules that hold throughout:

- A failure never falls back to deleting. Nothing in this prompt removes a file permanently or empties the Trash.
- No elevation. Reading and moving with administrator rights is `mvp/05`. An item the owner lacks permission to move is skipped with that reason. A `needsAdmin` finding cannot be selected, so this covers a permission that changed after the scan, and a folder the owner cannot write, such as an app that root owns in `/Applications`, which `needsAdmin` does not see.
- Each item succeeds or is skipped on its own. One failure does not stop the batch.
- Cancel stops after the current item.
- What goes with an unused app is handled after everything else, and moves only when its app moved in the same batch. The data of an app that stays is never touched.

### Results

- Report each item as moved or skipped with its reason, plus the count and size moved.
- A malware item can lie inside a cache finding. When that cache was moved in the same batch, report the item as moved with its cache.
- Remove fully moved findings from the list. A finding with some items left shows what remains. What stays of an unused app whose app moved shows as a leftover.
- Say that the space is released when the Trash is emptied, and offer to open the Trash.

## Out of scope

- Permanent deletion and emptying the Trash.
- Reading or removing anything that needs administrator rights, which is `mvp/05`.
- Unloading or disabling launch items.
- Data and folders that are named after an app and not after its bundle ID.
- Launch items of an uninstalled app that still run, which is `mvp/06`.
- An undo inside the app beyond Finder's Put Back.

## Acceptance

- `swift build` and `scripts/test.sh` pass.
- Tests use fixture trees and the replaceable Trash operation and cover: a `needsAdmin` finding is not selectable and is left out of Select All; the Risk filter; a checked row the filters hide is neither counted nor moved; a finding in use is not listed and the same finding as possible malware is; an unreadable snapshot lists everything with a note; a file or folder changed since the scan is skipped; a folder that cannot be read in full is skipped; an item a launch item names is skipped; an item replaced by a symbolic link is skipped; an open file is skipped; each protected location is refused; an unreadable open-file snapshot skips everything; a duplicate whose kept copy is gone or changed is skipped; a malware item inside a cache moved in the same batch is reported as moved; a failing Trash operation leaves the item in place; a mixed batch reports per-item results; cancellation stops after the current item; an unused app is listed with the data of its ID and of a helper ID; data that another installed app's longer ID covers, or of an ID two apps share, does not join; data that was used since, cannot be read in full, or needs an administrator stays behind; a launch item that names the app joins, and one that stays keeps the app off the list; what goes with an app is listed by no other detector; a launch item that names a leftover's data joins it; a leftover of no size is not listed; an app in use leaves its finding off whole; what goes with an app moves after it, and is skipped when the app stays; what an app left behind becomes a leftover.
- By hand: scan, select one safe cache and one test file, and move them. Both are in the Trash, Put Back in Finder restores them, and the list and totals update.
- By hand: select a `caution` finding and confirm that the second acknowledgement is required.
- By hand: select an unused app that has data. The confirmation names the app and each data path under the caution checkbox, all are in the Trash afterwards, and Put Back restores them. A data item skipped as changed means macOS touched it when the app moved.

## When done

- Sync the docs with the architecture-sync skill: describe the delivered behavior in the architecture Reference and trim the Roadmap entry.
- Record the outcome in this header, the [feature index](README.md), and the [prompt index](../README.md), then run the prompt-workflow sync for the other unfinished prompts.
