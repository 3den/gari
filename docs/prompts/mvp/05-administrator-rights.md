# Administrator rights

**Status:** Pending

## Goal

Let the owner give a password so that HD Janitor can read, and move to the Trash, what the owner's own account cannot. Today such a location is a scan note, and such a finding is listed with a lock and never moved.

## Read first

- [Safety rules](../../architecture/project.md#safety-rules), [Design decisions](../../architecture/project.md#design-decisions), [Trash move](../../architecture/project.md#trash-move), [In use](../../architecture/project.md#in-use) and [Scan scope](../../architecture/project.md#scan-scope) in the architecture reference.
- [Time Machine exclusions](../../architecture/project.md#time-machine-exclusions), for how a command runs as administrator today and what macOS checks when it does.
- The administrator rights item in the [Roadmap](../../architecture/project.md#roadmap), and [Known gaps](../../architecture/project.md#known-gaps) for what `needsAdmin` misses and what the open-file snapshot cannot see.
- `PasswordSheet.swift`, `TimeMachineModel.swift`, `ScanModel.swift` and `NotesView.swift` in `Sources/HDJanitor/`, and `TmutilRunner.swift`, `TrashMover.swift`, `Trash.swift`, `OpenFiles.swift`, `FileWalker.swift` and `DiskScanner.swift` (`needsAdmin`, `validate`) in `Sources/HDJanitorCore/`.

## Behavior

R1. Before anything runs as administrator, the password sheet explains the risks in plain words, every time. Nothing runs as administrator until the owner gives the password there, one password covers the whole action, and nothing offers to skip the sheet next time.

| Elevated action | The password sheet names | Owner | Result |
| --- | --- | --- | --- |
| Read as Administrator, offered by the notes after a scan with 3 unreadable locations | the 3 locations; that HD Janitor reads them with administrator rights and changes nothing; that data macOS protects still needs Full Disk Access | gives the correct password | the 3 locations are read, after one password |
| Move to Trash of 2 checked findings, 1 of them `needsAdmin` | the item that needs administrator rights; that removing what another account owns can stop software working for every account on this Mac | gives the correct password | both move, after one password |
| either | as above | cancels | nothing runs as administrator |
| the same action again | the sheet again, with no "do not ask again" | gives the correct password | asked again; nothing was remembered |
| a scan | nothing; a scan never asks on its own | | the unreadable locations stay notes |
| Move to Trash with no `needsAdmin` finding checked | nothing; no password is asked | | the move runs as the owner |

R2. After the confirmation and one correct password, a checked finding that the owner's account cannot move goes into the owner's own Trash, where the owner can see and recover it. A wrong password, an empty field or a cancelled sheet moves nothing.

| Finding | Password | Result |
| --- | --- | --- |
| A folder in `/Library/Application Support` that root owns, `needsAdmin` | correct | `moved`, into `~/.Trash`, and the results say where |
| same, with an item of that name already in `~/.Trash` | correct | `moved` under another name; nothing in the Trash is overwritten |
| same | wrong | nothing moves; the wrong password is reported and the sheet stays open |
| same | empty field | no process starts |
| same | sheet cancelled | nothing moves and nothing is reported |

R3. A move as administrator keeps every step of the Trash move: an item that fails a step stays, with the same skip reason as an item the owner moves.

| Item that root owns | Result |
| --- | --- |
| unchanged since the scan and not in use | `moved` |
| changed since the scan | `skipped(.changed)` |
| replaced by a symbolic link | `skipped(.symbolicLink)` |
| open in a process of the owner | `skipped(.inUse)` |
| open in a process that root runs | `skipped(.inUse)` |
| `/Library` itself | `skipped(.protected)` |
| any item, while the app runs as root | `skipped(.runningAsRoot)` |

R4. When the owner chooses Read as Administrator in the scan notes and gives one correct password, the locations that scan noted as unreadable are read as administrator, under the same walk rules, and their findings join the list as `needsAdmin`. Reading as administrator never enters what the scan never enters, apart from other users' homes under R6, and does not open what macOS privacy protection guards.

| Location | After a regular scan | After reading as administrator |
| --- | --- | --- |
| `/Library/Application Support/RootOnly`, root's, mode `700` | a note: could not be read | its findings listed with `needsAdmin`; the note is gone |
| `/private/var/db` | never entered, no note | never entered, no note |
| `~/Library/Cookies`, without Full Disk Access | a note | still a note, naming Full Disk Access |
| a wrong password or a cancelled sheet | a note | the note stays; nothing was read |

R5. The password goes to `sudo`'s standard input and nowhere else, and nothing remembers it.

| Password | Command started | Standard input | Environment |
| --- | --- | --- | --- |
| `secret` | `/usr/bin/sudo -k -S -p "" --` and the helper, with no argument that holds `secret` | `secret` and a newline | `LC_ALL=C` only |
| empty | none | none | none |
| `two\nlines` | none | none | none |

R6. Reading as administrator enters another user's home, but lists only its per-user cache and log locations: `Library/Caches`, `Library/Logs`, `.cache` and the tool caches of the cache table. Nothing else in that home is ever listed, so no personal file or backup is. The owner's own home keeps today's rules.

| In `/Users/alex`, another user's home | Size, unused for | Listed after reading as administrator |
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

## Decisions

- The owner asked on 2026-11-30 that no file stay out of reach for want of the password, and chose on 2026-12-12 that the password serves both the scan and the move.
- Before any code, the run reverses three settled rules through the architect skill: the safety rule **Regular account**, the decision **A finding that needs administrator rights is listed and marked**, and `mvp/04`'s **No elevation** rule ("nothing asks for administrator rights" in the Trash move). It also widens the safety rule **The password is passed on, never kept** beyond Time Machine exclusions, and narrows the never-entered table so that other users' homes are entered as administrator.
- The app itself never runs as root. Reading or moving as root goes through a separate helper that `sudo` starts, as `tmutil` is started today.
- `DiskScanner.validate` and `TrashMover.move` keep refusing to run as root. The helper is not a scan, so it needs no exception to them.
- Every safety rule holds for the helper: Trash only, the Trash move's verification steps before each move, no path through a link, nothing executed, and each path an argument of its own. The never-entered locations of `ProtectedLocations` stay unentered, except other users' homes under R6.
- An item that root owns moves into the owner's `~/.Trash`, never root's Trash, and never overwrites anything there.
- A password does not open what macOS privacy protection guards. Only Full Disk Access does, checked for the app that starts a command, which is why the password is asked in the app's own sheet and not macOS's dialog.
- No test runs the real `sudo` or a real helper as root. Tests pass stand-ins, as `SystemTmutilTests` does.
- The scan never asks for the password. After a scan with unreadable locations, `NotesView` offers Read as Administrator, one password for all of them. A Move to Trash that holds a `needsAdmin` finding asks once for all its checked items, one that holds none asks nothing, and nothing is remembered (chosen 2026-12-12).
- The risk explanation is in the password sheet itself, worded as in R1, every time.
- The helper is a separate executable inside the app bundle with four verbs: walk a folder's metadata under the walk rules, read one property list under the size cap, take the open-file snapshot as root, and move one path into the owner's `~/.Trash` after checking its device and inode, never overwriting. It reads no file contents for duplicates.
- The helper file is as writable by the owner's account as the app itself, so a program running as the owner could swap it before the next password. The run records this as a known gap; a hash check would add little, since such a program could fake the sheet as well.
- A `needsAdmin` finding gets a normal checkbox, and its lock stays beside it as a marker that moving it asks for the password.
- Another user's home is read as administrator, but personal files and backups are never listed in it (chosen 2026-12-12: the app finds junk, it does not remove personal files or backups). An allow-list guarantees it: only the per-user cache and log locations are read and listed there.
- The owner's own home keeps the unused-period rules: personal files are listed at `review` after the unused period and move only after confirmation.
- `ProtectedLocations` gains a never-listed table of system-support folders under `/Library` (R7), settled here for `mvp/06` to reuse. `/Library/PrivilegedHelperTools` stays out of it.

## Scope

In: a password route that reads the locations a scan could not read, other users' homes included, and moves findings the owner's account cannot move, each behind the password sheet's explanation of the risks; the allow-list that keeps personal files and backups in another user's home off the list; the never-listed table of system-support folders; the architecture reference's new elevation rules.

Out: permanent deletion and emptying the Trash; disabling System Integrity Protection, or anything it guards; entering a never-entered location other than another user's home; hashing file contents as root; unloading or disabling launch items; the guide to granting Full Disk Access, unless the owner adds it to this run.

Reuse: `PasswordSheet`; the `sudo` call of `SystemTmutil` (`isUsablePassword`, `CommandResult.isWrongPassword`, `runProcess`); `TrashMover` with the `Trash` protocol and its `SkipReason`s; `FileWalker`'s `walk` and `WalkRules`; `OpenFiles.snapshot`; `ScanModel`'s pending move; `needsAdmin`; `NotesView`; `FindingNameCell`'s lock; `CacheLocation.standard()`; `ProtectedLocations`.
Remove: the `!row.finding.needsAdmin` guard in `ScanModel.canCheck`, which keeps a `needsAdmin` finding from being checked.
Writes: `Sources/HDJanitorCore/`, `Sources/HDJanitor/`, `Tests/HDJanitorCoreTests/`, `docs/architecture/project.md`, and `Package.swift`, `scripts/bundle.sh` and the helper's own folder if it is a program of its own
Depends on: `mvp/01`, `mvp/03`, `mvp/04`

## Acceptance

- `Tests/HDJanitorCoreTests/ScanModelTests.swift`
  - [ ] R1: `elevationAsksForConfirmationEveryTime`
  - [ ] R2: `checkedAdminFindingMovesAfterOnePassword`
  - [ ] R2: `wrongEmptyOrCancelledPasswordMovesNothing`
- `Tests/HDJanitorCoreTests/TrashMoverTests.swift`
  - [ ] R2: `adminMoveGoesToTheOwnersTrashWithoutOverwriting`
  - [ ] R3: `movingAsAdministratorKeepsEveryStep`
- `Tests/HDJanitorCoreTests/DiskScannerTests.swift`
  - [ ] R4: `unreadableLocationsAreReadAsAdministrator`
  - [ ] R6: `otherUsersHomeListsJunkButNoPersonalFile`
- `Tests/HDJanitorCoreTests/ProtectedLocationsTests.swift`
  - [ ] R7: `systemSupportFoldersAreNeverListed`
- `Tests/HDJanitorCoreTests/AdminHelperTests.swift`
  - [ ] R5: `adminMovePasswordReachesOnlySudosStandardInput`
- [ ] The architecture reference states the reversed and widened rules before any code that relies on them, is synced with the architect skill, and records the helper swap risk under Known gaps.
- [ ] By hand, with the app from `scripts/bundle.sh`: after the confirmation and one password, an item the regular account cannot move is in the owner's Trash, visible in Finder, and Put Back restores it. A wrong password or a cancelled sheet moves nothing.
- [ ] By hand, with the app from `scripts/bundle.sh`: a location the scan noted as unreadable is read after the confirmation and one password, and its findings are listed.
