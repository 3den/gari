# MVP

**Status:** Partial

The first usable HD Janitor app: identify junk, exclude bloat from Time Machine backups, and delete what the owner selects. `mvp/01` is done. The other three have not started.

Run the tasks in number order. `01` settles the package structure and the `Finding` contract that the others build on. `02`, `03`, and `04` each depend only on `01`.

| ID | Task | Description | Depends on | Status | Last run | Outcome or remaining work |
| --- | --- | --- | --- | --- | --- | --- |
| `mvp/01` | [Scan foundation and findings list](01-scan-foundation.md) | SwiftPM package, `Finding` contract, scan scopes, scanner, cache and unused-item detectors, findings table sorted largest first | None | Done | 2026-11-30 | Delivered: the package, the contract, the four scopes, both detectors, the window, `scripts/test.sh`, `scripts/bundle.sh`, and 91 passing tests. The owner checked the window by hand. Real scans of the development Mac ran in 5 s (Quick), 14 s (Home), and 18 s (Entire disk) on a warm disk cache. The walk of the 256 GB home folder took 18 s against 53 s for a serial walk and 48 s for `du`, and five finding sizes matched `du -sk` exactly (see Notes for the first run) |
| `mvp/02` | [Leftover, duplicate, and malware detectors](02-junk-detectors.md) | The three remaining detectors for "identify junk", in the home folder and system-wide | `mvp/01` | Pending | Never | All work remains. Synced with `mvp/01` on 2026-11-30 |
| `mvp/03` | [Time Machine exclusions](03-time-machine-exclusions.md) | Candidate folders with size and status, and applying fixed-path exclusions behind one admin prompt | `mvp/01` | Pending | Never | All work remains. Synced with `mvp/01` on 2026-11-30 |
| `mvp/04` | [Delete junk](04-delete-junk.md) | Selection of findings the owner can move, risk-tier confirmation, verified move to the Trash, per-item results | `mvp/01` | Pending | Never | All work remains. Synced with `mvp/01` on 2026-11-30 |

## Notes

- The app's bundle identifier is `work.cleah.HDJanitor`.
- Tests run through `scripts/test.sh`. Plain `swift test` cannot find Swift Testing on the Command Line Tools, and flags in `Package.swift` make it exit 0 without running a test.
- On 2026-11-29 the owner widened `mvp/01` before its first run: the scan covers a chosen scope (quick, home, entire startup disk, or chosen folders), the unused period is editable, unused files are grouped per folder, and findings that need administrator rights are marked and never moved. The owner accepted the matching edits to `mvp/02`, `mvp/03`, and `mvp/04` the same day.
- First run of `mvp/01`, on 2026-11-29: 64 tests, real scans in 10 s (Quick, 90 s on a cold disk cache), 60 s (Home), and 46 s (Entire disk), and a walk of 291 GB in 22 s against 75 s for `du`. It stopped at `Partial`, waiting for a hand check of the window.
- Second run of `mvp/01`, on 2026-11-30: an audit against the prompt found gaps that the tests had not shown, and the run closed them. A picked cache was listed twice, another user's home was entered, a location behind a link or on another disk would have been scanned, packages missing from a fixed list were opened up, a folder's fingerprint depended on scan order, apps were judged by dates Spotlight makes up, and the context menu revealed the selected row and not the one under the pointer. A diff of every finding before and after, in the Quick, Home, and Entire disk scopes, lost none.
- On 2026-11-30 the owner answered: the window is checked and fine; `needsAdmin` keeps to the parent folder; the access-time limit is recorded as a known gap, with no change to the rule or its wording; and a chosen folder inside `~/Library` is walked.
- The window changed after that check: Reveal in Finder, the texts over an empty table, the scope texts, and the counts. Those parts were operated in the real scene from a scratch copy, with stub detectors and a recorder in place of Finder, and looked at as rendered images. That cannot show the open panel confirming a folder, or Finder opening on the revealed item.
- At the default window size the Reason column runs past the right edge. Its text shows in full by scrolling, by widening the window, or on hover.
- The scanner type is `DiskScanner`, not `Scanner`, because Foundation already has a `Scanner`.
