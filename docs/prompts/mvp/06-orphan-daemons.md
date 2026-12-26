# Orphan daemons

**Status:** Done

## Goal

List launch agents and daemons that belong to an app that is no longer installed, so that the owner can remove them. One whose job still runs is listed only as possible malware, so nothing that may still be needed is offered for removal.

## Read first

- [Detectors](../../architecture/project.md#detectors) and the **Launch items are inspected only** safety rule, for what is listed today: a launch item whose program is gone, possible malware, and a launch item that goes with an unused app or a leftover's data.
- [In use](../../architecture/project.md#in-use), [Safety rules](../../architecture/project.md#safety-rules) and [Design decisions](../../architecture/project.md#design-decisions) in the architecture reference.
- The orphan daemons item in the [Roadmap](../../architecture/project.md#roadmap), and [Known gaps](../../architecture/project.md#known-gaps) for the daemon that is never listed and for leftovers of installed software.
- `LeftoverDetector.swift`, `MalwareDetector.swift`, `LaunchItem.swift`, `OpenFiles.swift` and `InstalledApps.swift` in `Sources/HDJanitorCore/`.

## Behavior

R1. A launch item is tied to an app only through its `AssociatedBundleIdentifiers`. One without that key is never listed as an orphan, which keeps out the daemons of command-line tools.

| Launch item | `AssociatedBundleIdentifiers` | Program | Listed as an orphan |
| --- | --- | --- | --- |
| `/Library/LaunchDaemons/org.nixos.nix-daemon.plist` | none | `/nix/var/nix/profiles/default/bin/nix-daemon`, exists | no |
| `~/Library/LaunchAgents/sh.brew.ollama.plist` | none | `/opt/homebrew/opt/ollama/bin/ollama`, exists | no |
| `~/Library/LaunchAgents/com.example.gone.agent.plist`, no app `com.example.*` | none | exists, not running | no |

R2. A launch item belongs to an installed app, and is not listed, when one of its associated IDs equals the ID of an installed app, shares that ID's vendor prefix (its first two parts), or has a vendor name (its second part) that appears in that ID. Installed apps are those in the Applications folders and those Spotlight's index knows, as for leftover data.

| Launch item | Associated IDs | Installed apps | Listed |
| --- | --- | --- | --- |
| `/Library/LaunchAgents/us.zoom.updater.plist` | `us.zoom.xos` | `us.zoom.xos` | no |
| `~/Library/LaunchAgents/com.google.GoogleUpdater.wake.plist`, whose `GoogleUpdater.app` lies in `~/Library/Application Support` | `com.google.GoogleUpdater` | `com.google.Chrome` | no |
| `/Library/LaunchDaemons/com.microsoft.EdgeUpdater.wake.system.plist` | `com.microsoft.EdgeUpdater` | `com.microsoft.VSCode` | no |
| `~/Library/LaunchAgents/com.dropbox.DropboxUpdater.wake.plist` | `com.dropbox.DropboxUpdater` | `com.getdropbox.dropbox` | no |
| `~/Library/LaunchAgents/com.example.tool.agent.plist` | `com.example.tool` | `com.example.tool`, known only to Spotlight, at `~/Tools/Tool.app` | no |
| `/Library/LaunchAgents/com.apple.example.agent.plist` | `com.apple.example` | none with `com.apple` | no, an ID of Apple's is never an orphan |
| `~/Library/LaunchAgents/com.example.shared.plist` | `com.example.gone`, `org.other.tool` | `org.other.tool` | no |

R3. A launch item whose associated IDs belong to no installed app, whose program exists and is not running, and that has no malware indicator, is listed as a `leftover` with risk `caution` and a reason that names the absence of the app as the only evidence. One that root owns is listed with the lock. For multiple absent IDs, list the launch item alone once and name all IDs in the reason.

| Launch item | Associated IDs | Installed apps | Program | Result |
| --- | --- | --- | --- | --- |
| `/Library/LaunchDaemons/com.microsoft.EdgeUpdater.wake.system.plist`, root's | `com.microsoft.EdgeUpdater` | none with `microsoft` in it | exists, not running | `leftover`, `caution`, `needsAdmin`, reason "No installed app has the ID com.microsoft.EdgeUpdater, the only sign this job is unused" |
| `~/Library/LaunchAgents/com.example.gone.wake.plist`, the owner's | `com.example.gone` | none with `example` in it | exists, not running | `leftover`, `caution`, not `needsAdmin`, reason "No installed app has the ID com.example.gone, the only sign this job is unused" |
| same | `com.example.gone` | none with `example` in it | exists, running | not listed |
| same, with no open-file snapshot | `com.example.gone` | none with `example` in it | exists | not listed |
| same | `com.example.gone` | none with `example` in it | gone | listed as today, as a launch item whose program is gone |
| `~/Library/LaunchAgents/com.example.shared.plist`, both IDs have unused data | `com.example.gone`, `org.other.tool` | only `com.acme.editor` | `/usr/local/libexec/shared-helper`, stopped, unused for 300 days against a 200-day cutoff | one `leftover` at `caution`, plist alone, reason "No installed app has any of the IDs com.example.gone, org.other.tool, the only sign this job is unused". The data and program stay. |

R4. A running orphan is listed only when it has a malware indicator, and then only as possible malware, as today.

| Launch item, associated ID `com.example.gone`, no app with `example` in its ID | Program | Running | Listed |
| --- | --- | --- | --- |
| `~/Library/LaunchAgents/com.example.gone.wake.plist` | `/private/tmp/gone/agent` | yes | `malware`, `caution` |
| same | `~/Library/Application Support/com.example.gone/agent` | yes | no |

R5. Only a single-ID orphan can take its data, the entries named after that ID in the app-data folders. The data joins only when fully read and unused since the cutoff. Otherwise the data stays.

| Data | Unused for | Unused period | Finding |
| --- | --- | --- | --- |
| `~/Library/Application Support/com.example.gone` | 300 days | 200 days | the launch item and the data |
| `~/Library/Application Support/com.example.gone` | 10 days | 200 days | the launch item alone |
| `/Library/PrivilegedHelperTools/com.example.gone.helper`, root's, the program of `/Library/LaunchDaemons/com.example.gone.helper.plist` | 300 days | 200 days | the launch item and the helper, as today, `needsAdmin` |

R6. A possible-malware launch item shows four details, its label, its program path, its IDs and its code signer, and the owner can copy them as one line ready to paste into a web search or an AI assistant. A missing label falls back to the file name without `.plist`. Its IDs are the `AssociatedBundleIdentifiers`, else the bundle ID in the file name, else none, and then the line has no ID part. A signer that cannot be checked is shown as "signer unknown". The line never holds the arguments, and shows the home folder as `~`.

| Launch item | Program | Copied line |
| --- | --- | --- |
| `~/Library/LaunchAgents/com.example.gone.wake.plist`, `Label` `com.example.gone.wake`, associated ID `com.example.gone` | `/private/tmp/gone/agent`, an unsigned script | `com.example.gone.wake launch agent, program /private/tmp/gone/agent, ID com.example.gone, not signed` |
| same | `/private/tmp/gone/true`, a copy of `/usr/bin/true` | `com.example.gone.wake launch agent, program /private/tmp/gone/true, ID com.example.gone, signed by macOS Software Signing` |
| `/Library/LaunchDaemons/com.example.fetch.plist`, `Label` `com.example.fetch`, no associated IDs, runs `/bin/sh -c "curl … \| sh"` | `/bin/sh` | `com.example.fetch launch daemon, program /bin/sh, ID com.example.fetch, signed by macOS Software Signing` |
| `~/Library/LaunchAgents/com.example.dl.plist`, `Label` `com.example.dl`, no associated IDs | `~/Downloads/dl/agent`, unsigned | `com.example.dl launch agent, program ~/Downloads/dl/agent, ID com.example.dl, not signed` |
| `~/Library/LaunchAgents/agent.plist`, `Label` `agent`, no associated IDs | `/private/tmp/agent`, unsigned | `agent launch agent, program /private/tmp/agent, not signed` |
| `~/Library/LaunchAgents/com.example.shared.plist`, no `Label`, associated IDs `com.example.gone`, `org.other.tool` | `/private/tmp/missing`, missing | `com.example.shared launch agent, program /private/tmp/missing, IDs com.example.gone, org.other.tool, signer unknown` |

R7. A program outside the app-data folders joins a single-ID orphan only if it is an executable file under `/usr/local/libexec` and its last access predates the cutoff. Programs signed by Apple or whose signing status cannot be determined never join. Apple's own launch items, anything never entered or under System Integrity Protection, and anything in `mvp/05`'s system-support folders stay off the list.

| Orphan `com.example.gone`, not running | Program | Program last run | Finding |
| --- | --- | --- | --- |
| `/Library/LaunchDaemons/com.example.gone.helper.plist` | `/usr/local/libexec/gone-helper`, third-party | 300 days ago | the launch item and the program |
| same | same | 10 days ago | the launch item alone |
| same | `/usr/local/libexec/gone-helper`, a copy of `/usr/bin/true` signed by Apple | 300 days ago | the launch item alone |
| same | `/usr/libexec/example`, never entered | 300 days ago | the launch item alone |
| `/Library/LaunchDaemons/com.apple.example.plist`, associated ID `com.apple.example` | `/Library/PrivilegedHelperTools/com.apple.example` | 300 days ago | not listed |
| same as the first row | `/Library/Extensions/Gone.kext/Contents/MacOS/Gone`, in a system-support folder | 300 days ago | the launch item alone |
| same as the first row | `/usr/local/bin/gone-helper`, third-party executable | 300 days ago | the launch item alone |
| same as the first row | `/usr/local/libexec/gone-helper`, no executable bits | 300 days ago | the launch item alone |
| same as the first row | `/usr/local/libexec/gone-helper`, signer unknown | 300 days ago | the launch item alone |

## Decisions

- Better safe than sorry: nothing that may still be needed, or that is personal, is offered for removal. When in doubt, an item is not listed (the owner's principle of 2026-12-12).
- Nothing on disk says what a job is for, so the app judges only whose a launch item is (the owner's question of 2026-11-30).
- The tie is `AssociatedBundleIdentifiers` alone, matched against installed apps by exact ID or vendor prefix (chosen 2026-12-12). Installed apps include those Spotlight's index knows, as for leftover data, because when in doubt an item is not listed (chosen 2026-12-16).
- A running orphan is listed only through the existing exception for possible malware. The decision "Something in use is not listed, unless it is possible malware" gets no new exception.
- Without an open-file snapshot no orphan is listed, because a running job cannot be ruled out.
- An orphan's data has no age exemption: it goes only under the unused period, and the caution checkbox confirms it.
- An orphan is a `leftover` at risk `caution` with R3's reason naming every associated ID.
- For multiple absent IDs, offer only the launch item. Keep shared data and programs out of the finding and do not list the data separately.
- A launch item that root owns is listed with the lock (`needsAdmin`), and is movable in `mvp/05`'s admin mode.
- The architect sync changes **Launch items are inspected only** (a stopped orphan's file may move although its program exists, and a possible-malware item shows its label and program path), the **In use** decision on a missing snapshot (no orphan is listed without one), the Glossary's **Leftover** (it includes an orphan launch item), and removes the Roadmap entry (chosen 2026-12-13).
- Orphans extend `LeftoverDetector`, which the known gap names as the place to start.
- A read-only trial on the development Mac lists every launch item the rule would report, and the owner checks that list before the rule ships. `HDJANITOR_ORPHANS=1 HDJANITOR_REAL_SCAN=disk scripts/test.sh --filter RealScanTests` prints each orphan the rule lists and each running orphan it keeps off, with its path, associated IDs, program and reason; the architect sync adds the command to the Commands table (chosen 2026-12-16).
- A launch item also belongs to an installed app when its vendor's name, the second part of its ID, appears in that app's ID, which keeps Dropbox's updater off (chosen 2026-12-12).
- An ID of Apple's (`com.apple.` and the prefixed forms the leftover rule already skips) is never an orphan, and a program signed by Apple, checked against Apple's anchor with the Security framework's static code check, never joins a finding. A launch item that merely runs an Apple program, such as `/bin/sh`, is judged as today.
- Root ownership is no sign of the operating system: every third-party daemon in `/Library/LaunchDaemons` is root's, so it is not used as a guard.
- Every possible-malware launch item, orphan or not, shows its label, program path, IDs and code signer, so the owner can research it. Through the architect skill, this narrows **Launch items are inspected only** ("their command lines are never printed") and the rule in `LaunchItem.indicator`'s doc comment that a flag names only the path that triggered it; the arguments stay hidden (chosen 2026-12-12).
- With no associated IDs, the ID is the bundle ID in the file name (`LeftoverDetector.bundleID(of:)`), and with none the line has no ID part (chosen 2026-12-13).
- The code signer is read with the Security framework's static code check, which executes nothing. The architect sync notes it beside `FileReader.swift`'s reading rule.
- Use the filename stem for a missing label and "signer unknown" for an inconclusive check. Reserve "not signed" for a confirmed unsigned file and leave programs with unknown signing status in place.
- Limit external programs to executables under `/usr/local/libexec` with access times before the cutoff to protect personal scripts and shared tools elsewhere.
- The reason line keeps today's indicator. The row's tooltip shows the four details, and Copy (Command-C, in the Edit menu, for the selected possible-malware row) and a Copy Details for Search item in the row's context menu put R6's line on the clipboard. `Finding` gains an optional `details` text for it (chosen 2026-12-12).
- An entry named after the ID in an app-data folder, `/Library/PrivilegedHelperTools` included, is the orphan's data under R5, as today; R7 covers only a program outside the app-data folders (chosen 2026-12-13).
- An orphan and its data are one `leftover` finding at `caution` with R3's reason; the data is not listed again as a leftover of its own.
- A program in `mvp/05`'s never-listed system-support folders never joins, which is why this prompt depends on `mvp/05`.

## Scope

In: listing launch items whose associated app is no longer installed and whose job is not running, with their data and program under the unused period, and moving them to the Trash through the existing move; the four details of every possible-malware launch item and copying them for a search.

Out: unloading, disabling or stopping a job; judging what a job does; listing a running orphan that is not possible malware; login items and background items that an installed app registers from inside its bundle.

Reuse: `LeftoverDetector`, `LaunchItem`, the installed IDs of `bundleIDs(inAppsOf:context:)` and `spotlightBundleIDs()` in `InstalledApps.swift`, `RealScanTests`, `OpenFiles` and `InUse`, `MalwareDetector`'s indicators, `displayPath` and `sanitized`, `ProtectedLocations`' never-listed table from `mvp/05`, the findings table's context menu (`FindingsTable`, `ScanMenuItems`), and `TrashMover`, with the rule that a launch item goes to the Trash with the data it names.
Remove: `None`
Writes: `Sources/HDJanitorCore/`, `Sources/HDJanitor/`, `Tests/HDJanitorCoreTests/`, `docs/architecture/project.md`
Depends on: `mvp/02`, `mvp/04`, `mvp/05`

## Acceptance

- `Tests/HDJanitorCoreTests/LeftoverDetectorTests.swift`
  - [x] R1: `launchItemWithoutAssociatedIDsIsNotAnOrphan`
  - [x] R2: `launchItemOfAnInstalledAppOrVendorIsNotAnOrphan`
  - [x] R3: `stoppedOrphanIsACautionLeftover`
  - [x] R3, R5, R7: `orphanWithMultipleIDsLeavesDataAndProgramInPlace`
  - [x] R5: `orphanDataJoinsOnlyAfterTheUnusedPeriod`
  - [x] R7: `orphanProgramJoinsOnlyWhenUnusedAndNotApples`
- `Tests/HDJanitorCoreTests/MalwareDetectorTests.swift`
  - [x] R6: `malwareLaunchItemDetailsAreSearchReady`
- `Tests/HDJanitorCoreTests/DiskScannerTests.swift`
  - [x] R4: `runningOrphanIsListedOnlyAsPossibleMalware`
- [x] By hand, with the app from `scripts/bundle.sh` and a possible-malware launch item: the row's tooltip shows the four details, and both Command-C and Copy Details for Search put R6's line on the clipboard.
- [x] A read-only trial on the development Mac, `HDJANITOR_ORPHANS=1 HDJANITOR_REAL_SCAN=disk scripts/test.sh --filter RealScanTests`, lists every launch item the rule would report and each running orphan it keeps off, and the owner has checked the list.
- [x] The architecture reference, synced with the architect skill, describes the delivered behavior and records the better-safe-than-sorry principle under Decisions, its Orphan daemons Roadmap entry is gone, and the known gap "A daemon that still runs from an uninstalled app's data is never listed" becomes the decision that a running orphan is listed only as possible malware.
