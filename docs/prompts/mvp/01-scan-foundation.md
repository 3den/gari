# Scan foundation and findings list

**Status:** Done

## Goal

Build the first runnable HD Janitor app. It scans the scope the owner chooses, from a quick check of the usual junk folders up to the entire startup disk, for caches and for heavy files, folders, and apps that are unused, and shows the findings in one list, largest first. This prompt also settles the package structure and the `Finding` contract that prompts `mvp/02`, `mvp/03`, and `mvp/04` build on.

## Dependencies

None. This is the first prompt in the feature.

## Read first

- [Junk scan](../../architecture/project.md#junk-scan), [Safety rules](../../architecture/project.md#safety-rules), and [Decisions](../../architecture/project.md#decisions) in the architecture reference.
- In [reference/hd-janitor.py](../../../reference/hd-janitor.py): `walk`, `entries`, `tree_info`, `last_activity`, `Notes`, `cache_roots`, `Inventory.caches`, `Inventory.personal`, `review_old_files`, `app_last_use`, and the cache half of `application_data`. Port the rules, not the code structure.

## Decisions

### Toolchain and layout

- The machine has Swift 6.2.4 from the Command Line Tools and no Xcode. Build with SwiftPM only: no `.xcodeproj`, no third-party dependencies.
- Run tests with `scripts/test.sh`, which passes the Command Line Tools framework path to `swift test`. Plain `swift test` cannot find Swift Testing on this toolchain (checked on 2026-11-29). Keep the flags out of `Package.swift`: placed there, `swift test` exits 0 without running a test.
- The script also turns off cross-import overlays. The Command Line Tools ship the `_Testing_Foundation` overlay without its module files, so a test file that imports both Foundation and Testing does not compile otherwise.
- Target macOS 14 or later.
- `Package.swift` sits at the repository root with three targets:
  - `HDJanitorCore` (`Sources/HDJanitorCore`): a library with the scan logic. It imports no SwiftUI or AppKit interface code.
  - `HDJanitor` (`Sources/HDJanitor`): the SwiftUI app executable.
  - `HDJanitorCoreTests` (`Tests/HDJanitorCoreTests`). It also tests the app's scan model, because nobody can check the window from an automated run.
- `scripts/bundle.sh` assembles a launchable `HD Janitor.app` from the release build into a git-ignorable `build/` folder. The bundle identifier is `work.cleah.HDJanitor` (the owner's answer on 2026-11-29). Full Disk Access is granted to that identity. The script seals the bundle with an ad hoc signature, which needs no certificate, so that macOS knows the app by that identifier.

### Finding contract

Later prompts add detectors and consumers of these types. They do not rename or reshape them, so settle the names here.

- `Finding`: a stable `id`, a `category`, the `items` that removing the finding would move, `related` paths shown for context and never removed, `size`, `lastUsed` (optional), `risk`, a one-line `reason`, the `detector` that produced it, and `needsAdmin`.
- `needsAdmin` is true when the owner cannot move at least one of the items without administrator rights. It is worked out at scan time from the permissions of each item's parent folder. The item's own permissions are not consulted, although moving a folder also needs write permission on the folder (the owner's answer on 2026-11-30). An app that root owns in `/Applications` is therefore not marked. The app lists and marks a finding with `needsAdmin` set and never moves it.
- `FindingItem`: a file URL plus a fingerprint captured at scan time that is enough to tell later that the item changed (identity, and for a folder its total size and latest modification time). That total counts a hard-linked file at each of its names, so it does not depend on what else the scan read. A later measurement of an unchanged item gives an equal fingerprint.
- `FindingCategory`: `cache`, `unusedFile`, `unusedFolder`, `unusedApp`, `leftover`, `duplicate`, `malware`. Define all seven now so the list filter does not change when `mvp/02` lands.
- `RiskTier`:
  - `safe`: a tool or the system recreates it on demand.
  - `review`: probably unneeded, but unique to this Mac, so the owner should look first.
  - `caution`: removing it could break software, or the finding is uncertain.
- `Detector`: a protocol with an identifier, a display title, and an async scan that emits findings and notes and honors cancellation.
- `ScanContext`: what a detector's scan receives. It carries the options, the home folder, the Applications folder, and the cutoff date, and it takes the detector's findings and notes.
- `ScanScope`: `quick`, `home`, `entireDisk`, or `folders` with the chosen folder URLs. See [Scan scope](#scan-scope).
- `ScanOptions`: the `scope` (default `quick`), unused-after age (default 200 days, set by the owner in the window), heavy-item minimum (default 100 MB), cache minimum (default 10 MB). Keep the defaults in this one place.
- `ProtectedLocations`: the never-entered and never-reported-whole tables from [Scan scope](#scan-scope), exposed from the core library so `mvp/04` reuses them.
- `ScanNote`: a location the scan could not read, with the reason.
- `DiskScanner`: runs the registered detectors, streams findings, notes, and progress as `ScanEvent`s, and can be cancelled. It refuses a scan with a `ScanRefusal`. The name is not `Scanner` because Foundation already has a type of that name, and the two collide in every file that imports both.

### Scan scope

The owner chooses what a scan covers:

| Scope | Covers |
| --- | --- |
| `quick` | Only locations known to collect junk, with no open-ended tree walk: the cache location table, the usual-junk folder table, and the Applications folders |
| `home` | Everything `quick` covers inside the home folder and `/Applications`, plus a full walk of the home folder |
| `entireDisk` | Everything `quick` covers, plus a full walk of the startup disk from `/` |
| `folders` | The folders the owner picks, with every `quick` location that lies inside them |

- A wider scope checks every `quick` location that lies inside it, so the findings of a `quick` scan are a subset of a `home` scan's.
- A scope resolves to scan roots. A root nested inside another root is dropped.
- **Startup disk only.** A chosen folder on another volume is rejected with a message. A walk never crosses a mount point, and starts only on the startup disk: not at a symbolic link, behind one, or at a cloud placeholder. External drives, backup disks, and network shares are never scanned.
- **Never entered:** `/System`, `/usr` except `/usr/local`, `/bin`, `/sbin`, `/dev`, `/Volumes`, `/private/var/db`, `/private/var/vm`, `/.vol`, `/.nofollow`, `/.resolve`, and anything that carries the SIP `restricted` flag. Skipping `/System` also keeps `/System/Volumes/Data`, which holds the same files as `/Users` and the other data folders, from being counted twice.
- **Never reported as a whole:** a scan root, the home folder, a top-level personal folder (Desktop, Documents, Downloads, Movies, Music, Pictures, Public), `/Applications`, `/Users`, `/Users/Shared`, `/opt`, `/private`, `/private/var`, `/private/tmp`, and `/Library` and `/usr/local` with the folders directly under each. Their contents are reported instead.
- The scan runs as the regular user in every scope. Another user's home is never entered, even where its permissions allow it. It and a root-only folder each become a `ScanNote`.
- A chosen folder inside `~/Library`, or `~/Library` itself, is walked (the owner's answer on 2026-11-30). A chosen cache location, or one entry of a cache folder, is listed once, as a cache. A chosen folder that is never entered, or that is a package or inside one, becomes a `ScanNote`.

### Sizing and age

- `size` is the space allocated on disk, not the logical length. Count a hard-linked file once, as `tree_info` does.
- A file's activity is the later of its access and modification times. A folder's activity is the latest activity of anything inside it. macOS does not refresh the access time on every read. The rule and its wording stay, and the limit is a known gap in the architecture reference (the owner's answer on 2026-11-30).
- A file's bytes count toward at most one finding. Where detectors overlap, the more specific one wins: the unused-item detector skips locations the cache detector owns.

### Detectors in this prompt

**Caches** (`category: cache`), reported regardless of age when at or above the cache minimum. Each cache or log folder is one finding:

- Tool caches from one table of locations, each with a label and risk tier. A row is either relative to the home folder or absolute. Start from `cache_roots` and add the common developer caches (Xcode DerivedData, Gradle, Cargo registry, pnpm store, Yarn cache). Adding a location is one table row.
- A row names a tool's whole cache folder, such as `~/.npm/_cacache`, not the content folder inside it that `cache_roots` lists. The script needs the narrower folder to verify each file. The app reports the cache as one item.
- Per-application caches: each entry directly under `~/Library/Caches`, `~/.cache`, `/Library/Caches`, and the user's Darwin cache folder (`/private/var/folders/…/C`).
- Logs: each entry directly under `~/Library/Logs` and `/Library/Logs`.
- A location is scanned only when it lies inside the scope.
- Risk is `safe` for these locations, and `review` for a cache that sits inside a Git worktree.
- `mvp/03` reuses this location table for Time Machine candidates, so expose it from the core library.

**Unused items**, reported when at or above the heavy-item minimum and older than the unused-after age:

- Walk the scope's roots except `~/Library`, `~/.Trash`, and locations the cache detector owns. `quick` has no such walk.
- In every scope, also check a second table of usual-junk folders that lie inside it: `~/Downloads`, iOS device backups (`~/Library/Application Support/MobileSync/Backup`), Xcode Archives, iOS DeviceSupport, and CoreSimulator devices. They are never reported whole. Adding a folder is one table row.
- Report the topmost folder whose whole contents are unused as one `unusedFolder` finding, not each file inside it. A folder is wholly unused only when everything inside it was read and is unused, and nothing inside it was skipped.
- In a folder that is only partly unused, or that is never reported as a whole, group the unused files directly inside it into one `unusedFile` finding for that folder, with the files as its `items`. Report the group when the files' combined size reaches the heavy-item minimum. No file is reported on its own row.
- Treat a package such as `.app` or `.photoslibrary` as a single item. Ask the system's type registry which extensions are packages, and keep a fixed list for types whose app is not installed.
- Report apps in `/Applications` and `~/Applications` whose Spotlight last-used date is before the cutoff as `unusedApp`, when the folder lies inside the scope. Look up to two folders deep, leave alone an app that was installed or updated after the cutoff and an app Spotlight has no date for, and ask Spotlight before sizing an app. An update can change only what is inside the bundle. For an app it has not indexed, Spotlight answers with the modification date, which does not count as a date.
- Inside an Applications folder, report only apps. A folder or file beside them belongs to an installed app. A real scan showed why: a framework inside an app's install folder was otherwise listed as an unused folder.
- Risk is `review` for files and folders inside the home folder, and `caution` for apps and for anything outside the home folder.

### Performance

The entire-disk scope covers about 4 million files on the development Mac, so the walk is built for speed:

- Read each folder with `getattrlistbulk`, which returns every entry's name, type, allocated size, access and modification times, link count, file and device identity, and flags in one system call per batch. If it does not work on this toolchain, fall back to POSIX `fts` and record that.
- Walk subtrees concurrently with a bounded number of workers. Each returns a summary per folder (size, latest activity, and whether it was fully read) that the rollup merges. Keep the parallel walk only if the benchmark below shows that it beats a serial one.
- Walk each byte once. The detectors run concurrently and own disjoint locations.
- Build a path only for a folder and for a reported item. Do not sort entries. Throttle progress updates.
- Read an app's Spotlight last-used date in process, not by starting `mdls` once per app.
- Add a benchmark that runs only when an environment variable is set and times the walk of the home folder against `du -sk`.

### App window

- One window with a Scan control, progress that names the running detector, and a Cancel control.
- A scope control with the four scopes. Choosing folders opens a folder picker, and the chosen folders are shown.
- An "unused for at least N days" field, default 200, that applies to the next scan.
- The scope, the chosen folders, and the days are remembered between launches. The first launch opens on `quick`.
- A findings table with size, name and location (home shown as `~`), category, risk, last used, and reason. It is sorted by size, largest first, by default. A row whose finding has `needsAdmin` set carries a "needs administrator" marker.
- A category filter with a count per category, and the total size of the findings shown.
- Reveal in Finder for a row.
- A notes area listing locations that could not be read, with a hint that granting Full Disk Access widens coverage.
- Sanitize non-printable characters in every displayed path, as `plain` does.
- Refuse to scan when running as root.

## Out of scope

- Leftover, duplicate, and malware detectors (`mvp/02`).
- Time Machine exclusions (`mvp/03`).
- Selecting and deleting findings (`mvp/04`). Keep row identity stable so selection can be added without reworking the table.
- Code signing, notarization, and a settings screen. The scope and the unused period live in the main window.
- Scanning any volume other than the startup disk.
- Editing the heavy-item and cache minimums in the window.

## Acceptance

- `swift build` and `scripts/test.sh` pass.
- Tests build fixture trees in a temporary directory and cover:
  - Symbolic links are not followed; a hard-linked file counts once; `size` is the allocated size; the age cutoff, and a changed unused-after age moves it.
  - The topmost-unused-folder rollup; a never-reported-whole folder yields its contents and not itself; loose unused files in a partly used folder form one grouped finding, and only when their combined size reaches the minimum.
  - Overlapping bytes count once; findings stay inside the chosen roots, and nested roots count once. A chosen cache is listed once, as a cache.
  - Fingerprints of two folders that share a hard-linked file equal a later measurement of each.
  - `quick` reports only table locations, and its findings also appear in a `home` scan of the same fixture.
  - A never-entered location and an entry with the `restricted` flag are skipped; a folder on another device is rejected. A location behind a symbolic link or on another disk is not scanned. Another user's home is noted and not entered.
  - An unused item outside the home folder is `caution`; `needsAdmin` is set for an item in a folder the owner cannot write.
  - An unreadable directory produces a `ScanNote`; findings sort largest first.
  - The serial and parallel walks return identical totals for one fixture.
- `scripts/bundle.sh` produces an app that launches.
- A scan of the real home lists caches and unused items largest first, and two spot-checked sizes agree with `du -sk`. The walk of the home folder is faster than `du -sk ~`.
- An entire-disk scan as the regular user completes. No finding sits under `/System` or `/Volumes`, at least one finding is outside the home folder, and unreadable locations appear as notes.
- The times of a `quick`, a `home`, and an entire-disk scan are recorded in the [feature index](README.md).
- The scan changes nothing on disk.
- The owner checks the window by hand (done on 2026-11-30).

## When done

- Sync the docs with the architecture-sync skill: describe the delivered package, contract, scopes, detectors, and commands in the architecture Reference, and trim the Roadmap entry to what remains.
- Record the outcome in this header, the [feature index](README.md), and the [prompt index](../README.md), then run the prompt-workflow sync for the other unfinished prompts.
