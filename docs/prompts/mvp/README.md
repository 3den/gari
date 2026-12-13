# MVP

**Status:** Partial

Build the first usable HD Janitor app: identify junk, exclude bloat from Time Machine backups, and delete what the owner selects.

| ID | Prompt | Depends on | Status |
| --- | --- | --- | --- |
| 01 | [Scan foundation and findings list](01-scan-foundation.md) | None | Done |
| 02 | [Leftover, duplicate, and malware detectors](02-junk-detectors.md) | 01 | Done |
| 03 | [Time Machine exclusions](03-time-machine-exclusions.md) | 01, 02 | Done |
| 04 | [Delete junk](04-delete-junk.md) | 01, 02 | Done |
| 05 | [Administrator rights](05-administrator-rights.md) | 01, 03, 04 | Pending |
| 06 | [Orphan daemons](06-orphan-daemons.md) | 02, 04, 05 | Pending |
