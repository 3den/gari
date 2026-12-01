# HD Janitor: Architecture

HD Janitor helps a Mac owner reclaim disk space: it finds junk, keeps bloat out of Time Machine backups, and removes what the owner selects. The native macOS app scans a scope the owner chooses and lists caches and unused items, largest first. Two command-line scripts in [reference/](../../reference/) do the rest today: a Python scanner that also moves verified cache files to the Trash, and a zsh script that excludes cache and dependency directories from Time Machine. The app ports their behavior, and the [Roadmap](#roadmap) lists what remains.

## Reference

### Documentation map

| When you are changing | Read | What you will find there |
| --- | --- | --- |
| Building, testing, or bundling the app | [App commands](#app-commands) | The commands, and why tests run through a script |
| The types detectors and the window share | [Finding contract](#finding-contract) | `Finding`, `Detector`, `DiskScanner`, and the options, with their files |
| What a scan covers, and what it never enters or reports whole | [Scan scope](#scan-scope) | The four scopes and the protected-location tables |
| How the app finds, ages, sizes, or classifies junk | [Detectors](#detectors) | Each detector, its location table, and the sizing and age rules |
| The app's interface | [App window](#app-window) | The views, the scan model, and the menu |
| How the reference script finds junk | [Junk scan](#junk-scan) | Each scan, what it reports, and the function that owns it |
| Anything that moves or removes files | [Safety rules](#safety-rules), then [Trash move](#trash-move) | The invariants every implementation keeps, and the verification sequence before a move |
| Time Machine exclusions | [Time Machine exclusions](#time-machine-exclusions) | The exclusion list, how status is read, how exclusions are applied |
| What gets built next, and decisions already made | [Roadmap](#roadmap) | Stack and product decisions, the planned features, open questions |
| A planned feature's implementation | [docs/prompts/](../prompts/README.md) | The executable prompts, their order, and their status |
| Architecture docs, documented contracts, commands, or decisions | [architecture-sync](../../.agents/skills/architecture-sync/SKILL.md) skill | How to assess a change against this document and keep it current |
| Writing, running, or tracking a prompt | [prompt-workflow](../../.agents/skills/prompt-workflow/SKILL.md) skill | Prompt layout, statuses, and the sync that follows a repository change |
| Swift, SwiftUI, Mac interface, or app bundle code | [Skills](../../AGENTS.md#skills) in the agent instructions | The skill for each kind of code, and what outranks the third-party skills |

### App commands

The app is a SwiftPM package built with the Swift 6.2 Command Line Tools. It targets macOS 14 and has no third-party dependencies.

| Command | What it does |
| --- | --- |
| `swift build` | Build the core library and the app |
| `scripts/test.sh` | Run the tests. Extra arguments go to `swift test`, such as `--filter CacheDetectorTests` |
| `scripts/bundle.sh` | Build the release app into `build/HD Janitor.app` with the identifier `work.cleah.HDJanitor`, sealed with an ad hoc signature |
| `HDJANITOR_REAL_SCAN=quick scripts/test.sh --filter RealScanTests` | Scan the real disk, print the largest findings, and check that nothing is listed twice. The value is `quick`, `home`, `disk`, or a folder's path. `HDJANITOR_DAYS=N` sets the unused period |
| `HDJANITOR_BENCH=~ scripts/test.sh --filter RealScanTests` | Time the walk of a folder against a serial walk and `du -skx` |

Always run tests through [scripts/test.sh](../../scripts/test.sh). The Command Line Tools keep Swift Testing outside the default search paths and ship its Foundation overlay without module files, so the script passes the framework path and turns off cross-import overlays. Plain `swift test` fails to compile. With the same flags in `Package.swift` it exits 0 without running a test.

[Package.swift](../../Package.swift) defines three targets:

- `HDJanitorCore` in [Sources/HDJanitorCore/](../../Sources/HDJanitorCore/): the scan logic. It imports no SwiftUI or AppKit.
- `HDJanitor` in [Sources/HDJanitor/](../../Sources/HDJanitor/): the SwiftUI app.
- `HDJanitorCoreTests` in [Tests/HDJanitorCoreTests/](../../Tests/HDJanitorCoreTests/): tests of the core library and of the window's `ScanModel`. They build fixture trees in a temporary directory ([Fixture.swift](../../Tests/HDJanitorCoreTests/Fixture.swift)).

### Finding contract

Detectors, the window, and the planned features share these types. Extend them; do not rename or reshape them.

| Type | File | What it is |
| --- | --- | --- |
| `Finding` | [Finding.swift](../../Sources/HDJanitorCore/Finding.swift) | One row of the list: a stable `id`, a `category`, the `items` that removing it would move, `related` paths shown and never removed, `size`, `lastUsed`, `risk`, a one-line `reason`, the `detector` that produced it, and `needsAdmin` |
| `FindingItem`, `Fingerprint` | same | A file URL with its scan-time identity, size, and modification time. For a folder the size is the whole tree's, with a hard-linked file counted at each of its names, and the time is the latest inside it. `measure` of the same item later gives an equal fingerprint unless the item changed |
| `FindingCategory` | same | `cache`, `unusedFile`, `unusedFolder`, `unusedApp`, `leftover`, `duplicate`, `malware` |
| `RiskTier` | same | `safe` (recreated on demand), `review` (unique to this Mac), `caution` (removal could break software, or the finding is uncertain) |
| `ScanNote` | same | A location the scan could not read, with the reason |
| `ScanScope`, `ScanOptions` | [ScanOptions.swift](../../Sources/HDJanitorCore/ScanOptions.swift) | The scope, and the one place for the defaults: unused after 200 days, heavy items from 100 MB, caches from 10 MB |
| `Detector` | [DiskScanner.swift](../../Sources/HDJanitorCore/DiskScanner.swift) | A protocol with an `id`, a `title`, and an async `scan` that reports through a `ScanContext` and returns early when cancelled |
| `ScanContext` | same | What a scan receives: the options, the home folder, the Applications folder, the cutoff date, `report`, `note`, and `needsAdmin` |
| `DiskScanner` | same | Runs its detectors concurrently and streams `ScanEvent`s: started, finding, note, progress, finished. Ending the stream's consumer cancels the scan |
| `ProtectedLocations` | [ProtectedLocations.swift](../../Sources/HDJanitorCore/ProtectedLocations.swift) | The never-entered and never-reported-whole tables, and which folders are other users' homes |

`needsAdmin` is true when the owner cannot move at least one item without administrator rights. It is read at scan time from the permissions of the item's parent folder alone, which [misses some items](#known-gaps). `[Finding].largestFirst()` gives the list order. `displayPath` and `sanitized` in [DisplayPath.swift](../../Sources/HDJanitorCore/DisplayPath.swift) show the home folder as `~` and escape characters that do not print.

A new detector conforms to `Detector` and joins the default list in `DiskScanner.init`.

### Scan scope

The owner chooses what a scan covers. `ScanScope` resolves the choice to walk roots, and drops a root that lies inside another.

| Scope | Covers |
| --- | --- |
| `quick` | Only locations known to collect junk, with no open-ended walk: the cache location table, the usual-junk folder table, and the Applications folders |
| `home` | Every `quick` location inside the home folder and `/Applications`, plus a full walk of the home folder |
| `entireDisk` | Every `quick` location, plus a full walk of the startup disk from `/` |
| `folders` | The folders the owner picks, with every `quick` location inside them |

`DiskScanner.validate` refuses a scan as root, and refuses a chosen folder that is missing or on another volume. `WalkRules.start` in [FileWalker.swift](../../Sources/HDJanitorCore/FileWalker.swift) guards every place a walk starts, whether from a table or chosen: it must be on the startup disk, and must not be a link, lie behind one, or be a cloud placeholder.

A chosen folder is treated as follows:

- A cache location, or one entry of a cache folder, is listed once, as a cache.
- A folder inside `~/Library`, or `~/Library` itself, is walked like any other. The Trash is not.
- A folder that is never entered, or that is a package or inside one, is left out with a note.

`ProtectedLocations.standard` holds two tables:

- **Never entered:** `/System`, `/usr` except `/usr/local`, `/bin`, `/sbin`, `/dev`, `/Volumes`, `/private/var/db`, `/private/var/vm`, `/.vol`, `/.nofollow`, `/.resolve`, any entry with the System Integrity Protection `restricted` flag, and every folder in `/Users` except the owner's own home and `Shared`. Another user's home becomes one note. Skipping `/System` also keeps `/System/Volumes/Data`, which holds the same files as `/Users`, from being counted twice.
- **Never reported as a whole:** a scan root, the home folder, a top-level personal folder, `/Applications`, `/Users`, `/Users/Shared`, `/opt`, `/private`, `/private/var`, `/private/tmp`, and `/Library` and `/usr/local` with the folders directly under each. Their contents are reported instead.

### Detectors

| Detector | File | Reports |
| --- | --- | --- |
| Caches | [CacheDetector.swift](../../Sources/HDJanitorCore/CacheDetector.swift) | Each cache or log folder of 10 MB or more as a `cache` finding, whatever its age. Risk is `safe`, or `review` inside a Git worktree |
| Unused items | [UnusedItemDetector.swift](../../Sources/HDJanitorCore/UnusedItemDetector.swift) | Folders, groups of files, and apps of 100 MB or more that nobody has used since the cutoff. Risk is `review` inside the home folder, and `caution` for apps and for anything outside it |

Both detectors read their locations from tables in [JunkLocations.swift](../../Sources/HDJanitorCore/JunkLocations.swift), where adding a location is one row:

- `CacheLocation.standard()` lists the tool caches (npm, Go, Homebrew, pip, nvm, pyenv, rbenv, Xcode DerivedData, Gradle, Cargo, pnpm, Yarn) and the folders whose every entry is a cache or log of its own: `~/Library/Caches`, `~/.cache`, `/Library/Caches`, the per-user cache folder under `/private/var/folders`, `~/Library/Logs`, and `/Library/Logs`. A row inside another cache is reported on its own, and the outer cache leaves its bytes out.
- `JunkFolder.standard` lists folders that usually hold heavy leftovers, are checked in every scope, and are never reported whole: `~/Downloads`, iOS device backups, Xcode archives, iOS device support files, and simulator devices.

The unused-item rules:

- The walk covers the scope's roots except `~/Library`, `~/.Trash`, the Applications folders, and every cache location, so a file's bytes count toward at most one finding.
- A package is one item, and nothing inside it is reported. `isPackage` knows a folder for a package by its extension: one that macOS or an installed app declares as a package, or one of a fixed list.
- The topmost folder or package whose whole contents are unused is one `unusedFolder` finding. A folder counts as wholly unused only when everything inside it was read and nothing inside was skipped.
- In a folder that is still in use, or that is never reported whole, the unused files directly inside it form one `unusedFile` finding with the files as its items, when together they reach the minimum.
- In an Applications folder only apps are reported, up to two folders deep. An app is `unusedApp` when its Spotlight last-used date (`spotlightLastUsed`) is before the cutoff. An app installed or updated after the cutoff, or with no Spotlight date, is left alone. An update shows as a change inside the bundle, and an app without a use count has no date, because Spotlight answers with the modification date for an item it has not indexed. Spotlight is asked before the app is sized.

Sizing and age live in [FileWalker.swift](../../Sources/HDJanitorCore/FileWalker.swift):

- `walk` reads each folder with `getattrlistbulk`, one system call per batch of entries, and walks subfolders concurrently. On a 256 GB home folder it took 18 seconds, against 53 for a serial walk and 48 for `du -skx`, with totals that agree.
- Size is the space allocated on disk. A hard-linked file counts once per scan, through one `HardLinks` set that the detectors share. `Subtree.allocated` counts it at each name, for the fingerprint.
- A file's activity is the later of its access and modification times. A folder's activity is the latest inside it, counting each folder's own modification time.
- The walk never follows a symbolic link, opens no path that has a link in it (`openFolder`), never crosses a mount point, and skips cloud placeholders and `restricted` entries. A skipped or unreadable entry leaves every folder above it incomplete, and an unreadable one also produces a `ScanNote`. `WalkRules.entries` lists one folder under the same guards.

### App window

[Sources/HDJanitor/](../../Sources/HDJanitor/) holds one window ([HDJanitorApp.swift](../../Sources/HDJanitor/HDJanitorApp.swift), [ContentView.swift](../../Sources/HDJanitor/ContentView.swift)). [ScanModel.swift](../../Sources/HDJanitor/ScanModel.swift) owns its state: it starts and cancels the scan, applies the events, and keeps the scope, the chosen folders, and the unused period in `UserDefaults`, so the window reopens on the last choice.

| View | Shows |
| --- | --- |
| `ScanControls`, `ScanProgressView` | The scope control, the chosen folders, the "unused for at least N days" field, and progress that names the running detectors |
| `ScanButton`, `ScanMenuItems` | Scan (Command-R), Cancel (Command-period or Escape), and Reveal in Finder (Shift-Command-R). The Scan and Cancel button ends the scope line of `ScanControls`, and all three are in the Scan menu |
| `FilterBar` | The category filter with a count per category, and the count and total size of the rows shown |
| `FindingsTable`, `FindingRow` | Size, name, location, category, risk, last used, and reason, sorted largest first by default. A lock marks a finding that needs administrator rights. A double-click or the context menu reveals the row under the pointer in Finder |
| `EmptyFindingsView` | Over an empty table: no scan yet, a cancelled scan, or nothing to list |
| `NotesView` | The locations that could not be read, with the Full Disk Access hint |

### Reference scripts

Both scripts run from a regular macOS account and use only tools that ship with macOS.

| Command | What it does |
| --- | --- |
| `reference/hd-janitor.py` | Scan, print the report, then prompt for a selection to move to the Trash |
| `reference/hd-janitor.py --check` | Print the report and exit. Piped runs also only report |
| `reference/hd-janitor.py --days N` | Set the minimum age in days (default 200) |
| `reference/hd-janitor.py --projects DIR` | Scan this project root instead of the defaults (repeatable) |
| `reference/hd-janitor.py --details` | Expand groups and review entries into individual files |
| `reference/hd-janitor.py --skip-personal` | Omit the personal-folder inventory |
| `reference/exclude-time-machine-cache.sh` | Exclude every listed directory that Time Machine still includes |
| `reference/exclude-time-machine-cache.sh --check` | Report each directory's status without changing anything |

### Junk scan

[reference/hd-janitor.py](../../reference/hd-janitor.py) owns the scan. `main` runs the scans below in order against one `Inventory`, which collects four kinds of result:

- **Groups** of selectable `Item`s: files the script has verified and can move.
- **Review** entries: protected content shown for the owner to handle by hand.
- **Flags**: possible-malware indicators.
- **Notes**: locations the scan could not read.

An item is old when its last activity is before the cutoff. `last_activity` is the later of access and modification time for a file, and the modification time for a directory.

| Scan | Function | Reports |
| --- | --- | --- |
| Launch items | `suspicious_launch_items` | Flags for LaunchAgents and LaunchDaemons whose program points into a temporary, cache, or Downloads path, or that pipe a download into a shell |
| Tool caches | `Inventory.caches`, `cache_roots`, `cache_kind` | Groups for npm, Go build, Homebrew bottle, pip wheel, and nvm/pyenv/rbenv archive files whose format and public origin verify. Other old cache content is review-only. Executables inside these caches are flagged |
| Git projects | `Inventory.projects`, `project_kind` | Groups for Git-ignored Python bytecode with a tracked source file and Next.js webpack cache packs, in repositories under `~/Code`, `~/Projects`, `~/Developer`, `~/src`. Other old ignored content is review-only |
| Version managers | `runtime_versions` | Review entries for installed runtimes under nvm, rbenv, pyenv, nodenv, rustup, asdf, mise, and fnm |
| Homebrew | `homebrew`, `cached_brew_status` | Review entries for kegs installed as a dependency that nothing depends on, and for deprecated or disabled formulae and casks. Reads receipts and the cached catalog offline |
| Applications and leftovers | `application_data`, `installed_ids` | Review entries for data under `~/Library` whose bundle ID matches no installed app, for old application caches, and for apps whose Spotlight last-used date is before the cutoff |
| Personal folders | `Inventory.personal` | Review entries for old files in Desktop, Documents, Downloads, Movies, Music, Pictures, and Public |

`report` prints selectable groups and review entries largest first. `interact` reads a selection (`pick` accepts numbers, ranges, and `all`) and requires typing `TRASH <count>` before anything moves.

### Trash move

`apply_selection` moves one file at a time through `move_item`, in this order:

1. `Activity.require_idle` blocks the whole group when a process has the cache or project open, a listed file is open, a related tool is running (`PRODUCERS`), or a launch item references the location. The open-file snapshot comes from `lsof` in `file_activity`. If it cannot be read, nothing in the group moves.
2. The file is opened without following links and compared with its scan-time fingerprint (`sig`). A changed or recently used file stays.
3. `valid_contents` checks the bytes against the expected cache format without unpacking or executing them.
4. `only_our_handle` asks libproc whether any other process holds the file.
5. `rename_exclusive` moves the file into `~/.Trash/HD Janitor <timestamp> <token>/`, mirroring its path under home (`Trash.destination`). The rename never overwrites, and `directory` pins each parent directory by descriptor.
6. The moved file's identity is checked again. A file that was swapped during the rename is put back.

A file that fails any step stays where it is and is counted as kept. The run ends by printing the recovery folder.

### Time Machine exclusions

[reference/exclude-time-machine-cache.sh](../../reference/exclude-time-machine-cache.sh) owns exclusions. Its list is `EXCLUDE_DIRS` (`/System`, `/opt/homebrew`, `~/Library/Caches`, `~/Library/Logs`, `~/Library/Developer`, and the tool directories under home) plus every `node_modules`, `.next`, and `.venv` directory found under `~/Code`.

For each directory it reads the status with `tmutil isexcluded`. Without `--check`, a directory that is still included gets a fixed-path exclusion through `sudo tmutil addexclusion -p`, and the status is read again to confirm. A fixed-path exclusion belongs to the path, so it survives the directory being deleted and recreated. The exit status is nonzero when any check or exclusion fails.

### Safety rules

The reference scripts keep these rules, and every implementation keeps them:

- **Regular account.** Scanning and moving run as the logged-in user, never as root (`DiskScanner.validate` in the app). Elevation is limited to changing Time Machine exclusions with `tmutil`.
- **Metadata-only scan.** The scan stays on the startup disk, which holds the home folder. It never crosses a mount point, never follows a symbolic link, and skips cloud placeholders so that it never triggers a download (`walk` in the script and in the app's `FileWalker.swift`).
- **Scanned content is data.** Nothing found on disk is executed, imported, or unpacked. Metadata files are read with a size cap (`read_small`).
- **Launch items are inspected only.** They are never started, unloaded, or changed. Their command lines are not printed; a flag names only the path that triggered it.
- **Removal means Trash.** A removed item goes to the Trash, never overwrites anything there, and the owner is told where to recover it.
- **Verify immediately before moving.** An item that changed since the scan, or that another process is using, stays in place.
- **Failures keep the file.** A failed check or move leaves the item where it was and is reported to the owner.
- **Paths are untrusted text.** File names are sanitized before display (`plain` in the script, `sanitized` in the app) and are never interpolated into a shell command.

### Prompts and skills

Planned work is written as executable prompts under [docs/prompts/](../prompts/README.md), governed by the prompt-workflow skill. Changes that affect this document go through the architecture-sync skill. Skills live in [.agents/skills/](../../.agents/skills/). [AGENTS.md](../../AGENTS.md#skills) lists each one with the work it covers, and states what outranks the third-party skills.

## Known gaps

- **The script reports logical sizes.** `hd-janitor.py` sums `st_size` (`tree_info`, `Item.bytes`), so APFS clones and sparse files overstate the space a removal frees, and compressed files misstate it. Start at `tree_info`. The app reports allocated size.
- **The app counts an APFS clone in full.** A finding's size matches `du`, so removing a file that shares its blocks with a clone frees less than the size shown. Start at `walk` in `FileWalker.swift`.
- **An access time can be old although the file is in use.** macOS refreshes it when a file is run or memory-mapped, but an ordinary read refreshes it only when it is older than the modification time. A file that is read daily and never edited can therefore be listed as unused, with a reason that says it was not opened. Start at `walk` in `FileWalker.swift`.
- **`needsAdmin` reads only the parent folder.** Moving a folder also needs write permission on the folder itself, so an app that root owns in `/Applications` is not marked. Start at `ScanContext.needsAdmin` in `DiskScanner.swift`.
- **Findings that share a hard-linked file can trade its bytes.** They go to the finding that is read first, so a size can differ from scan to scan, and a small finding can drop below its minimum. Start at `HardLinks` in `FileWalker.swift`.
- **The first scan after a restart is slow.** A Quick scan of a Mac with 64 GB of developer caches took 90 seconds on a cold disk cache and 5 to 10 seconds when repeated. The time goes to reading folder metadata from disk.
- **Full Disk Access does not survive a rebuild.** `scripts/bundle.sh` seals the app with an ad hoc signature, which changes with every build, so macOS asks for the grant again. A stable signing identity fixes this; see the open question on signing.
- **The app's views have no automated check.** The tests cover the core library and `ScanModel`. The layout, the table, the folder picker, and Reveal in Finder are verified by hand.
- **Dependency directories are found only under `~/Code`.** `exclude-time-machine-cache.sh` leaves `node_modules`, `.next`, and `.venv` directories in other project folders in the backup. Start at the `find` call that extends `EXCLUDE_DIRS`.

## Roadmap

### Decisions

- **Native macOS app in SwiftUI, built with SwiftPM alone.** The development machine has the Swift command-line tools without Xcode, so the app is built, tested, and bundled with the [app commands](#app-commands). A core library holds scanning, exclusions, and Trash logic with its tests, and the app target holds the interface.
- **The scripts are a behavior reference.** The app ports their rules and does not call them.
- **Deleting moves to the Trash.** The app has no permanent delete.
- **Every finding the owner can move is selectable.** Each finding carries a risk tier: safe, review, or caution. Nothing is selected in advance, and caution items need an extra confirmation.
- **Findings are ordered largest first**, by the space they occupy on disk.
- **The owner chooses what a scan covers.** The scopes are a quick check of the locations that usually hold junk, the home folder, the entire startup disk, or chosen folders. The owner also sets how long an item must go unused before it is reported, 200 days by default.
- **The scan stays on the startup disk and out of the operating system.** It never enters another volume, `/System`, or any location under System Integrity Protection.
- **A finding that needs administrator rights is listed and marked.** It is not selectable and the app does not move it, so moving files never needs elevation.

### Identify junk

The list gains three more kinds of finding: files left behind by uninstalled software, duplicates, and possible malware. Prompt [mvp/02](../prompts/mvp/02-junk-detectors.md) owns the details.

### Exclude bloat from Time Machine backups

The owner sees which cache and dependency folders Time Machine still backs up, with their sizes, and excludes them from the app. Prompt [mvp/03](../prompts/mvp/03-time-machine-exclusions.md) owns the details.

### Delete junk

The owner selects findings from the list and moves them to the Trash. Prompt [mvp/04](../prompts/mvp/04-delete-junk.md) owns the details.

### Open questions

- How the app is signed, notarized, and distributed.
- How the app guides the owner through granting Full Disk Access.
