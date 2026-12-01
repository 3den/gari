# HD Janitor: Architecture

HD Janitor helps a Mac owner reclaim disk space: it finds junk, keeps bloat out of Time Machine backups, and removes what the owner selects. The native macOS app scans a scope the owner chooses and lists caches, unused items, leftovers of uninstalled software, duplicates, and possible malware, largest first. It also shows what Time Machine excludes, and adds or removes exclusions. Two command-line scripts in [reference/](../../reference/) are the behavior reference: a Python scanner that also moves verified cache files to the Trash, and a zsh script that excludes cache and dependency directories from Time Machine. Moving files to the Trash is the part the app does not do yet, as the [Roadmap](#roadmap) says.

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
| Time Machine exclusions | [Time Machine exclusions](#time-machine-exclusions) | The exclude list, what is suggested, how status is read, how a change runs as administrator, and the script |
| What gets built next, and decisions already made | [Roadmap](#roadmap) | Stack and product decisions, the planned features, open questions |
| A planned feature's implementation | [docs/prompts/](../prompts/README.md) | The executable prompts, their order, and their status |
| Syncing the project-owned skills | [Skill sources](../../.agents/skills/SOURCES.md#project-owned-skills) | The shared repository, subtree pull/push commands, and conflict recovery |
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
| `HDJANITOR_TIME_MACHINE=1 scripts/test.sh --filter RealScanTests` | Check that the app and the reference script read the same Time Machine statuses, and print what the app would suggest. It changes nothing |
| `HDJANITOR_BENCH=~ scripts/test.sh --filter RealScanTests` | Time the walk of a folder against a serial walk and `du -skx` |

Always run tests through [scripts/test.sh](../../scripts/test.sh). The Command Line Tools keep Swift Testing outside the default search paths and ship its Foundation overlay without module files, so the script passes the framework path and turns off cross-import overlays. Plain `swift test` fails to compile. With the same flags in `Package.swift` it exits 0 without running a test.

[Package.swift](../../Package.swift) defines three targets:

- `HDJanitorCore` in [Sources/HDJanitorCore/](../../Sources/HDJanitorCore/): the scan logic. It imports no SwiftUI or AppKit.
- `HDJanitor` in [Sources/HDJanitor/](../../Sources/HDJanitor/): the SwiftUI app.
- `HDJanitorCoreTests` in [Tests/HDJanitorCoreTests/](../../Tests/HDJanitorCoreTests/): tests of the core library and of the window's `ScanModel` and `TimeMachineModel`. They build fixture trees in a temporary directory ([Fixture.swift](../../Tests/HDJanitorCoreTests/Fixture.swift)). A test cannot make a cloud placeholder, so the placeholder tests check flags.

### Finding contract

Detectors, the window, and the planned features share these types. Extend them; do not rename or reshape them.

| Type | File | What it is |
| --- | --- | --- |
| `Finding` | [Finding.swift](../../Sources/HDJanitorCore/Finding.swift) | One row of the list: a stable `id`, a `category`, the `items` that removing it would move, `related` paths shown and never removed, `size`, `lastUsed`, `risk`, a one-line `reason`, the `detector` that produced it, and `needsAdmin` |
| `FindingItem`, `Fingerprint` | same | A file URL with its scan-time identity, size, and modification time. For a folder the size is the whole tree's, with a hard-linked file counted at each of its names, and the time is the latest inside it. `measure` of the same item later gives an equal fingerprint unless the item changed |
| `FindingCategory` | same | `cache`, `unusedFile`, `unusedFolder`, `unusedApp`, `leftover`, `duplicate`, `malware` |
| `RiskTier` | same | `safe` (recreated on demand), `review` (unique to this Mac), `caution` (removal could break software, or the finding is uncertain) |
| `ScanNote` | same | A location the scan could not read, with the reason |
| `ScanScope`, `ScanOptions` | [ScanOptions.swift](../../Sources/HDJanitorCore/ScanOptions.swift) | The scope, and the one place for the defaults: unused after 200 days, heavy items from 100 MB, caches from 10 MB, duplicates from 1 MB of content |
| `Detector` | [DiskScanner.swift](../../Sources/HDJanitorCore/DiskScanner.swift) | A protocol with an `id`, a `title`, and an async `scan` that reports through a `ScanContext` and returns early when cancelled |
| `ScanContext` | same | What a scan receives: the options, the home folder, the Applications folder, the cutoff date, `report`, `note`, and `needsAdmin`. Inside the core library, `items(reportedBy:)` waits until other detectors finish and returns the items they reported |
| `DiskScanner` | same | Runs its detectors concurrently and streams `ScanEvent`s: started, finding, note, progress, finished. Ending the stream's consumer cancels the scan |
| `ProtectedLocations` | [ProtectedLocations.swift](../../Sources/HDJanitorCore/ProtectedLocations.swift) | The never-entered and never-reported-whole tables, and which folders are other users' homes |

`needsAdmin` is true when the owner cannot move at least one item without administrator rights. It is read at scan time from the permissions of the item's parent folder alone, which [misses some items](#known-gaps). `[Finding].largestFirst()` gives the list order. `displayPath` and `sanitized` in [DisplayPath.swift](../../Sources/HDJanitorCore/DisplayPath.swift) show the home folder as `~` and escape characters that do not print.

A new detector conforms to `Detector` and joins the default list in `DiskScanner.init`. A file's bytes count toward at most one finding, with [one exception](#known-gaps). A detector that could list another's files waits for it with `items(reportedBy:)`, and two detectors never wait for each other: caches and unused items wait for leftovers, and duplicates wait for the other four.

### Scan scope

The owner chooses what a scan covers. `ScanScope` resolves the choice to walk roots, and drops a root that lies inside another.

| Scope | Covers |
| --- | --- |
| `quick` | Only locations known to collect junk, with no open-ended walk: the cache location table, the usual-junk folder table, the Applications folders, the app-data folders, and the launch-item folders |
| `home` | Every `quick` location inside the home folder and `/Applications`, plus a full walk of the home folder |
| `entireDisk` | Every `quick` location, plus a full walk of the startup disk from `/` |
| `folders` | The folders the owner picks, with every `quick` location inside them |

`DiskScanner.validate` refuses a scan as root, and refuses a chosen folder that is missing or on another volume. `WalkRules.start` in [FileWalker.swift](../../Sources/HDJanitorCore/FileWalker.swift) guards every place a walk starts, whether from a table or chosen: it must be on the startup disk, and must not be a link, lie behind one, or be a cloud placeholder.

A chosen folder is treated as follows:

- A cache location, or one entry of a cache folder, is listed once, as a cache.
- A folder inside `~/Library`, or `~/Library` itself, is walked like any other. The Trash is not.
- A folder that is never entered, or that is a package or inside one, is left out with a note (`ProtectedLocations.refusal`).
- The app-data and launch-item folders are checked only where the whole folder lies inside the chosen one.

`ProtectedLocations.standard` holds two tables:

- **Never entered:** `/System`, `/usr` except `/usr/local`, `/bin`, `/sbin`, `/dev`, `/Volumes`, `/private/var/db`, `/private/var/vm`, `/.vol`, `/.nofollow`, `/.resolve`, any entry with the System Integrity Protection `restricted` flag, and every folder in `/Users` except the owner's own home and `Shared`. Another user's home becomes one note. Skipping `/System` also keeps `/System/Volumes/Data`, which holds the same files as `/Users`, from being counted twice.
- **Never reported as a whole:** a scan root, the home folder, a top-level personal folder, `/Applications`, `/Users`, `/Users/Shared`, `/opt`, `/private`, `/private/var`, `/private/tmp`, and `/Library` and `/usr/local` with the folders directly under each. Their contents are reported instead.

### Detectors

| Detector | File | Reports |
| --- | --- | --- |
| Caches | [CacheDetector.swift](../../Sources/HDJanitorCore/CacheDetector.swift) | Each cache or log folder of 10 MB or more as a `cache` finding, whatever its age. Risk is `safe`, or `review` inside a Git worktree |
| Unused items | [UnusedItemDetector.swift](../../Sources/HDJanitorCore/UnusedItemDetector.swift) | Folders, groups of files, and apps of 100 MB or more that nobody has used since the cutoff. Risk is `review` inside the home folder, and `caution` for apps and for anything outside it |
| Leftovers | [LeftoverDetector.swift](../../Sources/HDJanitorCore/LeftoverDetector.swift) | Data of apps that are no longer installed, one `leftover` finding per bundle ID, and launch items whose program is gone. Risk is `review`, or `caution` when an item is outside the home folder |
| Duplicates | [DuplicateDetector.swift](../../Sources/HDJanitorCore/DuplicateDetector.swift) | Files with the same content, one `duplicate` finding per set. The kept copy is in `related` and the others are the items. Risk is `review`, or `caution` when an item is outside the home folder |
| Possible malware | [MalwareDetector.swift](../../Sources/HDJanitorCore/MalwareDetector.swift) | Suspicious launch items and executables in tool caches, as `malware` findings. Risk is `caution`, and every reason is worded as a possible indicator |

The detectors read their locations from tables in [JunkLocations.swift](../../Sources/HDJanitorCore/JunkLocations.swift), where adding a location is one row:

- `CacheLocation.standard()` lists the tool caches (npm, Go, Homebrew, pip, nvm, pyenv, rbenv, Xcode DerivedData, Gradle, Cargo, pnpm, Yarn) and the folders whose every entry is a cache or log of its own: `~/Library/Caches`, `~/.cache`, `/Library/Caches`, the per-user cache folder under `/private/var/folders`, `~/Library/Logs`, and `/Library/Logs`. A row inside another cache is reported on its own, and the outer cache leaves its bytes out.
- `JunkFolder.standard` lists folders that usually hold heavy leftovers, are checked in every scope, and are never reported whole: `~/Downloads`, iOS device backups, Xcode archives, iOS device support files, and simulator devices.
- `appDataFolders` lists the folders that apps fill with entries named after their bundle ID, under `~/Library` and `/Library`.
- `launchItemFolders` lists `~/Library/LaunchAgents`, `/Library/LaunchAgents`, and `/Library/LaunchDaemons`.
- `generatedFolders` names the dependency and build folders that the duplicate walk skips.
- `backupFolders` lists the folders that the Time Machine section suggests beside the cache locations.

The unused-item rules:

- The walk covers the scope's roots except `~/Library`, `~/.Trash`, the Applications folders, the launch-item folders, every cache location, and every item the leftover detector reported.
- A package is one item, and nothing inside it is reported. `isPackage` knows a folder for a package by its extension: one that macOS or an installed app declares as a package, or one of a fixed list.
- The topmost folder or package whose whole contents are unused is one `unusedFolder` finding. A folder counts as wholly unused only when everything inside it was read and nothing inside was skipped.
- In a folder that is still in use, or that is never reported whole, the unused files directly inside it form one `unusedFile` finding with the files as its items, when together they reach the minimum.
- In an Applications folder only apps are reported, up to two folders deep. An app is `unusedApp` when its Spotlight last-used date (`spotlightLastUsed`) is before the cutoff. An app installed or updated after the cutoff, or with no Spotlight date, is left alone. An update shows as a change inside the bundle, and an app without a use count has no date, because Spotlight answers with the modification date for an item it has not indexed. Spotlight is asked before the app is sized.

The leftover rules:

- `LeftoverDetector.bundleID` reads the ID from an entry's name. A name of fewer than three parts is not an ID, which keeps `zoom.us` and `default.store` out, and a `com.apple.` ID is skipped.
- An ID is installed when it equals an installed app's ID or starts with one followed by a dot. The installed IDs come from [InstalledApps.swift](../../Sources/HDJanitorCore/InstalledApps.swift): the `Info.plist` of each app in the Applications folders, and the IDs in Spotlight's index (`spotlightBundleIDs`). When no app can be identified, no data is reported.
- An ID is reported only when every location for it was fully read and unused since the cutoff. What it claims under a cache folder is not a cache.
- A launch item is reported when its program path is gone, whatever its age. A program on another volume is not gone.

The duplicate rules:

- The walk covers the scope's roots, so a `quick` scan has no duplicates. It skips `~/Library`, hidden and generated folders, packages, and never-entered locations, and considers files of 1 MB or more.
- A copy inside an item another detector reported is left out before anything is hashed, so a kept copy never sits inside another finding.
- Files are narrowed by size, then by a hash of the first and last block, then by SHA-256 of the whole file.
- The kept copy is the one outside Downloads when there is one, then the earliest created, then the one with the shortest path.
- Hard links are names of one file. A file with several names is offered only when the walk found all of them.

The malware rules, read from [LaunchItem.swift](../../Sources/HDJanitorCore/LaunchItem.swift) and the cache table:

- A launch item is flagged when its program or an argument lies in a temporary, cache, or Downloads folder, or when it has a shell run a download. It is then malware and not also a leftover.
- An executable `.sh`, `.command`, or `.dylib` file in a tool cache is one finding. A tool cache is a `CacheLocation` row that is not `eachEntry`.

[FileReader.swift](../../Sources/HDJanitorCore/FileReader.swift) holds the only code that reads file contents. `readFile` follows no link, downloads no placeholder, and leaves the access time unchanged, which the unused rule depends on. `readPropertyList` adds the size cap.

Sizing and age live in [FileWalker.swift](../../Sources/HDJanitorCore/FileWalker.swift):

- `walk` reads each folder with `getattrlistbulk`, one system call per batch of entries, and walks subfolders concurrently. On a 256 GB home folder it took 18 seconds, against 53 for a serial walk and 48 for `du -skx`, with totals that agree.
- Size is the space allocated on disk. A hard-linked file counts once per scan, through one `HardLinks` set that the detectors share. `Subtree.allocated` counts it at each name, for the fingerprint.
- `WalkRules.file` visits each file the walk counts, and `WalkRules.skipFiles` leaves out files another detector reported. A detector that walks files another one sizes uses a `HardLinks` set of its own.
- A file's activity is the later of its access and modification times. A folder's activity is the latest inside it, counting each folder's own modification time.
- The walk never follows a symbolic link, opens no path that has a link in it (`openFolder`), never crosses a mount point, and skips cloud placeholders and `restricted` entries. A skipped or unreadable entry leaves every folder above it incomplete, and an unreadable one also produces a `ScanNote`. `WalkRules.entries` lists one folder under the same guards.

### App window

[Sources/HDJanitor/](../../Sources/HDJanitor/) holds one window ([HDJanitorApp.swift](../../Sources/HDJanitor/HDJanitorApp.swift), [ContentView.swift](../../Sources/HDJanitor/ContentView.swift)). Its sidebar chooses between the sections of [WindowSection.swift](../../Sources/HDJanitor/WindowSection.swift), Findings (Command-1) and Time Machine (Command-2), and the window reopens on the last one.

[ScanModel.swift](../../Sources/HDJanitor/ScanModel.swift) owns the Findings section: it starts and cancels the scan, applies the events, and keeps the scope, the chosen folders, and the unused period in `UserDefaults`, so the window reopens on the last choice.

| View | Shows |
| --- | --- |
| `ScanControls`, `ScanProgressView` | The scope control, the chosen folders, the "unused for at least N days" field, and progress that names the running detectors |
| `ScanButton`, `ScanMenuItems` | Scan (Command-R, which also shows the section), Cancel (Command-period or Escape), and Reveal in Finder (Shift-Command-R). The Scan and Cancel button ends the scope line of `ScanControls`, and all three are in the Scan menu |
| `FilterBar` | The category filter with a count per category, a count of the possible-malware findings that filters to them when clicked, and the count and total size of the rows shown |
| `FindingsTable`, `FindingRow` | Size, name, location, category, risk, last used, and reason, sorted largest first by default. A lock marks a finding that needs administrator rights. A row with several items is named after the bundle ID or the first copy, with a count. A double-click or the context menu reveals the row under the pointer in Finder, and each item of a leftover or duplicate (`Finding.revealed`) |
| `EmptyFindingsView` | Over an empty table: no scan yet, a cancelled scan, or nothing to list |
| `NotesView` | Locations with a reason, behind one line that counts them: here the ones that could not be read, with the Full Disk Access hint |

[TimeMachineModel.swift](../../Sources/HDJanitor/TimeMachineModel.swift) owns the Time Machine section, which loads when it is first shown. Nothing is checked at first, nothing can be checked while sizes arrive, and only the checked rows that a control fits are changed. A control only sets the pending change ([PendingChange.swift](../../Sources/HDJanitor/PendingChange.swift)). Nothing runs before the owner gives the password in the sheet (`confirm`), and nothing else starts while the sheet is open.

| View | Shows |
| --- | --- |
| `TimeMachineTable`, `TimeMachineRow` | Location with a checkbox, size, and status, under Suggested and Excluded Now, each sorted largest first by default. Excluded folders deeper than two below the home folder or `/` collapse into one expandable row per top-level folder (`TimeMachine.topFolder`). Space checks the highlighted rows. A double-click reveals the rows, and the context menu also excludes or includes them |
| `TimeMachineToolbar`, `TimeMachineMenuItems` | Refresh (Option-Command-R, which also shows the section), Exclude Selected (Command-E), Remove Exclusion (Option-Command-E), and, in the menu, Reveal in Finder (Option-Command-F) |
| `TimeMachineStatusBar` | How much is excluded, what the checked rows would add or return, and progress or the last result |
| `PasswordSheet` | What will change, as a question, and a field for the owner's password. Return or the button named after the change runs it, and both are off while the field is empty. Escape or Cancel closes the sheet and changes nothing, except while the change runs. A wrong password is said in the sheet, which empties the field and stays open. Nothing offers to remember the password |
| `NotesView` | What could not be changed, what is off the list and still excluded, and what the sizes leave out because the app may not read it |
| `ExclusionProblemView` | In place of the table: Full Disk Access is missing, the list cannot be read, or the app runs as root |

A menu item keeps the enabled state it had when its menu was last opened, and a disabled one does not answer its shortcut. So the Time Machine shortcuts are also on buttons in the window ([TimeMachineShortcuts.swift](../../Sources/HDJanitor/TimeMachineShortcuts.swift)), which is why none of them uses Shift: AppKit ignores it on a button. A table cell gets its model as a value, because it can be built without the window's environment.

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

[TimeMachine.swift](../../Sources/HDJanitorCore/TimeMachine.swift) owns exclusions in the app. All are fixed-path exclusions, which belong to the path and survive the folder being deleted and recreated.

- **The list** (`excluded`) is `SkipPaths` in `/Library/Preferences/com.apple.TimeMachine.plist`, read through `readFile`. macOS refuses the read without Full Disk Access, which the section then explains before any change is possible. The preferences service answers without that access, so it is not used.
- **Suggestions** (`suggestions`) come only from `backupFolders` and `CacheLocation.standard()`, so nothing found on disk becomes one. A row must exist as a folder on the startup disk, must not be a link or behind one, and must be included according to `tmutil`. A row inside another, or inside an excluded folder, is left out. The tables hold only what a tool or macOS downloads or rebuilds. A test checks that no row is, holds, or lies in a place with the owner's own files.
- **Status** (`statuses`) is what `tmutil isexcluded` prints, for up to 100 paths per call, matched by exact path. Anything but a clear answer is unknown, and an unknown folder cannot be picked. For a path it cannot read, `tmutil` prints `[UNKNOWN]` and exits with 0.
- **Sizes** (`sizes`) come from `measure`. An excluded folder inside another row is left out of that row, so sizes add up, and a never-entered location has no size.
- **A change** (`apply`) is one `tmutil addexclusion -p` or `removeexclusion -p` for the whole batch, with one password. A relative path or one with a control character is refused first (`isPlainPath`). A wrong password changes nothing and is reported as such. Otherwise the statuses and the list, read again, decide what changed. A failure is never retried.

`TmutilRunner` in [TmutilRunner.swift](../../Sources/HDJanitorCore/TmutilRunner.swift) is the protocol for `tmutil` calls, which tests replace. A change needs administrator rights and Full Disk Access, and macOS checks that access for the app that started the command. So `SystemTmutil` starts it itself, without a shell:

```
/usr/bin/sudo -k -S -p "" -- /usr/bin/tmutil addexclusion -p <path>…
```

- `-k` uses and leaves no remembered password, so every change asks. `-S` reads the password from standard input, and nothing after `--` is an option of `sudo`.
- The password is written to `sudo`'s standard input and nowhere else. The process gets `LC_ALL=C` as its whole environment, so `sudo`'s refusal can be recognized (`CommandResult.isWrongPassword`).
- Before any process starts, the command must be one of the two exclusion verbs with `-p` and plain paths (`isExclusionChange`), the password must be usable (`isUsablePassword`), and the app must not run as root.
- Tests pass a stand-in for `sudo` (`SystemTmutil(sudo:)`), so none can run the real one.

macOS accepts a change that the app starts this way, once the app has Full Disk Access (checked by hand on macOS 15.8.3 on 2026-11-30).

macOS's own password dialog cannot be used here. AppleScript's `do shell script … with administrator privileges` and `AuthorizationExecuteWithPrivileges` run the command under the system's `authtrampoline` service. macOS then checks Full Disk Access for that service, which has none, and refuses `tmutil` whatever the app was granted (seen on macOS 15.8 on 2026-11-30).

[reference/exclude-time-machine-cache.sh](../../reference/exclude-time-machine-cache.sh) is the reference script. Its list is `EXCLUDE_DIRS` (`/System`, `/opt/homebrew`, `~/Library/Caches`, `~/Library/Logs`, `~/Library/Developer`, and the tool directories under home) plus every `node_modules`, `.next`, and `.venv` directory found under `~/Code`. For each directory it reads the status with `tmutil isexcluded`. Without `--check`, a directory that is still included gets a fixed-path exclusion through `sudo tmutil addexclusion -p`, and the status is read again to confirm. The exit status is nonzero when any check or exclusion fails.

### Safety rules

The reference scripts keep these rules, and every implementation keeps them:

- **Regular account.** Scanning and moving run as the logged-in user, never as root (`DiskScanner.validate` in the app). Elevation is limited to changing Time Machine exclusions: `sudo` runs `tmutil`, and the app itself never runs as root (`SystemTmutil` in the app).
- **Metadata-only scan.** The scan stays on the startup disk, which holds the home folder. It never crosses a mount point, never follows a symbolic link, and skips cloud placeholders so that it never triggers a download (`walk` in the script and in the app's `FileWalker.swift`). The app reads file contents only to parse property lists and to compare duplicates, which downloads nothing and leaves the files unchanged (`readFile`).
- **Scanned content is data.** Nothing found on disk is executed, imported, or unpacked. Metadata files are read with a size cap (`read_small` in the script, `readPropertyList` in the app).
- **Launch items are inspected only.** They are never started, unloaded, or changed. Their command lines are not printed; a flag names only the path that triggered it.
- **Removal means Trash.** A removed item goes to the Trash, never overwrites anything there, and the owner is told where to recover it.
- **Verify immediately before moving.** An item that changed since the scan, or that another process is using, stays in place.
- **Failures keep the file.** A failed check or move leaves the item where it was and is reported to the owner.
- **Paths are untrusted text.** File names are sanitized before display (`plain` in the script, `sanitized` in the app) and are never interpolated into a shell command. The one command that runs as administrator is started without a shell and takes each path as an argument of its own (`SystemTmutil` in the app).
- **The password is passed on, never kept.** The app asks for the owner's password only to change Time Machine exclusions. It goes from the sheet's field to `sudo`'s standard input: never stored, logged, shown, or put in an argument or the environment. Nothing offers to remember it, and `sudo` is told to remember nothing (`PasswordSheet` and `SystemTmutil` in the app).

### Prompts and skills

Planned work is written as executable prompts under [docs/prompts/](../prompts/README.md), governed by the prompt-workflow skill. Changes that affect this document go through the architecture-sync skill. Skills live in [.agents/skills/](../../.agents/skills/). [AGENTS.md](../../AGENTS.md#skills) lists each one with the work it covers, and states what outranks the third-party skills.

## Known gaps

- **The script reports logical sizes.** `hd-janitor.py` sums `st_size` (`tree_info`, `Item.bytes`), so APFS clones and sparse files overstate the space a removal frees, and compressed files misstate it. Start at `tree_info`. The app reports allocated size.
- **The app counts an APFS clone in full.** A finding's size matches `du`, so removing a file that shares its blocks with a clone frees less than the size shown. Duplicates are the most affected, because a copy made in Finder is a clone. Start at `walk` in `FileWalker.swift` and `report` in `DuplicateDetector.swift`.
- **A file flagged in a tool cache counts twice.** It is a `malware` finding and also lies inside that cache's finding, so moving the cache moves it too. Start at `MalwareDetector.scan`.
- **Ordinary scripts in tool caches are flagged as possible malware.** The Cargo registry, Xcode DerivedData, Gradle, and pnpm hold executables as a matter of course. Start at `MalwareDetector.scan`.
- **A leftover can be listed although its vendor's app is installed, or late.** A helper or shared setting whose ID does not start with an installed app's ID is listed once it goes unused, such as `org.cups.printers`. An app that was removed recently is listed only after the unused period. Entries outside `appDataFolders`, such as `~/Library/WebKit`, are not collected. Start at `LeftoverDetector.collect`.
- **An access time can be old although the file is in use.** macOS refreshes it when a file is run or memory-mapped, but an ordinary read refreshes it only when it is older than the modification time. A file that is read daily and never edited can therefore be listed as unused, with a reason that says it was not opened. Start at `walk` in `FileWalker.swift`.
- **`needsAdmin` reads only the parent folder.** Moving a folder also needs write permission on the folder itself, so an app that root owns in `/Applications` is not marked. Start at `ScanContext.needsAdmin` in `DiskScanner.swift`.
- **Findings that share a hard-linked file can trade its bytes.** They go to the finding that is read first, so a size can differ from scan to scan, and a small finding can drop below its minimum. Start at `HardLinks` in `FileWalker.swift`.
- **The first scan after a restart is slow.** A Quick scan of a Mac with 64 GB of developer caches took 90 seconds on a cold disk cache and 5 to 10 seconds when repeated. The time goes to reading folder metadata from disk.
- **Full Disk Access does not survive a rebuild.** `scripts/bundle.sh` seals the app with an ad hoc signature, which changes with every build, so macOS asks for the grant again. A stable signing identity fixes this; see the open question on signing.
- **The app's views have no automated check.** The tests cover the core library, `ScanModel`, and `TimeMachineModel`. The layout, the tables, the menus, the folder picker, the password sheet, and Reveal in Finder are verified by hand.
- **Two Scan menu shortcuts can stay off.** Cancel Scan and Reveal in Finder keep the enabled state of the last time the menu was opened, so Command-period and Shift-Command-R can do nothing until it is. Seen with key events posted inside the app. The Cancel button and the context menu are not affected. Start at `ScanMenuItems`.
- **An accented letter reaches `tmutil` in its decomposed form.** Foundation's `Process` rewrites é as e plus an accent in every argument. Both name the same folder on a macOS volume, and the app compares paths in a way that treats them as equal, but the exclude list then holds the decomposed spelling. Start at `runProcess` in `TmutilRunner.swift`.
- **A wrong password is recognized by `sudo`'s English messages.** The app runs `sudo` with `LC_ALL=C` and looks for "Sorry, try again." or "incorrect password attempt". If a later `sudo` words them differently, a wrong password shows as a failed change instead of a message in the sheet. Start at `CommandResult.isWrongPassword`.
- **AppKit logs a reentrancy warning for the Time Machine table.** It comes from the row heights of a table with section headers, with no app code involved, and shows up as one line in the log. Start at `TimeMachineTable`.
- **The script finds dependency directories only under `~/Code`.** `exclude-time-machine-cache.sh` leaves `node_modules`, `.next`, and `.venv` directories in other project folders in the backup. Start at the `find` call that extends `EXCLUDE_DIRS`. The app suggests none, by [decision](#decisions).
- **The script excludes folders that hold the owner's own files.** `EXCLUDE_DIRS` names `~/.local`, `~/.cursor`, `~/.ollama`, `~/.cargo`, and `/opt/homebrew` whole, which also hold app data, plans, keys, or configuration. The app suggests only the rebuildable folders inside them, and lists the others once they are excluded. Start at `EXCLUDE_DIRS`.

## Roadmap

### Decisions

- **Native macOS app in SwiftUI, built with SwiftPM alone.** The development machine has the Swift command-line tools without Xcode, so the app is built, tested, and bundled with the [app commands](#app-commands). A core library holds scanning, exclusions, and Trash logic with its tests, and the app target holds the interface.
- **The scripts are a behavior reference.** The app ports their rules and does not call them.
- **Deleting moves to the Trash.** The app has no permanent delete.
- **Every finding the owner can move is selectable.** Each finding carries a risk tier: safe, review, or caution. Nothing is selected in advance, and caution items need an extra confirmation.
- **Findings are ordered largest first**, by the space they occupy on disk.
- **The owner chooses what a scan covers.** The scopes are a quick check of the locations that usually hold junk, the home folder, the entire startup disk, or chosen folders. The owner also sets how long an item must go unused before it is reported, 200 days by default.
- **The scan stays on the startup disk and out of the operating system.** It never enters another volume, `/System`, or any location under System Integrity Protection.
- **Time Machine suggestions are few, top-level, and never personal.** The app suggests only folders that a tool or macOS rebuilds, from fixed tables, and none inside an excluded folder. It does not search project folders for dependencies. Everything that is excluded now is listed, whatever it holds.
- **The app asks for the password itself to change exclusions.** It passes the password to `sudo`, because only a command the app starts is checked against the app's Full Disk Access. The owner chose this on 2026-11-30 over a helper that runs as root, after macOS's own password dialog proved unable to change exclusions.
- **A finding that needs administrator rights is listed and marked.** It is not selectable and the app does not move it, so moving files never needs elevation.

### Delete junk

The owner selects findings from the list and moves them to the Trash. Prompt [mvp/04](../prompts/mvp/04-delete-junk.md) owns the details.

### Open questions

- How the app is signed, notarized, and distributed.
- How the app guides the owner through granting Full Disk Access.
