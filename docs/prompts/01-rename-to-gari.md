# Rename the project to Gari

**Status:** Done

## Goal

Use Gari throughout the macOS project and give new readers a short README explaining the app, how to build it and how to send feedback.

## Read first

- [Map](../architecture/project.md#documentation-map), [glossary](../architecture/project.md#glossary), [commands](../architecture/project.md#commands), [components and source links](../architecture/project.md#components), [interactions](../architecture/project.md#interactions) and [product](../architecture/project.md#product).
- [App window](../architecture/project.md#app-window), [admin mode](../architecture/project.md#admin-mode), [safety rules](../architecture/project.md#safety-rules) and [Trash move](../architecture/project.md#trash-move).
- [Package](../../Package.swift), [bundle](../../scripts/bundle.sh), [launch targets](../../.vscode/launch.json) and [project skills](../../AGENTS.md#skills).

## Behavior

R1. The app identifies itself as Gari when it explains a safety refusal.

| Refusal | Message |
| --- | --- |
| Scan as root | Gari does not scan as root. Open it from your own account. |
| Move as root | Gari does not move files as root |
| Move a protected location | Protected: Gari never moves this location |

## Decisions

- Use Gari as in the design notes, with Swift targets Gari, GariCore, GariHelper and GariCoreTests.
- Give the app the identifier `work.cleah.Gari` and the helper `work.cleah.Gari.helper` before release.
- Use `GARI_*` for opt-in test variables and `reference/gari.py` for the reference CLI. Use `${workspaceFolder}` in VS Code so clone names can vary.
- Keep the existing icon packaging changes intact and preserve the owner's untracked artwork.
- Welcome bug reports and feature suggestions through issues and say that pull requests are not accepted.

## Scope

In: Rename the package, targets, folders, entry point, imports, helper lookup, app bundle, interface text, test fixtures, developer commands, reference CLI and current documentation. Create a short root README with a plain description, selection and Trash safeguards, macOS and Swift requirements, local build and launch commands and feedback policy.

Out: Behavior changes beyond naming, data or permission migration, licensing, publishing, remote or checkout changes, artwork edits, completed prompt history and shared skills.

Reuse: Existing manifest, bundle and test scripts, app and helper, tests and reference script.
Remove: Old product names, paths and command names from active project files in scope.
Writes: `README.md`, `Package.swift`, `Sources/`, `Tests/`, `scripts/bundle.sh`, `.vscode/launch.json`, `reference/hd-janitor.py` → `reference/gari.py`, `AGENTS.md`, `.agents/skills/SOURCES.md`, `docs/architecture/project.md`.
Depends on: None

## Acceptance

- `Tests/GariCoreTests/ScanModelTests.swift`
  - [x] R1: `safetyRefusalsNameGari`
- [x] Run the new test against the original targets first. Keep its assertions unchanged across the path and import rename.
- [x] `swift build`, `scripts/test.sh` and `scripts/bundle.sh` pass without opting into a real scan.
- [x] Check `build/Gari.app` for its display name, privacy messages, icon, executable Gari, sibling GariHelper and valid signatures bearing `work.cleah.Gari` and `work.cleah.Gari.helper` respectively. Verify the default helper path matches the bundle.
- [x] `python3 reference/gari.py --help` names gari. Check the VS Code targets, README commands and feedback policy against the new names and the request.
- [x] Check active paths and text for obsolete names and run `python3 .agents/skills/architect/scripts/check_architecture.py docs/architecture/project.md` with no output.
