# Gari: Architecture

Gari is a native macOS app that helps the owner of a Mac reclaim disk space. It scans a scope the owner chooses and lists caches, unused items, leftovers of uninstalled software, duplicates, and possible malware, largest first. It moves the findings the owner checks to the Trash, each one verified first, and it shows, adds, and removes Time Machine exclusions. In admin mode, entered with one password, it also reads and moves what the owner's account cannot. Two command-line reference scripts hold the behavior the app ports.

## Glossary

**Owner**:
The person whose regular macOS account runs Gari and who decides what it changes.

**Scope**:
The part of the startup disk a scan covers: a quick check of known junk locations, the home folder, the entire disk, or folders the **owner** picks.
Code: `ScanScope`

**Cutoff**:
The date before which an item's last activity makes it **unused**, set by a number of days the **owner** chooses, 200 by default.
Code: `ScanContext.cutoff`

**Unused**:
The state of a file whose latest access and modification, or of a folder whose latest activity inside, is before the **cutoff**.

**Detector**:
A part of the scan that reports **findings** of one or more **categories**.
Code: `Detector`

**Finding**:
One row of the findings list: the **items** that a **Trash move** would take, with a **category**, size, **risk tier**, and reason.
Code: `Finding`

**Item**:
A file or folder of a **finding**, with its **fingerprint**.
Code: `FindingItem`

**Fingerprint**:
An **item**'s identity, allocated size, and latest modification time as the scan saw them.
Code: `Fingerprint`

**Category**:
The kind of junk a **finding** is: **cache**, unused file, unused folder, **unused app**, **leftover**, **duplicate**, or **possible malware**.
Code: `FindingCategory`

**Risk tier**:
How much care removing a **finding** needs: safe when it is recreated on demand, review when it is unique to this Mac, and caution when removal could break software or the finding is uncertain.
Code: `RiskTier`

**Scan note**:
A location the scan could not read or left out, with the reason.
Code: `ScanNote`

**Cache**:
A folder that a tool or macOS rebuilds on demand, at a location of the cache location table.
Code: `CacheLocation`

**Leftover**:
Data left in app-data folders by an uninstalled app, or a **launch item** whose program is gone or whose job is stopped and has no installed app matching its associated bundle IDs.
Code: `FindingCategory.leftover`

**Unused app**:
An app in an Applications folder that nobody has opened since the **cutoff**, together with its **unused** data and the **launch items** that name it.
Code: `FindingCategory.unusedApp`

**Duplicate**:
A file with the same content as a **kept copy**.
Code: `FindingCategory.duplicate`

**Kept copy**:
The one file of a set of **duplicates** that stays, shown with the **finding** and never moved.
Code: `Finding.related`

**Possible malware**:
A **launch item** or executable file that shows an indicator of malware, which the app reports as an indicator and never as a verdict.
Code: `FindingCategory.malware`

**Launch item**:
A launch agent or daemon property list in one of the launch-item folders.
Code: `LaunchItem`

**In use**:
The state of an item that another process has open or runs, or that a **launch item** names.
Code: `InUse`

**Protected location**:
A location that the scan never enters, never reports as a whole, or never lists anything inside.
Code: `ProtectedLocations`

**Needs admin**:
The mark of a **finding** with at least one **item** that the **owner** cannot move without administrator rights.
Code: `Finding.needsAdmin`

**Admin mode**:
The state of the app between one correct password and the **owner** leaving it, in which the **helper** reads and moves what the **owner**'s account cannot.
Code: `ScanModel.isAdmin`

**Helper**:
The bundled executable that runs as root for one **admin mode** session and answers one request per line.
Code: `AdminHelper`, `HelperProcess`, `Helper`

**Trash move**:
The move of confirmed **items** to the Trash, each verified immediately before it moves.
Code: `TrashMover`

**Exclusion**:
A fixed-path Time Machine exclusion, which belongs to the path and survives the folder being deleted and recreated.
Code: `TimeMachine.excluded`

**Suggestion**:
A folder that the Time Machine section offers to exclude, taken only from fixed tables of what a tool or macOS rebuilds.
Code: `TimeMachine.suggestions`

**Reference scripts**:
The two command-line scripts in `reference/` whose rules the app ports: a Python junk scanner that moves verified cache files to the Trash, and a zsh script that excludes cache and dependency folders from Time Machine.

## Specifications

### Documentation map

| When you are changing | Read | Standards and skills |
| --- | --- | --- |
| Building, testing, bundling, signing or notarizing the app | [Commands](#commands), then [Direct distribution](#direct-distribution) for a release | [macos-spm-app-packaging](../../.agents/skills/macos-spm-app-packaging/SKILL.md) |
| The types detectors and the window share | [Components](#components), then [Interactions](#interactions) | Extend the finding contract and never rename or reshape it |
| What a scan covers, and what it never enters or reports whole | [Scan scope](#scan-scope) | [swift-concurrency-pro](../../.agents/skills/swift-concurrency-pro/SKILL.md) |
| How the app finds, ages, sizes, or classifies junk | [Detectors](#detectors) | [swift-concurrency-pro](../../.agents/skills/swift-concurrency-pro/SKILL.md), [swift-testing-pro](../../.agents/skills/swift-testing-pro/SKILL.md) |
| What counts as in use, for the list and for a move | [In use](#in-use) | [swift-testing-pro](../../.agents/skills/swift-testing-pro/SKILL.md) |
| Anything that moves or removes files | [Safety rules](#safety-rules), then [Trash move](#trash-move) | The [precedence](../../AGENTS.md#precedence) rules, which no skill overrides |
| Admin mode, the helper, or anything that runs as administrator | [Admin mode](#admin-mode), then [Safety rules](#safety-rules) | [swift-concurrency-pro](../../.agents/skills/swift-concurrency-pro/SKILL.md), the [precedence](../../AGENTS.md#precedence) rules |
| Time Machine exclusions | [Time Machine exclusions](#time-machine-exclusions), then [Safety rules](#safety-rules) | [swift-concurrency-pro](../../.agents/skills/swift-concurrency-pro/SKILL.md) |
| The app's interface | [App window](#app-window) | [macos-design-guidelines](../../.agents/skills/macos-design-guidelines/SKILL.md), then [swiftui-pro](../../.agents/skills/swiftui-pro/SKILL.md) |
| The reference scripts | [Commands](#commands), then [Safety rules](#safety-rules) | |
| What gets built next | [Roadmap](#roadmap) | |
| A planned feature's implementation | [docs/prompts/](../prompts/README.md) | [prompter](../../.agents/skills/prompter/SKILL.md) |
| Syncing the project-owned skills | [Skill sources](../../.agents/skills/SOURCES.md#project-owned-skills) | |
| Architecture docs, domain terms, components, or decisions | This document | [architect](../../.agents/skills/architect/SKILL.md) |
| Which skill covers which code, and what outranks the third-party skills | [Skills](../../AGENTS.md#skills) | [ponytail](../../.agents/skills/ponytail/SKILL.md) at `full` for any code change |

### Commands

| Command | What it does |
| --- | --- |
| `swift build` | Build the core library and the app |
| `scripts/test.sh` | Run the tests, passing extra arguments to `swift test`, such as `--filter CacheDetectorTests` |
| `scripts/bundle.sh` | Build the ad hoc `build/Gari.app` with identifier `work.cleah.Gari` for standard and admin modes, without an installer or signing credentials |
| `python3 scripts/test_release.py` | Exercise development builds, release preparation and notarization offline with temporary fixtures and stand-in tools |
| `GARI_REAL_SCAN=quick scripts/test.sh --filter RealScanTests` | Scan the real disk with `quick`, `home`, `disk`, or a folder's path, print the largest findings, and check that nothing is listed twice, with `GARI_DAYS=N` for the cutoff |
| `GARI_IN_USE=1 GARI_REAL_SCAN=quick scripts/test.sh --filter RealScanTests` | Also print the findings that the scan leaves off the list as in use |
| `GARI_ORPHANS=1 GARI_REAL_SCAN=disk scripts/test.sh --filter RealScanTests` | Review listed and running orphan jobs with their paths, associated IDs, programs and reasons, without changing them |
| `GARI_TIME_MACHINE=1 scripts/test.sh --filter RealScanTests` | Check that the app and the reference script read the same Time Machine statuses, and print the suggestions, changing nothing |
| `GARI_BENCH=~ scripts/test.sh --filter RealScanTests` | Time the walk of a folder against a serial walk and `du -skx` |
| `reference/gari.py` | Scan, print the report, then prompt for a selection to move to the Trash |
| `reference/gari.py --check` | Print the report and exit, as a piped run also does |
| `reference/gari.py --days N` | Set the cutoff in days, 200 by default |
| `reference/gari.py --projects DIR` | Scan this project root instead of the defaults, repeatable |
| `reference/gari.py --details` | Expand groups and review entries into individual files |
| `reference/gari.py --skip-personal` | Omit the personal-folder inventory |
| `reference/exclude-time-machine-cache.sh` | Exclude every listed folder that Time Machine still includes |
| `reference/exclude-time-machine-cache.sh --check` | Report each folder's status without changing anything |

Always run tests through [scripts/test.sh](../../scripts/test.sh), because plain `swift test` cannot find Swift Testing under the Command Line Tools.

Check anything that depends on Full Disk Access with the app from `scripts/bundle.sh`, because `swift run` and the [VS Code launch](../../.vscode/launch.json) start a bare executable with no bundle identifier and settings of its own.

#### Direct distribution

1. **Review before signing.** Compare the checkout, tag and advertised download separately, review the [admin helper](#admin-mode) and its four requests and stop on unresolved security blockers.
2. **Check setup.** Use macOS 14 or later with Swift 6.2 Command Line Tools, check `security find-identity -v -p codesigning` for a valid Developer ID Application identity and `security find-identity -v -p basic` for one Developer ID Installer identity on the same team.
3. **Ask before enrolling, creating an identity or changing Keychain.** Check [Apple’s local annual fee](https://developer.apple.com/programs/enroll/) first, then if needed use Keychain Access → Certificate Assistant to [save a signing request to disk](https://developer.apple.com/help/account/certificates/create-a-certificate-signing-request/), have the Account Holder [issue the required Developer ID certificates](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/) and open the downloaded certificates on the same Mac.
4. **Keep secrets local.** Reuse a notary profile or have the owner run `xcrun notarytool store-credentials "PROFILE"` interactively in Terminal, sharing only the profile name and public signing identity.
5. **Prepare privately.** Run `scripts/release.sh prepare "IDENTITY"` with the full unique certificate name or its 40-digit hexadecimal fingerprint to build and verify a signed disk image under `build/` without submitting it.
6. **Obtain explicit approval.** Give the owner the review findings, both signer names, DMG path and SHA-256, and obtain fresh approval if any byte changes.
7. **Submit once.** Run `scripts/release.sh notarize "DMG" "SHA256" "PROFILE"` with those values to send a verified copy to Apple, wait for acceptance, staple and validate the ticket, and check the signatures and Gatekeeper before reporting the final path and new digest.
8. **Test the final image.** Download it privately through a browser on a clean Mac or VM, check `shasum -a 256 "DMG"` and `xattr -p com.apple.quarantine "DMG"`, install and launch with default protections and synthetic data, and record macOS version, architecture and alerts before recommending distribution.
9. **Test Admin Mode.** Confirm Gatekeeper accepts the embedded package, eject the image and exercise [Admin Mode](#admin-mode) without installing anything, including cancellation, helper exit, temporary file cleanup and relaunch in standard mode.

If interrupted or still pending, use `xcrun notarytool history --keychain-profile "PROFILE"` to recover a missing ID, then `xcrun notarytool info ID --keychain-profile "PROFILE"` and `xcrun notarytool log ID --keychain-profile "PROFILE"` to investigate before any retry.

After acceptance, a ticket failure can be retried on a fresh copy of the approved bytes with `xcrun stapler staple "DMG"` and `xcrun stapler validate "DMG"`, followed by the signature, Gatekeeper, final digest and clean Mac checks.

Stop on rejection or a failed check, resolve the cause and review any replacement from the beginning without bypassing macOS protections.

### Components

| Component | Owns | Artifacts |
| --- | --- | --- |
| Package | The four targets and the toolchain | [Package.swift](../../Package.swift) |
| App packaging | Shared assembly, ad hoc development builds and the two release commands | [bundle.sh](../../scripts/bundle.sh), [release.sh](../../scripts/release.sh), [test_release.py](../../scripts/test_release.py) |
| Finding contract | The types that detectors, the window, and the planned features share | [Finding.swift](../../Sources/GariCore/Finding.swift), [ScanOptions.swift](../../Sources/GariCore/ScanOptions.swift), [DisplayPath.swift](../../Sources/GariCore/DisplayPath.swift) |
| Scan engine | Validating and running a scan, its events, and the folder walk | [DiskScanner.swift](../../Sources/GariCore/DiskScanner.swift), [FileWalker.swift](../../Sources/GariCore/FileWalker.swift), [FileReader.swift](../../Sources/GariCore/FileReader.swift), [ProtectedLocations.swift](../../Sources/GariCore/ProtectedLocations.swift) |
| Detectors | Finding each category of junk from fixed location tables | [CacheDetector.swift](../../Sources/GariCore/CacheDetector.swift), [UnusedItemDetector.swift](../../Sources/GariCore/UnusedItemDetector.swift), [UnusedAppDetector.swift](../../Sources/GariCore/UnusedAppDetector.swift), [LeftoverDetector.swift](../../Sources/GariCore/LeftoverDetector.swift), [DuplicateDetector.swift](../../Sources/GariCore/DuplicateDetector.swift), [MalwareDetector.swift](../../Sources/GariCore/MalwareDetector.swift), [JunkLocations.swift](../../Sources/GariCore/JunkLocations.swift), [InstalledApps.swift](../../Sources/GariCore/InstalledApps.swift), [LaunchItem.swift](../../Sources/GariCore/LaunchItem.swift) |
| In use | What other processes have open or run, and what launch items name | [OpenFiles.swift](../../Sources/GariCore/OpenFiles.swift) |
| Trash move | Verifying and moving confirmed items, one result per item | [TrashMover.swift](../../Sources/GariCore/TrashMover.swift), [Trash.swift](../../Sources/GariCore/Trash.swift) |
| Admin helper | Verifying the app and bundled helper, starting the helper through `sudo` and handling its requests | [HelperTrust.swift](../../Sources/GariCore/HelperTrust.swift), [HelperProcess.swift](../../Sources/GariCore/HelperProcess.swift), [Helper.swift](../../Sources/GariCore/Helper.swift), [Sources/GariHelper/](../../Sources/GariHelper/), [trust tests](../../Tests/GariCoreTests/HelperTrustTests.swift) |
| Time Machine | The exclude list, suggestions, statuses, sizes, and changes | [TimeMachine.swift](../../Sources/GariCore/TimeMachine.swift), [TmutilRunner.swift](../../Sources/GariCore/TmutilRunner.swift) |
| App window | The SwiftUI window with its Findings and Time Machine sections, menus, and admin mode | [Sources/Gari/](../../Sources/Gari/), [ScanModel.swift](../../Sources/Gari/ScanModel.swift), [TimeMachineModel.swift](../../Sources/Gari/TimeMachineModel.swift) |
| Tests | Tests of the core library and both models, on fixture trees with stand-ins | [Tests/GariCoreTests/](../../Tests/GariCoreTests/), [Fixture.swift](../../Tests/GariCoreTests/Fixture.swift), [FakeTrash.swift](../../Tests/GariCoreTests/FakeTrash.swift), [FakeTmutil.swift](../../Tests/GariCoreTests/FakeTmutil.swift), [FakeHelper.swift](../../Tests/GariCoreTests/FakeHelper.swift), [RealScanTests.swift](../../Tests/GariCoreTests/RealScanTests.swift), [scripts/test.sh](../../scripts/test.sh) |
| Reference scripts | The behavior reference for scanning, moving to the Trash, and excluding from Time Machine | [gari.py](../../reference/gari.py), [exclude-time-machine-cache.sh](../../reference/exclude-time-machine-cache.sh) |
| Prompts and skills | Planned work as executable prompts, and the agent skills | [docs/prompts/](../prompts/README.md), [.agents/skills/](../../.agents/skills/), [AGENTS.md](../../AGENTS.md#skills) |

### Interactions

- Both builds sign the helper with hardened runtime and link its SHA-256 and build type into a read-only section of Gari before signing the app.
- Release preparation combines arm64 and x86_64 builds, uses the development bundle assembly, signs the helper, embeds its signed installer under `Contents/Resources`, then signs the app and read-only UDZO image with secure timestamps and hardened runtime on both executables.
- The app signature seals each helper architecture’s code hash and the installer’s SHA-256 and signer, which the release commands check together with the package’s signature, timestamp, destination, permissions and exact payload before submitting the outer image once.
- `DiskScanner` runs every detector concurrently with one `ScanContext` and streams `ScanEvent`s to `ScanModel`, and ending the stream's consumer cancels the scan.
- A detector reports findings and scan notes through `ScanContext`, and a new detector conforms to `Detector` and joins the default list in `DiskScanner.init`.
- A detector that could list another's files waits for it with `ScanContext.items(reportedBy:)`, so a file's bytes count toward at most one finding, with [one exception](#known-gaps).
- Caches and unused items wait for leftovers and unused apps, duplicates wait for the other five, and two detectors never wait for each other.
- Every detector walks through `walk` under `WalkRules` and shares one `HardLinks` set, and only [FileReader.swift](../../Sources/GariCore/FileReader.swift) reads file contents, including local static code signature checks with Security.
- `DiskScanner.scan` reads one open-file snapshot and the launch references before the detectors start, and `ScanContext.report` uses them to leave findings in use off the list.
- `ScanModel` passes the confirmed findings to `TrashMover.move`, gets one `MoveResult` per item, and shrinks each row with `Finding.without`.
- `TrashMover` checks each item against `ProtectedLocations`, its scan-time `Fingerprint`, and a fresh `OpenFiles` snapshot before it calls `Trash.move`, or the helper's move for an item of a needs-admin finding.
- `ScanModel` uses `HelperTrust` before showing the password field, then `HelperProcess` repeats the check and transfers a verified snapshot to a private directory for that session.
- In admin mode, `walk`, `WalkRules.entries`, `measure`, and `readPropertyList` ask the helper for what the owner's account cannot read, and the scan and the move judge in use by the helper's open-file snapshot.
- `TimeMachineModel` reads exclusions, statuses, sizes, and suggestions from `TimeMachine`, which changes exclusions through `TmutilRunner`, implemented by `SystemTmutil`.
- Time Machine suggestions read `backupFolders` and `CacheLocation.standard()`, the same tables the cache detector reads.
- Tests replace the Trash, `sudo`, the helper, and the open-file snapshot through the `Trash`, `TmutilRunner`, and `AdminHelper` protocols, a stand-in `sudo`, and an injected snapshot, so no test moves a real file to the Trash, runs the real `sudo`, or runs anything as root.

### Design decisions

#### Product

- **Native macOS app in SwiftUI, built with SwiftPM alone**: the app is a SwiftPM package for the Swift 6.2 Command Line Tools, targeting macOS 14 with no third-party dependencies, because the development machine has no Xcode.
- **The core library imports no SwiftUI or AppKit**: `GariCore` holds the scan, exclusion, and Trash logic, so tests cover it without the window.
- **The scripts are a behavior reference**: the app ports their rules and never calls them.
- **Better safe than sorry.** When ownership or use is uncertain, leave personal items and anything that may still be needed off the list.
- **Deleting moves to the Trash**: the app has no permanent delete, so the owner can recover anything it removed.
- **Every finding the owner can move is selectable**: nothing is selected in advance, and caution findings need a second confirmation, so the owner makes every choice and the riskiest take two steps.
- **A finding that needs administrator rights moves only in admin mode**: it is listed with a lock, it can be checked only in admin mode, and it then moves through the helper, so standard mode never needs elevation.
- **Findings are ordered largest first**, by the space they occupy on disk, so the biggest gains show first.
- **Move to Trash takes what is checked and shown**: one Select All checkbox works on the rows the category and risk filters show, and a check that a filter hides is neither counted nor moved, so the owner moves only what is in view.

#### Scan scope

- **The owner chooses what a scan covers**: a scope and the number of days that sets the cutoff, so a scan can be a quick check of known junk or a full audit.
- **The scan stays on the startup disk and out of the operating system**: it never enters another volume, `/System`, or a location under System Integrity Protection, which also keeps `/System/Volumes/Data` from counting `/Users` twice.
- **Protected locations are never entered, or reported only by their contents**: the tables in [ProtectedLocations.swift](../../Sources/GariCore/ProtectedLocations.swift) keep system folders out, keep a finding from ever taking a whole root such as the home folder or `/Applications`, and list nothing inside a system-support folder under `/Library`, whose removal may break macOS.
- **The private session directory and any installed copy of Gari’s helper stay protected** in scans and both move paths, leaving other vendors’ helpers subject to the usual rules.
- **Another user's home is entered only in admin mode, and only for its cache and log locations**: `Library/Caches`, `Library/Logs`, `.cache`, and the tool caches of the cache table are read and listed there, so no personal file or backup of another account is ever listed.

#### Detectors

- **Detectors read their locations from tables**: adding a location is one row in [JunkLocations.swift](../../Sources/GariCore/JunkLocations.swift), so coverage grows without new detector code.
- **Size is the space allocated on disk**, with a hard-linked file counted once per scan, so totals agree with `du`.
- **The walk reads folders with `getattrlistbulk` and walks subfolders concurrently**, because on a 256 GB home folder it took 18 seconds against 53 for a serial walk and 48 for `du -skx`.
- **Activity comes from metadata alone**: an item's activity is the later of its access and modification times, and `readFile` leaves access times unchanged, so a scan never makes junk look used.
- **An incomplete read is never unused**: a folder or a leftover ID is reported only when everything in it was read and nothing was skipped, so an unreadable corner never makes something in use look unused.
- **App data is matched by bundle ID**: an entry belongs to the installed app whose ID it equals or starts with, and when no app can be identified no leftover is reported, so a failed lookup never lists every app's data.
- **An unused app goes to the Trash with its leftovers**: the app takes along its bundle-ID entries in the app-data folders that have gone unused as long as it has, and the launch items that name it, so removing an app does not strand its data.
- **Only associated bundle IDs identify an orphan launch item.** Any Apple ID or installed match by ID, vendor prefix or vendor name in the installed ID rules it out. The scan checks the Applications folders and Spotlight and requires at least one known app.
- **A stopped orphan is a caution leftover.** The absence of a matching app is the only evidence. A single associated ID can take its fully read, unused app data, including a helper it names. Multiple IDs keep the data and program in place.
- **Outside app data, only an unused executable in `/usr/local/libexec` can join an orphan.** Apple-signed programs and programs whose signing status cannot be checked stay in place.
- **The kept copy is the one the owner most likely organized**: it is the copy outside Downloads, then the earliest created, then the one with the shortest path.
- **Possible malware is reported at caution with every reason worded as a possible indicator**, because the detector cannot tell malice from an unusual setup.
- **Needs admin follows what a move asks of the system**: a finding needs admin when the owner cannot write an item's folder, cannot write an item that is a folder, or the folder is sticky and the owner owns neither it nor the item.

#### In use

- **Something in use is not listed, unless it is possible malware**: in use covers open files, running programs, and what a launch item names, unless that launch item goes in the same finding, because removing what runs could break software.
- **Possible malware in use is listed and stays in place when moved**, so the owner sees it while the Trash move still refuses to touch what runs.
- **A running orphan is listed only as possible malware**, because its program may still be needed.
- **Without an open-file snapshot, no job qualifies as a stopped orphan.** The scan lists other findings with a scan note and the Trash move moves nothing.
- **In admin mode the helper takes the open-file snapshot as root**, so the scan and the move also see the files that root and other accounts hold open.

#### Trash move

`TrashMover.move` handles one item at a time in path order, with what goes with an unused app last, and the first step that fails leaves the item where it is:

1. **Protected**: `isProtected` refuses protected locations, `~/Library`, the home folder and every folder above it, anything that is, holds, or lies inside the running app, and any path with a symbolic link in it, and in admin mode it lets through only the cache and log locations of another user's home.
2. **Unchanged**: `measure` must give the scan-time fingerprint, and a folder whose walk could not read everything is skipped as unreadable.
3. **Not in use**: the item must not be in use according to a snapshot at most two seconds old, with no exception for possible malware.
4. **Duplicate**: a duplicate moves only when `sameContent` finds it equal byte for byte to a kept copy.
5. **Move**: the item's device and inode are read once more just before `Trash.move`, which renames an item whose name is taken in the Trash, so Finder's Put Back restores it, and an item of a needs-admin finding moves through the helper, which checks its device and inode again and renames it into the owner's `~/.Trash` under a free name, with no Put Back.

Rules that hold for the batch:

- An item inside one that moved earlier in the batch is reported as moved with it, with no checks.
- What goes with an unused app moves only when the app moved in the same batch, so the data of an app that stays is never touched.
- A failed step or move is a `SkipReason` in that item's result, and the batch goes on.
- Cancelling takes effect between items.
- Nothing deletes, nothing moves when the app runs as root, and only the helper moves as administrator, in admin mode and only the items of needs-admin findings.
- The reference script moves one verified cache file at a time into a timestamped folder in `~/.Trash` and puts back a file that was swapped during the rename (`apply_selection`).

#### Time Machine exclusions

- **All exclusions are fixed-path**, so an exclusion survives its folder being deleted and recreated.
- **Time Machine suggestions are few, top-level, and never personal**: the app suggests only folders that a tool or macOS rebuilds, from fixed tables and none inside an excluded folder, never searches project folders for dependencies, and lists every current exclusion whatever it holds.
- **The exclude list is read from the Time Machine preferences file through `readFile`**, not from the preferences service, which answers even without Full Disk Access.
- **Anything but a clear status from `tmutil isexcluded` is unknown and cannot be picked**, because `tmutil` prints `[UNKNOWN]` and exits with 0 for a path it cannot read.
- **The app asks for the password itself to change exclusions**: it starts `sudo` and `tmutil` without a shell and writes the password to `sudo`'s standard input, because macOS checks Full Disk Access for the app that starts the command, and its own password dialog runs commands under `authtrampoline`, which has none.
- **A change is one `tmutil` call for the whole batch with one password**, it is never retried, and the statuses and list read again decide what changed.
- **Time Machine changes keep their own password sheet in admin mode**, because the helper has no request that changes exclusions.

#### Admin mode

- **Admin mode needs no separate installation.** Once macOS permits Gari to open, both local and release builds use the bundled helper without registering a service or opening a package.
- **The running app determines the only allowed helper bytes.** Gari reads the build type and digest from its mapped executable, then checks a bounded snapshot of the regular, single-link helper without following any symbolic link.
- **Signing checks fail closed.** Security.framework checks both identifiers, signatures and hardened runtime, with Developer ID releases also requiring the same team and the sealed code hash for each architecture.
- **An ordinary account cannot replace the executable through launch.** Gari checks the root-owned ancestors of `/private/var/db` and the directory itself for links, write access, extended ACLs and unsafe mounts before starting `sudo`.
- **Only a fixed launch script runs under the system shell.** Gari sends the password once on `sudo`’s explicit prompt and sends the verified bytes only after the script signals readiness, keeping app paths and user input out of the command.
- **The helper runs from a fresh private directory.** The script rechecks the staged bytes against the pinned digest before making them executable and removes the file and directory when the helper exits or setup fails.
- **One password starts one helper for the whole of admin mode**: `sudo` starts the helper when the owner enters admin mode, and it runs until the owner leaves admin mode, the app quits, or it exits, so no action asks for the password again.
- **The helper is a separate executable that answers four requests**: walk a folder's metadata under the walk rules, read one property list under the size cap, take the open-file snapshot, and move one path into the owner's `~/.Trash` after checking its device and inode, because the app itself never runs as root.
- **The helper keeps every rule of the scan and the Trash move**: it enters no never-entered location but another user's cache and log locations, follows no link, reads no file contents but a property list, and never overwrites anything in the Trash.
- **A scan started in admin mode reads what the owner's account cannot**, and the items it finds there are marked needs admin, so the move sends them through the helper.
- **Admin mode is not remembered**: it has no timeout, ends when the helper exits, and starts again only with the warning and the password, so a relaunch is always in standard mode.

#### App window

- **The window has one Findings section and one Time Machine section**, chosen in the sidebar, and it reopens on the last section and the last scan choices.
- **The Trash confirmation names the review and caution findings in one scrolling area and moves only what it showed**, so nothing checked after it opened goes along.
- **The Time Machine shortcuts and Move to Trash are also on buttons in the window, none with Shift**, because a menu item keeps its enabled state from when its menu last opened and AppKit ignores Shift on a button.
- **A possible-malware launch item shows search details on hover.** Edit > Copy (Command-C) on the selected row and Copy Details for Search on the clicked row copy the same sanitized line. The filename supplies a missing label or bundle ID, and an inconclusive signature check reads “signer unknown”.
- **A table cell gets its model as a value**, because it can be built without the window's environment.
- **The native Admin Mode toolbar button in both sections shows a warning icon on an orange background while active** and is disabled during a scan or move so neither changes mode midway.
- **The Trash confirmation names each finding that needs administrator rights** and explains how to restore those items separately because Finder's Put Back works only for regular moves.

#### Safety rules

The reference scripts and every implementation keep these rules:

- **Regular account**: the app runs as the logged-in owner and never as root, and elevation is limited to the `sudo` that runs `tmutil` for exclusions and the `sudo` that starts the helper for admin mode (`DiskScanner.validate`, `TrashMover.move`, `SystemTmutil`, `HelperProcess`).
- **Metadata-only scan**: the scan and the helper stay on the startup disk, never cross a mount point or follow a symbolic link, skip cloud placeholders so that they never trigger a download, and read file contents only to parse property lists, compare duplicates and inspect static code signatures, which the helper never does (`walk`, `readFile`, `Helper`).
- **Scanned content is data**: nothing found on disk is executed, imported, or unpacked, and metadata files are read with a size cap (`read_small` in the script, `readPropertyList` in the app).
- **Launch items are inspected only.** They are never started, unloaded, or edited. A possible-malware finding can show the indicator path and share the label, program path, IDs and code signer for research. The search line never includes arguments. A launch item's file moves only to the Trash as part of a finding the owner checked, when its program is gone, when it is a stopped orphan, when it is possible malware, or with the unused app or leftover data it names.
- **Removal means Trash**: a removed item goes to the Trash, never overwrites anything there, and the owner is told where to recover it (`SystemTrash`, `TrashResults`).
- **Verify immediately before moving**: an item that changed since the scan, or that another process is using, stays in place (`TrashMover`).
- **Failures keep the file**: a failed check or move leaves the item where it was and is reported to the owner (`SkipReason`).
- **Paths are untrusted text**: file names are sanitized before display (`plain` in the script, `sanitized` in the app) and never interpolated into a shell command, `tmutil` takes each path as an argument of its own, and the helper gets each path as a field of its own in a request (`SystemTmutil`, `HelperRequest`).
- **The password is passed on, never kept**: the app asks for the owner's password only to change Time Machine exclusions and to start admin mode, and passes it from the sheet's field to `sudo`'s standard input once, never storing, logging, or showing it or putting it in an argument or the environment, and neither the app nor `sudo` remembers it (`PasswordSheet`, `AdminSheet`, `SystemTmutil`, `HelperProcess`).

## Known gaps

- **The script reports logical sizes.** `gari.py` sums `st_size` (`tree_info`, `Item.bytes`), so APFS clones and sparse files overstate the space a removal frees, and compressed files misstate it. Start at `tree_info`. The app reports allocated size.
- **The app counts an APFS clone in full.** A finding's size matches `du`, so removing a file that shares its blocks with a clone frees less than the size shown. Duplicates are the most affected, because a copy made in Finder is a clone. Start at `walk` in `FileWalker.swift` and `report` in `DuplicateDetector.swift`.
- **A possible-malware file in a tool cache counts twice.** It is a `malware` finding and also lies inside that cache's finding, so moving the cache moves it too, which the move reports as moved with the cache. Start at `MalwareDetector.scan`.
- **A finding that held a moved item cannot move until the next scan.** Moving a possible-malware file on its own changes the cache around it, so the cache then fails the fingerprint step as changed. Start at `TrashMover.move`.
- **In standard mode, what the owner's account cannot see does not count as in use.** `lsof` lists only the owner's processes, so a file that a process of root or of another user holds open is not seen, though the program such a process runs is. A launch item the app may not read names nothing. Admin mode sees both. Start at `OpenFiles.snapshot`.
- **A cache row inside another cache could never be moved.** The outer cache leaves the inner row's bytes out of its fingerprint, and the move measures the whole folder. No standard row nests, which a test checks. Start at `CacheDetector.scan`.
- **Ordinary scripts in tool caches are reported as possible malware.** The Cargo registry, Xcode DerivedData, Gradle, and pnpm hold executables as a matter of course. Start at `MalwareDetector.scan`.
- **A leftover can be listed although its vendor's app is installed, or late.** A helper or shared setting whose ID does not start with an installed app's ID is listed once it goes unused, such as `org.cups.printers`. The data of a recently removed app waits for the cutoff, as does data that stayed behind when its app moved. Entries that are not named after a bundle ID, such as `~/Library/Application Support/Figma`, are not collected, and neither they nor a helper with an ID of its own, such as `com.figma.agent`, go with an unused app. Start at `appDataEntries` and `coveringID` in `InstalledApps.swift`.
- **A second copy of an app outside the Applications folders shares its data unseen.** Only apps in the Applications folders are counted, so the unused copy's finding can hold data that a copy elsewhere still uses, when that data has not changed since the cutoff. Start at `UnusedAppDetector.report`.
- **Without Full Disk Access every scan notes `~/Library/Cookies`.** macOS guards that folder, so its entries join no finding until the access is granted. Start at `appDataFolders` in `JunkLocations.swift`.
- **An access time can be old although the file is in use.** macOS refreshes it when a file is run or memory-mapped, but an ordinary read refreshes it only when it is older than the modification time. A file that is read daily and never edited can therefore be listed as unused, with a reason that says it was not opened. Start at `walk` in `FileWalker.swift`.
- **Findings that share a hard-linked file can trade its bytes.** They go to the finding that is read first, so a size can differ from scan to scan, and a small finding can drop below its minimum. Start at `HardLinks` in `FileWalker.swift`.
- **The first scan after a restart is slow.** A Quick scan of a Mac with 64 GB of developer caches takes 90 seconds on a cold disk cache and 5 to 10 seconds when repeated. The time goes to reading folder metadata from disk.
- **Ad hoc signing cannot verify a publisher.** The launch checks presume a genuine running app and [Gatekeeper](https://support.apple.com/en-us/102445) can block a downloaded copy before it opens.
- **A forced shutdown can leave a private helper copy.** `HelperProcess` cannot clean up after an uncatchable kill or power loss and never reuses a staging directory.
- **A clean Mac test remains open.** Local checks use stand-ins for authorization, while [release verification](../prompts/05-sign-and-notarize-gari.md) still needs a real Developer ID build and an owner-authorized session.
- **An item moved as administrator has no Put Back.** The helper renames it into `~/.Trash` and records no original location, so the owner restores it by dragging it out of the Trash, which asks for the password. Start at `Helper.move`.
- **Full Disk Access can be lost on a development rebuild.** The ad hoc signature from `scripts/bundle.sh` changes with the build, and retention across Developer ID updates remains unverified.
- **The app's views have no automated check.** The tests cover the core library, `ScanModel`, and `TimeMachineModel`. The layout, the tables, the menus, the folder picker, the password sheets, the Admin Mode button, the Trash sheet, Reveal in Finder, and Open Trash are verified by hand.
- **The Reason column runs past the window's right edge.** At the default window size the findings table's last column is cut off. Its text shows in full by scrolling, by widening the window, or on hover. Start at `FindingsTable`.
- **Two Scan menu shortcuts can stay off.** Cancel Scan and Reveal in Finder keep the enabled state of the last time the menu was opened, so Command-period and Shift-Command-R can do nothing until it is. Seen with key events posted inside the app. The Cancel button and the context menu are not affected. Start at `ScanMenuItems`.
- **An accented letter reaches `tmutil` in its decomposed form.** Foundation's `Process` rewrites é as e plus an accent in every argument. Both name the same folder on a macOS volume, and the app compares paths in a way that treats them as equal, but the exclude list then holds the decomposed spelling. Start at `runProcess` in `TmutilRunner.swift`.
- **A wrong password is recognized by `sudo`'s English messages.** The app runs `sudo` with `LC_ALL=C` and looks for "Sorry, try again." or "incorrect password attempt". If a later `sudo` words them differently, a wrong password shows as a failed change instead of a message in the sheet. Start at `CommandResult.isWrongPassword`.
- **AppKit logs a reentrancy warning for the Time Machine table.** It comes from the row heights of a table with section headers, with no app code involved, and shows up as one line in the log. Start at `TimeMachineTable`.
- **The script finds dependency folders only under `~/Code`.** `exclude-time-machine-cache.sh` leaves `node_modules`, `.next`, and `.venv` folders in other project folders in the backup. Start at the `find` call that extends `EXCLUDE_DIRS`. The app suggests none, by [decision](#time-machine-exclusions).
- **The script excludes folders that hold the owner's own files.** `EXCLUDE_DIRS` names `~/.local`, `~/.cursor`, `~/.ollama`, `~/.cargo`, and `/opt/homebrew` whole, which also hold app data, plans, keys, or configuration. The app suggests only the rebuildable folders inside them, and lists the others once they are excluded. Start at `EXCLUDE_DIRS`.

## Roadmap

- Verify a [signed and notarized release](../prompts/05-sign-and-notarize-gari.md) and one-password Admin Mode on a clean Mac before distribution, and check Full Disk Access across updates.
- Guide the owner through granting Full Disk Access.
