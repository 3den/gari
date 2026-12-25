# Administrator rights

**Status:** Done

## Goal

Add an admin mode that the owner turns on from the window's toolbar with one password, so that HD Janitor can read, and move to the Trash, what the owner's own account cannot. Today such a location is a scan note, and such a finding is listed with a lock and never moved.

## Read first

- [Safety rules](../../architecture/project.md#safety-rules), [Design decisions](../../architecture/project.md#design-decisions), [Trash move](../../architecture/project.md#trash-move), [In use](../../architecture/project.md#in-use), [Scan scope](../../architecture/project.md#scan-scope) and [App window](../../architecture/project.md#app-window) in the architecture reference.
- [Time Machine exclusions](../../architecture/project.md#time-machine-exclusions), for how a command runs as administrator today and what macOS checks when it does.
- [Admin mode](../../architecture/project.md#admin-mode), [Detectors](../../architecture/project.md#detectors) for `needsAdmin`, and [Known gaps](../../architecture/project.md#known-gaps) for what the standard-mode open-file snapshot cannot see.
- `ContentView.swift`, `TimeMachineView.swift` (its toolbar), `PasswordSheet.swift`, `TimeMachineModel.swift`, `ScanModel.swift`, `TrashConfirmation.swift` and `FindingNameCell.swift` in `Sources/HDJanitor/`, and `TmutilRunner.swift`, `TrashMover.swift`, `Trash.swift`, `OpenFiles.swift`, `FileWalker.swift`, `ProtectedLocations.swift` and `DiskScanner.swift` (`ScanContext.needsAdmin`, `DiskScanner.validate`) in `Sources/HDJanitorCore/`.

## Behavior

R1. Both sections have a native macOS toolbar button labeled “Admin Mode” that keeps the same width and height when the mode changes. In standard mode it opens a sheet with a warning, a password field, Cancel and Enter Admin Mode, and one correct password turns admin mode on. In admin mode the button retains native feedback, shows a warning icon on an orange background, and opens a sheet with Leave Admin Mode and Close. The warning shows on every entry, and nothing offers "do not ask again".

| Mode | Owner | Result |
| --- | --- | --- |
| standard | clicks Admin Mode | the sheet warns that HD Janitor can then read and move what other accounts and macOS own, that removing such an item can stop software working for every account on this Mac, and that what macOS privacy protection guards still needs Full Disk Access |
| standard, sheet open | gives the correct password and chooses Enter Admin Mode | the button still reads “Admin Mode” and stays the same size. Its warning icon and orange background are visible without hovering in Findings and Time Machine in both light and dark appearances. |
| standard, sheet open | gives a wrong password | the sheet stays open and says the password was wrong; standard mode |
| standard, sheet open | leaves the field empty | Enter Admin Mode is disabled; no process starts |
| standard, sheet open | chooses Cancel | standard mode; no process started |
| admin | clicks Admin Mode, then Leave Admin Mode | standard mode; the helper ends; checks on `needsAdmin` findings are cleared |
| admin | clicks Admin Mode, then Close | still admin mode |
| admin | the helper exits on its own | standard mode |
| admin | quits and reopens the app | standard mode; the next entry shows the warning and asks again |
| either, while a scan or a Trash move runs | | the button is disabled |

R2. In admin mode a `needsAdmin` finding can be checked, and Move to Trash moves it after the Trash confirmation, which names it under Needs administrator rights, into the owner's own Trash, where the owner can see and recover it. In standard mode it keeps its lock and cannot be checked, as today.

| Mode | Checked | Result |
| --- | --- | --- |
| standard | `/Library/Application Support/RootOwned`, root's, `needsAdmin` | cannot be checked; the lock shows |
| admin | same | the Trash confirmation names it under Needs administrator rights; after it, `moved` into `~/.Trash`, and the results say where |
| admin | same, with an item of that name already in `~/.Trash` | `moved` under another name; nothing in the Trash is overwritten |
| admin | same, and `~/Library/Caches/com.example`, the owner's | both move; the owner's moves as the owner and keeps Put Back |
| admin | enough review, caution and administrator items to overflow the confirmation | at most one scrollbar for the entire sheet, with all named items and warnings reachable together. Finder's Put Back applies to regular moves. To restore an administrator move, drag the item out of the Trash and enter the password when asked. Caution still needs a separate acknowledgement. |
| standard | enough review and caution items to overflow the confirmation | at most one scrollbar, with both groups named, the caution acknowledgement and no administrator warning |
| admin | `/Users/alex/Library/Caches/com.spotify.client`, another user's, `needsAdmin` | `moved`, into the owner's `~/.Trash` |
| admin | the first admin row, with the Trash confirmation cancelled | nothing moves |

R3. A move in admin mode keeps every step of the Trash move: an item that fails a step stays, with the same skip reason as an item the owner moves.

| Item the owner's account cannot move | Result |
| --- | --- |
| unchanged since the scan and not in use | `moved` |
| changed since the scan | `skipped(.changed)` |
| replaced by a symbolic link | `skipped(.symbolicLink)` |
| open in a process of the owner | `skipped(.inUse)` |
| open in a process that root runs | `skipped(.inUse)` |
| `/Library` itself | `skipped(.protected)` |
| `/Users/alex/Library/Caches/com.spotify.client`, another user's, unchanged and not in use | `moved` |
| `/Users/alex/Documents/old-report.pdf`, outside R6's allow-list | `skipped(.protected)` |
| any item, while the app runs as root | `skipped(.runningAsRoot)` |

R4. A scan started in admin mode also reads as administrator, under the same walk rules, the locations the owner's account cannot read, and their findings join the list as `needsAdmin`. It reads `Permission denied` locations and other users' homes under R6, never enters what the scan never enters, and does not open what macOS privacy protection guards.

| Location | Scan in standard mode | Scan in admin mode |
| --- | --- | --- |
| `/Library/Application Support/RootOnly`, root's, mode `700` | a note: Permission denied | its findings listed with `needsAdmin`; no note |
| `/private/var/db` | never entered, no note | never entered, no note |
| `~/Library/Cookies`, without Full Disk Access | a note: Operation not permitted | the same note, naming Full Disk Access |
| `/Users/alex` | a note: Another user's home folder | read under R6; no note |
| `~/mnt/backup`, a disk mounted there | a note: On another disk | the same note |

R5. The password goes to `sudo`'s standard input once, when admin mode starts, and nowhere else, and nothing remembers it. One helper runs from entering admin mode until leaving it or quitting.

| Password | Command started | Standard input | Environment |
| --- | --- | --- | --- |
| `secret` | `/usr/bin/sudo -k -S -p "" --` and the app's `Contents/MacOS/HDJanitorHelper`, with no further argument | `secret` and a newline, then the helper's requests | `LC_ALL=C` only |
| empty | none | none | none |
| `two\nlines` | none | none | none |
| `secret`, then a scan and a move in admin mode | no second command | no second password | unchanged |

R6. A scan in admin mode enters another user's home, but lists only its per-user cache and log locations: `Library/Caches`, `Library/Logs`, `.cache` and the tool caches of the cache table. Nothing else in that home is ever listed, so no personal file or backup is. The owner's own home keeps today's rules.

| In `/Users/alex`, another user's home | Size, unused for | Listed by a scan in admin mode |
| --- | --- | --- |
| `Library/Caches/com.spotify.client` | 300 MB, any | yes, `cache`, `needsAdmin` |
| `Library/Logs/DiagnosticReports` | 20 MB, any | yes, `cache`, `needsAdmin` |
| `Documents/old-report.pdf` | 150 MB, 400 days | never |
| `Pictures/Photos Library.photoslibrary` | 20 GB, 400 days | never |
| `Movies/trip.mov`, a copy of a file in the owner's home | 2 GB, 400 days | never, and not as a duplicate |
| `Music/Music` | 5 GB, 400 days | never |
| `Library/Application Support/MobileSync/Backup/0000-0001` | 30 GB, 400 days | never |
| `Downloads/installer.dmg` | 500 MB, 400 days | never |
| `Library/Application Support/com.example.gone`, data of an uninstalled app | 200 MB, 400 days | never |
| `.npm/_cacache` | 400 MB, any | yes, `cache`, `needsAdmin` |

R7. Nothing inside a system-support folder under `/Library`, whose removal may break macOS, is ever listed, as administrator or not. The folders are `Extensions`, `SystemExtensions`, `DriverExtensions`, `StagedExtensions`, `StagedDriverExtensions`, `KernelCollections`, `Filesystems`, `Security`, `DirectoryServices`, `OpenDirectory`, `Keychains`, `Preferences`, `Frameworks`, `Components`, `Audio`, `CoreMediaIO`, `Printers`, `Image Capture`, `Input Methods` and `Keyboard Layouts`.

| Item | Size, unused for | Listed |
| --- | --- | --- |
| `/Library/Extensions/Foo.kext` | 150 MB, 400 days | never |
| `/Library/Security/SecurityAgentPlugins/Foo.bundle` | 120 MB, 400 days | never |
| `/Library/Audio/Plug-Ins/HAL/Foo.driver` | 110 MB, 400 days | never |
| `/Library/Caches/com.example` | 50 MB, any | yes, `cache` |
| `/Library/PrivilegedHelperTools/com.example.helper` | 120 MB, 400 days | yes, as today |

R8. A finding is `needsAdmin` when the owner's account cannot move one of its items: it cannot write the item's folder, the folder has the sticky bit and the owner owns neither the item nor the folder, or the item is a folder the owner cannot write.

| Item | Item's owner, mode | Its folder | `needsAdmin` |
| --- | --- | --- | --- |
| `/Library/Application Support/RootOwned`, a folder | root, `755` | root's, `755` | yes |
| `/Applications/Root.app` | root, `755` | `/Applications`, writable by the owner | yes (today no) |
| `/Applications/Mine.app` | the owner, `755` | `/Applications`, writable by the owner | no |
| `/private/tmp/report.log`, a file | another account, `644` | `/private/tmp`, root's, sticky `1777` | yes |
| `/private/tmp/mine.log`, a file | the owner, `644` | `/private/tmp`, root's, sticky `1777` | no |
| `~/Library/Caches/root.log`, a file | root, `644` | the owner's, `755` | no |

## Decisions

- The owner asked on 2026-11-30 that no file stay out of reach for want of the password, and chose on 2026-12-15 an admin mode toggled from the toolbar, kept simple: in admin mode the app does the administrator work, moving still needs the Trash confirmation, and everything else is as in standard mode.
- Admin mode replaces a password per action. One `sudo` starts one helper when admin mode starts, and it runs until the owner leaves admin mode or the app quits; closing its standard input ends it (chosen 2026-12-15).
- Before any code, the run reverses three settled rules through the architect skill: the safety rule **Regular account**, the decision **A finding that needs administrator rights is listed and marked**, and the [Trash move](../../architecture/project.md#trash-move) batch rule "nothing asks for administrator rights" (`mvp/04`'s **No elevation**). It widens **The password is passed on, never kept** to the start of admin mode, narrows the never-entered table so that other users' homes are entered in admin mode, and adds admin mode to the App window decisions.
- The architect sync also updates **Paths are untrusted text** (paths reach the helper as fields of their own in a request, never through a shell), the **Scan scope** decision that keeps other users' homes out, the known gap that what the owner's account cannot see is not in use (the helper's snapshot sees every process), the Components table and the Package row (four targets) with the helper, and Interactions (tests replace the helper as well as `sudo`).
- The app itself never runs as root. Reading or moving as root goes through the helper that `sudo` starts, as `tmutil` is started today.
- `DiskScanner.validate` and `TrashMover.move` keep refusing to run as root. The helper is not a scan, so it needs no exception to them.
- Every safety rule holds for the helper: Trash only, the Trash move's verification steps before each move, no path through a link, nothing executed, and each path a field of its own. The never-entered locations of `ProtectedLocations` stay unentered, except other users' homes under R6.
- The helper is a separate executable inside the app bundle that reads one request per line from standard input and answers on standard output. Its four requests: walk a folder's metadata under the walk rules, read one property list under the size cap, take the open-file snapshot as root, and move one path into the owner's `~/.Trash` after checking its device and inode, never overwriting. It reads no file contents for duplicates. It is the executable target `HDJanitorHelper` in `Sources/HDJanitorHelper/`, which depends on `HDJanitorCore` and which `scripts/bundle.sh` copies to `Contents/MacOS/HDJanitorHelper`.
- The helper file is as writable by the owner's account as the app itself, so a program running as the owner could swap it before the next entry to admin mode. The run records this as a known gap; a hash check would add little, since such a program could fake the sheet as well.
- Admin mode has no timeout and is not remembered across launches. If the helper exits, admin mode ends. The button is disabled while a scan or a Trash move runs, so neither changes mode midway.
- In admin mode only the items of `needsAdmin` findings go through the helper; the rest move as the owner, as in standard mode, and keep Put Back.
- An item the owner's account cannot move goes into the owner's `~/.Trash`, never root's Trash, and never overwrites anything there.
- The helper renames the item into `~/.Trash` and records no Put Back location, so the owner restores it by dragging it out, which asks for the password. Put Back is not promised (chosen 2026-12-13).
- A password does not open what macOS privacy protection guards. Only Full Disk Access does, checked for the app that starts a command, which is why the password is asked in the app's own sheet and not macOS's dialog.
- No test runs the real `sudo` or a real helper as root. Tests pass stand-ins, as `SystemTmutilTests` does.
- In admin mode a `needsAdmin` finding gets a normal checkbox, and its lock stays beside it as a marker. Leaving admin mode clears the checks on `needsAdmin` findings.
- Another user's home is read in admin mode, but personal files and backups are never listed in it (chosen 2026-12-12: the app finds junk, it does not remove personal files or backups). An allow-list guarantees it: only the per-user cache and log locations are read and listed there.
- A scan in admin mode judges in use against the helper's open-file snapshot, which also sees root's and other users' processes. Caches in another user's home are listed at any age, as the cache rule lists every cache.
- The owner's own home keeps the unused-period rules: personal files are listed at `review` after the unused period and move only after confirmation.
- A finding in another user's home moves through the helper into the owner's `~/.Trash`. `TrashMover.isProtected` lets through only R6's allow-listed locations in other homes; anything else there stays `protected` (chosen 2026-12-13).
- `ProtectedLocations` gains a never-listed table of system-support folders under `/Library` (R7), settled here for `mvp/06` to reuse. `/Library/PrivilegedHelperTools` stays out of it.
- The admin confirmation for trashing is the existing Trash confirmation, with a warning section that names each item needing administrator rights; there is no second sheet (chosen 2026-12-16).
- Keep the native button's size and “Admin Mode” label stable. The warning icon and orange background show that it is active without adding “On” to the label.
- Use one scrolling area for the Trash confirmation and explain recovery separately for regular and administrator moves. Keep the risk totals, names, warnings, cancellation and caution acknowledgement.
- Time Machine changes keep their own password sheet and `sudo` call in admin mode (chosen 2026-12-16).
- A scan started in admin mode reads the locations the owner cannot read by itself; there is no Read as Administrator action (chosen 2026-12-16).
- `needsAdmin` follows what the system asks of a move (R8): a folder needs write permission on itself, and a sticky folder lets only the owner of the item or of the folder move it. This closes the known gap that `needsAdmin` reads only the parent folder, which the architect sync removes (chosen 2026-12-16; the sticky case follows from it).

## Scope

In: the Admin Mode toolbar button and its two sheets; reading and moving in admin mode through one helper started by `sudo`; the allow-list that keeps personal files and backups in another user's home off the list; the never-listed table of system-support folders; the architecture reference's new elevation rules.

Out: permanent deletion and emptying the Trash; a timeout for admin mode; Time Machine changes, which keep their own password sheet; disabling System Integrity Protection, or anything it guards; entering a never-entered location other than another user's home; hashing file contents as root; unloading or disabling launch items; the guide to granting Full Disk Access, unless the owner adds it to this run.

Reuse: `PasswordSheet`'s layout; the `sudo` call of `SystemTmutil` (`isUsablePassword`, `CommandResult.isWrongPassword`, `runProcess`); `TrashMover` with the `Trash` protocol and its `SkipReason`s; `TrashConfirmation`; `FileWalker`'s `walk` and `WalkRules`; `OpenFiles.snapshot`; `ScanModel`'s pending move and `canCheck`, whose `needsAdmin` guard holds only in standard mode; `needsAdmin`; `FindingNameCell`'s lock; `TimeMachineView`'s toolbar; `CacheLocation.standard()`; `ProtectedLocations`.
Remove: `None`
Writes: `Sources/HDJanitorCore/`, `Sources/HDJanitor/`, `Tests/HDJanitorCoreTests/`, `docs/architecture/project.md`, `Package.swift`, `scripts/bundle.sh`, `Sources/HDJanitorHelper/`
Depends on: `mvp/01`, `mvp/03`, `mvp/04`

## Acceptance

- `Tests/HDJanitorCoreTests/AdminModeTests.swift`
  - [x] R1: `adminModeStartsAfterOnePasswordAndEndsOnLeave`
  - [x] R1: `wrongEmptyOrCancelledPasswordKeepsStandardMode`
  - [x] R5: `passwordReachesOnlySudosStandardInputOnce`
- `Tests/HDJanitorCoreTests/ScanModelTests.swift`
  - [x] R2: `adminFindingIsCheckableOnlyInAdminMode`
  - [x] R2: `confirmedAdminFindingMovesInAdminMode`
  - [x] R2: `confirmationNamesWhatMovesByRisk`
  - [x] R2: `cautionItemsNeedASecondYes`
- `Tests/HDJanitorCoreTests/TrashMoverTests.swift`
  - [x] R2: `adminMoveGoesToTheOwnersTrashWithoutOverwriting`
  - [x] R3: `movingAsAdministratorKeepsEveryStep`
- `Tests/HDJanitorCoreTests/DiskScannerTests.swift`
  - [x] R4: `scanInAdminModeReadsUnreadableLocations`
  - [x] R6: `otherUsersHomeListsJunkButNoPersonalFile`
  - [x] R8: `folderTheOwnerCannotWriteNeedsAdmin`
- `Tests/HDJanitorCoreTests/ProtectedLocationsTests.swift`
  - [x] R7: `systemSupportFoldersAreNeverListed`
- [x] The architecture reference states the reversed and widened rules before any code that relies on them, is synced with the architect skill, and records the helper swap risk under Known gaps.
- [x] By hand, with the app from `scripts/bundle.sh`, check that the Admin Mode button opens the warning sheet and one password turns admin mode on. In both sections, the button keeps the “Admin Mode” label, width, height and native hover and press feedback when entering and leaving admin mode. While active it shows a warning icon on an orange background without hovering in light and dark appearances. Leave Admin Mode turns it off.
- [x] By hand, with the app from `scripts/bundle.sh`, open long review and caution selections with and without administrator items. There is at most one scrollbar, all names and warnings are reachable, the recovery instructions distinguish the two kinds of moves, and Move to Trash stays disabled until the caution checkbox is checked. Cancel without moving anything.
- [x] By hand, with the app from `scripts/bundle.sh`: in admin mode, after the Trash confirmation, an item the regular account cannot move is in the owner's Trash, visible in Finder, and dragging it out of the Trash restores it. A cancelled confirmation moves nothing.
- [x] By hand, with the app from `scripts/bundle.sh`: a location a standard scan noted as `Permission denied` is read by a scan in admin mode, and its findings are listed.
