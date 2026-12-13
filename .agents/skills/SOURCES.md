# Skill sources

## Project-owned skills

[3den/skills](https://github.com/3den/skills) on `master` owns `architect/` and `prompter/`. HD Janitor checks out that repository as a Git submodule at `.agents/shared-skills`. `.agents/skills/architect` and `.agents/skills/prompter` are symlinks into it. The repository is private, so cloning it needs Git credentials.

A fresh clone needs the submodule too: clone with `git clone --recurse-submodules`, or run `git submodule update --init` afterwards.

To pull upstream changes, update the submodule, then commit the new pointer in HD Janitor:

```sh
git submodule update --remote .agents/shared-skills
git add .agents/shared-skills
```

To publish an edit, commit and push it inside the submodule on `master`, then commit the new pointer in HD Janitor:

```sh
cd .agents/shared-skills
git switch master
# edit, commit, then:
git push
```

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
