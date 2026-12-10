# cyberCORPs as an issuance constraint: authorized units, splits, board and stockholder voting

- **Status:** PROPOSED. A design plan for owner review. No code has been written.
- **Date:** 2026-12-09 (revised after EVM and architecture review)
- **Base revision read:** `develop` at `2241930a5d1be3aaae36e8613cb8b5780000a40f`. Line numbers and
  compiled bytecode sizes below refer to this revision.
- **Source:** high-level specification from lex-node (CEO), given in chat on 2026-12-09.
- **Related plans:** [Protocol improvement plan](protocol-improvement-plan.md) P1 (Board role) and
  P2 (class-level terms, `authorizedShares` unenforced). This plan carries out P2's cap enforcement and
  part of P1. It does not replace either item.
- **Related unmerged work:** branch `origin/feat/borgauth-upgrade` (BorgAuthV2 with `BOARD_EXECUTOR`
  and `DIRECTOR` membership bits, `specs/analysis/auth-v2.md` on that branch). Not merged to `develop`.
  This plan stays storage- and permission-compatible with it (see section 9).

## 1. Goal

The value statement from the specification: **"cyberCORPs makes it impossible for the company to break
its own rules."** No other tokenization product enforces the company's charter limits at the ledger.

The specification asks for five things. In the owner's priority order:

1. **Authorized units (most important).** Every cyberCORP knows how many units of each class and each
   series it may issue, or knows that a class or series is uncapped. Issuance past the limit is
   impossible.
2. **Changing the limits.** A process raises or lowers a limit. It follows normal corporate governance,
   usually board approval plus stockholder approval.
3. **Forward and reverse splits.** These change unit economics uniformly and correctly.
4. **The board.** The cyberCORP knows its board of directors, usually a Safe multisig, and can require
   the board's approval, for example before a split takes effect.
5. **Stockholder voting** by class, by series and on an as-converted basis, with a BORG-like
   relationship between the board multisig and the stockholder "DAO".

## 2. What exists today (and EVM constraints)

### 2.1 Protocol state at `2241930`

| Need | Current state | Evidence |
|---|---|---|
| Class and series model | A printer (`LedgerEntryToken`) is the series scope. The IssuanceManager keeps a class registry: `classId` → `SecurityClassInfo`, and each printer maps to one class. | `src/storage/IssuanceManagerStorage.sol:177-201`, `:342-385` |
| More than one class of a type | **Not possible.** `classIdByType` allows one class per `SecurityClass` enum value, so "Class A Common" and "Class B Common" cannot both exist. Class votes need real corporate classes. | `IssuanceManagerStorage.sol:349`, `:369`, `:401-410` |
| Authorized units | **Not on chain as a rule.** `SeriesTerms.authorizedShares` is an opaque 18-decimal wad value in extension payloads. Nothing compares it with issuance. | `src/storage/extensions/ShareExtension.sol:146`, `:300`; P2 in the improvement plan |
| Units scale & scrip vault | `unitsRepresented`, `ShareExtension.authorizedShares`, and `CertScripUnitPool.totalAssetsWad` **already share the same 18-decimal wad scale**. `executeScripifyCert` and `executeConvertScripToCert` move units 1:1 between `unitsRepresented` and `totalAssetsWad`. `scripRatio` converts only between underlying units and ERC-20 `CyberScrip` tokens. | `src/storage/RoundManagerStorage.sol:450-451`; `src/CertificateUriBuilder.sol:259`, `:417`; `IssuanceManagerStorage.sol:1124-1141`, `:1182-1237`; `LedgerEntryTokenStorage.sol:1094` |
| Outstanding units | **Not tracked.** Each LET holds `unitsRepresented`. No contract keeps a sum for a series or a class. | `src/interfaces/ILedgerEntryToken.sol:53`; `IssuanceManagerStorage.sol:231-239` |
| LET details write paths | **Multiple paths, not one.** `LedgerEntryTokenStorage.updateCertificateDetails` (`:804`) enforces `unitsReserved`, **but `recordAssign` (`:364-369`) also overwrites `certificateDetails[tokenId]` directly** without checking `unitsReserved`. Mints (`recordMint`, `recordMintAndAssign`, `recordMintFromAndAssign`) also write details. `voidCert` and `unvoidCert` (`LedgerEntryToken.sol:345-359`) do not guard against duplicate calls (`DealManagerStorage._voidCorpCerts` relies on `voidCert` being idempotent). | `src/storage/LedgerEntryTokenStorage.sol:312-369`, `:804-812`; `src/LedgerEntryToken.sol:345-359`; `src/storage/DealManagerStorage.sol:388-399` |
| Who can change units or class links | Mints, `assignCert` and `updateCertificateDetails` are `onlyIssuanceManager` (exact address). `voidCert` and `unvoidCert` are `onlyIssuanceManagerOrAdmin` (an officer can call them directly on the LET). `setPrinterClass`, `defineSecurityClass`, `updateSecurityClass`, `createCertPrinter` and `DealManager.setIssuanceManager` are `onlyOwner`. | `src/LedgerEntryToken.sol:147-277`, `:345-359`; `src/IssuanceManager.sol:165-232`; `src/DealManager.sol:381` |
| Issuance & escrow paths | Direct (`createCert*`), RoundManager `allocate` (mints into `RoundManager` escrow), DealManager `proposeDeal` (mints into `DealManager` escrow, voided on revoke/expire), secondary transfer (decrements seller lot first, then mints buyer lot; conserves units), scripify/convert (move units 1:1 between LETs and vault), forced scrip burn (removes units from vault). | `IssuanceManagerStorage.sol:739-934`, `:1064-1330`; `RoundManagerStorage.sol:474-507`; `DealManagerStorage.sol:158-161` |
| Splits | Off-chain / display only. `ShareExtensionLogic.recordStockSplit` rescales extension terms and appends a `SplitRecord`, and reverts unless `terms`, `conversionTriggers` and `splitHistory` sections are all present. No contract rescales `unitsRepresented` or the scrip vault. | `src/storage/extensions/ShareExtensionLogic.sol:181-228` |
| Board | **No board on `develop`.** Officers hold BorgAuth role 200, which passes every owner (99) and admin (98) check. Any officer can call `AUTH.updateRole`, add/remove officers, and swap `CyberCorp`/`DealManager` manager pointers. | `src/libs/auth.sol`; `src/CyberCorp.sol:183-288`; `src/CyberCorpFactory.sol:242-308` |
| Voting | None. Voting fields exist only as rendered extension terms. The control-agreement spec assumes voting stays with the registered owner (`legalOwnerOf`). | `ShareExtension.sol:113-165`; `notes/plans/control-agreement-encumbrance-spec.md:79`, `:141` |
| Upgrade & trust model | Each v3/v5 company owns its own UUPS proxies (`CyberCorp`, `IssuanceManager`, `DealManager`, `RoundManager`) and its own LET/scrip beacons. Upgrades are co-approved: MetaLeX publishes reference implementations via factories, and **each company decides whether and when to upgrade**. | `ownership-and-upgradeability.md`; `src/CyberCorp.sol:389-396`; `src/IssuanceManager.sol:424-470`, `:807-816` |

### 2.2 EIP-170 bytecode headroom

Compiled runtime sizes at `2241930` (`solc 0.8.28`, `via_ir = true`, `optimizer_runs = 15`):

| Contract / Linked Library | Runtime Size (bytes) | Free of 24,576 B | Implication |
|---|---:|---:|---|
| `LedgerEntryToken` | 24,417 | **159** | At the 24,576 B limit. Needs ABI-preserving view/legend extraction to a linked library before adding hooks, and cannot absorb cap/split/checkpoint state. |
| `LedgerEntryTokenStorage` | 23,671 | **905** | Nearly full. Can carry only a thin push hook (like `_notifyHolderTracker`), not backfill, splits, or vote checkpoints. |
| `IssuanceManagerStorage` | 24,376 | **200** | At the limit. New `IssuanceManager` logic belongs in a separate linked library or external per-company module. |
| `IssuanceManager` | 17,940 | **6,636** | Room for thin wrappers calling a new module or linked library. |
| `RoundManager` | 24,451 | **125** | At the limit. Avoid adding non-authoritative cap checks here; keep changes minimal (`splitEpoch` in `RoundManagerStorage`, 1,500 B free). |
| `DealManager` / `DealManagerStorage` | 22,517 / 10,970 | 2,059 / 13,606 | Moderate room; gate `setIssuanceManager` and `splitEpoch` / offer cancellation via linked storage libraries. |
| `CyberCorp` | 16,357 | **8,219** | Comfortable room for governance pointers and governed-mode gates. |
| `CyberCorpFactory` / `PumpCorpFactory` | 20,221 / 20,775 | 4,355 / 3,801 | Share a library helper across factories rather than duplicating formation wiring. |

**Architectural consequence.** Adding cap registries, backfill cursors, split state machines, and voting
checkpoints directly into `LedgerEntryToken` or `IssuanceManagerStorage` is blocked by the 24,576-byte
EIP-170 limit. At the same time, **moving them into a MetaLeX-owned shared singleton would break
cyberCORPs' co-approval trust model** (MetaLeX could unilaterally change rules across all companies at
once, contradicting *"the company can't break its own rules"*).

Therefore, the new components (`CapitalizationManager`, `GovernanceController`, `StockholderVoting`)
live **outside** the core contracts **as per-company UUPS proxies** governed by the **same co-approval
reference-upgrade gate** as `CyberCorp` and `IssuanceManager`.

## 3. Invariants

These are the rules the implementation must make impossible to break. Each one needs tests (section 7).

- **I1. Series cap:** for each printer with a `Capped` declaration, `outstanding(series) <= cap(series)`
  after every transaction.
- **I2. Class cap:** for each class with a `Capped` declaration, `Σ outstanding(series in class) <= cap(class)`
  after every transaction.
- **I3. Outstanding is exact and kept in sync:** `outstanding(series) = Σ(non-void LET.unitsRepresented) + pool.totalAssetsWad`
  in the printer's native 18-decimal wad scale (exact integer sum, no ratio conversion). Secondary
  transfers, scripify, and convert conserve `outstanding(series)` and `classOutstanding` without drift
  and never transiently exceed the cap. Duplicate `voidCert` / `unvoidCert` calls are idempotent. Mint
  and unvoid of a voided lot raise it; void of a live lot, forced scrip burn, and a reverse split may
  lower it. Reassigning a printer's class transfers its full outstanding atomically.
- **I4. Pending primary deals count toward caps:** a LET minted into `DealManager` or `RoundManager`
  escrow counts toward caps at mint, so every pending deal can finalize without exceeding the cap.
  Revoke, expiration void, or mutual void releases the room.
- **I5. A cap cannot go below outstanding:** lowering a cap below current outstanding units reverts.
  A class cap cannot be declared `Capped` until every printer assigned to that class is attached and
  backfilled (`isReady`).
- **I6. Limits and governance change only through the governed path:** once a company activates
  governed mode (section 5.2), no officer, manager, or BorgAuth role alone can change a cap, create or
  mutate a class, reassign a printer's class, detach the capitalization manager, swap a manager pointer,
  or run a split. Only `CyberCorp.governanceController()` can, with the approvals its policy requires.
- **I7. Splits preserve economics and vault backing:** after a split by `n/d`, each non-void lot's units
  equal `floor(old * n / d)` plus the chosen fraction treatment, while `issueTimestamp`,
  `acquisitionTimestamp`, and `extensionData` stay unchanged. Every scrip vault position (including on
  void lots that still carry a vault claim), `pool.totalAssetsWad`, and `scripRatio` (reduced by `gcd`)
  rescale together so every scrip unit keeps the same economic claim and flooring each position keeps
  `Σ effective_i <= totalAssetsWad` (Hexens MTLX1-5). Stale pre-split rounds and secondary offers cannot
  settle at pre-split prices, and open offers cannot block or freeze a corporate split.
- **I8. Votes are counted at a valid record date, excluding unissued escrow:** a holder's voting weight
  is their live units at `recordDate` (timestamp clock), never at vote time. A unit cannot vote twice in
  one proposal. `recordDate` cannot fall inside an active or historical split window. Unclosed
  primary-issuance escrow lots held by `DealManager` or `RoundManager` have not been issued to a
  stockholder yet, so they do **not** vote and are excluded from the voting denominator; lots with
  `unitsReserved > 0` (secondary offers or control agreements) remain registered to the holder and do
  vote.
- **I9. Approvals are bound, epoch-scoped, and single-use:** every board approval, stockholder consent,
  and controller action covers all six rules of the
  [attestation binding rule](../../specs/analysis/attestation%20binding%20rule.md) (`who`, `what`,
  `where`, non-zero `expiry`, single-use `nonce` + `governanceEpoch`, and authority at use). Any board,
  controller, or policy rotation invalidates all prior pending approvals in O(1).
- **I10. Legacy companies keep working with minimal overhead and safe upgrade order:** a company that
  has not attached caps or enabled governed mode behaves identically to today with no extra external
  calls. New storage uses namespaced slots (no collision with existing storage or `BorgAuthV2`), and
  upgrading the LET beacon and `IssuanceManager` in either order does not break live flows.
- **I11. No unilateral platform upgrades and no accidental bricking:** each company owns its own
  governance/cap/voting proxy with the existing reference-implementation co-approval gate (MetaLeX
  cannot unilaterally change a company's rules). Enabling governed mode, changing the board, and handing
  over the controller each require two-step acceptance (`propose` → `accept` by the incoming authority)
  and refuse zero addresses (plus non-contract addresses for `controller`).

## 4. Bypasses and failure modes the design must close

A cap enforced only at `createCert` would be easy to step around. Every path below is covered:

| Bypass / Failure Mode | Fix in this plan |
|---|---|
| Admin calls `LedgerEntryToken.unvoidCert` directly on a voided LET after cap room was reissued | LET pushes the lot change to the company's `CapitalizationManager` in `recordUnvoidLegalOwner`; it checks series and class caps and reverts `ExceedsAuthorizedUnits` (5.1). |
| Officer calls `IssuanceManager.assignCert` → `LedgerEntryTokenStorage.recordAssign` with inflated `details.unitsRepresented` | `recordAssign` enforces `details.unitsRepresented >= unitsReserved[tokenId]` and pushes the lot change through the same `CapitalizationManager` hook (5.1). |
| Officer calls `IssuanceManager.setPrinterClass(printer, 0)` (or moves it to an uncapped class) or mutates `updateSecurityClass` | In governed mode, `defineSecurityClass`, `updateSecurityClass`, and `setPrinterClass` are controller-only. Moving a printer shifts its outstanding atomically and enforces the destination class cap (5.1, 5.2). |
| Officer calls `IssuanceManager.createCertPrinter` for a `SecurityClass` with no class yet, auto-creating an uncapped class via `_getOrCreateClassId` | In governed mode, `createCertPrinter` does not auto-create a new class: it requires an existing `classId` (or controller approval to create a new class) and attaches the new printer to `CapitalizationManager` (5.1, 5.2). |
| Officer detaches `CapitalizationManager` from a LET printer | `LedgerEntryToken.setCapitalizationManager` is **`onlyIssuanceManager`**, never admin-callable. In governed mode, `IssuanceManager` cannot detach or replace it without the controller (5.1, 5.2). |
| Officer swaps manager pointers (`CyberCorp.setIssuanceManager`, `setDealManager`, `setRoundManager`, or `DealManager.setIssuanceManager`) | In governed mode, all four setters require `CyberCorp.governanceController()` (5.2). |
| Officer calls `scripifyCert` to lower LET units while `classOutstanding` misses vault units, then mints past class cap | `CapitalizationManager` tracks both `letUnits` and `vaultUnits`; `IssuanceManager` syncs `vaultUnits` on scripify (after LET decrement), convert (before LET increment), and forceScripBurn (5.1). |
| Officer edits extension `authorizedShares` in `seriesData` or `extensionData` | Extension values are display only. `CapitalizationManager` is the on-chain rule; renderers and webapp read from it when declared. |
| Round or deal mints past the cap | Authoritative cap check runs inside the LET mint chokepoint. |
| Officer uses v1 `BorgAuth.updateRole` or `setRoleAdapter` to grant governed authority | `governanceController` and `board` live in namespaced storage on `CyberCorp`, outside BorgAuth roles, so no `BorgAuth` role mutation grants governed authority (5.2). |
| Officer unilaterally triggers protocol/beacon upgrades in governed mode | Governed mode can route `_authorizeUpgrade` and beacon upgrade gates through the controller / board policy (decision D5). |
| Open secondary offer or accepted escrow freezes or blocks a corporate split | `beginSplit` checks `totalUnitsReserved == 0` up front (so batching never stalls mid-split), and the governance controller can force-cancel stale open offers (releasing pre-split reservations cleanly) while `splitEpoch` blocks stale rounds and offers from settling post-split (5.3). |
| Unclosed primary-deal escrow LETs held by `DealManager` / `RoundManager` inflate voting denominator | `StockholderVoting` excludes `DealManager` and `RoundManager` escrow lots from voting weight and voting supply while `CapitalizationManager` still counts them against caps (5.4). |
| MetaLeX unilaterally alters a company's governance or cap rules | Per-company UUPS proxies with reference-implementation co-approval (5.0). |
| MetaLeX factory keeps `OWNER_ROLE (99)` on v1 `BorgAuth`; v1 officers can still call `BorgAuth.updateRole` on non-governed roles | Stated v1 residual until `BorgAuthV2` (section 9). Because governed slots sit outside `BorgAuth`, neither factory role 99 nor `updateRole` can bypass governed caps, classes, manager pointers, or splits. |

## 5. Design

### 5.0 Modular per-company architecture

To respect both the **24,576-byte EIP-170 limit** and cyberCORPs' **per-company co-approval upgrade
model** (`ownership-and-upgradeability.md`):

1. **Per-company UUPS proxies (not MetaLeX-owned shared singletons):**
   - `CapitalizationManager` (Phase 1, extended in Phase 3): caps, outstanding tallies, backfill, split
     lifecycle, split locks, `splitEpoch`, and class voting/conversion settings for **one company**.
   - `GovernanceController` (Phase 2): approval policies, EIP-712 action approvals, `governanceEpoch`,
     and execution of governed actions for **one company**.
   - `StockholderVoting` (Phase 4): record-date vote checkpoints, multi-electorate proposals, batched
     written consents, and on-chain voting for **one company**.
   - Each proxy is a minimal ERC-1967 proxy deployed lazily on opt-in (for legacy companies) or at
     formation (for new companies) via factory CREATE2, using the **exact same co-approval upgrade
     pattern** as `CyberCorp` and `IssuanceManager`: `_authorizeUpgrade` requires company authority
     (governed controller once in governed mode) AND `newImpl == factory.getRefImplementation()`.
   - Because each proxy serves one company, storage is simpler (no outer `company` mapping keys),
     blast radius is isolated per company, MetaLeX cannot unilaterally change any company's rules, and
     a company can later migrate its `governanceController` slot to a custom controller (Phase 5).
2. **One thin push hook in `LedgerEntryTokenStorage` serves Phases 1, 3, and 4:**
   - Phase 1 adds one storage slot (`address capitalizationManager`, settable only by `IssuanceManager`)
     and one compact push hook (`onLotUnitsChange(tokenId, owner, liveUnits)`).
   - Phase 3 (split lock) and Phase 4 (vote checkpoints) consume that same stream via
     `CapitalizationManager` — **Phase 4 needs no `LedgerEntryToken` upgrade**.
3. **Bytecode hygiene before feature additions:**
   - Move inline view/legend helpers out of `LedgerEntryToken` into a second linked library with no
     ABI or storage changes so `LedgerEntryToken` (159 B free) and `LedgerEntryTokenStorage` (905 B
     free) regain headroom.
   - Keep `IssuanceManagerStorage` (200 B free) frozen in size by placing new `IssuanceManager`
     delegatecall helpers in a separate linked library (mirroring `DealManager`'s existing multi-library
     split).
   - Store all new governance/cap pointers in ERC-7201 namespaced storage so there is no slot collision
     with existing layouts or `BorgAuthV2`.

```mermaid
flowchart LR
    subgraph Company["Per-Company Proxies (co-approved upgrades via MetaLeX factories)"]
        CORP["CyberCorp<br/>(board, governanceController, governedMode)"]
        IM["IssuanceManager"]
        LET["LedgerEntryToken (BeaconProxy)<br/>1 slot + 1 push hook"]
        CAP["CapitalizationManager<br/>• Caps & Exact Tally<br/>• Backfill & Split Lifecycle"]
        GOV["GovernanceController<br/>• Policies & EIP-712 Approvals<br/>• governanceEpoch"]
        VOTE["StockholderVoting<br/>• Record-Date Checkpoints<br/>• Multi-Electorate Proposals"]
        RM["RoundManager"]
        DM["DealManager"]
    end

    BOARD["Board (Safe or EOA)"] --> GOV
    GOV -->|onlyController| CORP
    GOV -->|onlyController| IM
    GOV -->|onlyController| CAP
    GOV -->|onlyController| DM
    GOV -. reads passed proposal .-> VOTE
    LET -->|"onLotUnitsChange(tokenId, owner, liveUnits)"| CAP
    IM -->|"onVaultSync / onPrinterClassChanged"| CAP
    CAP -->|"split rescale (via IM)"| IM
    CAP -->|"if voting enabled"| VOTE
    RM -. checks splitEpoch .-> CAP
    DM -. checks splitEpoch / forceCancel .-> CAP
```

### 5.1 Phase 1: authorized units and outstanding tally (first deliverable)

**Core contract changes:**

- **`LedgerEntryTokenStorage`:**
  - Appends one slot: `address capitalizationManager` (default `address(0)` on legacy printers).
  - `setCapitalizationManager(address)` is **`onlyIssuanceManager`** (never admin-callable).
  - Fixes `recordAssign` (`:364-369`) to enforce `details.unitsRepresented >= unitsReserved[tokenId]`
    just like `updateCertificateDetails`.
  - Pushes `onLotUnitsChange(tokenId, owner, liveUnits)` (where `liveUnits = isLive ? unitsRepresented : 0`)
    at all 9 lot-state mutation paths: `recordMint`, `recordMintAndAssign`, `recordMintFromAndAssign`,
    `recordAssign`, `updateCertificateDetails`, `_setLegalOwner`, `recordVoidLegalOwner`,
    `recordUnvoidLegalOwner`, and `recordBurnLegalOwner`.
  - Push (not pull) is required because `safeMintAndAssign` writes storage before `_safeMint`. When
    `capitalizationManager == address(0)`, the hook returns after a single storage read (no external
    calls, no upgrade-ordering hazard between LET beacon and `IssuanceManager`).
- **`IssuanceManager` (via a new linked library):**
  - Stores `address capitalizationManager` in a new ERC-7201 namespace.
  - Wires `printer.setCapitalizationManager(capManager)` automatically on new printers in
    `executeCreateCertPrinter`, and provides an attachment path for legacy printers.
  - Syncs scrip vault changes to `CapitalizationManager.onVaultSync(printer, pool.totalAssetsWad)` with
    non-reverting order:
    - `executeScripifyCert`: decrement LET **before** syncing vault up (peak total never rises).
    - `executeConvertScripToCert`: withdraw vault and sync vault down **before** incrementing/minting
      LET (peak total never rises).
    - `executeForceScripBurn`: withdraw vault and sync vault down (lowers `vaultUnits` and
      `classOutstanding`).
  - `executeSetPrinterClass` notifies `CapitalizationManager.onPrinterClassChanged` to shift the
    printer's outstanding atomically between classes and check the destination class cap.

**`CapitalizationManager` (per-company UUPS proxy):**

- **Cap state:** `Undeclared` (legacy default), `Uncapped` (explicitly no limit), or `Capped(amount)`,
  stored per printer (series cap) and per `classId` (class cap).
- **Exact, idempotent accounting (18-decimal wad — native `unitsRepresented` scale):**
  - Tracks `letUnits`, `vaultUnits`, and per-lot `(lotUnits[tokenId], lotOwner[tokenId])` per printer,
    plus `classOutstanding[classId]`.
  - `onLotUnitsChange` (callable only by a registered printer, keyed by `msg.sender`) diffs against
    `(lotUnits[tokenId], lotOwner[tokenId])`: duplicate `voidCert` / `unvoidCert` calls and revisited
    backfill tokens are automatic no-ops. On any unit increase, enforces I1 (series cap) and I2 (class
    cap), reverting `ExceedsAuthorizedUnits(scope, cap, wouldBe)`.
  - `outstanding(printer) = letUnits + vaultUnits` directly with no ratio conversion.
- **Legacy backfill:**
  - On attach: snapshots `target = printer.totalSupply()` and `vaultUnits = pool.totalAssetsWad`;
    `ready = (target == 0)`.
  - Permissionless, bounded cursor `backfill(printer, count)` walks `[cursor, min(cursor + count, target))`
    idempotently (safe alongside live mints/voids/transfers) and sets `ready = true` at `target`.
  - Declaring a `Capped` series requires `isReady(printer)`. Declaring a `Capped` class requires every
    printer in that class to be attached and `isReady`.
- **Declaring limits:** `declareSeriesCap` and `declareClassCap`:
  - Before governed mode: callable by `IssuanceManager` owner role (lets existing companies enter charter
    numbers).
  - After governed mode: **only** `CyberCorp.governanceController()`.
  - Lowering below current `outstanding` reverts (I5). Emits `AuthorizedUnitsChanged` (MTLX1-19).
- **Factories:** keep existing `deployCyberCorp*` signatures ABI-unchanged; share a factory library
  helper so new companies can deploy/wire their `CapitalizationManager` and declare initial caps
  atomically at formation without duplicating bytecode across all four factories.
- **Views:** `authorizedUnits(scope)`, `outstandingUnits(scope)`, `availableUnits(scope)`,
  `isReady(printer)`, and `isGoverned()`.

### 5.2 Phase 2: the board and the governance controller

**`CyberCorp` storage (ERC-7201 namespace):**

- `board`, `pendingBoard`, `governanceController`, `pendingGovernanceController`, and `governedMode`
  (default false).

**Two-step activation and handover (I11 — avoids bricking & closes MTLX1-14/20):**

- **Enabling governed mode:** officer calls `proposeGovernance(board, controller)` (non-zero `board`;
  `controller` must be a deployed contract). `governedMode` activates only when **`board` calls
  `acceptGovernance()`**, proving the board address can execute before officers lose direct access.
  *(Whether `board` must be a contract/Safe or may be an EOA for solo founders is decision D10.)*
- **Board replacement and controller handover:** two-step `propose` → `accept`. Acceptance revokes the
  prior authority atomically (Hexens MTLX1-14), rejects `address(0)` (last-board guard), and increments
  `governanceEpoch++` on the controller, invalidating all prior pending approvals in O(1) (MTLX1-20).

**Governed action boundary (once `governedMode == true`, caller must be `governanceController`):**

- `CapitalizationManager`: `declareSeriesCap`, `declareClassCap`, `beginSplit`, `cancelSplit`, class
  voting/conversion settings, and `CapitalizationManager` UUPS upgrades.
- `IssuanceManager`: `defineSecurityClass`, `updateSecurityClass`, `setPrinterClass`,
  `setCapitalizationManager`, and `createCertPrinter` when creating a new class.
- `CyberCorp`: `setIssuanceManager`, `setDealManager`, `setRoundManager`, `proposeBoard`,
  `proposeController`, and (per decision D5) officer management (`addOfficer`/`removeOfficer`/`updateOfficer`)
  and protocol/beacon upgrades (`_authorizeUpgrade`, beacon upgrades).
- `DealManager`: `setIssuanceManager` and split-time offer cancellation.

*(On v1 companies, existing role-200 officers retain `BorgAuth.updateRole` for non-governed operational
roles until downgraded or migrated to `BorgAuthV2`; none of the governed paths above trust BorgAuth roles
in governed mode.)*

**`GovernanceController` (per-company UUPS proxy):**

- **Approval policy:** configurable per `actionType`:

| Action Type | Default policy (to confirm with counsel, decision D5) |
|---|---|
| Raise or lower a class cap | Board + stockholders entitled to vote + affected class vote (DGCL §242(b)(2) default unless charter opts out) |
| Series cap within a class cap (blank-check preferred) | Board |
| Create/update class or reassign printer class | Board + stockholders |
| Forward or reverse split | Board + stockholders (with statutory/charter exceptions such as DGCL §242(d)) |
| Swap a manager contract / protocol upgrade | Board |
| Change policy or controller | Board + stockholders |
| Replace the board | Stockholders (Phase 5) or Board (self-replacement before Phase 5) |

- **Bound EIP-712 approvals (I9 — covers all six rules of `attestation binding rule.md`):**
  - Binds EIP-712 domain (`chainId`, `verifyingContract = controller`), `company`, `governanceEpoch`,
    `actionType`, `target`, `keccak256(calldata)`, `consentDocHash`, single-use `nonce`, and a required
    non-zero `expiry` (`expiry != 0 && block.timestamp <= expiry`, addressing Pashov AI #4).
  - **Board proof:** direct call from `board` first (simplest to audit); optional EIP-1271 signature
    support uses the same typed digest.
  - **Stockholder proof before Phase 4:** `consentDocHash` carries the hash of the signed written
    consent (§228) or meeting record attested by the board and emitted on chain, explicitly labelled as
    **attested**, not enforced (decision D9).
  - **Stockholder proof after Phase 4:** verifies a passed, unconsumed proposal in `StockholderVoting`
    bound to the exact action digest.

### 5.3 Phase 3: forward and reverse splits

**Scope:** one whole class (every printer assigned to `classId`) by rational ratio `n / d`
(`n > 0, d > 0, n != d`). Series-only splits are deferred (decision D7).

**Method: locked, cursor-batched literal rewrite.** Stored `unitsRepresented` stays the literal ledger
so renderers, secondary trades, scrip vaults, and indexers all continue reading literal stored units.

**Handling open offers, accepted escrows, and open rounds without DoS or reservation mismatch:**

- **Why not rescale `unitsReserved` in place:** `SecondaryTradeStorage.cancelOffer` releases reservations
  by calling `decreaseUnitsReserved(tokenId, offer.units)` using the original pre-split `offer.units`
  (`SecondaryTradeStorage.sol:309`). Rescaling `unitsReserved` while `offer.units` stays pre-split would
  either revert on reverse splits or leave stuck reservations on forward splits.
- **Clean solution (two pieces):**
  1. **Clean pre-split clearance + O(1) reservation guard:** track `totalUnitsReserved[printer]` in O(1)
     and require `totalUnitsReserved[printer] == 0` in `beginSplit` **before** locking the class (so
     `processSplitBatch` can never stall halfway through a locked split). To prevent any holder from
     DoS-ing a split with an open offer, add a controller-callable `forceCancelOfferForSplit(offerId)`
     on `DealManager` that cancels open offers on a printer preparing to split, releasing their exact
     pre-split `freeUnits` cleanly and refunding buy-side payment. Any in-flight accepted secondary
     escrows either settle/expire first or are voided with buyer refund and exact reservation release.
  2. **`splitEpoch` for rounds and offers:** `CapitalizationManager` increments `splitEpoch[printer]` on
     each split. `RoundManagerStorage` and `SecondaryTradeStorage` snapshot `splitEpoch` at round/offer
     creation and refuse to allocate or settle once `splitEpoch` advances (while remaining
     cancellable/refundable).

**Lifecycle (orchestrated by `CapitalizationManager`, executed through `IssuanceManager`):**

1. **`beginSplit(classId, n, d, fractionPolicy, rescaleCaps, approvalRef)` (controller only):**
   - Preconditions: every printer in `classId` is attached, `isReady`, and has `totalUnitsReserved == 0`;
     class is not already locked; `n > 0, d > 0, n != d`.
   - Snapshots per printer: `target = printer.totalSupply()`, `cursor = 0`, `prePoolAssetsWad`,
     `preLossIndex`, `preLossScale`, and `splitStartTs = block.timestamp`.
   - Locks the class (`splitLocked[classId] = true`), blocking mints, transfers, `assignCert`,
     `updateCertificateDetails`, `voidCert`, `unvoidCert`, `increaseUnitsReserved`, `scripifyCert`,
     `convertScripToCert`, and `forceScripBurn`.
2. **`cancelSplit(classId)` (controller only):** allowed **only** while every printer has `cursor == 0`
   (before any lot is mutated). Once batching begins, permissionless batches drive the split to
   completion.
3. **`processSplitBatch(classId, printer, count)` (permissionless, bounded):**
   - Walks monotonic `cursor` over `[cursor, min(cursor + count, target))` via `tokenByIndex(i)` so
     every lot is visited once with no per-token processed-flag storage.
   - **Active lots:** computes `newUnits = mulDiv(oldUnits, n, d)` plus `fractionPolicy` (decision D6)
     and updates only `unitsRepresented` via a lean `onlyIssuanceManager` rescale helper (voiding if
     `newUnits == 0`, which keeps `holderAcct` and `HolderLimitTracker` accurate). Leaves
     `issueTimestamp`, `acquisitionTimestamp` (MTLX1-8), and `extensionData` (MTLX1-28) untouched.
   - **Vault positions (active AND void lots):** because an admin can call `voidCert` directly on a lot
     that still holds a scrip vault claim, `processSplitBatch` inspects **every** token in `[0, target)`
     — including void lots — for an active vault position (`vaultEpoch == pool.vaultEpoch && lossIndex != 0`).
     It materializes the effective claim using the snapshotted `(preLossIndex, preLossScale)` and writes
     the floored rescaled `vaultNominalShares = mulDiv(effective, n, d)` and `maxUnitsRepresented` at
     the normalized index `(ONE, 0)`.
   - Updates `CapitalizationManager` tallies and (if Phase 4 voting is enabled) writes post-split
     checkpoints.
   - *Mid-split reads:* while `splitLocked[classId]` is true, the class is frozen and vault/unit views
     surface `splitInProgress = true` so indexers and the webapp do not consume half-migrated pool
     attribution before `finalizeSplit`.
4. **`finalizeSplit(classId)` (permissionless once every printer's `cursor == target`):**
   - **Scrip vault & ratio:** for each printer with a scrip pool, rescales
     `pool.totalAssetsWad = mulDiv(prePoolAssetsWad, n, d)`, sets `pool.totalNominalShares = pool.totalAssetsWad`,
     resets `pool.lossIndex = ONE, pool.lossScale = 0`, and syncs `vaultUnits`. Flooring each lot keeps
     `Σ effective_i <= totalAssetsWad` (Hexens MTLX1-5) for both forward and reverse splits. Updates
     `scripRatio` to `(num * d / g, den * n / g)` where `g = gcd(num * d, den * n)` (using `mulDiv` to
     prevent overflow across repeated splits), via a split-only path that preserves `setScripRatio`'s
     `ScripOutstanding` guard (`IssuanceManagerStorage.sol:955-971`, Pashov AI #5).
   - **Caps & conversion ratios:** rescales declared caps if authorized (or checks `newOutstanding <= cap`
     otherwise) and rescales `conversionRatio` (reduced by `gcd`) on classes converting into `classId`.
   - **Records & unlock:** appends a native `SplitRecord`, increments `splitEpoch[printer]++`, records
     `splitEndTs`, and unlocks the class. Optional `ShareExtensionLogic.recordStockSplit` display sync on
     `seriesData` runs in a `try/catch` (or separate post-split call) so missing extension sections can
     never block `finalizeSplit`.

**Reverse-split fractions (decision D6):** support cash in lieu (floor units, emit event per holder for
off-chain payout, void zeroed lots), round up to a whole/minimum unit (requires cap room), or fractional
scrip where scrip is deployed. Counsel chooses the default.

### 5.4 Phase 4: stockholder voting

**Prerequisite — real corporate classes (decision D2):** lift the one-class-per-`SecurityClass`
uniqueness check on explicit class creation/update while keeping `classIdByType` intact for the legacy
8-arg `createCertPrinter`, and add an explicit-`classId` printer-creation path. Existing class IDs are
preserved.

**`StockholderVoting` (per-company UUPS proxy):**

- **No `LedgerEntryToken` upgrade needed:** subscribes to `CapitalizationManager`'s existing Phase 1
  lot-change stream when voting is enabled (non-voting companies pay no checkpoint gas).
- **Record-date checkpoints:** timestamp-keyed checkpoints (consistent across Ethereum, Base, Arbitrum,
  and Robinhood, matching Delaware calendar record dates; e.g. OpenZeppelin `Checkpoints`) maintained
  per `(printer, legalOwner)` and per `printer` (`votingSupply`).
  - **Unissued escrow excluded:** lots registered to `DealManager` or `RoundManager` represent unclosed
    subscriptions that have not been issued to a stockholder yet; they carry zero voting weight and are
    excluded from `votingSupply` (while remaining counted in `CapitalizationManager` caps). Secondary-trade
    and control-agreement lots stay registered to the holder and vote normally.
  - Scrip vault units do not vote by default; denominator inclusion follows decision D8.
- **Split-window safety:** `createProposal` reverts if any electorate class is split-locked or if
  `recordDate` falls inside any historical `[splitStartTs, splitEndTs]` window or in the future.
  Conversion ratios and `votesPerUnit` are read/snapshotted as of `recordDate`.
- **Electorates:** a proposal names one or more electorates and passes only if every electorate passes
  its threshold (typically majority of outstanding voting units in that electorate):
  - **Series vote:** one printer.
  - **Class vote:** all printers assigned to one `classId`.
  - **As-converted vote:** multiple classes converted via on-chain conversion ratios (1:1 default) and
    `votesPerUnit` stored on `CapitalizationManager` (not extension JSON).
- **Written consents & on-chain voting:** supports both direct on-chain votes and batched off-chain
  written consents using EIP-712 + **EIP-1271** (so Safe/smart-wallet stockholders can sign off-chain
  consents). Each proposal and consent binds the exact `actionHash` (I9), enforces `hasVoted` (I8), and
  is consumed atomically when `GovernanceController` executes.

### 5.5 Phase 5: BORG-like board and stockholder relationship

The board acts; stockholder governance checks and overrides it:

- Governed actions requiring stockholder consent in `GovernanceController` verify passed proposals from
  `StockholderVoting`.
- Stockholders can replace the board: a passed proposal authorizes `GovernanceController` to update
  `CyberCorp.board` (or rotate board Safe signers through a Safe module).
- Optionally, a Safe Guard blocks the board Safe from calling governed targets directly without a
  matching controller approval, and companies wanting bespoke DAO governance can hand over
  `CyberCorp.governanceController` via the two-step transfer.

## 6. Delivery plan

| Phase | Deliverable | Depends on | Release / Upgrade Surface |
|---|---|---|---|
| 0 | Owner and counsel decisions D1–D10. Verify all audit statuses in section 8 against current code and deployed implementations. Create task record under `notes/ai/tasks/`. | none | none |
| 1 | Bytecode hygiene (linked view/legend extraction), unified LET push hook + `recordAssign` fix, per-company `CapitalizationManager` (caps, exact tally, backfill, views) + factory ref gate, `IssuanceManager` vault/class hooks, shared factory helper | 0 | New `CapitalizationManager` ref impl + factory; LET beacon + `IssuanceManager` ref upgrades |
| 2 | Namespaced governance slots on `CyberCorp`, per-company `GovernanceController` (policies, EIP-712, `governanceEpoch`, two-step handover) + factory ref gate, governed-mode gates across `CyberCorp`, `IssuanceManager`, `DealManager` | 1 | New `GovernanceController` ref impl + factory; `CyberCorp`, `IssuanceManager`, `DealManager` upgrades |
| 3 | Class splits (`beginSplit`, `cancelSplit`, cursor-batched `processSplitBatch`, `finalizeSplit`), lean LET rescale helper, atomic vault (incl. void lots) + `gcd` `scripRatio` rescale, `totalUnitsReserved`, `forceCancelOfferForSplit`, and `splitEpoch` checks | 1, 2 | `CapitalizationManager`, LET beacon, `IssuanceManager`, `RoundManager`, `DealManager` upgrades |
| 4 | Multi-class per `SecurityClass` (D2), per-company `StockholderVoting` (checkpoints, series/class/as-converted electorates, EIP-712 + EIP-1271 batched consents) + factory ref gate | 1, D2 | New `StockholderVoting` ref impl + factory; `CapitalizationManager` + `IssuanceManager` upgrades (**no LET upgrade needed**) |
| 5 | Stockholder board replacement; Safe module and guard | 2, 4 | New Safe module/guard; optional `GovernanceController` upgrade |

Phase 1 can ship alone and delivers the core cap enforcement. Before Phase 2 ships, an officer with role
200 can still call `declareSeriesCap` / `declareClassCap` directly, so Phase 1 prevents accidental or
operational over-issuance across every issuance path, while Phase 2 enforces governance separation
against a unilateral officer. Product copy must state that distinction clearly.

Each phase is a separate PR with independent external-model review as required by `AGENTS.md`, EIP-170
bytecode size checks, and Safe upgrade batch scripts matching the v5 release pattern. Source merge, unit
tests, fork tests, independent review, deployment, and integration acceptance remain separate gates.

## 7. Acceptance tests

Each suite runs on both a fresh company and a forked legacy v5 company after upgrade, plus an EIP-170
runtime size check (`< 24,576` B) on every modified contract and library.

**Phase 1**

- Mint up to series cap succeeds; +1 wei reverts `ExceedsAuthorizedUnits`. Same for class cap across two
  series printers.
- `RoundManager.allocate`, `DealManager.proposeDeal`, `createCert`, `createCertAndAssign`,
  `createCertAndAssignWithName`, `createCertSignAndAssign`, and `assignCert` (`recordAssign`) each refuse
  increases past the cap; `recordAssign` refuses dropping units below `unitsReserved`.
- Void → reissue room → direct admin `unvoidCert` reverts `ExceedsAuthorizedUnits`. Duplicate `voidCert`
  and duplicate `unvoidCert` are idempotent.
- Secondary transfer, `scripifyCert`, and `convertScripToCert` at 100% of series and class caps succeed
  without transient revert and keep `letUnits + vaultUnits` and `classOutstanding` exact.
- `forceScripBurn` lowers `vaultUnits` and `classOutstanding`; revoked/expired deals release room.
- `setPrinterClass` moves outstanding atomically between classes and reverts if destination class cap
  would be exceeded.
- Lowering a cap below outstanding reverts; lowering to exactly outstanding succeeds.
- Unattached / `Undeclared` printer behaves identically to v5 with zero extra external calls; upgrading
  LET beacon before `IssuanceManager` (and vice versa) breaks nothing.
- Backfill: `Capped` series declaration before `isReady` reverts; `Capped` class declaration reverts if
  any printer in the class is unattached or not ready; batched backfill matches brute-force sum even with
  concurrent mints/voids; fuzz/invariant suite holds I1–I3 across random sequences of unit-moving calls.
- Direct admin attempt to detach `CapitalizationManager` on LET reverts; per-company UUPS upgrade
  requires both company authority and MetaLeX reference implementation.
- Events emitted for every declaration, attachment, and class change (Hexens MTLX1-19).

**Phase 2**

- In governed mode, officer (role 200) calls to `declare*Cap`, `defineSecurityClass`,
  `updateSecurityClass`, `setPrinterClass`, `createCertPrinter` (new class), `CyberCorp.setIssuanceManager`,
  `setDealManager`, `setRoundManager`, and `DealManager.setIssuanceManager` revert; `AUTH.updateRole`
  and `AUTH.setRoleAdapter` do not grant governed authority.
- Two-step activation (`proposeGovernance` → `acceptGovernance`) prevents bricking on a wrong board
  address; `acceptBoard` and `acceptController` reject `address(0)` and revoke the prior authority.
- Rotating board, controller, or policy increments `governanceEpoch`, invalidating all prior pending
  approvals in O(1) (Hexens MTLX1-20).
- EIP-712 approval cannot be replayed, used with `expiry == 0` or past expiry, used for different
  arguments/`consentDocHash`, or used on another company or chain.

**Phase 3**

- 2:1 forward and 1:10 reverse splits over many holders in cursor batches: every lot matches the formula,
  totals match, `issueTimestamp`, `acquisitionTimestamp`, and `extensionData` stay unchanged, and
  `holderAcct` / `HolderLimitTracker` stay exact (including lots voided to zero).
- Voided lot that still holds a scrip vault claim is rescaled in `processSplitBatch`, keeping
  `Σ effective_i <= totalAssetsWad` on reverse splits (MTLX1-5).
- Repeated splits reduce `scripRatio` by `gcd` without overflow; scrip holders redeem the same economic
  share before and after; `AuditEconomicsScripVoid` and `AuditScripRedemptionVsLotClaim` pass post-split.
- `beginSplit` reverts when `totalUnitsReserved > 0`; `forceCancelOfferForSplit` releases exact pre-split
  reservations cleanly so an open offer cannot block a split; `cancelSplit` works only at `cursor == 0`;
  locked class blocks mints, transfers, assign, void/unvoid, scripify, convert, forceScripBurn, and
  `increaseUnitsReserved`.
- Pre-split open rounds and secondary offers refuse to allocate/settle once `splitEpoch` increments and
  remain cancellable/refundable.
- `finalizeSplit` succeeds even when `seriesData` is empty or omits `conversionTriggers`/`splitHistory`.
- Reverse split tested under every fraction policy (D6).

**Phase 4**

- Multiple classes of the same `SecurityClass` enum coexist without breaking legacy `classId`s or 8-arg
  `createCertPrinter`.
- Units moved after `recordDate` do not change votes; a unit cannot vote twice; proposals with
  `recordDate` inside a split window or while split-locked revert.
- Unclosed primary-deal / round escrow lots held by `DealManager` / `RoundManager` have zero voting
  weight and are excluded from the voting denominator; secondary-trade / control-agreement lots vote with
  the registered holder.
- Series, class, and as-converted electorates enforce thresholds independently; batched EIP-712 and
  EIP-1271 written consents (including Safe wallet voters) verify and bind `actionHash`.

Transaction flows preserve sign → simulate → submit coverage on a test network, with explicit success
and refusal cases, before any live release.

## 8. Related audit findings

Sources searched: `audits/hexens-metalex-jul-aug26(Final).pdf`, `audits/Metavest - Zellic Audit Report.pdf`
(MetaVest only, nothing related), `cybercorps-contracts-pashov-ai-audit-report-20260723-012132.md`,
`specs/analysis/`, `test/Audit*.t.sol`, `proportional-scrip-vault-notes.md`,
`notes/ai/tasks/holder-limit-tracker.md`, and git fix history. Report statuses below must still be
re-verified against the target revision and deployed implementations in Phase 0 unless noted.

| Finding | Severity | Recorded response | Bearing on this plan |
|---|---|---|---|
| Hexens MTLX1-28: unit movements do not preserve partly paid balances | Low | Acknowledged | Splits leave `extensionData` untouched. Does not reopen this. |
| Hexens MTLX1-8: `convertScripToCert` merges lots and keeps an old holding period | Medium | Acknowledged | Splits keep `issueTimestamp` and `acquisitionTimestamp` untouched. No new merge path. |
| Hexens MTLX1-14: ownership transfer does not revoke the previous owner | Low | Acknowledged | Two-step board and controller handovers revoke the previous authority atomically; do not copy BorgAuth's transfer pattern. |
| Hexens MTLX1-20: one admin bypasses the two-key kill switch by rotation | Low | Fixed (`b381240`) | `governanceEpoch++` invalidates all pending approvals in O(1) on any board, controller, or policy rotation. |
| Hexens MTLX1-17: stale authority signatures can be replayed | Medium | Acknowledged | EIP-712 approvals bind non-zero `expiry`, single-use `nonce`, and `governanceEpoch` (I9). |
| Hexens MTLX1-24: issuer authorization does not bind investor terms | Low | Acknowledged | Approvals bind full `target`, `keccak256(calldata)`, `actionType`, and `consentDocHash` (I9). |
| Hexens MTLX1-18: look-through tally corrupted if badge wired late | Low | Fixed (`43ad888`) | Backfill is idempotent and `Capped` declarations require `isReady` across all printers in scope. |
| Hexens MTLX1-25, MTLX1-34, MTLX1-16: voided LETs in trades, cancelled LETs left active, voiding nonexistent LETs | Low / Low / Informational | Fixed (`ddc938c`, `51009da`) | Per-lot `lotUnits` tracking handles void, unvoid, duplicate calls, and nonexistent IDs idempotently. |
| Hexens MTLX1-36: cross-holder de-scripification leaves ghost holders | Low | Fixed (`ef0b322`) | Unified LET push hook follows the same void/legal-owner chokepoints as the holder tally. |
| Hexens MTLX1-5: cross-certificate vault share growth | Medium | Fixed (regression tests exist in `AuditEconomicsScripVoid.t.sol` and `AuditScripRedemptionVsLotClaim.t.sol`; re-verify in Phase 0) | Split vault rescaling floors per-lot shares (including on void lots with claims) and resets the normalized index so `Σ effective_i <= totalAssetsWad` holds. |
| Hexens MTLX1-35 and MTLX1-38: printer and live-scrip upgrades | Medium / Medium | Fixed / Acknowledged | Appended / ERC-7201 storage and per-company co-approved upgrades must be tested against live forked state in both upgrade orders. |
| Hexens MTLX1-19: core setters emit no events | Informational | Fixed | Every new setter and declaration emits an event. |
| Pashov AI #2: unbounded `O(totalSupply)` `_zeroAllVaultNominals` loop | Conf. 80 | Fixed at `2241930` (`vaultEpoch++` in `_resetVaultPositions`, `IssuanceManagerStorage.sol:1577-1583`) | Backfill and split processing use bounded monotonic cursors; approval invalidation uses O(1) `governanceEpoch++`. |
| Pashov AI #4: `expiry == 0` sentinel confusion | Conf. 80 | Pattern noted | Governance approvals and voting consents explicitly require `expiry != 0 && block.timestamp <= expiry`. |
| Pashov AI #5: `setScripRatio` reprices outstanding scrip | Conf. 72 | Guarded at `2241930` (`ScripOutstanding`, `IssuanceManagerStorage.sol:955-971`) | Split path rescales vault and `scripRatio` (`gcd`-reduced) atomically while leaving `setScripRatio`'s guard intact. |

Also respected: the saved decision that the legacy escrow allowlist covers existing factories only (no
change here), and the 2026-10-11 LET footer wording (no renderer text change here).

## 9. Relationship to BorgAuthV2

The unmerged `feat/borgauth-upgrade` branch introduces `BorgAuthV2` with `rootAuthority`, a
`BOARD_EXECUTOR` bit, a `DIRECTOR` bit, and named permissions (`ISSUE_SECURITIES`,
`MANAGE_SECURITY_CLASSES`, `CONFIGURE_PROTOCOL`, `APPROVE_UPGRADE`, `MANAGE_OFFICERS`). Its spec
notes that v1-to-v2 migration is not yet built, and live companies are v1.

Because this plan keeps governance state in ERC-7201 namespaced storage and routes governed actions
through `CyberCorp.governanceController()` independently of `BorgAuth`:

- It works on v1 companies now with no storage-slot collision against `BorgAuthV2`.
- On `BorgAuthV2` companies, `CyberCorp.board` aligns with `BOARD_EXECUTOR` and governed actions map
  cleanly to `governanceController` (or a dedicated v2 permission held only by the controller).
- Cap enforcement and board governance are not blocked on the v1→v2 auth migration (decision D1).

## 10. Decisions needed

| # | Decision | Recommendation |
|---|---|---|
| D1 | Build with a BorgAuth-version-independent controller now, or wait for `BorgAuthV2` | Version-independent controller now (ERC-7201 compatible with `BorgAuthV2`) |
| D2 | Allow more than one class per `SecurityClass` enum (needed for class votes and real charters) | Yes; lift uniqueness on explicit class creation while keeping legacy `classIdByType` intact |
| D3 | New companies start in governed mode, or opt in | Opt in for Phase 1; default on (with two-step board activation) after Phase 2 ships |
| D4 | Count pending primary-deal escrow LETs against caps at proposal, while excluding those unissued lots from the voting denominator | Yes (I4 + I8; confirm with counsel) |
| D5 | Default approval policy per action type (DGCL §242(b)(2) class votes, §242(d) split exceptions, and whether governed mode also gates officer management & protocol/beacon upgrades) | Counsel to set defaults; policy is configurable per company |
| D6 | Reverse-split fraction policy default | Counsel to choose default; support cash-in-lieu, round-up, and fractional scrip |
| D7 | Splits by class only, or by series too | Class first |
| D8 | Do units in the scrip vault vote, and do they count in the voting denominator | Do not vote; denominator inclusion configurable per charter |
| D9 | Stockholder approval before Phase 4: is a board-attested `consentDocHash` acceptable | Yes, explicitly labelled as attested, not on-chain enforced |
| D10 | May `CyberCorp.board` be an EOA (e.g. solo founder) or must it be a contract/Safe | Allow either (two-step acceptance proves control either way); require a contract only for `governanceController` |

## 11. Out of scope

- Option pool reservations and reserving common for conversions (authorized but reserved). Can be added
  later as a `reservedUnits` term inside `CapitalizationManager`'s cap check with no LET changes.
- Anti-dilution adjustments other than split rescaling of conversion ratios.
- Dividends and distributions.
- LLC and other entity types beyond reusing the same class and series model; the legal mapping for
  managers and members needs its own review.
- Any deployment, live transaction, or external audit. This plan grants none of them.
