# Task: PR #220 code review

- **Status:** Review complete; local-only review record, uncommitted.
- **Updated:** 2026-11-29 (America/New_York).
- **Owner:** Codex review session. Implementation ownership stays with the owner in `holder-limit-tracker.md`.
- **Objective:** Independently review Claude's PR #220 and verify full unit/audit coverage, integration success/refusal and upgrade/deployment compatibility without changing production code or posting externally.
- **Canonical sources:** [implementation record](holder-limit-tracker.md), `notes/plans/protocol-improvement-plan.md`, `specs/analysis/conditions.md`, attestation binding draft, current source/tests.
- **PR:** https://github.com/MetaLex-Tech/cybercorps-contracts/pull/220
- **Verified base:** `c110827c9e8c7625fa04e94774d7c76c0a62d2a3` (`develop`).
- **Verified head:** `3aaf159a072fe977a8c8c27a4f9fd4599010adbb` (fetched PR head; reviewed detached).
- **Boundaries:** No production source fixes, merge, live deployment, real-account transactions or GitHub posts. Public toy keys only in the localhost transaction rehearsal; Base RPC used read-only for a disposable fork. Verification fixtures and evidence are local-only and uncommitted.
- **Review designation:** On 2026-11-29 the owner explicitly requested the remaining checks and designated this Codex review as the independent external-model review of Claude's implementation. The earlier statement that this session did not satisfy that gate is superseded by that instruction and the completed manual review. Implementation ownership is unchanged; the initial internal subagent is supplementary evidence, not the basis of the gate.

## Findings and acceptance

No confirmed actionable bug found. Reviewed tracker accounting/backfill, accreditation booking, plan-label binding, authorization, appended storage, LET notifications and secondary condition enforcement.

Independent model review complete at the exact head above, designated by the owner. The implementation record now states the recorded issuer/scope and expiration behavior directly. Fiscal-year-end legal validation and the operational refresh assignment remain separate follow-up; release authorization is unchanged.

The implementation record's external item 4 (low-gas detach leaving stale ready counts) remains an unreproduced review question, not a new finding or a changed disposition. The current trusted tracker's `onDetach` is small enough for the 50,000 gas budget; when EIP-150 limits forwarding below that budget, retained gas is below 794, insufficient for even the caller's subsequent LOG2 event (1,125 gas). This does not establish safety for arbitrary future tracker implementations. The implemented accreditation behavior is documented in the implementation record; the fiscal-year-end and operational follow-up stays with its existing owner.

## Audit evidence

Read both reports under `audits/` (local text extraction), root Pashov AI report, `proportional-scrip-vault-notes.md`, audit scope and condition notes, audit-fix git history, and sibling webapp audit/verification/plan records. No older report covers this new tracker or section 12(g) class limits directly.

- Hexens MTLX1-18 (Low, Fixed; `43ad8889`): late badge tally repair. Existing tally bodies remain unchanged.
- Hexens MTLX1-34 (Low, Fixed): cancelled certificates voided; new notification follows existing void accounting.
- Hexens MTLX1-36 (Low, Fixed; `ef0b3228`): ghost-holder cleanup follows the existing void path.
- Hexens MTLX1-25 (Low, Fixed; `ddc938ce`): voided certificates remain barred from secondary trading.
- Hexens MTLX1-16 (Informational, Fixed; `51009da3`): certificate-existence protection remains intact.

Five existing tally function bodies (`_countLot`, `_uncountLot`, `_resyncHolder`, `_sample`, `_trackNonUs`) were compared byte-for-byte with the PR base and are unchanged. Sibling webapp upgrade-window owner decisions remain in force; not raised as new issues.

The sampled live Base printer below runs a legacy implementation lacking v5 tally getters. Its successful fork upgrade is compatibility evidence; it is not evidence that all Hexens v5 fixes or this feature are already deployed there. No live deployed tracker was identified as a release target by this PR.

## Validation

- `git diff --check develop...HEAD`: passed (review subagent).
- `forge test --match-path 'test/HolderLimitTracker.t.sol' -q`: passed, exit 0 at the exact head above. Signature-cache flush warned about sandbox access; test command succeeded.
- `forge test --match-path 'test/conditions/secondary/HolderCapCondition*.t.sol' -q`: passed, exit 0 at the same head (same non-fatal signature-cache warning).
- Full local suite: `forge test --nmc '(ForkTest|AdhocTest)' --json`: **91 suites, 1,650 Success, zero failed/skipped**, at PR head. Includes 7 `AuditEconomicsScripVoidTest` and 5 `AuditScripRedemptionVsLotClaimTest` cases. Evidence: `tmp/pr220-checks/unit.json`, `unit-summary.json`. The original suite ran before adding verification fixtures. Existing test cleanup deleted four previously clean tracked Safe image JSONs; restored exactly with `git restore`.
- CI fork/build checks: inspected [run 45722424844](https://github.com/MetaLex-Tech/cybercorps-contracts/actions/runs/45722424844), whose `headSha` is the exact PR head. **227 fork tests passed, zero failed, one skipped** (`SAFORolloutForkTest.setUp`, requires separate `SAFO_PLAN`; unrelated to tracker). CI unit count also 1,650. Logs: `tmp/pr220-checks/ci.log`. Full existing fork suite was verified from CI, not rerun locally across all chains.
- Local runtime/init byte sizes: LET 24,417/24,624; LET storage library 23,671/23,703; tracker 9,199/9,430; condition 9,316/9,547. All below EIP-170/EIP-3860 limits, matching CI. LET has **159 bytes runtime headroom**. Evidence: `tmp/pr220-checks/sizes.json`. Local Forge 1.2.0; CI pinned 1.8.5; solc 0.8.28, via-IR, optimizer 15.

## Integration sign -> simulate -> submit

`python tmp/pr220-checks/rehearse.py` passed on ephemeral loopback Anvil chain 31337, using public toy keys 1/2/3. No external endpoint or key is accepted by the runner. Each outer transaction was signed first, simulated with its exact sender/to/data/value/gas/gasPrice, then submitted as those signed raw bytes and checked for the expected mined receipt status. A real EIP-712 agreement signature was verified by the registry at acceptance. **21 transaction cases passed**, including:

- Unauthorized printer tracker write, condition upgrade and tracker reinitialization refused.
- Offer posting reserves units; over-cap acceptance refuses atomically without charging the buyer.
- Detached and not-yet-backfilled tracker states refuse acceptance; backfill restores readiness.
- Valid acceptance funds escrow; a cap change then refuses finalization without paying seller or transferring title.
- A closed legal-transfer gate refuses settlement; authorized opening permits finalization.
- Finalization pays seller, drains escrow, clears reservations, reissues buyer title, removes seller as live holder, and leaves tracker counts `[1,1,1,1]`; replayed finalization refuses.

Evidence: `script/res/pr220-verification/summary.json`, `receipts.json`, `deploy.log`, `prepare.log`, fixture/payload JSON. Reproduction fixture: `tmp/pr220-checks/fixtures/PR220Rehearsal.s.sol`; generator: `tmp/pr220-checks/prepare_verification.py`. Initial fixture/tooling failures were corrected (legacy shared-interface compile shim, overloaded calldata encoding, installed Cast syntax). The first settlement simulation correctly refused the default closed legal-transfer guard; its expected refusal and authorized opening are included in the successful final run.

## Deployment and upgrade verification

- Local rehearsal starts with PR-base source-derived LET/library and HolderCapCondition, seeds a real certificate and policy, then upgrades through factory reference + company IM beacon and condition UUPS paths. Existing legal owner, tally and cap survive; tracker proxy initializes, attaches and backfills. The old LET fixture has a reverting `setHolderTracker` compile shim solely to satisfy today's shared interface; it adds no storage. This is source-derived compatibility evidence, not byte-for-byte deployed-runtime parity. The singleton's real local UUPS proxy and its initialization refusal were exercised; Safe quorum/guards were not part of this fixture.
- Added and ran `PR220LiveUpgradeForkTest` at **Base block 64,089,283**. Printer `0xf77f10816D376E2D1f4a3FAF548E0E9142aB11D9`; actual prior implementation `0x0912F7DB3F1121C87E53a397731C863D7Fe6055A`, runtime hash `0xab0573463c9ce6fe8d93b105e8fcb992c7476690ddf813be58a7ebbe2e6f1ef0`.
- **One fork test passed, zero failed/skipped:** unauthorized beacon upgrade refused; upgraded actual beacon inside fork; preserved all six lots, token enumeration, NFT/legal owners, void states, certificate details, name/symbol/URI and manager; attached tracker, backfilled its one registered live holder in batches and detached successfully. Live fixture lacks v5 tally getters, so no pre-existing v5 tally is claimed. The local source-derived rehearsal separately verifies the base v5 tally survives upgrade. Evidence: `tmp/pr220-checks/live-upgrade-fork.log`; source: `tmp/pr220-checks/fixtures/PR220LiveUpgradeFork.t.sol`; command uses `FOUNDRY_TEST=tmp/pr220-checks/fixtures`, `PR220_FORK_BLOCK=64089283`, `forge test --match-contract PR220LiveUpgradeForkTest -vv` and the configured Base RPC.
- The fork impersonates the existing beacon owner only within its local EVM; public company/factory authorization is separately exercised in localhost. It does not execute a live Safe transaction.
- Release packaging remains outside this PR: no feature deployment script/Safe batch, approved target addresses, or live deploy/upgrade exists as part of this verification. This is an explicit release prerequisite, not a failed unit/integration test. Testnet/live release execution needs its own scoped release authorization and evidence.

## Handoff

Independent review and the local integration/deployment compatibility checks above are complete for the verified head. Final GitHub refresh confirmed head/base unchanged and PR open. Implementation owner retains fiscal-year-end legal validation, operational refresh assignment and release preparation. The 2026-11-30 Markdown correction removes duplicate issuer/scope and expiration-policy questions and describes the existing code without changing it. No merge or live deployment approval implied. Review record, test fixtures and generated evidence are local-only until explicitly shared; no GitHub review submitted. Production source is unchanged.

Verification fixtures were moved out of the normal `test/` directory into ignored `tmp/pr220-checks/fixtures/` so restoring `develop` does not leave tests importing PR-only contracts. Run them on the recorded PR head. The localhost runner and fork fixture were verified again from their standalone location. No new test was added to the PR itself.
