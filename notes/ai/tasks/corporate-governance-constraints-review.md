# Corporate governance constraints · design review

**Implementation started · December 19, 2026.** Work began on `develop` at
`a0e5f8985c7db39ca855b776830be55d1cdb976d`, which includes the feedback revision below.
The [canonical plan](../../plans/corporate-governance-constraints-plan.md) §§3–7 governs
implementation. Keep the optional veto and meeting certification deferred per §11.

- First acceptance gate (I1–I5, I10, CAP-001). Backfill two printers sharing a series in
  interrupted batches with live changes. Mint to the smaller limit, refuse one more raw unit,
  preserve 70 raw plus 30 pooled as 100, check receiver callbacks and reverse void/reinstatement.
- Governance gate (I6, I8–I9, I11, GOV-001/003/004/005/006/008, OPS-002, AUTH-001).
  Require exact company and incoming-body acceptance. Use closed snapshots, exercise separate
  and pooled majorities, withdrawals, replay refusal and one-time execution under the old rule.
  Test direct role and non-reference upgrade refusals. I7 and OPS-001 remain required for splits.
- Related findings and responses are listed in [§8](../../plans/corporate-governance-constraints-plan.md#8-related-audit-findings)
  and below. Rechecked audit sources and sibling records against the unchanged source baseline.
  Hexens MTLX1-1 and MTLX1-32 are Medium, MTLX1-12 Low, all Fixed. The pinned historical
  reference comparison below remains the extent of onchain evidence. No live adoption inferred.

### PR #234 colleague review fixes · December 28, 2026

Addressed `lex-node`'s deployment hold and all five `Detoo` findings (from `15709069`) on
`corp-gov-constraints` atop `157090693d8c4e1a05d56100fb64f84f5325c64c`.

- **Critical (`lex-node` activation mismatch — solc 0.8.28 via-IR transient `delete` bug):**
  Confirmed in compiled Yul IR that `delete settlingUnits;` in `CapitalizationManager._lot` emitted
  `sstore(1, 0)` (wiping persistent slot 1: `upgradeFactory` and `active`). Replaced `delete` with
  explicit zero assignments (`settlingPrinter = address(0); settlingUnits = 0;` and defensively
  `initializingFactory = address(0);` in `CyberCorp.sol`), verified EVM assembly now emits
  `tstore(0, ...)` and `tstore(1, 0)`, and added post-settle and post-split `active()`,
  `upgradeFactory()`, `governanceActive()`, and `CapExceeded` assertions in
  `test_finding3_committedRoundSettlesDuringSplitPreparing`.
- **`Detoo` #1 (High — old record date board hijack):** Added `MAX_RECORD_AGE = 60 days` on all
  proposals in `GovernanceManager._propose`, bounded `ReplaceBody` to `MAX_ELECTION_RECORD_AGE =
  5 minutes` from the latest closed timestamp (`block.timestamp - 1`, or `lockedAt - 1` under a
  pre-write split lock), and required `ReplaceBody` proposers to hold weight at both `recordDate`
  and the latest closed timestamp.
- **`Detoo` #2 (Medium — older cap approval replacing newer cap):** Added per-`(kind, scope)`
  `scopeEpoch` in `PolicyBook` and `Proposal.scope` in `GovernanceManager`; executing `ClassCap` or
  `SeriesCap` invalidates competing approvals for that exact limit (and `Split` includes
  `ClassCap`'s `scopeEpoch`) without bumping `governanceEpoch` or cancelling unrelated proposals.
- **`Detoo` #3 (Medium — board cancelling election by amending `ReplaceBody` policy):** Detected
  `ReplaceBody` entries in `CorporateActions.scopes` for `Kind.Policy` and unioned the current
  `ReplaceBody` holder requirements in `GovernanceManager._propose` (preserving board-only `Policy`
  for operational rules while preventing any unilateral board amendment or `proposeAndExecute` on
  `ReplaceBody`).
- **`Detoo` #4 (Medium — 32-printer lifetime cap):** Switched `Voting.Book.printers` to lazy
  registration in `Voting.checkpoint` on first non-zero eligible balance (so empty/unused printers
  consume no voting slots) and raised `MAX_VOTING_PRINTERS` from 32 to 64.
- **`Detoo` #5 (Low — pre-upgrade met minimum rounds):** Added `reconciled` to
  `RoundManagerStorage.RoundManagerData`; `RoundManager.bindGovernance` requires `reconciled` on v5
  upgrades (`formationHash() == 0`), set by `cm.seedCommitments(roundId, ids)` or
  `cm.seedCommitments(bytes32(0), [])` (which also commits into `setupHash`/`activationHash`).
  Because deployed v5.1/v5.2 `RoundManager` has no onchain list of round IDs, completeness across
  multiple pre-upgrade met rounds remains an offchain `RoundMinimumMet` event-scan requirement
  during v5 adoption.
- **Bytecode trim & housekeeping:** Moved `Voting.collect`, `PolicyBook.read`, and unified
  invalidation into linked libraries (reducing `GovernanceManager` from 26,076 B to 22,524 B) and
  restored the four `script/res/gnosis-batch-safe-let-image-*.unverified.json` files deleted in
  `69c54d5`.
- **Local verification for this change set atop `15709069`:**
  - Full offline unit suite (`forge test --offline --no-match-contract '(ForkTest|AdhocTest)'`):
    **1,766 passed across 100 suites, 0 failed, 0 skipped** (including all 5 of `Detoo`'s tests in
    `test/CorporateGovernanceReviewRegressions.t.sol` unchanged, plus `lex-node`'s activation
    assertions and all 25 UX tests in `test/GovernanceUxChanges.t.sol`).
  - Size build (`forge build --offline --sizes --skip test script`): all contracts within EIP-170
    (`CapitalizationManager` 24,220 B / 356 B margin; `GovernanceManager` 22,524 B / 2,052 B;
    `CyberCorp` 20,181 B / 4,395 B; `RoundManager` 23,901 B / 675 B; `LedgerEntryToken` 24,118 B /
    458 B).
  - Storage & ABI check (`python script/check-governance-layout.py`): all 7 proxy layouts, 5 storage
    struct prefixes and 349 existing function selectors preserved.
  - Note: PR #234 still has a merge conflict with `develop` on `notes/ai/CURRENT-STATE.md`, and fork
    tests, external review, merge and deployment remain separate gates.

### UX report contract changes · started December 23, 2026

The nine changes below build on the PR #234 review fixes on `corp-gov-constraints`.
The related product and counsel questions remain open.

Invariants and acceptance cases, set before implementation:

| # | Must hold | Acceptance and refusal cases |
| --- | --- | --- |
| U1 | Deployment activates only when the board is the calling founding officer, or signed for this chain, factory, company address, exact configuration and deadline. No signature leaves the existing pending path (I11). | One transaction for officer-as-board, EOA board and ERC-1271 board. Refuse a wrong signer, changed configuration, other company, other factory and expired deadline. |
| U2 | A body proposal counts as the body's own approval and no one else's. The one-step path needs a board-only, immediate rule (GOV-006, OPS-002). | One transaction for a board-only rule. Refuse officers, holder requirements, timelock, officer confirmation, and a split whose cap rule needs holders. |
| U3 | Early finality needs every requirement, fixed voting power and no withdrawal right (GOV-008). A timelock runs from passage. | Pass before close. Withdrawable votes wait. A missing board approval waits. A relayed batch that passes midway still records in full. |
| U4 | Several rules change together or not at all, under the rule already in force for changing rules (I9). | One epoch change for a batch. Refuse empty, duplicate and partly invalid batches. |
| U5 | An executed action cancels proposals whose rule or class it changed. Board rotation and upgrades still cancel all but elections. | Unrelated class and rule proposals survive. Same-class cap votes die on a split. Existing printer and formation authorizations keep their current expiry. |
| U6 | A standing permission is limited to one capped class, optional series, type, extension, count and expiry, and used only by a signed round (I5, I6, CAP-002). | Refuse uncapped class, wrong type or extension, exhausted count, expiry, board change, class change, and direct officer or DealManager use. |
| U7 | The wallet message shows the real round terms, printers and new certificate terms, and binds what the hashes bound (OPS-001, MTLX1-26, MTLX1-41). | Match an independent EIP-712 encoder. Refuse reordered printers, changed terms and stale epochs. |
| U8 | Up to 8 founder lots issue once, together, within cumulative class and series caps. | Eight succeed. Refuse nine, a cumulative excess and any one failing recipient. |
| U9 | The lens holds no state or permissions and agrees with the managers. | Compare with direct reads. Page bounds, pending, split and non-governed companies. |

Related findings are those in [plan §8](../../plans/corporate-governance-constraints-plan.md#8-related-audit-findings).
Most relevant here: Hexens MTLX1-41 (High, Fixed), MTLX1-26 (Low, Fixed), MTLX1-24 (Low, Acknowledged),
MTLX1-17 (Medium, Acknowledged), MTLX1-20 (Low, Fixed), MTLX1-31 (Low, Fixed). No finding covers these
nine changes specifically. The new signatures follow the draft attestation binding rule.

**Implemented locally · December 23, 2026.** Uncommitted on `4211da7` plus the PR #234 fixes.

- U1, U8: `GovernedFormation`, `CompanyGovernance`, `CyberCorp` and both factories.
  `deployGovernedCyberCorp` takes a third argument, `acceptance`, and `Config.founders` is a list.
- U2 to U5: `GovernanceManager`, `CorporateActions` and the new linked library `PolicyBook`. A Policy
  payload is now `abi.encode(PolicyChange[])`. `proposals(id)` returns the full `Proposal` struct.
- U6: `PrinterRegistration`, `IssuanceManager.preapproveCertificates` and one storage field appended
  after `approvals`. Rounds that create printers under governance need a listed officer's signature.
- U7: the new `RoundTargets` replaces the opaque `targetsHash` in both round messages. Signatures in
  the earlier unreleased `EscrowedSignatureDataV2` format no longer verify. V1 handling is unchanged.
- U9: the new stateless `GovernanceLens`. It has no deployment script yet.

| Check | Result |
| --- | --- |
| Offline tests, `--no-match-contract '(ForkTest\|AdhocTest)'` | 1,761 passed, 0 failed, 100 suites. Run in batches because a single compile exhausted memory. |
| New suite, `test/GovernanceUxChanges.t.sol` | 25 passed. Signed activation, deferred rounds and deferred offers are also covered for both factories in `GovernedMinimumRaise`. |
| Typed data | Three digests match signatures made by `cast wallet sign --data` from the full JSON types |
| Runtime size | All under EIP-170. `CapitalizationManager` 357 bytes spare, `LedgerEntryToken` 458, `RoundManager` 833, `GovernanceManager` 981. |
| Layout and selectors | Existing fields and all 349 selectors preserved |
| Fork tests | Not run |

Residual points for review:

- The body's signed acceptance does not name the reference implementations of the other managers.
  The factory owner controls those. The company implementation is bound through its address.
- Early finality ends the pre-close cancellation window as soon as a proposal passes.
- Narrower cancellation departs from the earlier rule that any policy change cancels all proposals.
- Certificate pre-approval is a narrow exception to "no standing mandate in v1" (CAP-002).
- The webapp must adopt the new ABI and typed data before use.
- Independent external-model review, owner acceptance, counsel review, merge and deployment remain open.

### PR #234 review fixes · December 22, 2026

Addressed both CI failures and all ten PR #234 review findings locally on branch
`corp-gov-constraints` atop `4211da788d291312830be9271337d5c096ede2eb` (uncommitted, per owner
instruction not to commit or push).

- **CI failures fixed:** registered the mock printer in `IssuanceManagerScripComplianceTest` (with an
  unregistered-printer `NotAPrinter` regression), and restored `RoundGovernance` signature
  verification ahead of `isCyberCORPOfficer` so Hexens MTLX1-41 (High, Fixed) still fails on
  `InvalidEscrowedSignature`.
- **Blocking fixes (#1–#3):**
  1. Separated `GovernanceManager.bodyEpoch` from `governanceEpoch` so only completed body rotation
     (`rotateBody`) or amending the `ReplaceBody` policy invalidates `ReplaceBody` proposals and
     pending successor nominations (`CompanyGovernance.accept` checks `bodyEpoch`).
  2. Exempted `ReplaceBody` from the split phase block in `GovernanceManager.propose`/`execute` until
     `wrote` becomes true, and added a 14-day pre-write `SPLIT_ABORT_TIMEOUT` on
     `CapitalizationManager.abortSplit` so anyone can abort a stalled pre-write split after expiry.
  3. Added `CapitalizationManager.releaseForSettlement` using transient `(settlingPrinter,
     settlingUnits)` so `RoundManagerStorage.allocate` can settle reserved commitments into escrow
     during `Phase.Preparing` while non-reserved escrow mints remain `Locked`.
- **Should-fix items (#4–#10):**
  4. Added formation acceptance recovery in `CyberCorp.proposeGovernance` and
     `CompanyGovernance.accept` so a current governance officer can re-propose governance after a
     missed formation deadline without unlocking setup or allowing pre-expiry overrides.
  5. Added `nominationId` to `CompanyGovernance.Layout` and `nominateGoverningBody` so a strictly
     newer passed `ReplaceBody` election replaces an unresponsive nominee while preventing stale
     earlier proposals from overwriting a newer active nomination.
  6. Rejected `proposers == Holders && requirements.length == 0` in `CorporateActions.validate`.
  7. Extended `CapitalizationManager.onLotUnitsChange` to reject unauthorized transitions into an
     escrow's pending balance (blocking admin `unvoidCert` of voided escrow lots and `assignCert`
     into escrow).
  8. Refined `IssuanceManagerStorage.executeSetScripRatio` to tolerate unredeemable rounding dust
     in `pool.totalAssetsWad` once `ICyberScrip.totalSupply() == 0` (preserving Pashov AI #5 and I3
     unit conservation; refines the plan's `totalAssetsWad == 0` wording).
  9. Disabled LeXcheX auto-minting and commit-time `LeXcheXCondition` skipping in
     `RoundManagerStorage._mintsLexChex` for governed formations (`governance != 0 &&
     formationHash != 0`), preserving Pashov AI #1 while allowing large investors to settle (or be
     rejected up front by `LeXcheXCondition`).
  10. Updated `RoundManagerStorage.setMinimum` (and `RoundManager.setRoundMinimum`) to reject
      post-creation `setRoundMinimum` when `targetCommitment[roundId] != 0`.
- **Local verification on dirty tree atop `4211da7`:**
  - Full offline unit test suite (`forge test --offline --no-match-contract '(ForkTest|AdhocTest)'`):
    **1,736 passed across 99 suites, 0 failed, 0 skipped** (including 11 new regressions in
    `test/CorporateGovernanceReviewRegressions.t.sol` and 1 new test in
    `test/IssuanceManagerScripComplianceTest.t.sol`).
  - Size build (`forge build --offline --sizes --skip test script`): all contracts under EIP-170
    (`CapitalizationManager` 24,219 B / 357 B margin; `GovernanceManager` 23,360 B / 1,216 B;
    `CyberCorp` 20,123 B / 4,453 B; `RoundManager` 23,743 B / 833 B; `LedgerEntryToken` 24,118 B /
    458 B).
  - Storage and ABI check (`python script/check-governance-layout.py`): all 7 proxy layouts, 5
    storage struct prefixes and 349 existing function selectors preserved.
  - Open release gates unchanged: fork rehearsals, independent external-model review, direct
    audit-PDF verification (PDF text/image extraction was unavailable locally; existing §8 table
    and Pashov AI report were checked), merge, deployment and owner/counsel decisions remain separate.

### Local implementation checkpoint · December 21, 2026

The owner confirmed D8. Scrip supplies neither votes nor eligible units. Its backing counts
once against authorization. Under the D6 working rule, round each lot down independently
at 18 decimal places. Report dropped fractions onchain. Refuse unrepresentable rates, unbacked redemption
or a positive scrip supply with no redeemable underlying. Pro still needs to confirm issuer eligibility.

- The [capitalization manager](../../../src/CapitalizationManager.sol) tracks raw, pooled, reserved,
  treasury and primary escrow balances, separately from secondary encumbrances. Backfill and
  split processing are permissionless bounded batches. Only pre-write abort is permitted.
- The [governance manager](../../../src/GovernanceManager.sol) snapshots closed balances and
  rules, accepts direct and relayed EOA or ERC-1271 consents, and executes typed actions. Default
  policies are required for class caps, amendments and replacement. Absent optional policies disable
  the corresponding actions. The reference and company authorization checks are cumulative.
- The [factory path](../../../src/governance/GovernedFormation.sol) takes a direct call from the
  listed founder officer and an encoded configuration on both supported factories. The incoming
  body accepts before an optional, exact, single-use founder mint. An optional deferred
  [formation round](../../../src/governance/FormationRounds.sol) uses two signed messages and
  indices into the original printer list. The formation offer binds the ordered certificates, payment,
  parties, conditions and expiry. The officer submits the agreement signature via
  `CyberCorp.completeGovernedOffer` after acceptance. The initial offer and round authorizations
  expire at the configuration deadline or a governance epoch change. Governed formation does not
  grant a role on shared LeXcheX auth. Legacy entry points remain available.
- The [preflight](../../../script/GovernancePreflight.s.sol) checks a supplied inventory and
  builds unsigned, zero-value Safe MultiSend inner calls for installation in either order. Run
  on pinned state, separately verify libraries, reconcile historical managers, complete prior
  LET migrations and reconcile outstanding obligations. It does not discover old commitments,
  prove an input manifest complete, approve a reference, sign or broadcast. Reconcile and seed
  any existing met rounds before the incoming body accepts. Minimums met on the new code during
  adoption are counted separately until seeded or fully cleared.
- Design bounds are 32 printers, 64 conversion pairs, 100 lots per batch, eight requirements
  and 16 scopes per requirement. Voting uses exact reduced ratios, with a 128-bit bound on
  the common denominator. Test product bounds and worst-case gas before choosing launch limits.
  Only one split is processed at a time. Proposals and execution pause company-wide during processing.
  Current split payloads can include a class cap amendment. Amend a series limit separately.
  Manager replacement with unresolved migration is disabled.
- Related audit responses are indexed in [§8](../../plans/corporate-governance-constraints-plan.md#8-related-audit-findings)
  and the detailed audit table below. In particular, preserve Hexens MTLX1-41 High Fixed,
  MTLX1-3 Medium Fixed and the residual Pashov AI #1 (confidence 85) on the legacy path.
  Hexens MTLX1-26 Low Fixed and MTLX1-24 Low Acknowledged remain distinct. The two signatures
  do not establish agreement-body completeness. MTLX1-38 Medium Acknowledged still requires
  populated vault evidence. No disposition changes and no independent audit started.
- Release gates still include a named build and company inventory, fork rehearsals with populated
  vaults and escrows, test-environment sign → simulate → submit success and refusal flows, consumer
  and renderer changes, independent external-model reviews and owner and counsel decisions in §10.
  No merge, staging, commit, deployment, live transaction or activation.

#### Local verification on the dirty tree

The verification covered uncommitted changes based on `develop` at
`a0e5f8985c7db39ca855b776830be55d1cdb976d`. It covered the two new managers, all 11 files in
`src/governance/`, `ICorporateGovernance.sol`, `LedgerEntryTokenMetadata.sol`, `CyberCorp`,
`CyberCorpFactory`, `PumpCorpFactory`, `DealManager`, `RoundManager`, `IssuanceManager`,
`LedgerEntryToken`, `FactoryDeploymentLib`, the five corresponding storage libraries including
`SecondaryTradeStorage`, `script/GovernancePreflight.s.sol` and `script/check-governance-layout.py`, `test/CorporateGovernance.t.sol`,
`test/GovernedMinimumRaise.t.sol` and `test/DealManagerSecondaryTradeTest.t.sol`. The four
documentation changes are this file, CURRENT-STATE, the canonical plan and the register.

Forge 1.2.0 and solc 0.8.28 with repository via-IR settings. The selected offline run passed
**596 tests in 21 suites with zero failures and zero skips**. This includes the two historical
audit suites, 256 runs of the ratio fuzz test, both factories, one-use founder issuance,
deferred offer and dual-signature round, interruptions, pre-split signatures, and solvency
and finality refusals. The secondary cancellation test controls the epoch source in a mock
issuer. The installation test replays zero-value calls against populated local proxies in both
orders. It uses locally built implementations and impersonated test callers. There is no Safe
service submission, deployed-v5 upgrade claim or fork acceptance. Forge warned that its user-level
signature cache was not writable. Test execution succeeded.

```powershell
forge test --offline --match-contract '^(GovernedMinimumRaiseTest|CorporateGovernanceTest|AuditEconomicsScripVoidTest|AuditScripRedemptionVsLotClaimTest|RoundManagerMinimumRaise(Commitment)?Test|IssuanceManagerTest|IssuanceManagerConversionTest|IssuanceManagerSecondaryTransferTest|CyberCertPrinterTest|DealManagerSecondaryTradeTest|RoundManagerTest|RoundManagerFCFSTest|CyberCorpFactoryPublicRoundTest|DealManagerTest|RoundManagerEOIExpiryTest|CyberCorpTest|CyberCorpSingleFactoryTest|DealManagerSignDealTest|IssuanceManagerFactoryTest|RoundManagerFactoryTest|DealManagerFactoryTest)$' -vv
python script/check-governance-layout.py
forge build --offline --sizes src/CyberCorpFactory.sol src/PumpCorpFactory.sol src/CyberCorp.sol src/IssuanceManager.sol src/RoundManager.sol src/DealManager.sol src/LedgerEntryToken.sol src/GovernanceManager.sol src/CapitalizationManager.sol
```

The [comparison script](../../../script/check-governance-layout.py) compiled the baseline and
working tree against the same local dependencies. All 349 original selectors and seven linear
storage layouts were preserved. The five existing storage structs retained their prefixes.
The size build passed. Runtime bytes were 23,588 for capitalization, 22,910 for governance,
22,181 and 22,714 for the two company factories and 24,118 for the largest component, LET
(458 bytes remaining). New Solidity files passed `forge fmt --check`. `git diff --check` passed.

Next evidence needed for §7 includes a named v5 inventory and fork with surviving open commitments,
historical custody and scrip positions, loss-scale and dust cases across repeated splits, maximum
gas bounds, and a full test-wallet flow. The optional veto and meeting-result certifier stay
deferred. The canonical §8 findings and their recorded dispositions apply unchanged.

**Feedback revision · December 19, 2026.** Updated the [governance proposal](../../plans/corporate-governance-constraints-plan.md)
and [register](../../../specs/protocol-assumptions.md) locally on `develop` at
`b421b464093944dd7b037f024294887c5b88edf8`. Uncommitted documentation only. No Solidity change,
deployment, external review or acceptance of proposed assumptions.

- §5.2 and §7.3 distinguish protected amendment (`AUTH-002`) from termination under an express
  original grant. New [TRUST-005](../../../specs/protocol-assumptions.md#trust-005) documents
  reliance on the certifier, separate from `TRUST-002` and `TRUST-003`. D5 retains the optional
  release choice. Pro and Labs still need to confirm timing, succession and pending proposals.
- §§4.1, 5.3 and 7.4 distinguish factory metadata from the officer's round approval (`OPS-001`).
  Preserve Hexens MTLX1-26 (Low, Fixed) and the MTLX1-24 (Low, Acknowledged) agreement-body
  limitation. The [audit history](../../plans/corporate-governance-constraints-plan.md#8-related-audit-findings)
  retains the prior verification boundary. The new tests are specifications, not execution results.
- §10.1 maps the original 25 assumptions and the new proposal across Protocol, Product and Pro.
  Reviewers should keep proposed decisions, implementation evidence and adoption separate.

**Assumptions review · December 18, 2026.** The [shared register](../../../specs/protocol-assumptions.md)
was added on `codex/protocol-assumptions-register` from `9dab953fea0b1447cf531e2e62b38bbccd48c710`.
The entries and owner assignments are proposed. D9 and §11 still govern the plan.
The [register sources](../../../specs/protocol-assumptions.md#review-sources) link prior responses,
including the acknowledged legal-form limitation. No finding specific to the register was found
in the audit sources listed below. No contract or release action. Next, Pro and Labs should
review the affected IDs and record decisions and evidence separately.

**Plan revised · December 17, 2026.** The [canonical proposal](../../plans/corporate-governance-constraints-plan.md)
now covers two managers, one release, [formation and v5 upgrades](../../plans/corporate-governance-constraints-plan.md#4-two-ways-to-activate),
authoritative class and series caps, configurable voting ratios and split validation. The review
below records the rationale. Original phase labels and line references refer to `533b041`.
The [current decisions](../../plans/corporate-governance-constraints-plan.md#10-decisions-and-remaining-approvals)
supersede the staged rollout and new-only assumptions.

**Owner direction · December 17, 2026.** Ship the features together for new companies and keep
an opt-in upgrade for existing v5 cyberCORPs. This supersedes the earlier new-companies-only scope.
Retain configurable voting ratios by class and series. Direct upgrades from older or mixed-major
stacks remain outside this release. The detailed design below is a recommendation for review.

**Scope · December 14, 2026.** The review compared the [proposal](../../plans/corporate-governance-constraints-plan.md)
introduced by `533b041` with the owner's brief, [P1 and P2](../../plans/protocol-improvement-plan.md),
the [attestation guideline](../../../specs/analysis/attestation%20binding%20rule.md) and live upgrade constraints.
Local review record only, uncommitted. Plan status and implementation ownership unchanged. No PR,
contract change, governance decision or release approval.

## Simplified plan changes

| Original section | Recommended revision |
| --- | --- |
| §§2–5.0 · Three new per-company proxies | Target two. Keep `CapitalizationManager` for class and series identity, caps, outstanding units, reservations and splits. Combine `GovernanceController` and `StockholderVoting` into `GovernanceManager` for policy, checkpoints, ballots, written consents and execution. Keep the board address on `CyberCorp`. Measure compiled size before committing to the proxy count. Extract linked logic if necessary. |
| §5.1 · Caps | Move D2 into the initial class registry. Require a cap or explicit uncapped status before activating an issuance scope. Preserve undeclared as a setup state. An explicit zero cap permits no issuance. |
| §§5.2 and 5.4 · Decisions | Use a single proposal lifecycle. Each action has a board requirement and a list of independent voting requirements. All required approvals must pass. Keep direct votes, Safe-compatible written consents and single-use execution. Drop the D9 temporary bridge. |
| §5.3 · Splits | Start with class-wide forward and reverse splits and one agreed fractional treatment. Validate economics before rewrites, retain bounded processing and reconcile the vault before unlocking. |
| §5.5 · Board | Keep stockholder-approved board replacement and incoming acceptance. Defer custom controller handovers, Safe modules and guards. The Safe itself remains supported. |
| §§6–7 · Delivery | Keep implementation milestones and independent checks, with one release and the two entry paths below. |

## Voting weights for classes and series

**Clarification incorporated in [§5.4](../../plans/corporate-governance-constraints-plan.md#54-voting-rights-and-written-consents).**
The proposal already snapshots `votesPerUnit` and conversion ratios. Specify how the company
chooses the applicable rate for each voting group. Keep eligibility, weight and approval threshold
separate. One proposal may require several independent tallies.

1. Set a default number of votes per share for each legal class. Each series inherits that rate
   unless it explicitly overrides it. Use an exact fraction with a positive denominator. An explicit
   zero means zero votes. A missing override means inherit.
2. Let the governing terms specify a different rule for a particular matter and voting group.
   Within that context prefer the series rule, then the class rule. Otherwise use the ordinary
   series rate, then the ordinary class rate. An excluded security contributes no weight.
3. For each tally choose one basis. A direct vote uses the rate per original share. An as-converted
   vote uses the conversion ratio and the applicable votes per target share. Apply the conversion
   once. Never multiply by both the source and the target voting rates. The policy fixes the basis.
4. Resolve membership and rates at the record date. Apply the same weights to ballots and eligible
   voting power. A majority of outstanding voting power requires strictly more than half. Where a
   requirement measures outstanding shares directly, count shares instead. Amend rights under the
   existing policy and preserve prior snapshots.

[ShareExtension](../../../src/storage/extensions/ShareExtension.sol#L113) already describes special
rights by matter and scope, and [SeriesTerms](../../../src/storage/extensions/ShareExtension.sol#L165)
includes votes per share. Use governed, versioned terms for counting. Keep display fields consistent.
A display change alone must never alter a tally.

**Examples from public filings.** [Jackson Financial's charter](https://www.sec.gov/Archives/edgar/data/1822993/000119312521134566/d43291dex31.htm)
assigns Class A one vote and Class B one tenth of a vote per share. The [Lonestar Series A-1 terms](https://www.sec.gov/Archives/edgar/data/1661920/000119312517193007/d398588dex101.htm)
use conversion into Class A for a joint vote and one vote per original share for separate voting.
These are examples of rate selection. Holder-specific conversion triggers would require separate rules.

**Acceptance examples**

- A series inherits a class rate of 1/1. A sibling with 0/1 contributes zero on ordinary matters.
  A separate series approval with an explicit 1/1 rule still counts its eligible shares.
- In a combined vote, 100 shares converting into 150 common at one vote per common contribute 150.
  In a separate series vote at 1/1 the same holding contributes 100. The two outcomes remain independent.
- At 1/10, ten shares in ten certificates carry the same vote as ten in one certificate. Aggregate
  before applying any charter rounding. Define supported precision and refuse unsupported rates.
- With 100 ordinary shares at 1/1 and 10 founder shares at 10/1, each group controls 100 of 200 votes.
  Neither passes a strict majority alone. Changing the rate later leaves this record date intact.

## One coordinated release

Test formation and v5 adoption separately. Both paths end with the same governed operations.
Preserve the reference implementation checks, company approval, namespaced storage and shared
factory compatibility. One release does not require a single migration transaction.

### Existing v5 companies

1. **Check eligibility.** Verify each installed proxy, beacon, printer and bound factory against the
   supported v5 builds. A version check on CyberCorp alone is insufficient. At the reviewed revision
   [DealManager](../../../src/DealManager.sol#L80) reports 5.1 and
   [RoundManager](../../../src/RoundManager.sol#L76) reports 5.2. Check a company without a
   RoundManager separately. Account for historical managers and existing v5 holder migrations.
2. **Install with governance inactive.** The company approves a compatible upgrade and attaches
   the two modules. Preserve existing ownership, transfers, agreements, scrip and settlement behavior.
   Test I10 in both LET and IssuanceManager installation orders. An unattached printer skips the
   new calls. An attached printer must record concurrent changes while its opening totals are built.
3. **Build the opening register.** In resumable batches, map existing printers to legal classes
   and series, count active units and vault assets once, reconcile reservations and open commitments,
   and initialize holder and voting-supply checkpoints. A pending primary certificate consumes capacity
   without voting. Do not infer authorizations or voting weights from extension metadata.
4. **Activate together.** Require board acceptance and company approval of the initial policy, rates
   and caps. Recheck coverage, current balances and commitments. An unresolved scope or insufficient
   cap keeps activation pending. Allow record dates only from the first complete, closed snapshot
   onward. No historical voting rights are reconstructed before that boundary.

**Acceptance.** On a populated v5 fork, compare storage layouts, owners, raw balances, void states,
reservations, open settlements and scrip redemption before and after. Interrupt and resume backfill
with live changes. Verify a holder who never transfers can vote and a pre-baseline record date
is refused. Verify equivalent fresh and upgraded registers give the same cap and voting results.
The mixed v3/v4 Base sample below cannot satisfy this test.

### 1. Define the first issuance

[CyberCorpFactory](../../../src/CyberCorpFactory.sol#L369) and [PumpCorpFactory](../../../src/PumpCorpFactory.sol#L410)
can create a company and offer together. Define how approval of the first issuance works before
stockholders exist. Initialize policies, caps, voting terms, board and controller before issuance.
Test plain formation, formation with an offer and formation with a round, including pending board
acceptance, issuance at and over the limit, and the first holder's voting checkpoint.

### 2. Define what consumes authorization

**Plan lines 81–96 and 245–273.** A company can have a [partly tokenized register](../../../docs/webapp/captable.md#draft-positions-and-tokenized-units).
Suppose 1,000 are authorized and 800 have already been issued, of which 300 are represented onchain.
The proposed formula reports 700 available. The company has 200. Conversely, counting the entire
offchain position plus 300 LET units would count 300 twice.

For the first release, require full reconciliation of a covered class before advertising charter
headroom. Otherwise label the number as a limit on the tracked ledger only. Supporting partial
tokenization later requires a governed opening balance for the unrepresented remainder and a way to
move it onto the ledger exactly once. Tokenizing 100 of those existing 500 must leave 200 available.
Count pending primary LETs once against capacity and expose them separately from issued voting stock.

**Accounting test.** Read non-void [raw active units](../../../src/storage/LedgerEntryTokenStorage.sol#L1072)
and add the pool once. With 70 raw and 30 scripified, the effective getter already returns 100.
The total must be 100, never 130. Include void lots with surviving claims and pool rounding dust.

### 3. Resolve legal identity and coverage before declaring readiness

**Plan lines 233–268, 412–415 and 599.** D2 matters for the first cap. The
[current registry](../../../src/storage/IssuanceManagerStorage.sol#L341) has one default class per
type and permits class zero. [New printers](../../../src/storage/IssuanceManagerStorage.sol#L700)
are created per call. A printer address alone does not prove one legal series, and two Common classes
can have different limits. Readiness of all *assigned* printers says nothing about missing assignments.

Assign each printer to its legal class and applicable series from creation. Require explicit capped
or uncapped declarations. Two Common classes can have different limits and voting rates. Two printers
for one series must share its limit and rights or the duplicate mapping must be refused. Test the
same conditions for printers added after formation.

### 4. Account for commitments before minting

**Plan lines 91–93, 355–358 and 530–531.** [Direct deals](../../../src/storage/DealManagerStorage.sol#L157)
mint at proposal. [Minimum-raise rounds](../../../src/storage/RoundManagerStorage.sol#L774)
can mark a commitment binding before [settlement mints](../../../src/RoundManager.sol#L525).
After the minimum is met, the ordinary refund paths wait for escrow expiry. The proposed mint check
cannot guarantee those commitments remain settleable. A split epoch alone cannot promise an immediate refund.

Decide whether to reserve class and series capacity when commitments become binding. If supported,
consume the reservation on settlement and release it once on the permitted terminal path. If deferred,
exclude incompatible minimum rounds from the first rollout, including new commitments after activation.
Test two rounds sharing the last units, a cap reduction, partial settlement, expiry and a multi-printer round.
Keep the existing refund decision intact.

## Acceptance gates for the coordinated release

| Priority and plan lines | Required change and acceptance example |
| --- | --- |
| Phase 2 · 284–331, 466–469 | Accept a company-bound controller and initial policy together with the board. A board response alone proves only board control. Specify a governed policy for changing the enforcement contracts and their beacons, and how manager replacements preserve the existing register. Enforce the active approval policy for subsequent cap changes. |
| Phase 3 · 348–400 | Move every fallible economic decision before irreversible writes. Two 40-unit lots at a 100 cap undergoing a 2-for-1 split reach 120 after batch one and 160 after batch two. I1 rejects batch one even with an approved future cap of 200. Deferring the check to finalization can leave a fixed-cap split unable to finish or cancel. Freeze membership and new reservations, validate projected balances, ratios, rounding and authorized caps in bounded passes, then commit against the approved limits. Refuse a fixed cap of 100 before any write. Test interruption after each batch and bound work across printers as well as lots. |
| Phase 3 · 341–369 | Track aggregate reservations from the first offer. [Offer cancellation](../../../src/storage/SecondaryTradeStorage.sol#L287) releases only the free portion. Clear accepted escrows under their existing terms. Also resolve pending primary deals with original signed quantities and paid round commitments before rescaling. Test a partial fill and a pending primary subscription. |
| Phase 3 · 376–408 | Zero raw units can coexist with a positive vault claim. Preserve the [existing rule](../../../src/storage/IssuanceManagerStorage.sol#L896) that a live lot is empty only when both are zero. Repeat the [zero-raw redemption case](../../../test/IssuanceManagerSecondaryTransferTest.t.sol#L203) across a split. Define how pre-split void lots are treated on reinstatement. Specify the economic quantum and rounding per holder or per lot. At whole-share precision a holder with two five-share lots should have an explicit outcome in a 1-for-10 split. Flooring a wad alone retains two half shares. |
| Phases 3–4 · 399–400, 419–441 | Scale conversion rates on both sides. For target units per source unit, multiply the old rate by target split factor divided by source split factor. A 2-for-1 preferred split with common unchanged converts two new preferred into one common at a prior 1-to-1 rate. Test both directions and repeated splits. |
| Phase 4 · 419–441 | Record holder weights and voting supply from the first issuance. Use a strictly past, closed timepoint. Snapshot class membership, eligibility, conversion rates and votes per unit. Bind the proposal ID, record date, electorate rules, threshold and voter to the consent as well as the action. Prove an inactive holder votes, same-timestamp transfers are deterministic, and later reclassification leaves the old vote unchanged. |
| Phases 4–5 · 432–453, 535–548 | Represent one pooled as-converted majority separately from two concurrent majorities. With 60/100 preferred and 41/100 common in favor at 1-to-1, the pooled vote passes 101/200 and the two-majority rule fails. Add class versus series, exactly half, and an end-to-end stockholder board replacement with incoming acceptance and retirement of pending approvals. |

**Assignment test.** [`assignCert`](../../../src/LedgerEntryToken.sol#L213) already
rejects any positive reservation before entering `recordAssign`. Preserve that behavior and test an
unreserved assignment that increases units beyond the cap separately.

## Verification

Fetched `origin/develop`. It matched the clean working tree at
`8c179693a37e6a2fa54c0fb2db8f46bb0e5bae75`. The only changes under `src/` since the proposal's
`2241930a5d1be3aaae36e8613cb8b5780000a40f` were the new PaymentAgreementFinalizer and interface.

**Historical example outside the release scope.** Read-only Base, chain 8453, block 70,371,355 on December 14, 2026,
hash `0x642b7d6c0fcee21fcb19874de525134a3bcc74fc481b6e099118ec6cae79bf67`.
Started from the [PR 220 printer](pr220-review.md#L61) and confirmed the company points back to its manager.

| Component | Address | Result |
| --- | --- | --- |
| CyberCorp | `0x200266861CcC334f4c9671784a5080e9F0E8f9e4` | v3 |
| DealManager | `0xc6b5caa7822a4e2f599D64E74bff3c4164E6DAe9` | v3 |
| RoundManager | `0xA1a35eD55E1C2680999706318504D9fD07F75668` | v3 |
| IssuanceManager | `0x9Bd74Ddc1aD5bB5Bb502709A62f65CEb179f1b80` | v4, implementation `0x22cc5b452f840a9e81aac9bb1b4172a9e1d6b8a9` |
| Printer | `0xf77f10816D376E2D1f4a3FAF548E0E9142aB11D9` | v4, beacon implementation `0x0912F7DB3F1121C87E53a397731C863D7Fe6055A` |
| Manager's bound factory | `0x46bd7Da762B6d86F4446CD8eD282Ad2182D8CF81` | Both references equal the installed v4 implementations |
| December issuance factory | `0xD353972D7955F421d94d0eA8c42c88c417F7155A` | Both references match the [December Base v5 release](../../../script/res/deployment-addresses.md#L247) |

The Base release factories' published LET, IssuanceManager, DealManager and RoundManager references
and six linked storage libraries matched local solc 0.8.28 artifacts after resolving links, self-address
immutables and excluding compiler metadata. IssuanceManagerStorage also has two embedded metadata
hashes. This comparison establishes a code baseline for those references only. It does not demonstrate
company adoption, byte-identical deployment inputs, a working upgrade or v5 fixes on the older sample.

**Local baseline.** Forge 1.2.0, solc 0.8.28, offline, 402 passed across nine suites, zero failures or
skips. Compiler warnings and a non-fatal signature-cache write warning occurred. Only the current
contracts were exercised. The proposed behavior remains unimplemented.

```sh
forge test --offline --match-contract '^(AuditEconomicsScripVoidTest|AuditScripRedemptionVsLotClaimTest|RoundManagerMinimumRaise(Commitment)?Test|IssuanceManagerTest|IssuanceManagerConversionTest|IssuanceManagerSecondaryTransferTest|CyberCertPrinterTest|DealManagerSecondaryTradeTest)$' --json
```

## Past findings and dispositions

Checked the [Hexens final report](../../../audits/hexens-metalex-jul-aug26%28Final%29.pdf),
Zellic MetaVest report (separate scope), [Pashov AI report](../../../cybercorps-contracts-pashov-ai-audit-report-20260723-012132.md),
audit scope in `specs/analysis/`, proportional vault notes, both `test/Audit*.t.sol` suites, fix history,
[minimum-raise record](round-minimum-raise.md), [tracker record](holder-limit-tracker.md) and sibling
webapp records below. No prior report verifies this proposed cap, split or vote implementation.
Existing dispositions stand. Acknowledged items remain residual risks.

| Report and original IDs | Recorded response and relevance |
| --- | --- |
| Hexens MTLX1-35 Medium, MTLX1-18 Low | Fixed in `e9dc4b2` and `43ad888`. Verify the existing holder initialization and tally independently of the new capitalization and voting backfill on v5. |
| Hexens MTLX1-38 Medium | Acknowledged. Earlier populated scrip upgrades still require separate evidence. No conversion or redemption of a live holder balance was attempted. |
| Hexens MTLX1-5 Medium, MTLX1-36 Low | Fixed in `8ee90fe` / `08b9091` and `ef0b322`. See also `869fd1a`. Vault accounting and empty-lot cleanup remain present. All 12 audit regressions and the zero-raw positive-claim regression passed before any split implementation. |
| Hexens MTLX1-25 Low, MTLX1-34 Low, MTLX1-16 Informational | Fixed in `ddc938c`, `d0d488e` and `51009da`. Preserve secondary status checks, actual cancellation cleanup and existence checks. Hexens MTLX1-4 Low stays Acknowledged. A void request alone is not terminal cancellation. |
| Hexens MTLX1-40 Medium, MTLX1-31 Low | Fixed in `9b28b1b` and `9f42758`. Preserve legal-owner updates and mint bookkeeping order when adding notifications. Pashov AI #3 (confidence 78) overlaps MTLX1-40. |
| Hexens MTLX1-8 Medium, MTLX1-28 Low | Acknowledged. Keep existing holding-period and partly paid limitations explicit. Preserving extension bytes alone gives no economic reconciliation guarantee. |
| Hexens MTLX1-17 Medium, MTLX1-21 and MTLX1-24 Low | Acknowledged. Existing allocation and terms limitations remain. Hexens MTLX1-26 Low, Fixed (`8693348`), retains the round validation path. Preserve the met-round refund rule. |
| Hexens MTLX1-14 Low, MTLX1-20 Low, MTLX1-19 Informational | Respectively Acknowledged, Fixed (`b381240`) and Fixed (`a2aa57b`). The kill-switch fix checks current authority. The proposed governance epoch and handovers need independent tests. Emit old and new settings. |
| Pashov AI #2 and #4 (confidence 80), #5 (72) | #2 replaced by vault epochs. #4 overlaps Hexens MTLX1-7 Low, Fixed (`6a190fc`) for zero-expiry agreements. #5 guarded by `ScripOutstanding` (`010de72`). Keep those semantics and separately specify the split-only transition. |

**Sibling metalex-webapp records.** Reviewed `notes/verification/`, `notes/audits/`, `notes/ai/tasks/`
and `notes/plans/` including the S2 identity, S2/S3 reconciliation and series naming plans.

- V12 run 8553, `mission-control-contract-upgrades.md`, F-294740 and F-294741 Medium, F-294733,
  F-294734 and F-294735 Low, addressed at `1b2e6a33d`. Use each contract's bound factory.
- V12 run 8792, `release-audit-v12-8792.md`, F-306369, F-306374, F-306375, F-306372 and F-306373
  High, fixed in #1561 and/or #1563. Retain manager, beacon and printer reconciliation.
  F-306368 and F-306370 High and F-306376 Medium were acknowledged with no change. Existing sequential
  and queued Safe decisions remain. F-306382 Low retains conversion through a historical manager by
  owner decision. F-306380 Low remains open for v4. These are recorded app responses, not a fresh app test.
- `captable-allocation-integrity-20260908.md`, A4/I1, A5/I2 and A13/I5 (severity not specified in
  that record). Recorded correction counts allocated output and residual once, with export refusals
  for missing evidence. Independent acceptance remains separate.

**Plan validation and handoff.** Local documentation changes on `develop` at
`8c179693a37e6a2fa54c0fb2db8f46bb0e5bae75` cover the proposal and this review record.
Checked local links, invariant and decision IDs, illustrative arithmetic and all four Mermaid
diagrams. The earlier 402 baseline tests describe existing code only. Confirm supported v5
builds, board and founder setup, voting precision, scrip eligibility and the single fractional
split policy before implementation. Measure the two managers during implementation.
No new contract tests, fork rehearsal, test-network sign → simulate → submit, independent
external-model review, merge or deployment was performed for this documentation revision.
