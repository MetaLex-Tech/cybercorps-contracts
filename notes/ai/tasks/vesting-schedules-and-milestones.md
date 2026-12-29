# Task: Vesting schedules and milestones that match the signed agreement

- **Status:** Proposed; waiting for design review and owner approval
- **Updated:** 2026-12-24
- **Owner:** Claude Code session for the repository owner
- **Collaborators / boundaries:** Detoo and 0xPrepop are asked to review. The contracts are in `MetaLex-Tech/MetaVesT`. This task changes no contract and no MetaVesT branch.
- **Objective:** One award contract vests the exact installments and milestones in the signed agreement, for options, restricted stock and RSUs.
- **Out of scope:** Contract code, deployment, upgrades, tax, scrip terms, moving existing awards.
- **Canonical plan / sources:** [specification](../../plans/vesting-schedules-and-milestones-spec.md); [MetaVesT issue 20](https://github.com/MetaLex-Tech/MetaVesT/issues/20); assumptions VEST-001 to VEST-006
- **Repository / branch:** `MetaLex-Tech/cybercorps-contracts`; base `develop`; working branch `docs/vesting-schedules-spec`
- **Verified base / code head:** this repository `9ca721f`; MetaVesT `80a56af`. This branch changes documents only.
- **PR / artifact:** the documentation PR from this branch and its linked issue

## Acceptance and current state

- Specification: written.
- Design review: pending.
- Owner decisions 2 to 5, 8 and 9 in §10 of the specification: pending.
- Contract implementation, deployment and app work: not started.

## Decisions and evidence

The owner asked for a specification and an issue on 2026-12-24. No implementation decision is recorded. Related audit findings and the sources searched are in §11 of the specification.

## Validation

| Check | Evidence and exact revision | Result / remaining limitation |
| --- | --- | --- |
| Schedule list | Scratch code on MetaVesT `80a56af` | Passed for 37, 48, 60 and 240 entries. 30-day steps, not calendar dates. |
| Scheduled vesting award | Same | Passed. The option and restricted versions were compiled and sized only. |
| Milestone condition on current awards | Same | Passed |
| Terms bound through the agreement salt | Same, registry `e2afc8b` | Passed. The `develop` registry was read, not tested. |
| Controller changes | | Not prototyped |
| Full suite, fork tests, deployed versions | | Not run or checked |

## Review and blockers

- Design review by Detoo and 0xPrepop.
- Owner approval before any contract work.
- Deployed controller and registry versions on the four networks.
- Independent review before release.

## Next action and handoff

Reviewers answer the questions in the issue. The owner then decides §10. If approved, implement in MetaVesT in the order chosen in decision 9.
