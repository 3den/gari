# Gari homepage for GitHub Pages

**Status:** Done

## Goal

Introduce Gari as an open-source Mac utility. Show how it works, let visitors inspect its source and get the app, and serve the same page at the GitHub Pages project path and at a future custom domain.

## Read first

- [Architecture map](../architecture/project.md#documentation-map), [Glossary](../architecture/project.md#glossary), [Product](../architecture/project.md#product), [Safety rules](../architecture/project.md#safety-rules), [Commands](../architecture/project.md#commands).
- [Public description and release](../../README.md), [MIT license](../../LICENSE), [branding terms](../../BRANDING.md), [App window](../architecture/project.md#app-window), [Findings table](../../Sources/Gari/FindingsTable.swift), [Scan scope](../architecture/project.md#scan-scope), [Time Machine exclusions](../architecture/project.md#time-machine-exclusions).
- [GitHub Pages workflows](https://docs.github.com/en/pages/getting-started-with-github-pages/using-custom-workflows-with-github-pages).

## Behavior

R1. Visitors can see what Gari does and how it handles their files.

| Visit | Expected result |
| --- | --- |
| First screen | The page identifies Gari as an open-source Mac cleanup utility with prominent access to its source and the app. |
| Review duplicate files | A captioned Findings screenshot or labeled example with accessible text shows staged duplicates, largest first. Nothing starts selected. The page explains that moving to Trash requires confirmation. |
| Read about Time Machine | An example explains excluding Xcode’s DerivedData from backups while leaving it on disk. |

R2. Visitors can get the Mac app and see the current release limitations before installing.

| Visitor action | Expected result |
| --- | --- |
| Read the download area | Gari 0.1.0, macOS 14+, Intel and Apple silicon, and a visible warning that macOS may block the unnotarized build. |
| Choose Download for Mac | The [official DMG](https://github.com/3den/gari/releases/download/v0.1.0/Gari-0.1.0-macOS.dmg) opens directly. |
| Choose View source | The public 3den/gari repository opens. |
| Choose Build from source | The build instructions in the GitHub README open. |
| Inspect the license | The MIT license for code and separate branding terms are linked. |

R3. The same static homepage works under either publishing path.

| Base path | Expected result |
| --- | --- |
| /gari/ | Local styles, assets and section links resolve inside /gari/. |
| / | The same resources and links resolve at the site root. |

## Decisions

- Use relative local URLs and leave custom domain setup for later.
- Use a restrained, product-focused open-source project design with clean typography, a neutral palette, and no cartoon treatment or mascot-led imagery.
- Link directly to the official v0.1.0 DMG and keep the link and warning in sync with the README.
- Prepare a local site and GitHub Actions workflow only. Do not enable Pages, push or publish.
- Prefer real Gari window captures with staged findings. Where capture is impractical, use labeled examples with mock data matching the interface.
- Capture only the app window using synthetic data, such as pairs of matching sample files in Folders scope. Never show private paths or move files to Trash.

## Scope

In: One responsive, accessible English page, local product visuals using staged data, release and project links, a Pages workflow and checks.

Out: Remote changes, DNS, CNAME, app changes, repackaging, personal scans, cleanup actions and analytics.

Reuse: Public README, Findings table labels and existing GitHub release.
Remove: None.
Writes: `site/`, `.github/workflows/pages.yml`, `scripts/test_homepage.py`
Depends on: None

## Acceptance

- `scripts/test_homepage.py`
  - [x] R1: `test_cleanup_overview`
  - [x] R2: `test_release_and_repository`
  - [x] R3: `test_site_paths`
- [x] Check narrow phone and desktop layouts in a browser for readable text, unclipped content, contrast, visible keyboard focus and no horizontal scrolling.
- [x] Inspect visuals for fidelity, readable captions, accessible alternatives and absence of personal data.
- [x] Verify locally that the workflow targets only `site/` for pushes to main and supports a manual run. Do not deploy.
