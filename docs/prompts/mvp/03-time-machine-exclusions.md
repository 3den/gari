# Time Machine exclusions

**Status:** Partial

## Goal

Add a Time Machine view to the app. It shows what Time Machine excludes now, suggests a few top-level folders that bloat backups and are still backed up, with their sizes, and lets the owner add or remove the ones they pick.

## Dependencies

- `mvp/01`: the package, the cache location table (`CacheLocation.standard()`), the sizing code (`measure` in `FileWalker.swift`), and the app window.
- `mvp/02`: `readFile` in `FileReader.swift`.

## Read first

- [Time Machine exclusions](../../architecture/project.md#time-machine-exclusions), [Safety rules](../../architecture/project.md#safety-rules), and [Known gaps](../../architecture/project.md#known-gaps) in the architecture reference.
- [reference/exclude-time-machine-cache.sh](../../../reference/exclude-time-machine-cache.sh) in full. It is 83 lines.
- `man tmutil`, for `isexcluded`, `addexclusion`, and `removeexclusion`.

## Decisions

The owner's answers of 2026-11-30 replaced the first version of these decisions. That version listed every folder of the script's `EXCLUDE_DIRS` and searched the project folders for dependency folders.

### Excluded now

- The list is `SkipPaths` in `/Library/Preferences/com.apple.TimeMachine.plist`, read from that file, under the guards of `readFile` and with a size cap. Reading it needs Full Disk Access, as changing an exclusion does. Never read it through the preferences service, which answers without that access and so sidesteps the protection on the file.
- When macOS refuses the read, the view says that Full Disk Access is missing, with instructions, before any password prompt is reachable. A missing file is an empty list.
- Every entry is shown, whatever it holds, and a folder that no longer exists is marked. Hiding one would hide that it is not backed up.
- Entries deeper than two folders below the home folder or `/` collapse into one expandable row per top-level folder, when there is more than one.

### Suggestions

- Few top-level folders and no nested ones. A folder that is already excluded, or that lies inside an excluded folder, is never suggested.
- No personal files. A suggestion holds only what a tool or macOS downloads or rebuilds. Never suggested: the home folder, Desktop, Documents, Downloads, Movies, Music, Pictures, Public, project folders, `~/Library` as a whole, cloud storage, app data, `/System`, or a tool folder that also holds settings, keys, or projects.
- Two tables are the only sources, so nothing found by searching the disk becomes a suggestion:
  1. `backupFolders`, a new table in `JunkLocations.swift`, with the folders below.
  2. `CacheLocation.standard()`. A row whose every entry is a cache of its own, such as `~/Library/Caches`, is one candidate: the folder itself. Leave out the per-user cache folder under `/private/var/folders`: `tmutil isexcluded` already reports it as excluded (checked on 2026-11-29).
- Suggest a candidate that exists as a folder on the startup disk, is not a link or behind one, and that `tmutil` reports as included. One whose check failed is shown as Unknown and cannot be picked. Show each candidate once, and drop one that sits inside another.

What the new table lists in place of the script's `EXCLUDE_DIRS`:

| Script's folder | Why it is not suggested whole | Suggested instead |
| --- | --- | --- |
| `/opt/homebrew` | `etc` is configuration, `var` is service data | `/opt/homebrew/Cellar` |
| `~/Library/Developer` | Xcode archives and user settings | `~/Library/Developer/CoreSimulator/Caches`, and DerivedData from the cache table |
| `~/.ollama` | A private key | `~/.ollama/models` |
| `~/.vscode`, `~/.cursor` | Settings, and in `~/.cursor` agents, plans, and projects | `extensions` in each |
| `~/.local` | App data, state, and installed scripts | Nothing |
| `~/.cargo`, `~/.gradle`, `~/.yarn`, `~/Library/pnpm` | Credentials, settings, or global tools | Their rows in the cache table |
| `~/.nvm`, `~/.pyenv`, `~/.rustup`, `~/.bun` | Settings and global tools beside the downloads | `~/.nvm/versions`, `~/.pyenv/versions`, `~/.rustup/toolchains`, `~/.bun/install/cache` |
| `~/Library/Caches`, `~/Library/Logs`, `~/.cache`, `~/.npm`, `~/.pnpm-store` | Only caches and logs | Kept as they are |

### Status

- Read status with `/usr/bin/tmutil isexcluded` and parse `[Excluded]` and `[Included]`. Show Unknown when the check fails, and never treat a failed check as excluded. For a path it cannot read, `tmutil` prints `[UNKNOWN]` and still exits with 0.
- One call takes many paths and answers one line for each. Match the lines by exact path.
- Size each row with `measure` in `FileWalker.swift`, under the never-entered rules, so a location under System Integrity Protection has no size.

### Applying

- Use fixed-path exclusions (`tmutil addexclusion -p`), as the script does. A fixed-path exclusion belongs to the path, so it survives a cache directory being deleted and recreated.
- Fixed-path exclusions need administrator rights and Full Disk Access. Apply the whole selected batch behind one password sheet. Only `sudo` and `tmutil` run elevated; the app itself never runs as root.
- The app starts the command itself, as `/usr/bin/sudo -k -S -p "" -- /usr/bin/tmutil <verb> -p <path>…`, so that macOS checks the app's own Full Disk Access. This is the owner's answer of 2026-11-30 after the first hand check, and it replaces the earlier one, a macOS password dialog that names HD Janitor. That dialog (AppleScript's `do shell script … with administrator privileges`) runs the command under macOS's `authtrampoline` service. macOS then checks Full Disk Access for that service, which has none, and `tmutil` is refused whatever the app was granted.
- The app asks for the password in a sheet of its own. The password goes to `sudo` on standard input and nowhere else: never stored, logged, shown, or put in an argument or the environment. The sheet says so, and offers nothing that remembers it. `-k` makes every change ask again. An empty password, or one with a line break, starts no process.
- Only the two exclusion verbs with `-p` are accepted, checked before any process starts.
- Directory names are untrusted text and this command runs as root. Pass each path as a separate argument, without a shell, and reject a path that is relative or contains control characters. Never build the command by joining raw paths into a string.
- A wrong password is said in the sheet, which stays open, and changes nothing.
- After applying, read every status and the list again, and show what changed and what failed. If `tmutil` reports that Full Disk Access is missing, show that with instructions and do not retry. A folder that stays excluded after its exclusion was removed is explained.
- Removing (`tmutil removeexclusion -p`) is offered for every row that is excluded now, through the same path, so an exclusion made by mistake can be undone.
- Put the `tmutil` calls behind a command-runner protocol in the core library so tests can replace it.

### View

- A Time Machine section in the app window, beside the findings list, reached from a collapsible sidebar and with Command-1 and Command-2.
- One table with two groups, Suggested and Excluded Now, each sorted largest first. The columns are location (home shown as `~`), size, and status, with a checkbox per row. Nothing is checked at first.
- A summary of how much is already excluded and how much the current selection would add.
- Exclude Selected, Remove Exclusion, and Refresh controls, in the toolbar and in a Time Machine menu, with shortcuts of their own that work before the menu was ever opened. Refresh reads the list, the suggestions, the sizes, and the statuses again.
- Success and failure are shown inline. The password sheet names what will change and is the only confirmation. Cancelling it is silent.

## Out of scope

- Searching project folders for dependency folders, and choosing any folder by hand.
- Excluding new directories automatically or on a schedule.
- Deleting backups or local snapshots, and choosing backup destinations.
- Sticky (extended-attribute) exclusions.

## Acceptance

- `swift build` and `scripts/test.sh` pass.
- Tests use the replaceable command runner and fixture trees and cover: the exclude list read from a settings file, with a missing file, a refused read, and one that is not a property list; status parsing for excluded, included, and failed checks; suggestions without duplicates, nested folders, links, missing folders, and folders that are excluded or inside an excluded one; no row of the shipped tables is, holds, or lies in a personal folder, a project root, cloud storage, or app data; the exact arguments passed for add and remove; the exact `sudo` command line, with the password on standard input and in no argument or environment variable; a path containing spaces, quotes, and `$(...)` reaches `tmutil` unchanged as a single argument; a path with a control character, another verb, or an unusable password starts no process; a wrong password changes nothing. No test runs the real `sudo`.
- The statuses in the view agree with `reference/exclude-time-machine-cache.sh --check` for the paths both cover.
- By hand, with Full Disk Access granted to the app: excluding one test directory shows a single password sheet, `tmutil isexcluded` then confirms it, and removing the exclusion restores Included. A wrong password and a cancelled sheet change nothing.
- By hand: without Full Disk Access, the view explains it and offers no change.

## When done

- Sync the docs with the architecture-sync skill: describe the delivered behavior in the architecture Reference, trim the Roadmap entry, and update the known gap this prompt affects.
- Record the outcome in this header, the [feature index](README.md), and the [prompt index](../README.md), then run the prompt-workflow sync for the other unfinished prompts.
