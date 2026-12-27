# Evaluate donation options for Gari

**Status:** Pending

## Goal

Help Gari’s maintainer decide whether and how to accept voluntary support. Present a recommendation for Mac users and GitHub contributors, then pause for the maintainer’s decision.

## Read first

- [Architecture map](../architecture/project.md#documentation-map), [Glossary](../architecture/project.md#glossary), [Product](../architecture/project.md#product) and [App window](../architecture/project.md#app-window).
- [Download and license](../../README.md), [homepage](../../site/index.html) and [repository settings files](../../.github/).

## Behavior

Unchanged. Compare the working tree before and after the review to verify that the app, website and repository configuration stay untouched.

## Decisions

- Compare Ko-fi with Stripe, GitHub Sponsors and a direct hosted checkout such as Stripe Payment Links. Treat each as a candidate.
- Check current official sources when this prompt runs. State the date, country, currency and payment assumptions. Flag unknowns that could change the ranking.
- Separate platform and processing fees. Show how much reaches the maintainer from $5, $10 and $25 one-time payments under comparable conditions.
- Weigh guest checkout, Apple Pay, recurring support, payout eligibility, privacy, setup and ongoing work for each option.
- Compare a single service with a combination. Consider the homepage, README, GitHub Sponsor button and app’s Help menu or About window as possible placements.
- **Planned stop.** Present the options first. Ask whether to proceed, which service and placements to use, or whether to defer. Leave implementation for a separately approved follow-up.
- Skip the default build and test checks because this review changes no software.

## Scope

In: A concise comparison in chat, a ranked recommendation with trade-offs and a proposed setup checklist.

Out: Account creation, payment setup, transactions, publishing, product changes and adding funding links.

Reuse: Existing distribution channels and public project information.
Remove: None.
Writes: None beyond prompt tracking.
Depends on: None.

## Acceptance

- [ ] The comparison table links to current official terms and identifies any unverified fees or eligibility constraints.
- [ ] The net amounts can be recalculated from the stated rates and assumptions, or the missing inputs are named.
- [ ] The recommendation explains which option best serves each audience and whether a second service justifies the extra work.
- [ ] The maintainer receives a setup checklist and a choice to proceed or defer before any action.
- [ ] The working tree comparison shows no changes from the review beyond prompt tracking.
