# MVP

**Status:** Partial

The first usable HD Janitor app: identify junk, exclude bloat from Time Machine backups, and delete what the owner selects. `mvp/01` is built and verified except for a hand check of its window. The other three have not started.

Run the tasks in number order. `01` settles the package structure and the `Finding` contract that the others build on. `02`, `03`, and `04` each depend only on `01`.

| ID | Task | Description | Depends on | Status | Last run | Outcome or remaining work |
| --- | --- | --- | --- | --- | --- | --- |
| `mvp/01` | [Scan foundation and findings list](01-scan-foundation.md) | SwiftPM package, `Finding` contract, scan scopes, scanner, cache and unused-item detectors, findings table sorted largest first | None | Partial | 2026-11-29 | Delivered: the package, the contract, the four scopes, both detectors, the window, `scripts/test.sh`, `scripts/bundle.sh`, and 64 passing tests. Real scans of the development Mac ran in 10 s (Quick, 90 s on a cold disk cache), 60 s (Home), and 46 s (Entire disk). The walk of the 291 GB home folder took 22 s against 75 s for `du`, and three finding sizes matched `du -sk` exactly. Remaining: the owner checks the window by hand (see Notes) |
| `mvp/02` | [Leftover, duplicate, and malware detectors](02-junk-detectors.md) | The three remaining detectors for "identify junk", in the home folder and system-wide | `mvp/01` | Pending | Never | All work remains. Synced with `mvp/01` on 2026-11-29 |
| `mvp/03` | [Time Machine exclusions](03-time-machine-exclusions.md) | Candidate folders with size and status, and applying fixed-path exclusions behind one admin prompt | `mvp/01` | Pending | Never | All work remains. Synced with `mvp/01` on 2026-11-29 |
| `mvp/04` | [Delete junk](04-delete-junk.md) | Selection of findings the owner can move, risk-tier confirmation, verified move to the Trash, per-item results | `mvp/01` | Pending | Never | All work remains. Synced with `mvp/01` on 2026-11-29 |

## Notes

- The app's bundle identifier is `work.cleah.HDJanitor`.
- Tests run through `scripts/test.sh`. Plain `swift test` cannot find Swift Testing on the Command Line Tools, and flags in `Package.swift` make it exit 0 without running a test.
- On 2026-11-29 the owner widened `mvp/01` before its first run: the scan covers a chosen scope (quick, home, entire startup disk, or chosen folders), the unused period is editable, unused files are grouped per folder, and findings that need administrator rights are marked and never moved. The owner accepted the matching edits to `mvp/02`, `mvp/03`, and `mvp/04` the same day.
- `mvp/01` stays `Partial` until its window is checked by hand. The run could launch the app and confirm its window opened, but it had no permission to see or drive the window. Check: the four scopes and the days field; Scan, then Cancel during an Entire Disk scan; the table's columns and sorting; the category filter's counts and total; the lock on a row that needs an administrator; Reveal in Finder from a double-click and from the context menu; the notes area; and that the scope and days are remembered after a relaunch.
- The scanner type is `DiskScanner`, not `Scanner`, because Foundation already has a `Scanner`.
