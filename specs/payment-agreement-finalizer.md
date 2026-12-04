# PaymentAgreementFinalizer Specification (Option C)

- **Status:** Draft specification for review (not deployed; no live transactions)
- **Date:** 2026-12-04
- **Target contract:** `src/PaymentAgreementFinalizer.sol` and `src/interfaces/IPaymentAgreementFinalizer.sol`
- **External dependency:** Existing deployed `CyberAgreementRegistry` proxy (`0xa9E808B8eCBB60Bb19abF026B5b863215BC4c134` on Ethereum, Base, Arbitrum, Robinhood, Sepolia, Base Sepolia). **Zero changes to `CyberAgreementRegistry` or `DealManager`.**

---

## 1. Motivation and Gaps Closed

`DealManager` is per-`CyberCorp`, `onlyOwner`-gated, hardcoded to settle ERC-20 proceeds to `ICyberCorp.companyPayable()`, and structured for 2-party company-and-counterparty deals. `PaymentAgreementFinalizer` is a permissionless, non-custodial singleton finalizer that integrates with `CyberAgreementRegistry.createContract(..., finalizer = address(this), expiry)` to provide atomic onchain ERC-20 sign-and-pay escrow for arbitrary document agreements, closing three gaps:

1. **Permissionless / personal senders:** Any EOA, Safe, or contract can propose a paid agreement without deploying a `CyberCorp` or holding `DealManager` ownership.
2. **Arbitrary recipient wallet:** Settlement routes net ERC-20 proceeds to any non-zero `recipient` address (vendor, contractor, law firm, individual, or treasury) rather than `ICyberCorp.companyPayable()`.
3. **N-party agreements (`N >= 2` wallet signers):** One designated `payer` (any named party in `parties`, or an open slot when `payer == address(0)`) funds the ERC-20 escrow while all other `N - 1` non-paying parties sign through `signAgreement`. Finalization executes only when every party has signed, the escrow is `PAID`, the agreement is unexpired and unvoided, and every attached `ICondition` passes.

---

## 2. Past Audits and Audit Dispositions Checked

Sources inspected per `AGENTS.md`:
- `audits/hexens-metalex-jul-aug26(Final).pdf`
- `cybercorps-contracts-pashov-ai-audit-report-20260723-012132.md`
- `specs/analysis/attestation binding rule.md` and `specs/analysis/attestation binding gaps.md`
- `notes/ai/tasks/finalizer-escrow-sig-verification.md`
- `test/DealManagerSignDealTest.t.sol` and `test/Issue218RegistryRegressionsTest.t.sol`
- Sibling `../metalex-webapp` (`packages/document-signing/src/atomicPaidDeal.ts` on `origin/feat/cybersign-atomic-paid-deal` and `origin/auto/deepen-atomic-paid-deal-safe-delegation-and-que-ag406`, and `packages/document-signing/src/usdcPayment.ts`)

| Report & ID | Severity & Recorded Response | Relevance and Design Preservation in `PaymentAgreementFinalizer` |
| --- | --- | --- |
| Hexens `MTLX1-4` | Low, Acknowledged | Two protections: (1) `revoke` and `signToVoid` call `registry.voidContractFor`, then check `registry.isVoided(agreementId)` before mutating escrow state or refunding — a lone party's request on a multi-party/paid deal never tears down or refunds escrow early. `revoke` also strictly requires `status == PENDING`. (2) `signAgreement`, `signAndPay`, and `signPayAndFinalize` check `registry.getVoidRequestedBy(agreementId)` and revert `SignerRequestedVoid()` if `signer` has already requested void, preventing stale signature replay after revocation. |
| Hexens `MTLX1-7` & Pashov Finding #4 | Low (Fixed in `CyberAgreementRegistry`) | `expiry == 0` means no deadline. `voidExpired` reverts `AgreementNotExpired()` whenever `escrow.expiry == 0 || block.timestamp <= escrow.expiry`. Signing and finalization treat `expiry == 0` as never expiring. |
| Hexens `MTLX1-11` & Pashov Lead #1 | Informational, Acknowledged | Protocol `feeBps` is hard-capped at `MAX_FEE_BPS = 1_000` (10%). Proposals specify a signer-bound `maxFeeBps <= MAX_FEE_BPS`; proposal reverts if live `feeBps > maxFeeBps`, and **snapshots** both `feeBps` and `platformPayable` onto the `PaymentEscrow` at creation. Later admin fee changes never affect existing agreements. |
| Hexens `MTLX1-13` & `MTLX1-14` | Low / Informational, Acknowledged (`BorgAuth`) | `PaymentAgreementFinalizer` uses OpenZeppelin `Ownable2Step` rather than `BorgAuth`, so ownership transfer cleanly revokes the previous owner and emits accurate `OwnershipTransferred` events. |
| Hexens `MTLX1-19` | Informational, Acknowledged | `setFeeConfig` emits `FeeConfigUpdated(oldFeeBps, newFeeBps, oldPlatformPayable, newPlatformPayable, msg.sender)`. |
| Hexens `MTLX1-30` | Low, Acknowledged (closed in code at `9200d689`, staged for mainnet upgrade) | `CyberAgreementRegistry.createContract` enforces `msg.sender == finalizer` and binds `finalizer` and `secretHash` into `contractId`. `PaymentAgreementFinalizer` additionally binds `address(this)`, `block.chainid`, `creator`, and `secretHash` inside `derivedSalt`, so IDs remain non-squattable even on pre-upgrade live registry proxies. |
| Hexens `MTLX1-37` | Low, Fixed (`CyberAgreementRegistry`) | Registry v5 `SignatureData` binds `signer`, preventing shared-delegate signature replay across parties. |
| Hexens `MTLX1-39` | Medium, Acknowledged (closed in code at `9200d689`, staged for mainnet upgrade) | `PaymentAgreementFinalizer` hashes `creator`, `userSalt`, `paymentToken`, `paymentAmount`, `recipient`, `payer`, `expiry`, `maxFeeBps`, `conditions`, `partyValues`, and `secretHash` into `derivedSalt`, which is committed into `agreementId` and signed inside every party's `SignatureData`. Front-running with altered expiry, recipient, amount, fee ceiling, or conditions produces a different `agreementId` and invalidates the signature. |
| Pashov Lead #2 | Lead (admin condition mutation) | Conditions are immutable after proposal; there are no `addCondition` or `removeConditionAt` mutators. |
| Pashov Lead #7 | Lead (`signDealAndPay` missing `nonReentrant`) | All payment, finalize, revoke, void, and refund entry points carry `nonReentrant` and follow Checks-Effects-Interactions. |
| Pashov Lead #8 | Lead (selector-gated condition inconsistency) | `conditionCheck` always passes the canonical selector `this.finalize.selector` to `ICondition.checkCondition`, whether invoked from `conditionCheck`, `signPayAndFinalize`, or `finalize`. |
| Pashov Lead #13 | Lead (`createContract` missing duplicate-party check) | `PaymentAgreementFinalizer` enforces `parties.length >= 2`, `parties.length <= MAX_PARTIES`, `parties[0] != address(0)`, no duplicate non-zero party addresses, and no party equal to `address(this)`. |
| `LexScrowStorage.pullExact` | Fixed pattern | `_pullExact` checks `balanceAfter - balanceBefore == amount` around `safeTransferFrom`, reverting `TokenTransferMismatch` on fee-on-transfer or rebasing shortfalls so pooled escrow custody across agreements cannot desync. |

---

## 3. Architectural Choice: Immutable Singleton vs. UUPS Proxy

**Decision: Immutable singleton (`Ownable2Step` for future fee configuration only; zero proxy upgradeability).**

| Dimension | Immutable Singleton (Chosen) | UUPS Upgradeable Proxy |
| --- | --- | --- |
| **Custody trust model** | Truly non-custodial. Neither MetaLeX nor any admin can alter settlement rules, freeze escrows, or sweep pooled ERC-20 balances. | Proxy owner (MetaLeX multisig) could unilaterally upgrade implementation and redirect all escrowed funds. |
| **Registry finalizer trust** | `CyberAgreementRegistry` binds `finalizer = address(this)`. Signers verify one fixed bytecode; no "future code" trust surface. | Signers must trust all future implementations of the proxy. |
| **Evolution path** | Deploy a new immutable v2 singleton at a new address; v1 agreements finish/unwind under v1 rules while new proposals target v2. | In-place upgrades risk storage-layout collisions and affect live in-flight escrows. |
| **Admin surface** | Strictly limited to `setFeeConfig(newFeeBps <= 1000, newPlatformPayable)` for *future* proposals only, via `Ownable2Step` (can be renounced to ossify fees). | Requires UUPS authorization, proxy admin hygiene, and upgrade runbooks. |
| **Tradeoff / mitigation** | Cannot hot-patch in place. Mitigated by keeping the contract minimal, single-purpose, heavily tested (unit, fuzz, invariant, pinned fork), and audited before deployment; if a v1 issue is ever found, clients stop proposing on v1 while existing escrows exit via `finalize`, `signToVoid`, or `voidExpired`. | Faster hotfix at the cost of custodial admin power. |

`REGISTRY` is an `immutable` reference pointing to the chain's `CyberAgreementRegistry` UUPS proxy (`0xa9E808B8eCBB60Bb19abF026B5b863215BC4c134`).

---

## 4. Attestation Binding Analysis

Applied against `specs/analysis/attestation binding rule.md` §2:

### 4.1 Derived Salt & `agreementId` Commitment

Every proposal derives `derivedSalt` deterministically from all economic, party, lifecycle, and condition terms:

```solidity
uint256 derivedSalt = uint256(
    keccak256(
        abi.encode(
            AGREEMENT_SALT_DOMAIN,
            block.chainid,
            address(this),
            creator,
            params.userSalt,
            params.paymentToken,
            params.paymentAmount,
            params.recipient,
            params.payer,
            params.expiry,
            params.maxFeeBps,
            keccak256(abi.encode(params.conditions)),
            keccak256(abi.encode(params.partyValues)),
            params.secretHash
        )
    )
);
```

- For `proposePaidAgreement` (unsigned): `creator = msg.sender`, preventing any other caller from claiming the same `agreementId`.
- For `proposeAndSignPaidAgreement` (pre-signed): `creator = params.parties[0]`, and `params.parties[0]`'s valid registry `SignatureData` over `agreementId` is verified in the same transaction. Front-running with different terms changes `derivedSalt` and `agreementId`, causing signature verification to revert.
- `CyberAgreementRegistry.createContract` hashes `(templateId, derivedSalt, globalValues, parties, secretHash, address(this))` into `agreementId` (and `(templateId, derivedSalt, globalValues, parties)` on pre-upgrade proxies — where `derivedSalt` already covers `address(this)` and `secretHash`).
- Every party's EIP-712 `SignatureData` in `CyberAgreementRegistry` covers `contractId = agreementId`, `signer`, `legalContractUri` (document digest URI), `globalFields`, `partyFields`, `globalValues` (document/companion SHA-256 digests and payment metadata), and `partyValues`.

### 4.2 Six-Question Binding Table

| # | Rule | Coverage |
| --- | --- | --- |
| 1 | **Who** | `SignatureData.signer` binds the consenting party (`MTLX1-37`); `derivedSalt` binds `creator`, `recipient`, and `payer` (or `address(0)` open slot); `parties[]` is in the registry ID preimage. |
| 2 | **What** | `templateId` + `legalContractUri` + `globalValues` + `partyValues` bind document digests and terms; `derivedSalt` binds `paymentToken`, gross `paymentAmount`, `recipient`, `payer`, `maxFeeBps`, `conditions`, `partyValues`, and `secretHash`. Live `feeBps <= maxFeeBps` and `platformPayable` are snapshotted at creation. |
| 3 | **Where** | Registry EIP-712 domain (`CyberAgreementRegistry`, `"1"`, `block.chainid`, `REGISTRY`); finalizer EIP-712 domain (`PaymentAgreementFinalizer`, `"1"`, `block.chainid`, `address(this)`); `derivedSalt` binds `block.chainid` and `address(this)`. |
| 4 | **When** | `expiry` is bound into `derivedSalt` (`MTLX1-39`). Relayed `PayerAuthorization` and `VoidAuthorization` include an explicit non-zero `deadline` enforced via `block.timestamp <= deadline`. |
| 5 | **How often** | `userSalt` + one-time state transitions (`signedAt[signer] != 0`, `PENDING -> PAID -> FINALIZED` or `-> VOIDED`). |
| 6 | **Authority** | Registry checks `delegations[signer]` live at signing. Relayed `VoidAuthorization` checks `SignatureChecker` or live `registry.isValidDelegate`. Relayed `PayerAuthorization` checks **only** `SignatureChecker` (EOA ECDSA or ERC-1271) and explicitly excludes registry delegates so a signing-only delegate cannot drain a Safe's ERC-20 allowance. |

### 4.3 Safe / Smart-Contract Wallet & ERC-1271 Boundary

Because `CyberAgreementRegistry._verifySignature` uses `ECDSA.recover` plus `delegations[signer]` (and does not call `IERC1271.isValidSignature`), and this design makes zero changes to `CyberAgreementRegistry`:

- **Agreement signature (`SignatureData`):** A Safe or smart-contract wallet authorizes an EOA delegate via `CyberAgreementRegistry.setDelegation(delegate, expiry)` (parity with `atomicPaidDeal.ts`), and the delegate signs `SignatureData` with `signer = safeAddress`. A Safe can also batch `[setDelegation, approve, signPayAndFinalize, revokeDelegation]` atomically in a single Safe MultiSend transaction.
- **Direct Safe calls:** A Safe executing `proposePaidAgreement`, `signAndPay`, `signPayAndFinalize`, `revoke`, or `signToVoid` directly (`msg.sender == safeAddress`) needs no secondary authorization signature.
- **Native ERC-1271 on `PaymentAgreementFinalizer`:** Relayed `signAndPayWithAuth`, `signPayAndFinalizeWithAuth`, `revokeWithAuth`, and `signToVoidWithAuth` verify `PayerAuthorization` / `VoidAuthorization` via OpenZeppelin `SignatureChecker.isValidSignatureNow`, natively supporting ERC-1271 smart wallets (e.g., Safe `isValidSignature` returning `0x1626ba7e`).

---

## 5. Lifecycle & Entry Points

### 5.1 State Machine

```text
NONE --(propose*)--> PENDING --(signAndPay*)--> PAID --(finalize)--> FINALIZED
                        |                         |
                        |--(signPayAndFinalize*)--|----------------> FINALIZED
                        |                         |
                        |--(revoke/signToVoid/    |--(signToVoid/
                        |   voidExpired/          |   voidExpired/
                        |   refundVoided when     |   refundVoided when
                        |   registry.isVoided)--->|   registry.isVoided)--> VOIDED (refunds payer if PAID)
```

### 5.2 Entry Points

| Function | Caller | Purpose |
| --- | --- | --- |
| `proposePaidAgreement(params)` | Permissionless (`creator = msg.sender`) | Creates registry contract (`finalizer = address(this)`) and `PENDING` escrow; snaps `feeBps <= params.maxFeeBps` and `platformPayable`. |
| `proposeAndSignPaidAgreement(params, proposerPartyValues, proposerSig)` | Permissionless (`creator = parties[0]`) | Creates registry contract + `PENDING` escrow and signs `parties[0]`. Reverts if `params.payer == params.parties[0]`. |
| `proposePaidAgreementWithTemplate(template, params)` | Permissionless | Creates content-addressed template on `REGISTRY` (or verifies exact match if it already exists), then proposes. |
| `proposeAndSignPaidAgreementWithTemplate(template, params, proposerPartyValues, proposerSig)` | Permissionless | Creates/verifies template, proposes, and signs `parties[0]` in one transaction. |
| `signAgreement(signer, agreementId, partyValues, sig, fillUnallocated, secret)` | Permissionless (relayer-friendly) | Records any non-paying party's signature (`parties[0]` if unsigned, `parties[1..N-1]`, or non-payer open slot while preserving at least 1 open slot for an open payer). |
| `signAndPay(...)` / `signAndPayWithAuth(...)` | Direct (`msg.sender == signer`) or relayed with `PayerAuthorization` (EOA / ERC-1271) | Payer signs and pulls exact `paymentAmount` into escrow (`PENDING -> PAID`). Used when other parties or `ICondition[]` are still pending. |
| `signPayAndFinalize(...)` / `signPayAndFinalizeWithAuth(...)` | Direct or relayed with `PayerAuthorization` (EOA / ERC-1271) | 1-tx atomic sign + verify `allPartiesSigned` + verify `conditionCheck` + exact ERC-20 pull + `registry.finalizeContract` + fee split + recipient payout (`PENDING -> FINALIZED`). |
| `finalize(agreementId)` | Permissionless | Finalizes a `PAID` agreement once `allPartiesSigned`, unexpired, unvoided, and `conditionCheck` passes. |
| `revoke(agreementId, signer)` / `revokeWithAuth(...)` | Direct or relayed with `VoidAuthorization` | `PENDING` only. Calls `registry.voidContractFor`; sets `VOIDED` only if `registry.isVoided(agreementId)`. |
| `signToVoid(agreementId, signer)` / `signToVoidWithAuth(...)` | Direct or relayed with `VoidAuthorization` | `PENDING` or `PAID`. Calls `registry.voidContractFor`; tears down and refunds `payer` only if `registry.isVoided(agreementId)`. |
| `voidExpired(agreementId)` | Permissionless | Requires `expiry > 0 && block.timestamp > expiry`. Voids in registry using an eligible allocated party not yet in `voidRequestedBy`, then tears down and refunds `payer` if `PAID`. |
| `refundVoided(agreementId)` | Permissionless | Syncs externally voided registry agreements (`registry.isVoided(agreementId) == true`) and refunds `payer` if `PAID`. |
| `setFeeConfig(newFeeBps, newPlatformPayable)` | `onlyOwner` (`Ownable2Step`) | Updates future proposal fee config (`newFeeBps <= MAX_FEE_BPS`, `newPlatformPayable != address(0)` and `!= address(this)`). |

---

## 6. Protocol Invariants

These invariants must hold across every reachable state and are tested directly in Foundry unit, fuzz, invariant, and fork suites:

- **INV-1 (Solvency & Pooled Custody Conservation):** For every ERC-20 token `T`, `IERC20(T).balanceOf(address(finalizer)) >= finalizer.totalEscrowed(T)`, and `finalizer.totalEscrowed(T)` equals the exact sum of `paymentAmount` across all escrows with `paymentToken == T` and `status == PAID`.
- **INV-2 (Exact Payout Conservation):** Whenever an escrow finalizes, `netAmount + feeAmount == escrow.paymentAmount`, `feeAmount <= (escrow.paymentAmount * escrow.feeBps) / 10_000`, `escrow.feeBps <= maxFeeBps <= MAX_FEE_BPS`, and if `escrow.feeBps == 0 || escrow.recipient == escrow.platformPayable`, then `feeAmount == 0` and `netAmount == escrow.paymentAmount`.
- **INV-3 (Fee Immutability After Proposal):** Calling `setFeeConfig` never alters `escrow.feeBps`, `escrow.platformPayable`, or settled payouts for any previously created agreement.
- **INV-4 (Registry-Escrow Terminal Lockstep):**
  - `escrow.status == FINALIZED` implies `REGISTRY.isFinalized(agreementId) == true`, `REGISTRY.allPartiesSigned(agreementId) == true`, and `!REGISTRY.isVoided(agreementId)`.
  - `escrow.status == VOIDED` implies `REGISTRY.isVoided(agreementId) == true` and `!REGISTRY.isFinalized(agreementId)`.
  - Once `FINALIZED` or `VOIDED`, no further state transitions, payments, payouts, or refunds can occur (zero double-payout and zero double-refund).
- **INV-5 (MTLX1-4 Single-Party Non-Teardown):** A single party's `revoke` or `signToVoid` on a multi-party or `PAID` agreement never transitions `escrow.status` to `VOIDED` and never refunds funds unless `REGISTRY.isVoided(agreementId)` becomes `true`. Furthermore, a party already in `voidRequestedBy` cannot subsequently sign or pay.
- **INV-6 (MTLX1-7 Zero-Expiry Non-Expiration):** An agreement with `expiry == 0` never reverts as expired in signing or finalization and always reverts `AgreementNotExpired()` in `voidExpired`.
- **INV-7 (No Deadlocked Pending-Fully-Signed State):** It is impossible to reach `REGISTRY.allPartiesSigned(agreementId) == true` while `escrow.status == PENDING`.
- **INV-8 (Exact-Pull Integrity):** Fee-on-transfer or rebasing tokens that deliver `received != paymentAmount` on `transferFrom` revert `TokenTransferMismatch` and leave registry and escrow state unchanged.
- **INV-9 (Delegation-Spending Separation):** A `CyberAgreementRegistry` delegate alone cannot pull funds from a principal/Safe wallet via `signAndPayWithAuth` or `signPayAndFinalizeWithAuth`; moving funds requires `msg.sender == payer` or a `PayerAuthorization` verified directly against `payer` via ECDSA or ERC-1271.

---

## 7. Concrete Acceptance & Refusal Tests

1. **2-party atomic sign-and-pay:** Personal EOA sender (`proposeAndSignPaidAgreementWithTemplate`), buyer `signPayAndFinalize`, fee split + net recipient transfer + `registry.isFinalized == true`.
2. **N-party (3+ signers):** Both orders — (a) non-paying parties sign first, payer calls `signPayAndFinalize` atomically; (b) payer calls `signAndPay` (escrow `PAID`), remaining parties call `signAgreement`, permissionless `finalize` settles.
3. **Company-paying-vendor (`parties[0]` is payer, arbitrary recipient):** Company proposes unsigned (`proposePaidAgreement`), vendor signs (`signAgreement`), company calls `signPayAndFinalize` paying vendor wallet directly; also test company funding first (`signAndPay`) then vendor signing + `finalize`.
4. **Open-slot payer (`payer == address(0)` + secretHash):** Wrong secret reverts, non-payer cannot steal last open slot, eligible payer fills slot and latches `escrow.payer`, refund on void returns funds to the latched payer.
5. **`ICondition[]` gating:** Failing condition blocks `signPayAndFinalize` and `finalize`, allows `signAndPay` to hold funds in `PAID`, and once condition flips true, `finalize` succeeds.
6. **Safe / ERC-1271 + `setDelegation`:**
   - Safe delegates signing via `registry.setDelegation(delegateEOA, expiry)`, approves & executes `signPayAndFinalize` directly (and 1-tx batch `[setDelegation, approve, signPayAndFinalize, revokeDelegation]`).
   - Safe authorizes relayed `signPayAndFinalizeWithAuth` and `signToVoidWithAuth` via ERC-1271 `isValidSignature`.
   - Rogue registry delegate attempting `signPayAndFinalizeWithAuth` without Safe ERC-1271 approval reverts `InvalidPayerAuthorization`.
7. **Fee economics & admin-change immunity (`MTLX1-11`):** Zero fee (`feeBps == 0`), recipient == `platformPayable` (zero fee), `feeBps > maxFeeBps` reverts at proposal, admin raising `feeBps` after proposal does not change settlement payout, `feeBps > MAX_FEE_BPS` reverts in `setFeeConfig`.
8. **Fee-on-transfer / rebasing revert:** FoT token reverts `TokenTransferMismatch` in both `signAndPay` and `signPayAndFinalize`, preserving pooled custody of other escrows.
9. **Teardown & recovery (`MTLX1-4`, `MTLX1-7`):**
   - Solo `revoke` on `PAID` deal reverts `EscrowNotPending`; solo `signToVoid` on `PAID` 2-party/3-party deal keeps escrow `PAID` and holds funds until unanimous void.
   - Mutual `signToVoid` refunds `payer` 100%; double-refund via `refundVoided` reverts.
   - External direct `registry.voidContractFor` + `refundVoided` refunds `payer` 100%.
   - `voidExpired` reverts before/at `expiry`, reverts forever when `expiry == 0` (`MTLX1-7`), and succeeds permissionlessly after `expiry` even if some parties already called `signToVoid`.
   - Party who called `revoke`/`signToVoid` cannot have stale signature submitted (`SignerRequestedVoid`, `MTLX1-4`).
10. **Attestation binding (`MTLX1-30`, `MTLX1-39`):** Front-running `proposeAndSignPaidAgreement` with altered `expiry`, `recipient`, `paymentAmount`, `maxFeeBps`, or `conditions` reverts `SignatureVerificationFailed`; front-running `proposePaidAgreement` from another `msg.sender` produces a distinct `agreementId`.
11. **Fuzz & stateful invariant tests:** Fuzz fee calculations & payout conservation; stateful handler invariant testing INV-1..INV-7 across random multi-agreement sequences.
12. **Pinned Base & Ethereum mainnet fork tests:** Execute end-to-end flows against the live `CyberAgreementRegistry` proxy (`0xa9E808B8eCBB60Bb19abF026B5b863215BC4c134`) with real USDC, testing both the live pre-upgrade proxy and the upgraded v5 registry implementation.
