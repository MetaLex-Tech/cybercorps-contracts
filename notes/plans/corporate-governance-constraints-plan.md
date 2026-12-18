# cyberCORPs governance and authorized issuance

**Proposed · revised December 18, 2026 · one coordinated release**

A company sets limits on the securities it can issue, decides who can change those limits and
records the approvals for each change. The ledger checks the limits on every increase in units.

| Question | Authoritative answer |
| --- | --- |
| How much can we issue? | The company's `CapitalizationManager` holds charter-level class and series caps, current usage and committed capacity. |
| Who can approve a change? | Its `GovernanceManager` applies the active policy, counts written consents and executes the approved action under the configured execution mode. `CyberCorp` identifies the authorized governing body (board, LLC manager or general partner) and both managers. |
| Who owns the shares? | Each `LedgerEntryToken` (LET) records legal ownership. Governance uses unit-based, record-date checkpoints derived from that register. |
| Who can adopt this release? | New companies at formation and compatible existing v5 companies by opt-in upgrade. Both reach the same governed state. |

See the [Protocol Assumptions Register](../../specs/protocol-assumptions.md) for the proposed
conditions behind this design and the evidence each owner should supply. Open proposals such
as [GOV-007](../../specs/protocol-assumptions.md#gov-007) leave the decisions in §10 unchanged.

## 1. Scope

The release covers charter-level supply limits and their amendment, class-wide forward and reverse
splits, governing-body approvals through a registered address (usually a Safe representing a board,
LLC manager or general partner), unit-based holder written consents (via direct call or relayed
EIP-712 signature), compound action approvals, policy-configured execution timing and holder
replacement of the governing body. Officers can issue within their authority. An operational role
alone cannot change the rules.

The product priority remains issuance discipline. For example, a series with 2 million units of
unused authorization can issue only 1 million if that is all its parent class has left. Issuing
more requires the relevant cap amendment to pass first.

This revision supersedes the staged release in `533b041` and aligns v1 scope with the proposed
Protocol Assumptions Register (PR #233) across contracts, webapp and legal documentation (§10.1).
It follows the direction of [protocol plan P1 and P2](protocol-improvement-plan.md) for governing-body
oversight and class terms. Broader officer management, optional extensions (designated investor
vetoes, meeting-result certifiers) and v1.1 items (transfer agents, security councils, standing
issuance mandates and member-managed LLCs) are scoped explicitly in §5, §10 and §11. Contract
changes, external review and release approval are outstanding. Section 10 lists decisions that still
need the owner or counsel.

## 2. Existing contracts and constraints

Source reviewed on `develop` at `8c179693a37e6a2fa54c0fb2db8f46bb0e5bae75`. The relevant
contract sources are unchanged from the original review at `2241930`.

### 2.1 Starting point

| Current behavior | Consequence for this release |
| --- | --- |
| [IssuanceManagerStorage](../../src/storage/IssuanceManagerStorage.sol#L201) indexes one class per `SecurityClass` type (`classIdByType`). Class ID zero [clears an assignment](../../src/storage/IssuanceManagerStorage.sol#L379). [Printer creation](../../src/storage/IssuanceManagerStorage.sol#L700) selects a class by type and auto-creates one via `_getOrCreateClassId` when unset. | A type such as Common cannot distinguish two legal classes. Preserve IDs, disable auto-creation in governed mode, govern `updateSecurityClass`, add explicit selection and reconcile unassigned printers. |
| [ShareExtension](../../src/storage/extensions/ShareExtension.sol#L113) and [ShareExtensionV3](../../src/storage/extensions/ShareExtensionV3.sol#L81) describe special rights, `authorizedShares`, `votesPerShare` and conversion terms across `classData`, `seriesData` and `extensionData`. [ShareExtensionLogic](../../src/storage/extensions/ShareExtensionLogic.sol#L181) adjusts V3 layer display terms only, rescales `authorizedShares` automatically and shifts `originalIssuePrice` and `conversionPrice` together. | No current contract enforces authorizations or rewrites the register for a split, and `recordStockSplit` does not model asymmetric conversion adjustments or `Capped(0)`. Use governed values for enforcement and presentation; decouple or update display sync. |
| [LET](../../src/LedgerEntryToken.sol#L147) supports several mint and assignment paths and has no burn function (`recordBurnLegalOwner` is unused). [`assignCert`](../../src/LedgerEntryToken.sol#L214) rejects a positive reservation, but `_setLegalOwner` returns early when `from == to`. `safeMint` and `safeMintFromAndAssign` still call `_safeMint` before recording lot details. An admin can directly void or reinstate a lot without checking `unitsReserved` or prior void status. | Preserve the stronger reservation check, reorder `safeMint` and `safeMintFromAndAssign` ahead of `_safeMint`, notify on same-owner `assignCert` updates, tighten direct admin mutators and track every change in quantity, legal owner or live status. |
| [Raw units and effective units](../../src/storage/LedgerEntryTokenStorage.sol#L1072) differ because the effective getter adds attributed scrip backing. [`executeScripifyCert`](../../src/storage/IssuanceManagerStorage.sol#L1139) currently deposits to the vault before decreasing raw certificate units. | Sum raw active units and the pool once, all in 18-decimal underlying units. Reorder deposit accounting so raw decrease precedes vault increase and `onVaultSync` precedes scrip minting. |
| [Primary deals](../../src/storage/DealManagerStorage.sol#L159) mint directly into `DealManager` custody at proposal (with no `unitsReserved` and no open-escrow counter). [Minimum-raise rounds](../../src/storage/RoundManagerStorage.sol#L778) bind commitments before [settlement mints](../../src/RoundManager.sol#L525) across every bound printer, reading payment-token `decimals()` live. | Model pending primary certificates, company treasury stock and unminted obligations separately; freeze per-agreement `committedUnits` and cached decimals at `markMinimumMet`. |
| [BorgAuth](../../src/libs/auth.sol) lets role 200 pass owner and admin checks, and deploying factories permanently retain `OWNER_ROLE` (99). [CyberCorp](../../src/CyberCorp.sol#L72-L83) stores manager pointers in plain sequential slots with no `__gap`. [DealManager](../../src/DealManager.sol#L363-L385) exposes `onlyOwner` setters for `dealRegistry`, `corp` and `issuanceManager`. | Store governance state in a new ERC-7201 namespace on `CyberCorp`, store the board separately and check the exact `GovernanceManager` (never `onlyOwner`) on all governed operations, upgrades and manager setters. |
| [The upgrade model](../../docs/reference/upgrade-model.md) includes company UUPS proxies and older shared beacons. Only `CyberCorp` and `IssuanceManager` expose public `upgradeFactory` getters; `DealManager` and `RoundManager` keep `upgradeFactory` in unstructured storage. | Verify installed proxies, beacons, linked libraries and bound factories (reading `DealManager`/`RoundManager` storage slots where needed). Only compatible v5 stacks enter §4.2. |

### 2.2 EIP-170 bytecode headroom

The original measurements used `2241930`, solc 0.8.28, `via_ir = true` and `optimizer_runs = 15`.

| Contract / Linked Library | Runtime Size (bytes) | Free of 24,576 B | Implication |
|---|---:|---:|---|
| `LedgerEntryToken` | 24,417 | **159** | At the 24,576 B limit. Extract view and legend helpers into a linked library before adding hooks or split locks. |
| `LedgerEntryTokenStorage` | 23,671 | **905** | Keep the notification as small as `_notifyHolderTracker` and gate custody transfers in `processTransfer`. |
| `IssuanceManagerStorage` | 24,376 | **200** | At the limit. New `IssuanceManager` logic (multi-class selection, split vault batching, commitment views) belongs in a separate linked library or external per-company module. |
| `IssuanceManager` | 17,940 | **6,636** | Room for thin wrappers calling a new module or linked library, plus a `printersLength()` getter. |
| `RoundManager` | 24,451 | **125** | At the limit. `RoundManagerStorage` (~1,500 B free) is also tight once `splitEpoch`, per-agreement `committedUnits` and commitment hooks are added; extract split/commitment helpers into a linked library if needed. |
| `DealManager` / `DealManagerStorage` | 22,517 / 10,970 | 2,059 / 13,606 | Gate `setIssuanceManager`, `setCorp`, `setDealRegistry`, `splitEpoch`, open-escrow tracking and offer cancellation via linked storage libraries. |
| `CyberCorp` | 16,357 | **8,219** | Comfortable room for ERC-7201 governance pointers and governed-mode gates. |
| `CyberCorpFactory` / `PumpCorpFactory` | 20,221 / 20,775 | 4,355 / 3,801 | Share a library helper across factories rather than duplicating formation wiring. `MetaDAOFactory` and `ParentCoFactory` stay outside this release (§4.1, §11). |

Measure runtime and creation bytecode in CI with production settings, including libraries.
Target two new company proxies. Move logic into linked libraries if necessary. If the design still
exceeds the runtime limit, return to the owner before adding another proxy.

## 3. Invariants

These apply to every activated company. The matching acceptance cases are in §7.

| ID | Required behavior |
| --- | --- |
| I1 | Each capped legal series stays within its authorization across all of its printers. |
| I2 | Each capped class stays within its authorization across all series and direct class holdings. |
| I3 | The ledger counts each underlying unit once. Secondary transfers, scripification and redemption conserve units. Repeated notifications are idempotent. |
| I4 | Pending primary certificates (including any held by a historical escrow manager) and company treasury shares consume capacity without votes. A binding issuance reservation becomes minted usage exactly once. Existing secondary reservations never consume fresh issuance capacity. |
| I5 | Every active scope has an explicit declaration. No declaration, reduction or reclassification leaves used capacity above a cap. |
| I6 | Only the company's `GovernanceManager` may execute governed changes under the policy already in force. BorgAuth role changes, role adapters and the deploying factory's retained `OWNER_ROLE` grant no governed powers. |
| I7 | A split preserves the approved economics, holder records and vault backing. During the rewrite the class is locked and only validated split writes are possible. Mid-split reads never underflow or expose mixed-scale totals for issuance or voting, and zero-raw / zero-claim live lots are not auto-voided. |
| I8 | Each eligible unit contributes once per required electorate at a closed record date, strictly from unit balances and governed unit/conversion ratios (never capital accounts or fluctuating profit shares; `GOV-001`). One holder can participate in several independent electorates. An empty eligible electorate (`totalEligibleWeight == 0`) never passes a holder requirement. |
| I9 | Every approval identifies its authority, company, exact action, context, deadline and single use. Changes of governing body or policy invalidate pending approvals. Permitted consent withdrawals reverse weight once and permanently block replay (`GOV-008`). Offchain-signed unit/price authorizations bind `splitEpoch` (`OPS-001`). |
| I10 | Existing v5 companies can leave the feature inactive. Installation preserves their operations and storage. A partial backfill cannot authorize issuance under the new rules or supply a voting snapshot. |
| I11 | Activation requires company authorization and incoming board acceptance. Every upgrade retains both company authorization and the applicable published reference check. |

## 4. Two ways to activate

```mermaid
flowchart TD
    New[New company] --> Form[Create managers and initial register]
    Existing[Existing company] --> Check{Compatible v5 stack?}
    Check -->|No| Stay[Keep current deployment]
    Check -->|Yes| Install[Company approves installation]
    Install --> Sync[Reconcile lots, pools and commitments]
    Form --> Setup[Confirm caps, rights, policies and board]
    Sync --> Setup
    Setup --> Ready{Complete and accepted?}
    Ready -->|No| Pending[Remain pending]
    Ready -->|Yes| Active[Activate both managers together]
```

### 4.1 New companies

Use a shared formation helper across supported factory paths (`CyberCorpFactory` and `PumpCorpFactory`).
Preserve existing ABI entry points and add an explicit configuration path for the new fields.
Preserve existing deployment approvals. Register the new `CapitalizationManagerFactory` and
`GovernanceManagerFactory` in `FactoryDeploymentLib.requireNamespaces`, include the governed
formation configuration hash in `computeDeploymentSalt` and bind the initial class and series
mappings, caps, voting rights, policies, board and both manager addresses to the company-approved
formation configuration. `MetaDAOFactory` and `ParentCoFactory` (which bypass
`FactoryDeploymentLib` namespaces and use the legacy escrow allowlist) stay outside governed
formation in this release (§11).

The board accepts the exact configuration before activation. Record the initial authorization for
founder issuance — including its exact scope, unit cap, target recipient/offer/round and single-use
deadline or same-transaction bound — in that configuration. It cannot be reused for later
amendments. An empty electorate never counts as unanimous approval.

[CyberCorpFactory](../../src/CyberCorpFactory.sol#L324) (`deployCyberCorpAndCreateOffer`,
[`deployCyberCorpAndCreateRound`](../../src/CyberCorpFactory.sol#L418)) and
[PumpCorpFactory](../../src/PumpCorpFactory.sol#L364) (`deployCyberCorpAndCreateOffer`, currently
WIP/unused, and [`deployCyberCorpAndCreateRoundFor`](../../src/PumpCorpFactory.sol#L459)) can
combine formation with an offer or round. Bind the governed formation config hash into a new
`RoundSupplementalData` EIP-712 type for formation-with-round paths so parameters cannot be
substituted or squatted. Complete the required setup and acceptance before the first obligation in
the same transaction, or defer that operation while the company is pending. Start tracking balances,
commitments and voting checkpoints at the first relevant event.

### 4.2 Existing v5 companies

Adoption is optional. Installing code, building opening balances and activating governance are
distinct operations. One coordinated release can require several company transactions.

1. **Verify eligibility.** Pin a chain and block. Read the actual company and manager proxies,
   LET and scrip beacons, implementations, linked libraries and references from each bound factory.
   Because `DealManager` and `RoundManager` do not currently expose public `upgradeFactory()` getters,
   verification tooling reads their unstructured storage slot (`STORAGE_POSITION + 1`) directly
   (and upgrades may add getters plus `IssuanceManager.printersLength()`). Check supported v5 builds,
   including minors such as [DealManager 5.1](../../src/DealManager.sol#L80) and
   [RoundManager 5.2](../../src/RoundManager.sol#L76). Verify the configuration without a
   RoundManager separately. Check completion of [existing LET migrations](../../docs/how-to/upgrade-a-cybercorp.md#3-prepare-the-upgraded-let-contracts).
   Reconcile onchain printer lists with historical managers, outstanding agreements and offchain
   records. Note that `IssuanceManager` currently has no printer-adoption path and `CyberScrip` has
   no `updateIssuanceManager` (scrip vault state lives on the historical `IssuanceManager`), so any
   live printer whose `printer.issuanceManager()` is a historical manager requires an explicit
   historical-manager upgrade and vault reconciliation path — or blocks activation until migrated.
   Unknown bindings, unsupported vault layouts or incomplete coverage block activation.
2. **Install inactive.** The company approves compatible reference upgrades and deploys its two
   proxies. Preserve existing storage, roles, IDs, ownership, agreements, transfers and redemption.
   Keep the new features dormant until dependencies are present. Support LET beacon and
   IssuanceManager installation in either order on the supported v5 baseline. Do not reinitialize
   existing proxies or change a shared legacy beacon.
3. **Attach and count.** For each printer attach the hook through its IssuanceManager, register the
   verified class and optional series, snapshot `target = totalSupply()` and seed pool assets once.
   Process `tokenByIndex(i)` in bounded, resumable batches with a monotonic cursor. Reconcile raw
   units, legal owners, void status (`securityStatus != Void && legalOwner != address(0)`, never
   `liveCounted`), secondary reservations (`unitsReserved(tokenId)` across **all** lots, including
   voided ones, to seed per-printer `totalUnitsReserved`), open primary escrows (on `DealManager`
   and any historical escrow managers), met-minimum round commitments and voting balances by lot.
   New changes use the same idempotent updates during backfill. Current v5 LET has no burn entry
   point so `_allTokens` is strictly append-only (`tokenByIndex(i) == i`); preserve that invariant
   (any future burn path would trigger `ERC721Enumerable` swap-and-pop and must be blocked during
   backfill and splits, or restart affected coverage). The hook must cover new printers and lots
   created during preparation.
4. **Reconcile.** Independently check balances and supply at a common block, including historical
   printers, escrow, pool backing, partly tokenized positions, unminted commitments and open offers.
   Confirm the legal mapping and charter declarations. A zero-token printer still needs pool and
   obligation checks. Mark incomplete views pending. Existing holder tallies remain separate.
5. **Activate atomically.** Under the existing company authority, propose the exact initial configuration.
   Require incoming board acceptance. Recheck inventory version, coverage, current usage, declarations,
   policy and manager bindings at activation. Use maintained totals and completion counters so the final
   call is bounded. Failed checks leave the feature pending and retryable. Publish the opening voting
   baseline and enable caps and governance together. Never invent historical votes before this point.

Companies that never opt in keep v5 behavior. A printer without a hook makes no new external calls.
An attached printer must send changes even before activation. During preparation, the existing rules
continue to govern operations. Do not present partial accounting as enforced limits.

## 5. Design

### 5.0 Two managers per company

```mermaid
flowchart TD
    Board[Board Safe or EOA] -->|Approves| GM[GovernanceManager]
    Owners[Registered stockholders] -->|Votes or consents| GM
    Corp[CyberCorp] -->|Board and manager addresses| GM
    GM -->|Approved cap changes and splits| CM[CapitalizationManager]
    GM -->|Approved board change| Corp
    DM[DealManager] --> IM[IssuanceManager]
    RM[RoundManager] --> IM
    RM -->|Issuance commitments| CM
    IM -->|Mint and update| LET[LedgerEntryToken]
    IM -->|Pool and class changes| CM
    LET -->|Lot changes| CM
    CM -->|Owner and unit changes| GM
```

| Component | Responsibility |
| --- | --- |
| `CyberCorp` | Store `governingBody` (board, LLC manager or general partner), `pendingGoverningBody`, `capitalizationManager`, `governanceManager` and activation state in a new ERC-7201 namespace (`GOV-002`). |
| `CapitalizationManager` | Own the legal groupings used for enforcement, both charter-level cap books, lot and vault totals, issuance reservations, conversion ratios and split state. |
| `GovernanceManager` | Own policy, execution modes, voting ratios, historical checkpoints, proposals, written consents (and permitted withdrawals), governing-body approvals, nonces and execution. |
| `IssuanceManager` and LET | Preserve the existing register, printer IDs, class metadata, custody, legal ownership, holder accounting and scrip vault. Notify the managers of authoritative changes. |
| `DealManager` and `RoundManager` | Preserve agreements and settlement, report relevant obligations and check split state and epochs. |

Deploy each manager as a company-bound ERC-1967 UUPS proxy through dedicated reference factories
(`CapitalizationManagerFactory` and `GovernanceManagerFactory`) that implement `IDeploymentNamespace`
and join `FactoryDeploymentLib.requireNamespaces`. Initialize once. Because `CyberCorp` uses plain
sequential storage slots with no `__gap`, place all new `CyberCorp` fields in an ERC-7201 namespace;
append new manager/printer fields to the existing `keccak256("cybercorp.*.storage.v1")` structs.
Keep the existing per-company co-approval model. The company authorizes an upgrade and its bound
factory must publish that exact implementation. Apply both requirements to the new managers and
preserve existing checks for core proxies and issuance beacons. Publication alone changes no company.

### 5.1 Authorized supply and ledger accounting

#### Legal identity and cap storage

Keep existing `IssuanceManager` class IDs and add explicit creation and assignment by `classId`.
Allow multiple classes with the same `SecurityClass` enum. Disable `_getOrCreateClassId`
auto-creation in governed mode and govern `updateSecurityClass` alongside `defineSecurityClass` and
`setPrinterClass` (since `updateSecurityClass` can mutate `classType` and `classData`). Keep
`classIdByType` as a compatibility default only where unambiguous. The eight-argument
`createCertPrinter` path — used internally via `CyberCertData` by `DealManager.proposeAndSignNewCertsDeal`,
`RoundManagerStorage.createRound`, `CyberCorpFactory.deployCyberCorpAndCreateOffer` and
`PumpCorpFactory.deployCyberCorpAndCreateOffer` — must use an approved, unambiguous governed
mapping for active companies or be paired with explicit `classId`/`seriesId` overloads. Never infer
legal identity from a symbol, enum or display name.

Give each legal series a stable company-scoped `seriesId` and one parent class. Every active printer
maps to exactly one nonzero class and optionally one series of that class. Multiple printers for one
series share one allowance and one set of voting terms. Class-only holdings count directly toward
their class. Register new printers before the first mint. A governed reassignment moves current usage
and obligations atomically, checks destination limits and checkpoints the changed membership.

The **only authoritative cap storage** is on the company's `CapitalizationManager`. Illustrative
storage for the two books follows. All quantities use the existing 18-decimal underlying unit scale.

```solidity
enum CapStatus { Undeclared, Uncapped, Capped }

struct SupplyCap {
    CapStatus status;
    uint256 authorized;
    uint256 outstanding;
    uint256 reserved;
}

mapping(uint256 classId => SupplyCap) internal classCaps;
mapping(uint256 seriesId => SupplyCap) internal seriesCaps;
```

- `Undeclared` is a setup state. It blocks activation for an in-scope security.
- `Uncapped` is an explicit choice. Other applicable limits still bind.
- `Capped(0)` permits no issuance. A positive cap includes existing usage.
- After activation only `GovernanceManager` can call `declareClassCap` or `declareSeriesCap`
  to raise, lower or remove a limit. Check usage again at execution. Emit `AuthorizedUnitsChanged`
  with scope, old and new declarations and the approving proposal.

#### Count each unit once

```text
printer units     = sum of raw units on non-void lots + pool.totalAssetsWad
scope outstanding = sum of covered printer units
scope used        = outstanding + reserved for binding, unminted issuance
scope available   = authorized minus used                           (capped scopes)
effective room    = smallest remaining amount across applicable capped scopes
```

Here `outstanding` means ledger units counted for authorization. It includes pending primary
certificates, which views must identify separately from issued voting stock. Sum each printer
once per scope. Never add both a series subtotal and its printers to the same class. If every
applicable scope is uncapped, report `Uncapped` explicitly. Return readiness and status alongside
`authorizedUnits`, `outstandingUnits`, `reservedUnits` and `availableUnits`. Do not show available
capacity during incomplete backfill or a split.

For example, a class has 5 million authorized and 4 million used. Its Series B has 3 million
authorized and 1 million used. With no other commitments the company can issue 1 million more
Series B units. A request for 1.5 million fails the class check.

| Change | Accounting rule |
| --- | --- |
| Mint, assign, update details or reinstate | Apply the raw unit delta and check both limits on any increase. A duplicate status notification changes nothing. |
| Primary subscription | Count escrow LETs at mint. Delivery changes voting eligibility without adding units. Release capacity on actual terminal void, never on a request alone. Provide a clean teardown path for externally-voided `PENDING` deals (current `refundVoidedDeal` reverts `EscrowNotPaid` on `PENDING`, `TODO(#142)`) so terminally voided primary escrows do not strand capacity. |
| Binding minimum-raise allocation | Because `RoundManagerStorage.allocate` mints full `units` on every printer in `round.certPrinter` and reads payment-token `decimals()` live, `markMinimumMet` (which already iterates `committedIds`) must cache `paymentDecimals`, compute and store exact per-agreement `committedUnits[agreementId]` and reserve the **sum of per-agreement `committedUnits`** per affected printer (multiplying scope usage if multiple printers share a class/series, and avoiding the rounding-dust leak from reserving `floor(committedTotal / pricePerUnit)`). Convert each agreement's exact stored `committedUnits` to minted usage in `settle` and release it once on an allowed refund or cancellation. Preserve existing expiry and refund rules. Ordinary post-met `allocate` on uncommitted EOIs and `RoundType.FCFS` `submitEOI` consume remaining available cap directly. |
| Secondary trade or control agreement | Existing `unitsReserved` encumbers issued units (via `SecondaryTradeStorage` or direct admin calls). Track its per-printer aggregate separately for splits. No new issuance capacity is consumed. Decrease the seller lot before minting the buyer lot. |
| Scripify or redeem | Reorder `executeScripifyCert` so `certificate.updateCertificateDetails` (raw decrease) runs before `_depositCertScripUnits` (vault increase), and `onVaultSync` runs before `ICyberScrip.mint` (which invokes `transferRestrictionHooks`). On redemption, report the vault decrease before the raw increase. Do not expose temporary capacity to another issuance. Upgrade scrip ratio math to `Math.mulDiv` with nonzero-output guards (`scripAmount > 0` on deposit; `units > 0` on redemption and forced burn so small burns cannot destroy scrip while stranding `totalAssetsWad`). A forced burn checks `isPrinter(certAddress)` and reduces vault usage by the actual underlying withdrawal. Strengthen `executeSetScripRatio`'s `ScripOutstanding` guard to require both `totalSupply() == 0` and `pool.totalAssetsWad == 0`. |
| Void, burn or reclassify | Remove only the affected live units. Keep surviving pool assets counted. Move all applicable obligations with their legal scope or refuse the change. |

A [partly tokenized position](../../docs/webapp/captable.md#draft-positions-and-tokenized-units)
needs reconciliation. With 1,000 authorized, 800 issued and only 300 onchain, company-wide room is
200. Do not display the ledger's 700 as charter capacity. Require full coverage for a company-wide
claim. If unrepresented issuance remains, keep that scope pending until reconciled. Do not import
an offchain total that includes units already represented by LETs.

#### Integration points

- Add a thin `onLotUnitsChange(tokenId, legalOwner, liveUnits)` notification to
  `LedgerEntryTokenStorage`. Use the registered printer caller as the key. Diff against the previous
  owner and raw live units for that lot, computing liveness directly from
  `securityStatus != Void && legalOwner != address(0)` (never `s.liveCounted[tokenId]`, which is
  `false` on un-backfilled printers). Reorder `safeMint` and `safeMintFromAndAssign` so `recordMint`
  and `recordMintFromAndAssign` run **before `_safeMint`** (matching `safeMintAndAssign` and closing
  the remaining Hexens MTLX1-31 gap so `onERC721Received` callbacks never observe transient freed cap
  room). Notify explicitly in `recordAssign` even when `from == to` (where `_setLegalOwner` returns
  early before `_notifyHolderTracker`), and cover `recordMint`, `recordMintAndAssign`,
  `recordMintFromAndAssign`, `updateCertificateDetails` (passing `liveUnits = 0` or reverting if the
  lot is voided), `_setLegalOwner`, `recordVoidLegalOwner` and `recordUnvoidLegalOwner`. Note that
  `LedgerEntryToken` currently has no burn entry point (`recordBurnLegalOwner` is unused); any future
  burn path must notify `0` and preserve backfill/split enumeration safety. Tighten direct admin
  mutators: `unvoidCert` must require `isVoided(tokenId)` (preventing accidental status corruption on
  live `Unassigned` lots), `voidCert` must be strictly idempotent and forbid (or explicitly reconcile)
  lots with `unitsReserved > 0`, and `increaseUnitsReserved` must reject voided lots. A custody move
  alone has no voting effect.
- Keep `setCapitalizationManager` on LET restricted to the exact IssuanceManager (never `onlyAdmin`
  and never detachable once governed mode is active). Wire new printers through
  `executeCreateCertPrinter`. Report absolute vault totals via `onVaultSync` and class changes via
  `onPrinterClassChanged`. Track every increase and decrease in secondary reservations, including
  direct LET operations. Count raw `getActiveCertificateDetails` only.
- Forward owner and quantity changes to `GovernanceManager` in the same transaction. Preserve
  `HolderLimitTracker`, holder tallies and the stronger `CertificateReserved` refusal on assignment.
  Revert the entire change on an active accounting failure.
- Keep `SeriesTerms.authorizedShares` for ABI and historical display compatibility. The renderer,
  indexer and webapp read declared limits from `CapitalizationManager`. Label historical metadata
  as such. Editing `classData`, `seriesData` or `extensionData` (across both legacy `ShareExtension`
  and `ShareExtensionV3` layers) cannot amend a charter limit or vote.

**Charter caps vs. board issuance mandates (deferred to v1.1; `CAP-002`).** `CapitalizationManager`
enforces **charter-level** authorized supply (for example, 10 million authorized vs. 5 million
outstanding). It does not in v1 enforce board-delegated officer issuance allotments (for example,
authority to issue up to 1 million shares at a minimum of $2 through December 31). Granting officer
issuance authority does not reserve charter capacity unless expressly requested. Standing officer
mandates (tracking allotment usage, expiry and officer-confirmed or onchain pricing conditions) are
deferred to a v1.1 module so v1 stays focused on charter-level issuance discipline without introducing
price-oracle complexity across direct mints, deals and rounds.

### 5.2 One approval process for corporate actions

A policy names the action and affected securities, who may propose it, whether the governing body
must approve, a list of holder written-consent requirements, consent withdrawal and finality rules
(`GOV-008`), and an **execution mode** (`OPS-002`). **Every listed requirement must pass.** The
active policy determines the required groups. The proposer supplies the intended action; creating a
proposal grants no authority, and proposal storage and electorate lists are bounded against DoS.
The following illustrates possible configurations, subject to the company's governing documents and
counsel review.

| Core action | Example approval policy |
| --- | --- |
| Raise, reduce or remove a cap | Governing body, combined majority and affected class approval (default execution: `OfficerConfirmed`) |
| Create or amend a class or series, or reassign a printer | Governing body and affected holders |
| Forward or reverse split | Governing body and the specified holder groups |
| Compound action (e.g., split with cap amendment) | Union of all applicable policies' requirements (`GOV-006`) |
| Replace the governing body | Holders under the current election rule (execution: `Immediate` only) |
| Amend policy or voting rights | Governing body and affected holders under the existing rules |

**Compound actions (`GOV-006`).** Where one transaction combines multiple governed actions (for
example, a stock split that also amends authorized shares), resolve the **union** of every
applicable policy's requirements under the rules already in force. Deduplicate identical
requirements so an electorate is counted once, while keeping distinct class/series votes and higher
thresholds intact. Implement this for explicit compound actions (such as split-with-cap) rather than
an arbitrary multicall policy compiler. Mechanical adjustments already provided for in approved
conversion terms do not trigger a separate charter-amendment vote.

Manager replacement, protocol upgrades (all six company upgrade entry points — `CyberCorp`,
`IssuanceManager`, `DealManager` and `RoundManager` `_authorizeUpgrade`, plus
`upgradeCertPrinterBeaconImplementation` and `upgradeScripBeaconImplementation` — and both new
managers' `_authorizeUpgrade`), `CyberCorp` manager setters, `DealManager.setIssuanceManager` /
`setCorp` / `setDealRegistry` and `IssuanceManager` class/printer/hook wiring have explicit
administrative policies and retain applicable reference checks. A proposal cannot select a weaker
rule by changing its label. Resolve the action from the allowed target, operation and affected
scopes. Preserve the existing authority for ordinary operations within limits.

```mermaid
flowchart TD
    P[Propose exact action] --> Policy[Resolve current policy and record date]
    Policy --> Board[Collect required governing-body approval]
    Policy --> Votes[Count each required written-consent electorate]
    Board --> Check{All requirements met?}
    Votes --> Check
    Check -->|No at close| Fail[Defeated]
    Check -->|Yes| Mode{Execution mode satisfied?}
    Mode -->|Pending filing or timelock| Wait[Remain approved, old state holds]
    Mode -->|Ready| Valid{Still valid at execution?}
    Valid -->|No| Stop[No execution]
    Valid -->|Yes| Execute[Consume approvals and apply once]
```

1. **Propose.** Check policy-defined proposer eligibility and assign a unique proposal ID. Bind the
   exact action, affected scopes, policy version, record date, election rules, thresholds,
   `allowWithdrawal` / finality settings, execution mode, supporting document hash, consent close
   and execution deadline. Written consent is the sole native holder procedure for v1 (`GOV-008`);
   direct holder calls and relayed EIP-712 signatures are two delivery rails for the same consent.
   Define cancellation rules per policy (e.g., proposer or governing-body cancellation before close,
   or governing-body cancellation of an unexecuted `OfficerConfirmed` action if an offchain filing is
   rejected); an outgoing governing body may never cancel a holder governing-body replacement
   proposal.
2. **Approve.** Accept direct calls from the registered governing body, direct holder consent calls
   and batched EIP-712 written consents. Support EIP-1271 contract wallets, including Safes: validate
   `isValidSignature` at submission and record the consent immediately under the holder's
   participation record so later Safe signer rotation does not silently un-cast a recorded consent.
   Allow holders to revoke unused offchain consent nonces onchain (`invalidateNonce` / nonce
   increment). When `allowWithdrawal` is enabled at proposal creation (`GOV-008`), a consenting
   holder may also withdraw an already-counted consent prior to finality by authenticating in the
   same capacity — reversing their weight once and permanently marking the withdrawn consent
   consumed so the old signature cannot be replayed. Once a proposal reaches finality, an execution
   delay never reopens voting, and an officer may never delete another holder's consent. A document
   hash records evidence and never satisfies a required holder vote by itself.
3. **Decide.** Count each electorate separately under §5.4. Direct calls and relayed EIP-712
   consents for the same holder and requirement share one participation record. A proposal with
   outstanding requirements remains pending until close, then fails if any requirement is unmet. A
   governing-body-only action needs no holder tally. Holder-only actions need no governing-body
   signature.
4. **Execute (`OPS-002`, `TRUST-002`).** Each policy selects one execution mode:
   - `Immediate`: permissionless execution as soon as all requirements are final (mandatory for
     holder-only governing-body replacement so an officer cannot stall it).
   - `Timelock`: permissionless execution after a configured delay past finality.
   - `OfficerConfirmed` (recommended default for actions requiring an offchain filing such as a COI
     amendment): any currently authorized officer (or successor officer) calls `execute` once the
     approved filing is effective, with no separate vote on the merits. Existing limits remain in
     force until execution. This is an explicit trust assumption (`TRUST-002`): the contract relies
     on the officer's confirmation that the offchain filing took effect.
   At execution, recheck authority, expiry, policy version, `governanceEpoch`, required results,
   current scope, live cap/usage invariants and operational preconditions (handling concurrent passing
   proposals deterministically against live state). Consume the approved proposal atomically with the
   exact call. A split approval starts one identified split whose bounded steps may then be completed
   permissionlessly. Cancelled, expired, invalidated or consumed proposals cannot execute.

Apply the [attestation binding guideline](../../specs/analysis/attestation%20binding%20rule.md)
(draft). Bind the chain and verifying manager in the EIP-712 domain, company, signer and capacity,
`governanceEpoch`, proposal ID, `actionType`, target, value, calldata hash, consent document hash,
rule snapshot, consent choice and requirement ID as applicable, single-use nonce and nonzero expiry.
Check role authority at use and holder eligibility at the record date. Governing-body, governance
authority or policy rotation advances the epoch in constant time. A rule amendment uses the old
rules to pass. It cannot change a historical tally.

**Optional v1 / v1.1 governance extensions (not in core v1 unless explicitly opted in):**
- **Designated investor veto (optional for v1 if launch customers require it, otherwise v1.1;
  `AUTH-002`).** Add an optional `designatedApprover` address requirement on specified policies,
  paired with a meta-rule that weakening or removing that policy requires consent from the same
  `designatedApprover` (so the protection cannot be amended away immediately before the action).
- **Optional meeting-result certifier (deferred to v1.1 by default; narrow D9 exception; `GOV-007`,
  `TRUST-003`).** If later enabled as an opt-in module, a company may appoint a secretary,
  inspector, counsel or Safe to certify a meeting result (identifying company, exact proposal,
  result, meeting date and supporting record hash, single-use per requirement, leaving all other
  requirements intact). Required guardrails if ever shipped: off by default; procedure fixed at
  proposal creation so a failed consent solicitation cannot switch to certification; native approval
  under existing rules to appoint, replace or expand the certifier (it can never certify its own
  powers); hard-forbid using the certifier for governing-body replacement or certifier changes (to
  prevent contested-election abuse by an outgoing board); and if permanent renunciation is offered,
  ensure neither upgrades nor recovery can restore it.

### 5.3 Class-wide forward and reverse splits

Split every printer in one legal class by the approved factor `n/d` with positive, unequal
integers. The approved action fixes the ratio, effective scope, exact resulting cap declarations
and one release-wide treatment of fractions (D6 / `CAP-004`). Splits do not automatically increase
authorization; a split that also amends authorized units is a compound action under §5.2 (`GOV-006`).

```mermaid
flowchart TD
    A[Approve split] --> B[Stop new obligations and clear existing ones]
    B --> C[Lock class and snapshot]
    C --> D[Validate projected results in batches]
    D --> E{All limits and economics valid?}
    E -->|No or officer abort| F[Abort before first rewrite and unlock]
    E -->|Yes| G[Apply bounded batches]
    G --> H[Verify totals and publish split]
    H --> I[Advance epoch and unlock]
```

1. **Prepare (`OPS-001`).** Prevent new offers, reservations, primary deals and commitments for the
   scope while existing obligations resolve. A governed `forceCancelOfferForSplit` must accept
   `LIVE`, `PARTIALLY_ACCEPTED` and `FULLY_ACCEPTED` offers — releasing only unused sell units or
   refunding unused buy consideration (zero immediate release when no free pool exists) and marking
   the offer `CANCELLED` so a later void of an accepted settlement in `_voidSecondaryTradeAgreement`
   releases its reservations instead of reopening the offer. Preserve accepted trades and their
   settlement or void terms. Reconcile paid primary deals and committed rounds under their existing
   terms. Primary deals do not use `unitsReserved` and `LexScrowStorage` has no open-escrow counter,
   so track open `PENDING`/`PAID` primary escrows per printer (or verify zero live lots held by
   `DealManager` and any historical escrow managers); note that perpetual (`expiry == 0`) `PAID`
   primary deals cannot expire and require settlement or mutual `signToVoid` before the lock. Do not
   rescale a live reservation or promise an early refund. Require zero unresolved primary escrows,
   zero committed round allocations and `totalUnitsReserved == 0` per printer before the hard lock.
   Webapp pre-split checklists and officer confirmations complement — but do not replace — onchain
   epoch binding for offchain-signed authorizations (see step 5 below).
2. **Lock.** `beginSplit` freezes membership, terms, cap changes and all ordinary lot or vault
   mutations, including direct `voidCert`, `unvoidCert`, `increaseUnitsReserved`,
   `decreaseUnitsReserved`, `updateCertificateDetails`, `scripifyCert`, `convertScripToCert`,
   `forceScripBurn` and **custody-only ERC-721 transfers** (enforced inside `LedgerEntryToken._update`
   / `processTransfer`, since custody moves bypass `_setLegalOwner`). Pin printer enumeration,
   supply, timestamps, pool assets, vault epoch, loss index and scale. Mark all related reads
   `splitInProgress`. Prevent new proposals on affected groups during the lock.
3. **Validate before writing & officer abort (`CAP-003`).** Walk all printers and lots with bounded
   cursors. Calculate each projected raw balance, vault position, holder fraction, conversion rate
   and class and series total. Check precision, redemption solvency, cap room and representable
   arithmetic. Lock dependencies for the duration. Because the class lock prevents creating a new
   governance proposal, the approved split resolution authorizes any active officer (or the
   governing body) to call `abortSplit` at any time **before the first certificate or vault economic
   write** — including if validation fails or an offchain filing is halted. `abortSplit` discards
   temporary state and lifts the lock with zero balance or vault mutations.
4. **Apply.** Once every projection passes, `processSplitBatch` advances monotonically over the
   frozen enumeration. Accumulate post-split totals separately against the approved target limits.
   Ordinary issuance is locked. Never compare a mix of old and rewritten units to the old cap. After
   the first write allow permissionless resumption, never `abortSplit` or partial cancellation.
   Preserve issue and acquisition timestamps and original extension data. Keep void lots void and
   rescale any reinstatable units (and `maxUnitsRepresented`) so later reinstatement uses the new
   denomination. A live lot is empty only if raw units and its surviving vault claim are both zero;
   **never auto-void 0-raw / 0-claim live lots during `processSplitBatch`** (doing so blocks
   self-redemption without recertification approval, per `AuditEconomicsScripVoid.t.sol`).
5. **Finalize & offchain signature epoch binding (`OPS-001`).** Bound work across printers as well
   as lots. Reconcile every cursor and projected total before a single activation switches the class
   to the completed balances, caps, rates, vault epoch and voting checkpoints. Record the ratio,
   policy, approval, start and end in `ClassSplitRecord` (avoiding collision with
   `ShareExtension.sol:136`'s `SplitRecord`). Advance `splitEpoch` for all affected printers, then
   unlock. Round and secondary/primary records use their creation epoch to refuse obsolete prices
   while preserving permitted cancellation and refund: on `RoundManager`, gate `submitEOI`
   (including `RoundType.FCFS` auto-allocate), `allocate`, `setCommitments` and `markMinimumMet`
   while preserving `reject` and `recallEOI`; on `DealManager`, gate `signDealAndPay`,
   `signAndFinalizeDeal` and `finalizeDeal` while preserving void and refund paths.
   **Offchain-signed authorizations (`PostOfferAuth` and `RoundSupplementalData`):** A creation-epoch
   check alone does **not** catch a relayed `PostOfferAuth` signed before a 1-for-10 reverse split
   and first submitted onchain afterward (it would be stamped with the new epoch at submission and
   sell 10× the intended value). Add `splitEpoch` to a new v2 EIP-712 `PostOfferAuth` (checked
   against `currentSplitEpoch(printer)`) and **reject legacy epoch-less `PostOfferAuth` signatures
   whenever `currentSplitEpoch(printer) > 0`**; apply the same epoch check to `RoundSupplementalData`
   and any other offchain-signed unit/price authorization. Pre-upgrade epoch-zero records and legacy
   signatures remain valid until the affected printer's first split, at which point all legacy
   pre-split signatures invalidate in O(1). Display-only `ShareExtensionLogic.recordStockSplit`
   synchronization operates only on V3 `ShareCertDataLayer` payloads, rescales `authorizedShares`
   automatically, shifts both `originalIssuePrice` and `conversionPrice` together (breaking
   asymmetric splits), uses unchecked multiplication and rejects `authorizedShares == 0`; decouple
   or update display sync so it never governs enforcement or blocks completion.

**Vault, fractional-unit and conversion rules (`CAP-004`).** Allow fractional units in 18-decimal
wad precision wherever governing documents and precision permit (one supported treatment for launch,
confirming lot-vs-holder aggregation and sub-wei residual handling under D6). Use full-precision
`Math.mulDiv` arithmetic, cancel common factors before multiplication and reduce rational rates
(and upgrade `executeScripifyCert`, `executeConvertScripToCert` and `executeForceScripBurn` to
`Math.mulDiv` with nonzero-output guards so compounded split ratios never overflow or burn scrip
for zero underlying units). Because `_vaultSharesOf` computes checked
`pool.lossScale - position.lossScale`, `processSplitBatch` must **stage rewritten positions into
`capturedEpoch + 1`** with `lossIndex = ONE` and `lossScale = 0`, leaving `pool.vaultEpoch`
untouched during batching so mid-split views never double-apply loss or underflow. For each current
vault position, including a claim on a void lot, materialize its effective claim at the captured
index and scale, rescale the claim and `maxUnitsRepresented` (and clear or rescale
`maxUnitsRepresented` on stale-epoch lots). At finalization, atomically bump
`pool.vaultEpoch = capturedEpoch + 1` together with the rescaled `totalAssetsWad`,
`totalNominalShares = totalAssetsWad`, `lossIndex = ONE` and `lossScale = 0` — retiring any
unvisited stale-epoch positions in O(1). Because `AuditScripRedemptionVsLotClaim.t.sol` shows
`sum(per-lot claims)` can be strictly less than `pool.totalAssetsWad`, rescale `pool.totalAssetsWad`
directly (never from the sum of claims) and verify `sum(rescaled claims) <= newTotalAssetsWad`,
preserving backing for circulating scrip including unattributed dust. Keeping wad-precision
fractional units avoids breaking full scrip redemption (`VaultWithdrawalExceedsAssets`) from coarse
whole-share rounding; reject any unrepresentable result during validation before rewriting. Keep
the strengthened `ScripOutstanding` guard (`totalSupply() == 0` and `pool.totalAssetsWad == 0`) in
the ordinary setter.

```text
new scrip tokens per underlying unit = old rate × d / n
new conversion rate                  = old rate × target split factor / source split factor
```

An unaffected side has factor one. A 2-for-1 preferred split with common unchanged turns a 1/1
conversion into 1/2. A 2-for-1 common split with preferred unchanged turns it into 2/1.
The voting calculation uses the resulting effective conversion terms at the record date.

### 5.4 Voting rights and written consents

Native holder voting in v1 uses **written consents only** (`GOV-008`) — delivered either by direct
holder transaction or relayed EIP-712 signature — and derives voting power strictly from **eligible
shares or units** (`GOV-001`). Capital accounts, contributions or fluctuating profit shares never
independently determine onchain voting weight. LLCs or partnerships requiring one vote per admitted
member can separate economic and governance units by issuing one nontransferable governance unit
per admitted voting member (issued on admission and cancelled on cessation), so an assignee of
economic rights does not automatically gain a vote. Webapp and counsel handle jurisdiction-specific
notice, delivery and calendar rules; contracts enforce the exact resolution, record date,
eligibility, weights, thresholds, deadlines, withdrawal rules and double-counting protection.

Use three familiar voting arrangements. A **series vote** selects one legal series. A **class
vote** includes every eligible series and direct holding in that class. A **combined as-converted
vote** pools selected securities in a specified target denomination. Eligibility and weight are
independent. A class vote may itself use conversion weights when its terms require them.

| Question | Configuration |
| --- | --- |
| Who participates? | Company-scoped class or series IDs and the action being decided. Include a holding once within a requirement even if membership overlaps. |
| How much does each unit count? | Direct votes per original unit, or conversion into a specified target followed by votes per target unit. |
| What passes? | A fraction of outstanding eligible voting power with an explicit comparison. A requirement expressly based on units counts eligible shares directly. |

**Voting ratios.** Store governed, versioned rules in `GovernanceManager`. Express votes per unit
as an exact numerator and positive denominator. Legal series inherit their class default unless
an override is set. A missing override means inherit. An explicit `0/1` means no votes. For a
given matter and electorate, resolve the first applicable rule in this order.

1. Series rule for this matter and group.
2. Class rule for this matter and group.
3. Ordinary series override.
4. Ordinary class default.

Allow a security with no general votes an explicit right on a particular matter. Keep conversion
terms in `CapitalizationManager` independent of voting ratios. Use the conversion rate once.
Do not multiply the direct source rate into an as-converted weight.

```text
direct votes       = eligible original units × direct votes per original unit
as-converted votes = eligible original units × target units per original unit × votes per target unit
```

Use the same scale for numerator and eligible denominator. Define supported rational precision
and validate bounds when configuring the rules. Preserve fractional weights when adding lots, and
compare thresholds with exact full-precision cross-multiplication (or a common denominator) rather
than per-lot rounding so splitting or merging certificates never changes voting outcomes. Reject
unsupported precision instead of silently changing the ratio. Compare fractions exactly. A strict
majority is greater than half, a two-thirds threshold may require at least two thirds, and unanimity
requires the full eligible amount. Reject an empty eligible denominator (`totalEligibleWeight == 0`
cannot pass any holder requirement, including unanimity). No independent quorum, proxy machinery or
votes-cast denominator is introduced in this release (`GOV-005`). Abstentions and unreturned
consents supply no affirmative weight and do not reduce the denominator.

**Record date.** Checkpoint legal-owner balances and total eligible units per printer using
binary-searchable timestamped checkpoints, with timestamped membership, voting rules, escrow
eligibility and conversion terms. Begin at formation or the completed v5 opening baseline. Use a
closed timestamp strictly before the current timestamp, outside every affected split window. Reject
pre-baseline and future dates. Changes after the date cannot change that tally. Read the registered
owner, never infer title from custody. Exclude unissued primary escrow (held by current or
registered historical `DealManager`/`RoundManager` addresses), treasury stock held by `CyberCorp`
itself and unminted reservations from both weight and denominator. Secondary reservations and
control agreements leave voting with the registered owner. Define the treatment of scrip under D8.

**Counting and withdrawal (`GOV-008`).** A holder may submit choices for multiple requirements in
one call. Key participation by proposal, requirement and registered holder. Tally independently,
including distinct choices where permitted. Direct calls and relayed EIP-712 written consents use
the same checks. Where `allowWithdrawal` is fixed on at proposal creation, a holder may withdraw a
counted consent before finality in the same capacity — reversing their weight once and permanently
burning the withdrawn consent against replay; an officer cannot delete another holder's consent,
and post-finality execution delays never reopen voting. Use binary-searchable checkpoints and
bounded printer/membership lists (`O(log N + #printers)`) so a submission never scans the company's
register.

| Example | Expected result |
| --- | --- |
| 100 ordinary units at 1/1 and 10 founder units at 10/1 | Each group has 100 of 200 votes. Neither passes a strict majority alone. |
| 100 preferred units convert into 150 common with one vote each | 150 combined votes. A separate preferred vote at 1/1 counts 100. |
| Preferred votes 60 of 100 in favor, common votes 41 of 100, conversion 1/1 | A pooled majority passes 101 of 200. Two separate required majorities fail because common did not pass. |

The existing [special voting rights](../../src/storage/extensions/ShareExtension.sol#L113) and
[series terms](../../src/storage/extensions/ShareExtension.sol#L143) (`votesPerShare` at
[L165](../../src/storage/extensions/ShareExtension.sol#L165), stored as 18-decimal metadata) inform
configuration and display. An extension update alone cannot alter effective voting power.

### 5.5 Governing body, holders and authority

Store a nonzero `governingBody` address on `CyberCorp` representing the address authorized to act
for the company's governing body — a board of directors, LLC manager or general partner (`GOV-002`).
A Safe, EOA or compatible executor can accept the appointment. Replacing a Safe signer and
replacing a director/manager are distinct legal acts; operational documentation and company
procedures must specify how the two stay in sync. While v1 requires a nonzero `governingBody` with
two-step acceptance, storage and policy interfaces should avoid hardcoding assumptions that block
direct member-managed LLC approvals (`governingBody == address(0)`) in a future release (§11).

The governing body approves actions assigned to it. Holders can approve replacement of the
governing body without an outgoing-body veto, cancellation right or officer execution stall
(`Immediate` execution). On a passed replacement proposal, `GovernanceManager` records the proposed
successor. Only that successor can accept the still-current appointment before expiry. Keep the
previous governing body active until acceptance, then retire its authority, clear pending state,
advance `governanceEpoch` and emit the change in one transaction. If the proposed successor does
not accept before expiry, the pending appointment lapses, the existing governing body remains active
and holders may pass a new replacement proposal.

After activation, use the exact company-bound `GovernanceManager` for declarations, class and
series creation, `updateSecurityClass` or reassignment, voting terms, split approval, policy
amendments, governing-body appointments and governed upgrades (with pre-rewrite `abortSplit`
explicitly authorized under the approved split resolution in §5.3). This explicitly covers all six
company upgrade entry points (`CyberCorp`, `IssuanceManager`, `DealManager` and `RoundManager`
`_authorizeUpgrade`, plus `IssuanceManager.upgradeCertPrinterBeaconImplementation` and
`upgradeScripBeaconImplementation`), both new managers' `_authorizeUpgrade`, `CyberCorp` manager
setters (`setIssuanceManager`, `setDealManager`, `setRoundManager`), `DealManager` setters
(`setIssuanceManager`, `setCorp`, `setDealRegistry`) and `LET.setCapitalizationManager`. Preserve
the active register, outstanding obligations and checkpoints on any supported replacement: replacing
`DealManager` must either require zero open primary escrows or preserve non-voting exclusion and
transfer exemptions for the retiring `DealManager`. Reject detachment or an unverified replacement.
Neither a BorgAuth role change, a role adapter nor the deploying factory's retained `OWNER_ROLE`
(99) independently authorizes those operations.

**Deferred operational roles (v1.1; `AUTH-002`, `TRUST-004`).** Specialized transfer-agent
record-administration roles and narrowly scoped security-council emergency powers (such as freeze
or recovery) are deferred to v1.1 to keep v1's privileged-role threat model and EIP-170 footprint
contained. Preserve clean extension points in `GovernanceManager` and storage namespaces so future
opt-in roles receive only company-chosen powers with explicit appointment, removal and succession
rules, never a general override of `GovernanceManager` under I6.

## 6. Delivery plan

One coordinated release, with separately reviewable implementation milestones. No intermediate
officer-editable cap release or temporary board attestation in place of a required vote.

| Milestone | Deliverable |
| --- | --- |
| 1 | Confirm charter choices, supported v5 builds and factories, storage layouts, library sizes and multi-class registry changes. |
| 2 | Build `CapitalizationManager`, LET notifications, vault synchronization, commitments and atomic dual-limit checks. |
| 3 | Build `GovernanceManager`, board activation, record-date checkpoints, configurable ratios, policy and voting. |
| 4 | Integrate proposal execution, Safe consents, stockholder board replacement and governed administrative operations. |
| 5 | Integrate class-wide split validation, resumable processing, epoch checks and presentation. |
| 6 | Wire formation factories, v5 upgrade scripts and company Safe batches. Update renderer, webapp, indexer and ABI consumers. |
| 7 | Complete §7, independent external-model reviews and release evidence for the exact implementation and supported builds. |
| 8 | Coordinate publication of the reviewed references and formation paths. Existing companies choose when to adopt. |

Preserve separate evidence for unit tests, integration acceptance, fork rehearsals, external
review, source merge, deployment and each company's activation. This plan grants no release
or transaction authority.

## 7. Acceptance tests

Run the same business cases on a fresh company and a populated, pinned v5 fork after upgrade.
The examples below are required future tests. No implementation results are claimed.

### 7.1 Formation and v5 adoption

- **I10–I11.** Exercise plain formation, formation with an offer and formation with a round across
  `CyberCorpFactory` and `PumpCorpFactory`. Verify `FactoryDeploymentLib.requireNamespaces`,
  formation-config salt binding and the updated `RoundSupplementalData` EIP-712 digest (rejecting
  substituted governance parameters). Refuse incomplete setup, an incorrect incoming board and an
  initial issuance above its approved limit. Verify founder issuance once, prove the deploying
  factory's retained BorgAuth `OWNER_ROLE` (99) cannot invoke governed operations, and verify the
  first stockholder's vote without a later transfer.
- Verify every supported v5 build and factory combination, including supported 5.x minors. Verify
  eligibility tooling reads `upgradeFactory` directly from `DealManager`/`RoundManager` storage.
  Exercise both installation orders, company Safe batches, interruption and retry. Verify a
  non-adopting company remains operational. Test the no-RoundManager path separately. Refuse
  mixed-major, unsupported, unresolved, historical-manager-printer (without vault/hook coverage) or
  incomplete stacks without scheduling changes to them.
- Compare storage layouts, implementation hashes, owners, custody, void flags, reservations
  (including any reserved units on voided lots), timestamps, extension data, holder counts,
  existing primary/secondary escrows, met-minimum commitments, redemption and balances before and
  after. Exercise an untouched holder, a printer without prior `backfillLookThroughTally`
  (`liveCounted == false`), a historical printer, a class-zero printer, live mints, transfers,
  duplicate notifications, a new printer during backfill and an interrupted batch. Compare the
  opening books to an independent same-block sum. Retry failed activation after resolving a missing
  mapping or insufficient cap. Reject record dates before the opening baseline.

### 7.2 Capitalization

- **I1–I5.** On direct `createCert*`, `assignCert` (including **same-owner `from == to` unit
  updates**, which must revert over the cap and update usage/checkpoints within it), details
  updates, round allocation, deal proposal and reinstatement, allow exactly the remaining room and
  refuse one extra raw unit. Prove `onERC721Received` callbacks during `safeMint` and
  `safeMintFromAndAssign` (including secondary-trade reissues) never observe transient freed cap
  room. Test independent series and class limits, two printers sharing a series, direct class
  holdings, multiple Common classes, refusal of `_getOrCreateClassId` auto-creation in governed
  mode, ambiguous 8-arg `createCertPrinter` refusal and a class move into an insufficient limit. A
  reserved lot still rejects assignment.
- Distinguish zero, uncapped and undeclared. Raise, lower to used capacity, refuse one below it
  and remove a limit under the active policy. Check events and all readers against the same book.
  Editing `classData`, `seriesData` or `extensionData` alone leaves rules unchanged.
- With 70 raw and 30 in the pool, assert 100 outstanding. At the cap, transfer, scripify (verifying
  raw decrease precedes vault increase and `onVaultSync` precedes scrip minting) and redeem without
  a transient failure. Reject zero-output scripify, redemption and forced-burn calls; reject
  `setScripRatio` when `pool.totalAssetsWad > 0` even if `totalSupply() == 0`. Test forced burn
  (including `isPrinter` check), duplicate void and unvoid, `unvoidCert` on a live `Unassigned` lot
  (must revert), `voidCert` on a reserved lot, `increaseUnitsReserved` on a voided lot,
  `updateCertificateDetails` on a voided lot, reissue followed by reinstatement, direct cancellation
  and refund. Fuzz sequences against the raw register and pool.
- Test two rounds competing for the final units, multi-printer rounds sharing one class/series
  (verifying `units × printerCount` consumption), mutable payment-token `decimals()` between
  `markMinimumMet` and `settle`, per-agreement `committedUnits` leaving zero residual dust in
  `reserved` after all settlements, partial settlement, ordinary post-met `allocate` and
  `RoundType.FCFS` `submitEOI`, a proposed cap reduction during commitment, expiry and exactly-once
  release. A pending primary certificate (and company treasury stock) consumes capacity and has no
  vote; closing the deal changes votes without consuming additional room; an externally-voided
  `PENDING` primary deal cleanly releases capacity once terminally voided in the registry. Secondary
  escrow leaves voting with the registered owner.

### 7.3 Voting and governance

- **I6, I8, I9, I11.** Test the examples in §5.4, a non-voting class, explicit zero versus inheritance,
  series overrides, a matter-specific protective right and an exact two-thirds threshold. Ten
  certificates with one share each at 1/10 must count the same as one ten-share certificate.
  Reject zero denominators, unsupported precision and an empty eligible denominator
  (`totalEligibleWeight == 0`, including unanimity). Verify both sides of a threshold and a tie.
  Verify unit-only voting (`GOV-001`): changing offchain or extension capital-account metadata
  without changing eligible units or voting terms leaves the tally unchanged.
- Exercise post-record-date transfers, custody-only transfers, same-timestamp changes, class moves,
  rate amendments, split windows, treasury shares held by `CyberCorp`, pending escrows held by a
  historical `DealManager` and permitted distinct consents in overlapping electorates. Reject a
  duplicate across direct consent calls and relayed EIP-712 signatures. Verify EOA and Safe
  (EIP-1271) consents (including Safe signer rotation after a recorded consent) and onchain consent
  nonce revocation. Test policy-enabled consent withdrawal (`GOV-008`): authenticated holder
  withdraws an already-counted consent prior to finality, weight reverses once, old EIP-712 consent
  cannot be replayed, an officer cannot delete another holder's consent, and finality locks the
  result despite an execution delay.
- Prove representative officer, manager, role adapter and factory calls (including `DealManager.setCorp`,
  `setDealRegistry`, `setIssuanceManager`, `IssuanceManager.updateSecurityClass`, all six company
  proxy/beacon upgrades and the deploying factory's BorgAuth `OWNER_ROLE` 99) cannot bypass
  `GovernanceManager`. Test proposer eligibility, policy execution modes (`Immediate`, `Timelock`
  and `OfficerConfirmed` — verifying an old cap holds until an officer or successor executes the
  exact passed action, and verifying governing-body replacement stays `Immediate` and cannot be
  stalled by an officer; `OPS-002`), compound split-with-cap proposals enforcing the union of both
  policies while deduplicating identical requirements vs. mechanical conversion adjustments needing
  no separate amendment vote (`GOV-006`), an outgoing governing body attempting to cancel a holder
  replacement proposal (must revert), expired pending governing-body acceptance leaving the
  existing body active and allowing a new replacement proposal, a prior governing body's pending
  approval after replacement, approval under the old policy for a policy amendment, concurrent
  passing proposals, expired and zero deadlines, changed action, voter, company, chain, document or
  requirement, cancellation and a second execution. Reject either missing company approval or a
  non-reference implementation for every upgrade.
- Run a full action. A governing body approves a cap increase, the combined consent passes, and the
  required class consent fails. The cap stays unchanged. In a new successful proposal, execute once
  under `OfficerConfirmed` and issue up to the new limit. Exercise holder governing-body replacement
  through incoming acceptance.

### 7.4 Splits and release evidence

- **I7.** Split two 40-unit lots at a 100 cap by 2/1. A fixed 100 cap must fail before any rewrite.
  An approved 200 cap (passing the compound union of split and cap-amendment requirements; `GOV-006`)
  must finish with 160 outstanding even though batch one would otherwise produce a mixed total of
  120. Resume after each batch. Test officer/governing-body `abortSplit` before the first rewrite
  (without a new proposal, cleaning temporary state, lifting the lock and leaving balances and
  vaults untouched; `CAP-003`) and refusal of `abortSplit` afterward. Bound validation, execution
  and finalization across lots and printers.
- Test a 1/10 reverse split under the wad-precision fractional rule (`CAP-004`), including two
  five-unit lots held by one owner and unrepresentable-result refusal during validation. Cover a
  vault with `lossScale > 0` across multi-batch rewrites (proving zero `_vaultSharesOf` underflow
  mid-split and post-split via `capturedEpoch + 1` staging), stale-epoch `maxUnitsRepresented`
  cleanup, a void lot with a claim, a live lot with zero raw units and a claim, a 0-raw / 0-claim
  live lot (proving it is **not** auto-voided), pool assets exceeding the sum of per-lot claims,
  post-split `scripifyCert` / `convertScripToCert` / `forceScripBurn` under compounded ratios
  (`Math.mulDiv`), reinstatement, repeated ratios and both directions of conversion. Check holder
  counts, timestamps, redemption solvency, vault backing, checkpoints and cap totals. Rerun both
  `test/Audit*.t.sol` suites against post-split fixtures and the
  [surviving claim regression](../../test/IssuanceManagerSecondaryTransferTest.t.sol#L203).
- While locked, refuse ordinary writes — including **custody-only ERC-721 transfers** (`transferFrom`
  without endorsement), direct `voidCert`/`unvoidCert`, reservation changes and `forceScripBurn` —
  and new proposals on the affected scope. At preparation, test a `FULLY_ACCEPTED` offer (verifying
  `forceCancelOfferForSplit` cancels it so a later settlement void releases reservations rather than
  reopening the offer), a partial offer fill, accepted trade, binding round and open `PENDING`/`PAID`
  primary escrows (including an `expiry == 0` deal, proving `beginSplit` reverts even when
  `totalUnitsReserved == 0`). After split, verify stale `splitEpoch` blocks `RoundManager`
  `submitEOI` (including `FCFS`), `allocate`, `setCommitments` and `markMinimumMet`, blocks
  `DealManager` `signDealAndPay`, `signAndFinalizeDeal` and `finalizeDeal`, and **rejects pre-split
  relayed `PostOfferAuth` (both legacy epoch-less and v2 `splitEpoch`-bound) and
  `RoundSupplementalData` signatures submitted post-split (`OPS-001`)**, while preserving epoch-0
  legacy compatibility before the first split and preserving valid exits, `reject`, `recallEOI` and
  void/refund paths. Missing optional display sections or legacy V1/V2 extension payloads cannot
  block completion.
- Verify cap, voting and split views agree across the contracts, renderer, webapp and indexer
  before and after activation. Preserve the existing LET footer and historical certificate data.
- Check EIP-170 size for every implementation and linked library, storage compatibility, gas
  bounds and independently reviewed deployment scripts. Require independent external-model review
  and test-environment sign → simulate → submit coverage for successful and refused transactions
  before release. Report fork, integration, approval and deployment results separately.

## 8. Related audit findings

Reviewed the [Hexens report](../../audits/hexens-metalex-jul-aug26%28Final%29.pdf),
[Zellic MetaVest report](../../audits/Metavest%20-%20Zellic%20Audit%20Report.pdf) (separate scope),
[Pashov AI report](../../cybercorps-contracts-pashov-ai-audit-report-20260723-012132.md),
`specs/analysis/`, both `test/Audit*.t.sol` suites, [vault design](../../proportional-scrip-vault-notes.md),
[holder tracker](../ai/tasks/holder-limit-tracker.md), [round commitments](../ai/tasks/round-minimum-raise.md),
[factory and escrow history](../ai/tasks/finalizer-escrow-sig-verification.md) and git fix history.
No prior report covers the complete proposed release. Acknowledged findings remain residual risks.

| Report and original findings | Severity and recorded response | Relevance |
| --- | --- | --- |
| Hexens MTLX1-41 deployment authorization, MTLX1-3 RoundManager creation | High Fixed (`0fc1872`, PR #159), Medium Fixed | Preserve deployment authorization boundaries and no expansion of the legacy escrow factory allowlist. See Pashov AI #1 below for remaining `deployCyberCorp` → shared `lexchexAuth` surface. |
| Hexens MTLX1-35 printer upgrades, MTLX1-38 populated scrip upgrades | Medium Fixed (`e9dc4b2`), Medium Acknowledged | Verify existing holder initialization and vault layout independently. Require populated-state redemption evidence. |
| Hexens MTLX1-18 late badge wiring | Low Fixed (`43ad888`) | Keep existing holder checks separate from unit backfill; never infer cap/voting liveness from `liveCounted`. |
| Hexens MTLX1-5 vault attribution, MTLX1-36 ghost holders | Medium Fixed (`8ee90fe`, `08b9091`), Low Fixed (`ef0b322`) | Preserve pool backing, `869fd1a` zero-raw positive-claim behavior, direct `totalAssetsWad` rescaling (never `sum(claims)`), and never auto-void 0-raw/0-claim live lots during splits (`AuditScripRedemptionVsLotClaim.t.sol`, `AuditEconomicsScripVoid.t.sol`). |
| Hexens MTLX1-1 frozen-account scrip bypass, MTLX1-32 partial-fill rounding, MTLX1-12 administered hosting custodian | Fixed (`69282a8`, `db4a463`, `c5c2ddb`; confirm report severities in PDF) | Preserve freeze checks in reordered scripify/redeem flows and secondary-trade pricing/custodian invariants during split prep. |
| Hexens MTLX1-25 void trades, MTLX1-34 cancelled certificates, MTLX1-16 nonexistent IDs | Low Fixed (`ddc938c`), Low Fixed (`d0d488e`), Informational Fixed (`51009da`) | Preserve status, terminal cleanup, existence checks and idempotent notifications. |
| Hexens MTLX1-4 revocation, MTLX1-8 holding periods, MTLX1-28 partly paid balances | Low, Medium, Low respectively, all Acknowledged | Preserve existing cancellation semantics, timestamps and extension data. Do not claim to resolve economic limitations. |
| Hexens MTLX1-40 stale endorsements, MTLX1-31 mint callback | Medium Fixed (`9b28b1b`), Low Fixed (`9f42758`, partial in current source) | Preserve legal-owner updates. Note `9f42758` reordered only `safeMintAndAssign`; `safeMint` and `safeMintFromAndAssign` still run `_safeMint` first and must be reordered in this release (§5.1). |
| Hexens MTLX1-30 claimable agreement IDs, MTLX1-39 standalone signature squatting, MTLX1-37 delegate replay | Low Acknowledged / Medium Acknowledged (both closed in code `9200d689`, not yet deployed), Low Fixed (`3467086`) | Bind proposal/consent identifiers, creator/voter, domain, nonce and expiry under the attestation binding guideline (§5.2). |
| Hexens MTLX1-26 round authorization, MTLX1-24 investor terms | Low Fixed (`8693348`), Low Acknowledged | Keep existing round validation and bind full terms (and formation config) for new approvals. |
| Hexens MTLX1-17 stale approvals, MTLX1-21 allocation failure | Medium and Low Acknowledged | Preserve met-round settlement and refund restrictions. Validate new approvals at use. |
| Hexens MTLX1-14 owner handover, MTLX1-20 authority rotation, MTLX1-19 setter events | Low Acknowledged, Low Fixed (`b381240`), Informational Fixed (`a2aa57b`) | Retire prior board authority on acceptance, invalidate prior approvals and emit old and new settings. |
| Hexens MTLX1-15 metadata escaping, MTLX1-10 date rendering | Low Fixed (`5293a32`, `a4f7223`), Informational Fixed (`8d0fcd2`) | Preserve JSON/SVG escaping and date rendering when exposing governed cap, voting and split metadata. |
| Pashov AI #1 (`RoundManager` / `lexchexAuth`) and #3 (stale endorsements) | Confidence 85 and 78 | #3 overlaps Hexens MTLX1-40 (Fixed). #1 only partially overlaps MTLX1-3: `deployAndInitializeRoundManager` is now `internal`, but `deployCyberCorp` stays `public` and still grants `OWNER_ROLE` on shared `lexchexAuth` when `lexchexAuth != address(0)`, while `LeXcheXMinter.requestMintFor` still skips `_verifyAuthoritySignature`. Do not treat #1 as fully closed in source; keep governed formation independent of `lexchexAuth` privilege. |
| Pashov AI #2 unbounded reset, #5 repricing | Confidence 80 and 72 | Vault epochs replace the reset loop; stage split vault writes into `capturedEpoch + 1` to avoid `lossScale` underflow. Strengthen the ordinary `ScripOutstanding` guard (`010de72`) to check `pool.totalAssetsWad == 0` too. |
| Pashov AI #4 zero expiry, Hexens MTLX1-7 | Confidence 80, Low Fixed (`6a190fc`) | Keep the agreement fix. New action approvals require nonzero expiry. |
| Pashov AI leads (`BorgAuth.acceptOwnership`, `DealManager.signDealAndPay`, `RoundManager.allocate`, `SecondaryTradeStorage`) | Unscored leads in report | Account for `BorgAuth.acceptOwnership` retaining the old owner and emitting `address(0)`, `signDealAndPay` lacking `nonReentrant`, `RoundManager.allocate` >18-decimal truncation, and secondary-trade condition/selector edge cases during commitment and split handling. |

**Webapp evidence.** Checked sibling `metalex-webapp/notes/` verification, audits, V12 task
records and contract-boundary plans, including S2 identity and S2/S3 reconciliation.

- V12 run 8553, `ai/tasks/mission-control-contract-upgrades.md`. F-294740 and F-294741 Medium,
  F-294733, F-294734 and F-294735 Low, addressed in `1b2e6a33d`. Read the bound factories.
- V12 run 8792, `verification/release-audit-v12-8792.md`. F-306369, F-306374, F-306375, F-306372
  and F-306373 High, fixed in #1561 and/or #1563. Keep manager and printer reconciliation.
  F-306368 and F-306370 High and F-306376 Medium remain acknowledged with no change. Preserve
  existing wallet and queued Safe decisions. F-306382 Low retains historical-manager conversion
  by owner decision. F-306380 Low remains open for v4.
- `audits/captable-allocation-integrity-20260908.md`, A4/I1, A5/I2 and A13/I5, severity unspecified.
  The recorded correction counts residual and allocated units once and withholds unsupported exports.

**Verification boundary.** The December 14 review compared the four published Base v5 references
in the [December release](../../script/res/deployment-addresses.md#L247) and six linked libraries
to local artifacts at Base block 70,371,355, accounting for metadata, links and immutable addresses.
The sampled company still used mixed v3/v4 components. Neither check establishes a successful v5
upgrade. Reverify the relevant responses against each supported build and deployed target before
release. Preserve the existing factory allowlist decision and LET footer wording.

## 9. Relationship to BorgAuthV2

The design targets the v1 role model and does not depend on an auth migration. The separate
`feat/borgauth-upgrade` proposal introduces `BOARD_EXECUTOR` and `DIRECTOR` permissions.
If adopted, align those permissions with `CyberCorp.board` and the exact manager checks. Verify
storage layouts and effective authority against that revision before claiming compatibility.

## 10. Decisions and remaining approvals

Decision IDs retain their original numbering. The release scope and voting-ratio requirement
reflect owner direction. Policy examples remain proposals for company and counsel review.

| ID | Direction | What remains |
| --- | --- | --- |
| D1 | Keep governance independent of BorgAuthV2. | Verify v1 authority and storage. |
| D2 | Support multiple legal classes per type from formation. | Confirm default mappings for existing printers. |
| D3 | Configure new companies at formation. Existing v5 companies opt in. | Confirm initial founder authority and board acceptance flows. |
| D4 | Pending primary certificates consume capacity and carry no votes. | Confirm treatment of binding commitments and issuance evidence. |
| D5 | Company policies select governing-body and holder requirements, execution mode (`OPS-002`), consent withdrawal (`GOV-008`) and compound-action union (`GOV-006`) by action. | Confirm defaults, proposer eligibility, cancellation rules, protected matters, whether optional designated investor veto (`AUTH-002`) ships in v1 or v1.1, officer-management scope and administrative approval rules. |
| D6 | Allow 18-decimal fractional units wherever documents and precision permit (`CAP-004`) as the single launch split treatment, with officer/governing-body `abortSplit` before first rewrite (`CAP-003`). | Owner and counsel confirm lot-vs-holder aggregation and sub-wei residual handling while preserving wei-precision scrip-pool solvency. |
| D7 | Split whole classes together. | Series-only splits deferred. |
| D8 | Proposed default excludes scrip from casting votes. | Confirm denominator treatment and charter-specific eligibility. |
| D9 | Native v1 uses written consents only (`GOV-008`); retire the interim board-attestation bridge. | Confirm whether the narrow optional meeting-result certifier (`GOV-007`, `TRUST-003`) stays deferred to v1.1 or ships opt-in with governing-body-replacement exclusion and upgrade-proof renunciation. |
| D10 | Support a Safe, EOA or compatible executor as entity-neutral `governingBody` (board, LLC manager or general partner) with two-step acceptance (`GOV-002`, `GOV-005`). | Confirm company-specific restrictions and document operational sync between Safe signer rotation and legal director/manager replacement. |
| D11 | Configurable class ratios, series inheritance and overrides, including fractional and matter-specific votes, strictly unit-based (`GOV-001`). | Confirm precision, rounding and supported voting contexts. |
| D12 | Support compatible v5.x upgrades only. | Pin builds and factory addresses, decide handling for printers bound to a historical `IssuanceManager` and demonstrate both entry paths on the target networks. |
| D13 | Two company proxies, `CapitalizationManager` and `GovernanceManager`. | Confirm compiled sizes and linked libraries. |

### 10.1 Protocol Assumptions Register alignment (PR #233)

Cross-reference between the proposed Protocol Assumptions Register (PR #233) and this plan. Each
assumption is classified by where it is enforced; owner acceptance and release evidence are tracked
separately in the register.

| Assumption IDs | Scope in this plan | Enforcement split |
| --- | --- | --- |
| `OPS-002`, `TRUST-002` | **v1 contracts** (§5.2, §7.3) | Contracts enforce `Immediate`, `Timelock` and `OfficerConfirmed` execution modes (keeping governing-body replacement `Immediate`). Trust boundary: officer confirms offchain filing effectiveness; webapp/counsel track filings. |
| `OPS-001` | **v1 contracts** (§5.3, §7.4) | Contracts bind `splitEpoch` into v2 `PostOfferAuth` and `RoundSupplementalData` and reject legacy epoch-less signatures once `splitEpoch > 0`. Webapp adds pre-split checklists and warnings. |
| `CAP-003`, `CAP-004` | **v1 contracts** (§5.3, §7.4, D6) | Contracts allow officer/governing-body `abortSplit` strictly before the first economic write and support wad-precision fractional split outputs with pre-write validation and scrip solvency checks. |
| `GOV-008` | **v1 contracts** (§5.2, §5.4, §7.3) | Contracts support written consents only (direct + EIP-712 relay) and policy-fixed pre-finality withdrawal with replay burn. Webapp/counsel handle notices, delivery instructions and statutory calendars. |
| `GOV-006` | **v1 contracts** (§5.2, §7.3) | Contracts enforce the deduplicated union of applicable policies on explicit compound actions (such as split + cap) while leaving mechanical conversion adjustments automatic. |
| `GOV-001`, `GOV-002`, `GOV-005` | **v1 contracts & framing** (§5.4–§5.5, §7.3, §11) | Contracts enforce strictly unit-based voting and entity-neutral `governingBody` naming, with no proxy or meeting-quorum machinery. Legal/webapp confirm entity documents express voting power in units and sync Safe signers with director/manager changes. Member-managed LLCs (`governingBody == 0`) remain in §11. |
| `AUTH-002` (investor veto) | **Optional v1 / v1.1** (§5.2, §11) | Small policy primitive (`designatedApprover` + amendment lock); include in v1 only if launch customers require it, otherwise v1.1. |
| `GOV-007`, `TRUST-003` | **Optional / deferred to v1.1** (§5.2, D9, §11) | Opt-in meeting-result certifier oracle deferred to v1.1 by default to preserve an oracle-free v1 trust model; if ever enabled, requires off-by-default opt-in, fixed-at-creation procedure, native appointment, no self-certification, hard exclusion from governing-body replacement and upgrade-proof renunciation. |
| `AUTH-002` (transfer agent, security council), `TRUST-004` | **Deferred to v1.1** (§5.5, §11) | Avoids expanding privileged-role threat surface and EIP-170 pressure in v1; preserve extension points under I6 without general overrides. |
| `CAP-002` | **Deferred to v1.1** (§5.1, §11) | v1 enforces charter-level caps only; standing board issuance mandates (allotment, expiry, minimum price) deferred to a v1.1 module. |

## 11. Outside this release

**Optional v1 / v1.1 candidates (not in core v1 unless explicitly promoted):**
- Designated investor veto with amendment lock (`AUTH-002`, §5.2).
- Opt-in meeting-result certifier oracle (`GOV-007`, `TRUST-003`, §5.2 & D9 — off by default, hard-excluded from governing-body replacement and certifier changes, upgrade-proof renunciation).

**Deferred to v1.1 (preserve compatible storage/interface extension points in v1):**
- Transfer-agent record-administration roles and narrowly scoped security-council emergency powers (freeze or recovery) under I6 (`AUTH-002`, `TRUST-004`, §5.5).
- Standing board issuance mandates (per-allotment unit limits, expiries and minimum-price conditions distinct from charter authorized caps; `CAP-002`, §5.1).
- Direct member-managed LLC governance without a separate governing body (`governingBody == address(0)`; `GOV-002`, `GOV-005`, §5.5).

**Outside scope:**
- Direct upgrades from pre-v5 or mixed-major stacks, changes to shared legacy beacons, governed
  formation through `MetaDAOFactory` or `ParentCoFactory` (which bypass `FactoryDeploymentLib`
  namespaces and rely on the legacy escrow allowlist) and migration of unsupported historical scrip
  pools. A company that independently completes a supported v5 migration may then follow §4.2.
- Custom DAO handover, automated Safe signer rotation, Safe Guard, delegation, arbitrary voting
  groups, native proxy solicitation and multiple quorum or votes-cast models (`GOV-005`).
- Series-only splits, a menu of fractional treatments, option pool management, reserving common
  for future conversions, broader anti-dilution rules, dividends and distributions.
- Automatic import of offchain balances or approval histories, capital-account or profit-waterfall
  voting (`GOV-001`), and entity-specific legal templates for LLCs or other non-stock structures.
  These need separate decisions and evidence.
