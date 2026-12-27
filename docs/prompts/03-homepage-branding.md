# Match Gari’s homepage to its logo

**Status:** Done

## Goal

Use the approved logo and art direction throughout Gari’s existing open-source project homepage, keeping the app screenshots and release information prominent.

## Read first

- [Architecture map](../architecture/project.md#documentation-map), [Glossary](../architecture/project.md#glossary), [Product](../architecture/project.md#product), [Commands](../architecture/project.md#commands).
- [Homepage](02-gari-homepage.md), [branding terms](../../BRANDING.md), [design notes](../design/gari/prompts.md), [app icon](../../Resources/AppIcon.png).
- [Page](../../site/index.html), [styles](../../site/style.css), [homepage checks](../../scripts/test_homepage.py).

## Behavior

R1. Visitors recognize the approved Gari logo and art direction at both hosting paths.

| Visit | Expected result |
| --- | --- |
| /gari/ | The header and favicon use Gari’s official capybara. Cream, orange, rounded lettering and dark brown outlines carry through the page. |
| / | The same logo and styling load at the domain root. |

R2. Visitors still have access to the app details, examples and download.

| Visit | Expected result |
| --- | --- |
| Overview | Both sample screenshots and accessible descriptions remain available. |
| Release | The direct DMG, warning, source, build and license links remain available. |

## Decisions

- Use the official capybara artwork from `Resources/AppIcon.png` for the visible logo and favicon, served locally.
- Match its warm cream, vivid orange and dark brown ink with rounded display lettering and strong, curved outlines on controls and illustrations.
- Replace prompt 02’s neutral styling while keeping its open-source focus, screenshots, content, accessibility and local-only scope.

## Scope

In: Homepage logo, favicon and visual styling.

Out: App assets, screenshot changes, publishing, Pages workflow and DNS.

Reuse: Official app icon, existing homepage, screenshots, release links and checks.
Remove: Superseded blue artwork in `site/mark.svg` and `site/waves.svg`.
Writes: `site/`, `scripts/test_homepage.py`
Depends on: 02

## Acceptance

- `scripts/test_homepage.py`
  - [x] R1: `test_homepage_branding`
  - [x] R1: `test_site_paths`
  - [x] R2: `test_cleanup_overview`
  - [x] R2: `test_release_and_repository`
- [x] Compare mobile and desktop views to the official app icon. Check that both screenshots retain accessible descriptions, the release details remain legible, keyboard focus and contrast are clear, and nothing overflows horizontally.
