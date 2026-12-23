# Task: Control agreement encumbrances on LETs

- **Status:** Blocked on owner approval of the contract scope
- **Updated:** 2026-12-23
- **Owner:** Claude Code session for the repository owner
- **Collaborators / boundaries:** `feat/control-agreement` (`9c9968e`, 0xPrepop) holds an unfinished build of the June design. This task does not change that branch. PR #234 changes the same LET library and IssuanceManager and keeps its owner.
- **Objective:** Let a holder, lender and company encumber units on a LET so the company cannot remove them and the lender can foreclose without the company.
- **Out of scope:** Lending pools, interest, liquidation auctions, scrip terms, junior liens on the same units, deployment.
- **Canonical plan / sources:** [specification](../../plans/control-agreement-encumbrance-spec.md); assumptions ENC-001 to ENC-007; webapp `packages/legal-documents/templates/metadao-legal-2/documents/issuer-control-agreement.json` and `equity-pledge-and-forfeiture-agreement.json`.
- **Repository / branch:** `MetaLex-Tech/cybercorps-contracts`; base `develop`; working branch `claude/inspiring-edison-y5kis2`
- **Verified base / code head:** `95eaa8afc6d5880ce8ffadee479725deecfdeb18`. This branch changes documents only.
- **Worktree locator:** cloud session, not retained
- **PR / artifact:** the documentation PR from this branch

## Acceptance and current state

- Specification revised for v5 and the current legal forms: done (revision 2).
- Legal review against UCC Articles 8 and 9, Delaware corporate law and selected federal rules: done (revision 3, §13). It found three defects in revision 2 (automatic expiry, registration treated as satisfying the debt, tacking date always copied) and changed the interface. Counsel review and owner review are pending.
- Contract implementation: not started. Needs approval of §3 of the specification.
- Deployed implementation versions: not checked.
- Webapp and indexer: not started.

## Decisions and evidence

No owner decision is recorded yet. Open decisions are in §8 of the specification. Related audit findings and the sources searched are in §9.

## Validation

| Check | Evidence and exact revision | Result / remaining limitation |
| --- | --- | --- |
| Feasibility prototype, module form | Uncommitted scratch code on `95eaa8a`; 20 new and 436 existing tests | Passed. Throwaway code, not in this branch. |
| Prototype, earlier form | Same base; secondary trade, secondary transfer, tracker, vault and legal owner suites | Passed |
| Code size | Both `95eaa8a` and PR #234 at `69c54d5` | Fits. Entry points placed directly on the manager do not fit with PR #234. |
| Prototype behavior on PR #234 | Compiled only | Not tested |
| Revision 3 interface changes | | Not prototyped, sized or tested |
| Full suite, fork tests | | Not run |
| Deployed implementations | | Not checked |

## Review and blockers

- Owner approval of the contract changes.
- Order relative to PR #234.
- Counsel: §13 of the specification, including its list of matters not reviewed; definition of "Control Agreement Encumbrance"; scope of Board approval for enforcement transfers; the DAO LLC template's missing Article 8 election.
- Independent review required before release.

## Next action and handoff

Owner reviews §3 and §8 of the specification. If approved, implement work order step 1 on this branch.
