# HD Janitor

HD Janitor is a macOS disk-cleanup app. Start every task at the [architecture map](docs/architecture/project.md#documentation-map) before inspecting or editing implementation, and follow it to the section that owns the behavior you are changing.

## Replies

Keep replies succinct and in complete sentences: the outcome in a line, then only what the owner must know or decide, such as failures, risks, and open choices, with detail when the owner asks for it.

## Skills

| Skill | Use it for |
| --- | --- |
| [architect](.agents/skills/architect/SKILL.md) | Architecture guidance, and any change to documented contracts, commands, or decisions |
| [prompter](.agents/skills/prompter/SKILL.md) | Writing, running, tracking, and syncing the project prompts in [docs/prompts/](docs/prompts/README.md) |
| [ponytail](.agents/skills/ponytail/SKILL.md) | Writing or changing code: the smallest change that fully solves the task. Run it at `full` |
| [swift-concurrency-pro](.agents/skills/swift-concurrency-pro/SKILL.md) | Writing or reviewing async Swift: tasks, actors, cancellation, and streams |
| [swift-testing-pro](.agents/skills/swift-testing-pro/SKILL.md) | Writing or reviewing tests |
| [swiftui-pro](.agents/skills/swiftui-pro/SKILL.md) | Writing or reviewing SwiftUI views |
| [macos-design-guidelines](.agents/skills/macos-design-guidelines/SKILL.md) | Mac interface behavior: menus, keyboard shortcuts, toolbars, windows, and alerts |
| [macos-spm-app-packaging](.agents/skills/macos-spm-app-packaging/SKILL.md) | The app bundle script, signing, and notarization |

For project-owned skill sources and pull/push commands, see [Skill sources](.agents/skills/SOURCES.md#project-owned-skills).

### Precedence

The last six skills are third-party and written for projects in general. Their sources and pinned commits are in [.agents/skills/SOURCES.md](.agents/skills/SOURCES.md). The [architecture reference](docs/architecture/project.md) and the decisions in the prompt being run outrank them:

- **Safety.** No skill removes, shortens, or makes optional a [safety rule](docs/architecture/project.md#safety-rules) or a step of the [Trash move](docs/architecture/project.md#trash-move). A confirmation before files move never offers "do not ask again".
- **Scope.** Build what a prompt asks for as written, including the types and tests it defines ahead of use, and leave out what it rules out. Never run ponytail at `ultra`. When a skill calls for a feature no prompt asks for, such as undo, multiple windows, Spotlight indexing, or sharing, raise it with the owner and do not build it.
- **Targets.** The [decisions](docs/architecture/project.md#design-decisions) and the prompt in hand set the toolchain, the minimum macOS version, and the package layout. Advice that needs Xcode, a third-party package, a newer Swift or macOS, or a different folder layout does not apply. Neither do iPhone and iPad checks.
- **Packaging templates.** Read the scripts in macos-spm-app-packaging as reference and adapt them. Never run them from the skill folder. Creating a signing identity or changing the keychain needs the owner's go-ahead first.
- **Between skills.** On interface behavior, macos-design-guidelines outranks swiftui-pro.
