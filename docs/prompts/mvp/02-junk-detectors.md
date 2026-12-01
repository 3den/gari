# Leftover, duplicate, and malware detectors

**Status:** Done

## Goal

Complete "identify junk" by adding three detectors to the scanner from `mvp/01`: files left behind by uninstalled software, duplicate files, and possible malware. Their findings appear in the same list, largest first.

## Dependencies

- `mvp/01`: the package, the `Finding` contract, the `Detector` protocol with its `ScanContext`, `DiskScanner`, the scan scopes, the walk in `FileWalker.swift`, and the findings table.

## Read first

- [Junk scan](../../architecture/project.md#junk-scan), [Safety rules](../../architecture/project.md#safety-rules), [Finding contract](../../architecture/project.md#finding-contract), [Scan scope](../../architecture/project.md#scan-scope), and [Detectors](../../architecture/project.md#detectors) in the architecture reference.
- In [reference/hd-janitor.py](../../../reference/hd-janitor.py): `installed_ids`, `application_data`, `BUNDLE_ID`, `suspicious_launch_items`, `read_small`, and the executable check in `Inventory.caches`.

## Decisions

Use the `mvp/01` contract as it stands. If a detector needs something the contract cannot express, stop and ask before changing it. The owner approved two additions on 2026-11-30:

- `ScanOptions.duplicateMinimum`, 1 MB, because `ScanOptions` is the one place for the defaults.
- `ScanContext.items(reportedBy:)`, internal to the core library: it waits until the named detectors finish and returns the items they reported.

A file's bytes count toward at most one finding, as in `mvp/01`. Leftovers go before caches and unused items, and all of them go before duplicates. One exception: a file flagged inside a tool cache also lies inside that cache's own finding.

### Leftovers (`category: leftover`, risk `review`)

- Port the bundle-ID match from `application_data`: an entry under `~/Library/Application Support`, `Containers`, `Saved Application State`, `Preferences`, `HTTPStorages`, or `Caches` is a leftover when its name is a bundle ID that matches no installed app, either exactly or as a prefix. Skip `com.apple.` IDs. Before matching, strip `.plist`, `.savedState`, and `.binarycookies`, and a leading `group.` or `systemgroup.`.
- A bundle ID has three or more parts (the owner's answer on 2026-11-30). Every two-part name on the development Mac was something else, such as `zoom.us`, `Logitech.localized`, and the live database `default.store`.
- List an ID only when every location for it was fully read and unused since the cutoff, as the script does (the owner's answer on 2026-11-30). Without this rule, the live helpers of Docker and Zoom are listed, because their IDs do not start with their app's.
- Risk is `caution` when an item is outside the home folder (the owner's answer on 2026-11-30).
- Apply the same match under `/Library/Application Support`, `/Library/Caches`, `/Library/Preferences`, and `/Library/PrivilegedHelperTools`.
- These are fixed locations, so the detector runs in every scope, `quick` included, on the locations that lie inside the scope.
- Collect installed bundle IDs from `/Applications` and `~/Applications`, and also from apps Spotlight knows about elsewhere, so that an app installed outside the standard folders is not mistaken for uninstalled. Ask Spotlight in process for the IDs in its index, without reading the apps. Fall back to the folders alone when Spotlight is unavailable. When no app can be identified, report no data as a leftover.
- Leave `/System` unread (the owner's answer on 2026-11-30). It is never entered, and every app there has a `com.apple.` ID.
- Also report a launch item in `~/Library/LaunchAgents`, `/Library/LaunchAgents`, or `/Library/LaunchDaemons` whose program path no longer exists, whatever its age. A program on another volume is not missing. A launch item that matches a malware hint is listed as malware only.
- Produce one finding per bundle ID, with every location for that ID as its `items`. A cache entry that is a leftover belongs to this detector, not the cache detector. The cache detector reports every entry under the cache folders today, so make it leave out the entries this detector reports. The unused-item detector leaves out everything this detector reports, and the launch-item folders.
- Read each `Info.plist` and launch plist as size-capped data.

### Duplicates (`category: duplicate`, risk `review`)

- Walk the scope's roots. `quick` has none, so this detector reports nothing in a `quick` scan. Skip `~/Library`, hidden directories, dependency and build directories, the inside of packages, and the never-entered locations in `ProtectedLocations`. Consider regular files of 1 MB or more.
- A chosen folder is walked even when its own name is on that list, except inside `~/Library`, the Trash, a package, or a never-entered location. The Applications folders are walked (the owner's answer on 2026-11-30).
- A copy that lies inside an item another detector reported is left out of the sets, before anything is hashed (the owner's answer on 2026-11-30). Copies that are all unused show only as unused, and a kept copy never sits inside another finding.
- Risk is `caution` when an item is outside the home folder (the owner's answer on 2026-11-30).
- Never read a cloud placeholder: hashing one would download it.
- Narrow in three passes: equal size, then a hash of the first and last blocks, then a full streaming SHA-256.
- Two hard links to one file are one file, not duplicates. Such a file is offered as a copy only when all its names were found, because removing some of them frees nothing.
- Produce one finding per set. Keep one copy and list it in `related`; the other copies are the `items`, and `size` is their combined allocated size. Keep the copy outside Downloads when there is one, then the earliest created, then the shortest path.
- Hashing must not change a file's modification time. Check on a fixture whether it changes access time. Turn access-time updates off for the read (`setiopolicy_np`), because access time feeds the unused rule. If that does not work, record a known gap in the architecture reference.

### Possible malware (`category: malware`, risk `caution`)

- Port the static hints from `suspicious_launch_items`: a launch item in `~/Library/LaunchAgents`, `/Library/LaunchAgents`, or `/Library/LaunchDaemons` whose program or an argument points into a temporary, cache, or Downloads path, or that pipes a download into a shell. These are fixed locations, so they are checked in every scope, `quick` included, when they lie inside it.
- Port the cache hint: an executable script or library inside a tool cache from `CacheLocation.standard()`, which is a row that is not `eachEntry`. Check every tool cache, and report one finding per file (the owner's answer on 2026-11-30). Caches that hold executables as a matter of course, such as the Cargo registry and Xcode DerivedData, are flagged too.
- These are indicators. Word every reason as a possible indicator, never as a detection.
- Inspect only. Never start, unload, or modify a launch item, and name only the path that triggered the flag, not the item's command line.
- These findings are small, so a largest-first list buries them. Show a visible count of possible-malware findings above the table that filters to them when clicked.

## Out of scope

- A dedicated detector for version-manager runtimes or Homebrew packages (`runtime_versions`, `homebrew` in the reference script).
- Letting the owner choose which duplicate copy to keep.
- Scanning file contents for malware signatures, and any network lookup.
- Selecting and deleting findings (`mvp/04`).

## Acceptance

- `swift build` and `scripts/test.sh` pass.
- Tests use fixture trees and fixture plists and cover: an entry with an installed bundle ID is not a leftover; prefix matches; `com.apple.` is skipped; a two-part name and an ID used since the cutoff are not leftovers; one finding per bundle ID across locations; an entry that is a leftover is not also a cache or an unused item; a copy inside another finding is in no duplicate set; duplicate sets of two and three copies; hard links are not duplicates; a placeholder is never a candidate, so it is never opened (a test cannot make one); files of equal size and different content are not duplicates; the kept-copy order; both launch-item hints; a benign launch item produces no finding.
- A scan of the real home shows the three new categories in the filter. Spot-check two leftovers against the Applications folders and one duplicate set with `shasum -a 256`.
- An entire-disk scan also lists leftovers under `/Library`, and marks the ones that need an administrator.
- The scan changes nothing on disk, access times included.

## When done

- Sync the docs with the architecture-sync skill: describe the delivered detectors in the architecture Reference and trim the Roadmap entry.
- Record the outcome in this header, the [feature index](README.md), and the [prompt index](../README.md), then run the prompt-workflow sync for the other unfinished prompts.
