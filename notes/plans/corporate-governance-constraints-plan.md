# cyberCORPs governance and authorized issuance

**Proposed · revised December 17, 2026 · one coordinated release**

A company sets limits on the securities it can issue, decides who can change those limits and
records the approvals for each change. The ledger checks the limits on every increase in units.

| Question | Authoritative answer |
| --- | --- |
| How much can we issue? | The company's `CapitalizationManager` holds class and series caps, current usage and committed capacity. |
| Who can approve a change? | Its `GovernanceManager` applies the active policy, counts votes and executes the approved action. `CyberCorp` identifies the board and both managers. |
| Who owns the shares? | Each `LedgerEntryToken` (LET) records legal ownership. Governance uses record-date checkpoints derived from that register. |
| Who can adopt this release? | New companies at formation and compatible existing v5 companies by opt-in upgrade. Both reach the same governed state. |

## 1. Scope

The release covers supply limits and their amendment, class-wide forward and reverse splits,
board approvals through a registered address (usually a Safe), stockholder votes, written
consents and stockholder replacement of the board. Officers can issue within their authority.
An operational role alone cannot change the rules.

The product priority remains issuance discipline. For example, a series with 2 million units of
unused authorization can issue only 1 million if that is all its parent class has left. Issuing
more requires the relevant cap amendment to pass first.

This revision supersedes the staged release in `533b041`. It follows the direction of
[protocol plan P1 and P2](protocol-improvement-plan.md) for board oversight and class terms. Broader officer
management remains a separate decision. Contract changes, external review and release approval
are outstanding. Section 10 lists decisions that still need the owner or counsel.

## 2. Existing contracts and constraints

Source reviewed on `develop` at `8c179693a37e6a2fa54c0fb2db8f46bb0e5bae75`. The relevant
contract sources are unchanged from the original review at `2241930`.

### 2.1 Starting point

| Current behavior | Consequence for this release |
| --- | --- |
| [IssuanceManagerStorage](../../src/storage/IssuanceManagerStorage.sol#L341) indexes one class per `SecurityClass` type. Class ID zero clears an assignment. [Printer creation](../../src/storage/IssuanceManagerStorage.sol#L700) selects a class by type. | A type such as Common cannot distinguish two legal classes. Preserve IDs, add explicit selection and reconcile unassigned printers. |
| [ShareExtension](../../src/storage/extensions/ShareExtension.sol#L113) describes special rights, `authorizedShares`, `votesPerShare` and conversion terms. [ShareExtensionLogic](../../src/storage/extensions/ShareExtensionLogic.sol#L181) adjusts display terms. | No current contract enforces these authorizations or rewrites the register for a split. Use governed values for enforcement and presentation. |
| [LET](../../src/LedgerEntryToken.sol#L147) supports several mint and assignment paths. [`assignCert`](../../src/LedgerEntryToken.sol#L214) already rejects a positive reservation. An admin can directly void or reinstate a lot. | Preserve the stronger reservation check. Track every change in quantity, legal owner or live status. |
| [Raw units and effective units](../../src/storage/LedgerEntryTokenStorage.sol#L1072) differ. The effective getter adds attributed scrip backing. | Sum raw active units and the pool once, all in 18-decimal underlying units. |
| [Primary deals](../../src/storage/DealManagerStorage.sol#L157) mint at proposal. [Minimum-raise rounds](../../src/storage/RoundManagerStorage.sol#L774) can bind commitments before [settlement mints](../../src/RoundManager.sol#L525). | Model pending certificates and unminted obligations separately. |
| [BorgAuth](../../src/libs/auth.sol) lets role 200 pass owner and admin checks. [CyberCorp](../../src/CyberCorp.sol#L183) stores manager pointers. | Store the board separately and check the exact governance manager on governed operations. |
| [The upgrade model](../../docs/reference/upgrade-model.md) includes both company UUPS proxies and older shared beacons. | Verify the installed stack and its bound factories. Only compatible v5 stacks enter the upgrade path in §4.2. |

### 2.2 EIP-170 bytecode headroom

The original measurements used `2241930`, solc 0.8.28, `via_ir = true` and `optimizer_runs = 15`.

| Contract / Linked Library | Runtime Size (bytes) | Free of 24,576 B | Implication |
|---|---:|---:|---|
| `LedgerEntryToken` | 24,417 | **159** | At the 24,576 B limit. Extract view and legend helpers into a linked library before adding hooks. |
| `LedgerEntryTokenStorage` | 23,671 | **905** | Keep the notification as small as `_notifyHolderTracker`. |
| `IssuanceManagerStorage` | 24,376 | **200** | At the limit. New `IssuanceManager` logic belongs in a separate linked library or external per-company module. |
| `IssuanceManager` | 17,940 | **6,636** | Room for thin wrappers calling a new module or linked library. |
| `RoundManager` | 24,451 | **125** | At the limit. Keep changes minimal (`splitEpoch` in `RoundManagerStorage`, 1,500 B free). |
| `DealManager` / `DealManagerStorage` | 22,517 / 10,970 | 2,059 / 13,606 | Gate `setIssuanceManager` and `splitEpoch` / offer cancellation via linked storage libraries. |
| `CyberCorp` | 16,357 | **8,219** | Comfortable room for governance pointers and governed-mode gates. |
| `CyberCorpFactory` / `PumpCorpFactory` | 20,221 / 20,775 | 4,355 / 3,801 | Share a library helper across factories rather than duplicating formation wiring. |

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
| I4 | Pending primary certificates consume capacity without votes. A binding issuance reservation becomes minted usage exactly once. Existing secondary reservations never consume fresh issuance capacity. |
| I5 | Every active scope has an explicit declaration. No declaration, reduction or reclassification leaves used capacity above a cap. |
| I6 | Only the company's `GovernanceManager` may execute governed changes under the policy already in force. Role changes alone grant no governed powers. |
| I7 | A split preserves the approved economics, holder records and vault backing. During the rewrite the class is locked and only validated split writes are possible. No mixed-scale total is available for issuance or voting. |
| I8 | Each eligible unit contributes once per required electorate at a closed record date. One holder can participate in several independent electorates. |
| I9 | Every approval identifies its authority, company, exact action, context, deadline and single use. Changes of board or policy invalidate pending approvals. |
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

Use a shared formation helper across supported factory paths. Preserve existing ABI entry points
and add an explicit configuration path for the new fields. Preserve existing deployment approvals.
Bind the initial class and series mappings, caps, voting rights, policies, board and both manager
addresses to the company-approved formation configuration.

The board accepts the exact configuration before activation. Record the initial authorization for
founder issuance, including its scope and limits, in that configuration. It cannot be reused for later
amendments. An empty electorate never counts as unanimous approval.

[CyberCorpFactory](../../src/CyberCorpFactory.sol#L369) and [PumpCorpFactory](../../src/PumpCorpFactory.sol#L410)
can combine formation with an offer or round. Complete the required setup and acceptance before the
first obligation in the same transaction, or defer that operation while the company is pending.
Start tracking balances, commitments and voting checkpoints at the first relevant event.

### 4.2 Existing v5 companies

Adoption is optional. Installing code, building opening balances and activating governance are
distinct operations. One coordinated release can require several company transactions.

1. **Verify eligibility.** Pin a chain and block. Read the actual company and manager proxies,
   LET and scrip beacons, implementations, linked libraries and references from each bound factory.
   Check supported v5 builds, including minors such as [DealManager 5.1](../../src/DealManager.sol#L80)
   and [RoundManager 5.2](../../src/RoundManager.sol#L76). Verify the configuration without a
   RoundManager separately. Check completion of [existing LET migrations](../../docs/how-to/upgrade-a-cybercorp.md#3-prepare-the-upgraded-let-contracts).
   Reconcile onchain printer lists with historical managers, outstanding agreements and offchain
   records. Unknown bindings, unsupported vault layouts or incomplete coverage block activation.
2. **Install inactive.** The company approves compatible reference upgrades and deploys its two
   proxies. Preserve existing storage, roles, IDs, ownership, agreements, transfers and redemption.
   Keep the new features dormant until dependencies are present. Support LET beacon and
   IssuanceManager installation in either order on the supported v5 baseline. Do not reinitialize
   existing proxies or change a shared legacy beacon.
3. **Attach and count.** For each printer attach the hook through its IssuanceManager, register the
   verified class and optional series, snapshot `target = totalSupply()` and seed pool assets once.
   Process `tokenByIndex(i)` in bounded, resumable batches with a monotonic cursor. Reconcile raw units,
   legal owners, void status, secondary reservations and voting balances by lot. New changes use the
   same idempotent updates during backfill. Prove stable enumeration or restart affected coverage if
   the enumeration changes. The hook must cover new printers and lots created during preparation.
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
| `CyberCorp` | Store `board`, `pendingBoard`, `capitalizationManager`, `governanceManager` and activation state in a new ERC-7201 namespace. |
| `CapitalizationManager` | Own the legal groupings used for enforcement, both cap books, lot and vault totals, issuance reservations, conversion ratios and split state. |
| `GovernanceManager` | Own policy, voting ratios, historical checkpoints, proposals, ballots, written consents, board approvals, nonces and execution. |
| `IssuanceManager` and LET | Preserve the existing register, printer IDs, class metadata, custody, legal ownership, holder accounting and scrip vault. Notify the managers of authoritative changes. |
| `DealManager` and `RoundManager` | Preserve agreements and settlement, report relevant obligations and check split state and epochs. |

Deploy each manager as a company-bound ERC-1967 UUPS proxy through the reference factories.
Initialize once. Use namespaced additions or verified append-only fields in existing storage.
Keep the existing per-company co-approval model. The company authorizes an upgrade and its bound
factory must publish that exact implementation. Apply both requirements to the new managers and
preserve existing checks for core proxies and issuance beacons. Publication alone changes no company.

### 5.1 Authorized supply and ledger accounting

#### Legal identity and cap storage

Keep existing `IssuanceManager` class IDs and add explicit creation and assignment by `classId`.
Allow multiple classes with the same `SecurityClass` enum. Keep `classIdByType` as a compatibility
default only where unambiguous. The eight-argument `createCertPrinter` path must use an approved,
unambiguous mapping for active companies. Otherwise require explicit selection. Never infer legal
identity from a symbol, enum or display name.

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
| Primary subscription | Count escrow LETs at mint. Delivery changes voting eligibility without adding units. Release capacity on actual terminal void, never on a request alone. |
| Binding minimum-raise allocation | Reserve the exact unminted units for every affected printer before `markMinimumMet` can bind the round. Freeze the calculation inputs while committed. Convert reservation to minted usage in the same settlement. Release once on an allowed refund or cancellation. Preserve the existing expiry and refund rules. |
| Secondary trade or control agreement | Existing `unitsReserved` encumbers issued units. Track its aggregate separately for splits. No new issuance capacity is consumed. Decrease the seller lot before minting the buyer lot. |
| Scripify or redeem | On deposit, report the raw decrease before the vault increase. On redemption, report the vault decrease before the raw increase. Do not expose temporary capacity to another issuance. A forced burn reduces vault usage by the actual underlying withdrawal. |
| Void, burn or reclassify | Remove only the affected live units. Keep surviving pool assets counted. Move all applicable obligations with their legal scope or refuse the change. |

A [partly tokenized position](../../docs/webapp/captable.md#draft-positions-and-tokenized-units)
needs reconciliation. With 1,000 authorized, 800 issued and only 300 onchain, company-wide room is
200. Do not display the ledger's 700 as charter capacity. Require full coverage for a company-wide
claim. If unrepresented issuance remains, keep that scope pending until reconciled. Do not import
an offchain total that includes units already represented by LETs.

#### Integration points

- Add a thin `onLotUnitsChange(tokenId, legalOwner, liveUnits)` notification to
  `LedgerEntryTokenStorage`. Use the registered printer caller as the key. Diff against the previous
  owner and raw live units for that lot. Preserve the ordering of mint bookkeeping and receiver
  callbacks. Cover `recordMint`, `recordMintAndAssign`, `recordMintFromAndAssign`, `recordAssign`,
  `updateCertificateDetails`, `_setLegalOwner`, `recordVoidLegalOwner`, `recordUnvoidLegalOwner`
  and `recordBurnLegalOwner` where used. A custody move alone has no voting effect.
- Keep `setCapitalizationManager` on LET restricted to the exact IssuanceManager. Wire new
  printers through `executeCreateCertPrinter`. Report absolute vault totals via `onVaultSync`
  and class changes via `onPrinterClassChanged`. Track every increase and decrease in secondary
  reservations, including direct LET operations. Count raw `getActiveCertificateDetails` only.
- Forward owner and quantity changes to `GovernanceManager` in the same transaction. Preserve
  `HolderLimitTracker`, holder tallies and the stronger `CertificateReserved` refusal on assignment.
  Revert the entire change on an active accounting failure.
- Keep `SeriesTerms.authorizedShares` for ABI and historical display compatibility. The renderer,
  indexer and webapp read declared limits from `CapitalizationManager`. Label historical metadata
  as such. Editing `seriesData` or `extensionData` cannot amend a charter limit or vote.

### 5.2 One approval process for corporate actions

A policy names the action and affected securities, whether the board must approve, and a list of
stockholder requirements. **Every listed requirement must pass.** The active policy determines
the required groups. The proposer supplies the intended action. The following illustrates
possible configurations, subject to the company's governing documents and counsel review.

| Core action | Example approval policy |
| --- | --- |
| Raise, reduce or remove a cap | Board, combined majority and affected class approval |
| Create or amend a class or series, or reassign a printer | Board and affected holders |
| Forward or reverse split | Board and the specified stockholder groups |
| Replace the board | Stockholders under the current election rule |
| Amend policy or voting rights | Board and affected holders under the existing rules |

Manager replacement, protocol upgrades and beacon upgrades have explicit administrative policies
and retain applicable reference checks. A proposal cannot select a weaker rule by changing its
label. Resolve the action from the allowed target, operation and affected scopes. Preserve the
existing authority for ordinary operations within limits.

```mermaid
flowchart TD
    P[Propose exact action] --> Policy[Resolve current policy and record date]
    Policy --> Board[Collect required board approval]
    Policy --> Votes[Count each required electorate]
    Board --> Check{All requirements met?}
    Votes --> Check
    Check -->|No at close| Fail[Defeated]
    Check -->|Yes| Valid{Still valid at execution?}
    Valid -->|No| Stop[No execution]
    Valid -->|Yes| Execute[Consume approvals and apply once]
```

1. **Propose.** Assign a unique proposal ID. Bind the exact action, affected scopes, policy version,
   record date, election rules, thresholds, supporting document hash, voting close and execution
   deadline. Present the same information for direct votes and written consents.
2. **Approve.** Accept direct board calls from the registered board, direct stockholder ballots and
   batched EIP-712 consents. Support EIP-1271 contract wallets, including Safes. A document hash
   records evidence. It never satisfies a required stockholder vote by itself.
3. **Decide.** Count each electorate separately under §5.4. A ballot and written consent for the
   same voter and requirement share one participation record. A proposal with outstanding
   requirements remains pending until close, then fails if any requirement is unmet. A board-only
   action needs no stockholder tally. Stockholder-only actions need no board signature.
4. **Execute.** Recheck authority, expiry, policy version, required results, current scope and
   operational preconditions. Consume the approved proposal atomically with the exact call. A split
   approval starts one identified split whose bounded steps may then be completed permissionlessly.
   Cancelled, expired, invalidated or consumed proposals cannot execute.

Apply the [attestation binding guideline](../../specs/analysis/attestation%20binding%20rule.md)
(draft). Bind the chain and verifying manager in the EIP-712 domain, company, signer and capacity,
`governanceEpoch`, proposal ID, `actionType`, target, value, calldata hash, consent document hash,
rule snapshot, vote choice and requirement ID as applicable, single-use nonce and nonzero expiry.
Check role authority at use and voter eligibility at the record date. Board, governance authority or
policy rotation advances the epoch in constant time. A rule amendment uses the old rules to pass.
It cannot change a historical tally.

### 5.3 Class-wide forward and reverse splits

Split every printer in one legal class by the approved factor `n/d` with positive, unequal
integers. The approved action fixes the ratio, effective scope, exact resulting cap declarations
and one release-wide treatment of fractions (D6). Splits do not automatically increase authorization.

```mermaid
flowchart TD
    A[Approve split] --> B[Stop new obligations and clear existing ones]
    B --> C[Lock class and snapshot]
    C --> D[Validate projected results in batches]
    D --> E{All limits and economics valid?}
    E -->|No| F[Cancel before rewriting lots]
    E -->|Yes| G[Apply bounded batches]
    G --> H[Verify totals and publish split]
    H --> I[Advance epoch and unlock]
```

1. **Prepare.** Prevent new offers, reservations, primary deals and commitments for the scope
   while existing obligations resolve. A governed `forceCancelOfferForSplit` may release only
   unused sell units or refund unused buy consideration. Preserve accepted trades and their
   settlement or void terms. Reconcile paid primary deals and committed rounds under their existing
   terms. Do not rescale a live reservation or promise an early refund. Require zero unresolved
   obligations and `totalUnitsReserved == 0` per printer before the hard lock.
2. **Lock.** `beginSplit` freezes membership, terms, cap changes and all ordinary lot or vault
   mutations, including direct void and unvoid, custody transfers and forced burns. Pin printer
   enumeration, supply, timestamps, pool assets, vault epoch and loss index and scale. Mark all
   related reads `splitInProgress`. Prevent new proposals on affected groups during the lock.
3. **Validate before writing.** Walk all printers and lots with bounded cursors. Calculate each
   projected raw balance, vault position, holder fraction, conversion rate and class and series total.
   Check precision, redemption, cap room and representable arithmetic. Lock dependencies for the
   duration. Permit governed cancellation before the first economic write, including after validation
   fails. Clear temporary state without changing balances.
4. **Apply.** Once every projection passes, `processSplitBatch` advances monotonically over the
   frozen enumeration. Accumulate post-split totals separately against the approved target
   limits. Ordinary issuance is locked. Never compare a mix of old and rewritten units to the old
   cap. After the first write allow permissionless resumption, never partial cancellation. Preserve
   issue and acquisition timestamps and original extension data. Keep void lots void and rescale
   any reinstatable units so later reinstatement uses the new denomination. A live lot is empty
   only if raw units and its surviving vault claim are both zero.
5. **Finalize.** Bound work across printers as well as lots. Reconcile every cursor and projected
   total before a single activation switches the class to the completed balances, caps, rates and
   voting checkpoints. Record the ratio, policy, approval, start and end in `SplitRecord`. Advance
   `splitEpoch` for all affected printers, then unlock. Round and secondary records use their
   creation epoch to refuse obsolete prices while preserving permitted cancellation and refund.
   Use epoch zero for pre-upgrade rounds and offers until the affected printer's first split.
   Display-only `recordStockSplit` synchronization cannot block completion.

**Vault and conversion rules.** Use full-precision arithmetic, cancel common factors before
multiplication and reduce rational rates. For each current vault position, including a claim on
a void lot, materialize its effective claim at the captured index and scale. Rescale the claim
and `maxUnitsRepresented`. Normalize the pool to its new assets with equal nominal shares,
`lossIndex = ONE` and `lossScale = 0`. Floor attribution conservatively so the sum of claims
never exceeds pool assets. Preserve backing for circulating scrip, including unattributed dust.
Refuse an unrepresentable result before rewriting. Keep the ordinary `ScripOutstanding` guard.

```text
new scrip tokens per underlying unit = old rate × d / n
new conversion rate                  = old rate × target split factor / source split factor
```

An unaffected side has factor one. A 2-for-1 preferred split with common unchanged turns a 1/1
conversion into 1/2. A 2-for-1 common split with preferred unchanged turns it into 2/1.
The voting calculation uses the resulting effective conversion terms at the record date.

### 5.4 Voting rights and ballots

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
and validate bounds when configuring the rules. Preserve fractional weights when adding lots.
Round only at the approved aggregation boundary. Reject unsupported precision instead of silently
changing the ratio. Compare fractions exactly. A strict majority is greater than half, a two-thirds
threshold may require at least two thirds, and unanimity requires the full eligible amount.
No independent quorum or votes-cast denominator is introduced in this release. Abstentions and
unreturned votes supply no affirmative weight and do not reduce the denominator.

**Record date.** Checkpoint legal-owner balances and total eligible units per printer, with
timestamped membership, voting rules, escrow eligibility and conversion terms. Begin at formation
or the completed v5 opening baseline. Use a closed timestamp strictly before the current timestamp,
outside every affected split window. Reject pre-baseline and future dates. Changes after the date
cannot change that tally. Read the registered owner, never infer title from custody. Exclude unissued
primary escrow and unminted reservations from both weight and denominator. Secondary reservations
and control agreements leave voting with the registered owner. Define the treatment of scrip under D8.

**Counting.** A voter may submit choices for multiple requirements in one call. Key participation
by proposal, requirement and registered voter. Tally independently, including distinct choices
where permitted. Direct voting and written consent use the same checks. Use checkpoints and bounded
membership lists so a ballot does not scan the company's register.

| Example | Expected result |
| --- | --- |
| 100 ordinary units at 1/1 and 10 founder units at 10/1 | Each group has 100 of 200 votes. Neither passes a strict majority alone. |
| 100 preferred units convert into 150 common with one vote each | 150 combined votes. A separate preferred vote at 1/1 counts 100. |
| Preferred votes 60 of 100 in favor, common votes 41 of 100, conversion 1/1 | A pooled majority passes 101 of 200. Two separate required majorities fail because common did not pass. |

The existing [special voting rights](../../src/storage/extensions/ShareExtension.sol#L113) and
[series terms](../../src/storage/extensions/ShareExtension.sol#L165) inform configuration and display.
An extension update alone cannot alter effective voting power.

### 5.5 Board, stockholders and authority

Store a nonzero board address on `CyberCorp`. A Safe or an EOA can accept the appointment.
The board approves actions assigned to it. Stockholders can approve replacement of the board
without an outgoing-board veto. On a passed replacement proposal, `GovernanceManager` records
the proposed successor. Only that successor can accept the still-current appointment before
expiry. Keep the previous board active until acceptance, then retire its authority, clear pending
state, advance `governanceEpoch` and emit the change in one transaction.

After activation, use the exact company-bound `GovernanceManager` for declarations, class and
series creation or reassignment, voting terms, split approval and cancellation, policy amendments,
board appointments and governed upgrades. This includes changes to the manager pointers on
`CyberCorp` and `DealManager`. Preserve the active register, outstanding obligations and checkpoints
on any supported replacement. Reject detachment or an unverified replacement. Neither a BorgAuth
role change nor a role adapter independently authorizes those operations.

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

- **I10–I11.** Exercise plain formation, formation with an offer and formation with a round.
  Refuse incomplete setup, an incorrect incoming board and an initial issuance above its approved
  limit. Verify founder issuance once and the first stockholder's vote without a later transfer.
- Verify every supported v5 build and factory combination, including supported 5.x minors.
  Exercise both installation orders, company Safe batches, interruption and retry. Verify a
  non-adopting company remains operational. Test the no-RoundManager path separately. Refuse
  mixed-major, unsupported, unresolved or incomplete stacks without scheduling changes to them.
- Compare storage layouts, implementation hashes, owners, custody, void flags, reservations,
  timestamps, extension data, holder counts, existing escrows, redemption and balances before and
  after. Exercise an untouched holder, a historical printer, a class-zero printer, live mints,
  transfers, duplicate notifications, a new printer during backfill and an interrupted batch.
  Compare the opening books to an independent same-block sum. Retry failed activation after
  resolving a missing mapping or insufficient cap. Reject record dates before the opening baseline.

### 7.2 Capitalization

- **I1–I5.** On direct `createCert*`, `assignCert`, details updates, round allocation, deal proposal
  and reinstatement, allow exactly the remaining room and refuse one extra raw unit. Test independent
  series and class limits, two printers sharing a series, direct class holdings, multiple Common
  classes and a class move into an insufficient limit. A reserved lot still rejects assignment.
- Distinguish zero, uncapped and undeclared. Raise, lower to used capacity, refuse one below it
  and remove a limit under the active policy. Check events and all readers against the same book.
  An extension edit alone leaves the rule unchanged.
- With 70 raw and 30 in the pool, assert 100 outstanding. At the cap, transfer, scripify and redeem
  without a transient failure. Test forced burn, duplicate void and unvoid, reissue followed by
  reinstatement, direct cancellation and refund. Fuzz sequences against the raw register and pool.
- Test two rounds competing for the final units, commitments spanning printers, partial settlement,
  a proposed cap reduction during commitment, expiry and exactly-once release. A pending primary
  certificate consumes capacity and has no vote. Closing the deal changes votes without consuming
  additional room. Secondary escrow leaves voting with the registered owner.

### 7.3 Voting and governance

- **I6, I8, I9, I11.** Test the examples in §5.4, a non-voting class, explicit zero versus inheritance,
  series overrides, a matter-specific protective right and an exact two-thirds threshold. Ten
  certificates with one share each at 1/10 must count the same as one ten-share certificate.
  Reject zero denominators and unsupported precision. Verify both sides of a threshold and a tie.
- Exercise post-record-date transfers, custody-only transfers, same-timestamp changes, class moves,
  rate amendments, split windows and permitted distinct votes in overlapping electorates.
  Reject a duplicate across direct ballots and batched signatures. Verify EOA and Safe consents.
- Prove representative officer, manager, role adapter and factory calls cannot directly change
  governed settings. Test a prior board's pending approval after replacement, approval under the
  old policy for a policy amendment, expired and zero deadlines, changed action, voter, company,
  chain, document or requirement, cancellation and a second execution. Reject either missing
  company approval or a non-reference implementation for every upgrade.
- Run a full action. A board approves a cap increase, the combined vote passes, and the required
  class vote fails. The cap stays unchanged. In a new successful proposal, execute once and
  issue up to the new limit. Exercise stockholder board replacement through incoming acceptance.

### 7.4 Splits and release evidence

- **I7.** Split two 40-unit lots at a 100 cap by 2/1. A fixed 100 cap must fail before any rewrite.
  An approved 200 cap must finish with 160 outstanding even though batch one would otherwise
  produce a mixed total of 120. Resume after each batch. Test cancellation before the first rewrite
  and refusal afterward. Bound validation, execution and finalization across lots and printers.
- Test a 1/10 reverse split under the selected fraction rule, including two five-unit lots held by
  one owner. Cover a void lot with a claim, a live lot with zero raw units and a claim, a fully
  empty lot, reinstatement, repeated ratios and both directions of conversion. Check holder counts,
  timestamps, redemption, vault backing, checkpoints and cap totals. Rerun both `test/Audit*.t.sol`
  suites against post-split fixtures and the [surviving claim regression](../../test/IssuanceManagerSecondaryTransferTest.t.sol#L203).
- While locked, refuse ordinary writes and new proposals on the affected scope. Test a partial
  offer fill, accepted trade, binding round and primary escrow at preparation. Old prices cannot
  settle afterward. Preserve valid exits and refunds. Missing optional display sections cannot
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
| Hexens MTLX1-41 deployment authorization, MTLX1-3 RoundManager creation | High Fixed (`0fc1872`, PR #159), Medium Fixed | Preserve the deployed formation authorization boundaries. No expansion of the legacy escrow factory allowlist. |
| Hexens MTLX1-35 printer upgrades, MTLX1-38 populated scrip upgrades | Medium Fixed (`e9dc4b2`), Medium Acknowledged | Verify existing holder initialization and vault layout independently. Require populated-state redemption evidence. |
| Hexens MTLX1-18 late badge wiring | Low Fixed (`43ad888`) | Keep existing holder checks separate from unit backfill. |
| Hexens MTLX1-5 vault attribution, MTLX1-36 ghost holders | Medium Fixed (`8ee90fe`, `08b9091`), Low Fixed (`ef0b322`) | Preserve pool backing and the zero-raw positive-claim behavior in `869fd1a`. |
| Hexens MTLX1-25 void trades, MTLX1-34 cancelled certificates, MTLX1-16 nonexistent IDs | Low Fixed (`ddc938c`), Low Fixed (`d0d488e`), Informational Fixed (`51009da`) | Preserve status, terminal cleanup, existence checks and idempotent notifications. |
| Hexens MTLX1-4 revocation, MTLX1-8 holding periods, MTLX1-28 partly paid balances | Low, Medium, Low respectively, all Acknowledged | Preserve existing cancellation semantics, timestamps and extension data. Do not claim to resolve economic limitations. |
| Hexens MTLX1-40 stale endorsements, MTLX1-31 mint callback | Medium Fixed (`9b28b1b`), Low Fixed (`9f42758`) | Preserve legal-owner updates and callback ordering. |
| Hexens MTLX1-26 round authorization, MTLX1-24 investor terms | Low Fixed (`8693348`), Low Acknowledged | Keep existing round validation and bind full terms for new approvals. |
| Hexens MTLX1-17 stale approvals, MTLX1-21 allocation failure | Medium and Low Acknowledged | Preserve met-round settlement and refund restrictions. Validate new approvals at use. |
| Hexens MTLX1-14 owner handover, MTLX1-20 authority rotation, MTLX1-19 setter events | Low Acknowledged, Low Fixed (`b381240`), Informational Fixed (`a2aa57b`) | Retire prior board authority on acceptance, invalidate prior approvals and emit old and new settings. |
| Pashov AI #1 and #3 | Confidence 85 and 78 | Overlap Hexens MTLX1-3 and MTLX1-40, both Fixed. Retain creation and title checks. |
| Pashov AI #2 unbounded reset, #5 repricing | Confidence 80 and 72 | Vault epochs replace the reset loop. The outstanding-scrip guard (`010de72`) remains in the ordinary setter. Verify the split path independently. |
| Pashov AI #4 zero expiry, Hexens MTLX1-7 | Confidence 80, Low Fixed (`6a190fc`) | Keep the agreement fix. New action approvals require nonzero expiry. |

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
| D5 | Company policies select board and stockholder requirements by action. | Confirm defaults, protected matters, officer-management scope and administrative approval rules. |
| D6 | Implement one reverse-split fraction policy for launch. | Owner and counsel choose treatment, smallest unit, aggregation by holder or lot and settlement of any remainder before implementation. |
| D7 | Split whole classes together. | Series-only splits deferred. |
| D8 | Proposed default excludes scrip from casting votes. | Confirm denominator treatment and charter-specific eligibility. |
| D9 | Retire the interim board-attestation bridge. | Required votes must be verified at launch. |
| D10 | Support a Safe or EOA as board with two-step acceptance. | Confirm company-specific restrictions. |
| D11 | Configurable class ratios, series inheritance and overrides, including fractional and matter-specific votes. | Confirm precision, rounding and supported voting contexts. |
| D12 | Support compatible v5.x upgrades only. | Pin builds and factory addresses, demonstrate both entry paths on the target networks. |
| D13 | Two company proxies, `CapitalizationManager` and `GovernanceManager`. | Confirm compiled sizes and linked libraries. |

## 11. Outside this release

- Direct upgrades from pre-v5 or mixed-major stacks, changes to shared legacy beacons and migration
  of unsupported historical scrip pools. A company that independently completes a supported v5
  migration may then follow §4.2.
- Custom DAO handover, automated Safe signer rotation, Safe Guard, delegation, arbitrary voting
  groups and multiple quorum or votes-cast models.
- Series-only splits, a menu of fractional treatments, option pool management, reserving common
  for future conversions, broader anti-dilution rules, dividends and distributions.
- Automatic import of offchain balances or approval histories, and entity-specific rules for LLCs
  or other non-stock structures. These need separate decisions and evidence.
