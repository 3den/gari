# Skill sources

## Project-owned skills

[3den/skills](https://github.com/3den/skills) on `master` owns `architecture-sync/` and `prompt-workflow/`. HD Janitor imports each folder as a Git subtree at `.agents/skills/<skill>`, with its license and references intact.

Run these commands from the project root with a clean working tree, including no untracked files:

```sh
scripts/sync-skill.sh pull architecture-sync
scripts/sync-skill.sh push architecture-sync
scripts/sync-skill.sh pull prompt-workflow
scripts/sync-skill.sh push prompt-workflow
```

Pull imports upstream edits and records a merge commit when needed. Push also records split ancestry locally, so later pulls recognize changes already published from HD Janitor. To publish local edits, commit them in HD Janitor first, then push the selected skill with the helper. The helper splits only that skill's folder, merges it into a temporary checkout of the shared repo, and pushes `master` normally. Git credentials are required for the private repository; when installed, the GitHub CLI is also offered as a credential helper.

Subtree imports and merges retain history so the workflow works from fresh clones. The original standalone repositories were imported as fresh file snapshots; their source commits are recorded in the shared repository's README.

On failure, the helper prints the retained temporary directory. A pull conflict is left in HD Janitor: resolve and commit it, or use `git merge --abort`. A push conflict stays in the temporary shared checkout; reconcile the changes by pulling the selected skill into HD Janitor before retrying. A rejected push also retains the temporary checkout and commit for recovery. The helper never forces an update.

Check the helper with `python3 scripts/test-sync-skill.py`; the tests use disposable local repositories and do not contact GitHub.

## Third-party skills

Each skill below was copied from the commit shown. Only the listed parts were kept. Icons, plugin manifests, and duplicate nested copies were left out. Each folder also holds the repository's MIT `LICENSE`.

| Skill | Repository | Path in repository | Commit | Commit date | Parts kept |
| --- | --- | --- | --- | --- | --- |
| ponytail | [DietrichGebert/ponytail](https://github.com/DietrichGebert/ponytail) | `skills/ponytail` | `ebd8654c2c627f721eb8f9c0d1bd4090a29f9e10` | 2026-11-22 | `SKILL.md` |
| macos-spm-app-packaging | [Dimillian/Skills](https://github.com/Dimillian/Skills) | `macos-spm-app-packaging` | `05ba982bfeb0d77d3c97d4542b0ee15034d05f84` | 2026-03-29 | `SKILL.md`, `assets/`, `references/` |
| swift-concurrency-pro | [twostraws/Swift-Concurrency-Agent-Skill](https://github.com/twostraws/Swift-Concurrency-Agent-Skill) | `swift-concurrency-pro` | `bee3f69ba17142da148d3c5406f148ed62592b69` | 2026-05-17 | `SKILL.md`, `references/` |
| swift-testing-pro | [twostraws/Swift-Testing-Agent-Skill](https://github.com/twostraws/Swift-Testing-Agent-Skill) | `swift-testing-pro` | `2d6bba14a3c8bf3694f218b92fffe617c41ae43e` | 2026-05-17 | `SKILL.md`, `references/` |
| swiftui-pro | [twostraws/SwiftUI-Agent-Skill](https://github.com/twostraws/SwiftUI-Agent-Skill) | `swiftui-pro` | `f2920b63995263f57b3e198674e89a602efba6d2` | 2026-10-26 | `SKILL.md`, `references/` |
| macos-design-guidelines | [ehmo/platform-design-skills](https://github.com/ehmo/platform-design-skills) | `skills/macos` | `dc2be825d8b439caea78e9eaa8fb3ac23b0ff3e9` | 2026-03-18 | `SKILL.md`, `rules/` |

To update a skill, clone its repository outside the project, read the changes since the pinned commit, copy the same parts over the folder, and update its row.
