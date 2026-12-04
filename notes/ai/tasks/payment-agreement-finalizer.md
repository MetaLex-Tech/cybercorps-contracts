# Task: PaymentAgreementFinalizer (Option C)

- **Status:** Ready for review
- **Updated:** 2026-12-04 08:30 EST
- **Owner:** Antigravity session (`29c4f4f1-5e82-4d3f-8084-6d46058189ec`), for the owner
- **Collaborators / boundaries:** New standalone immutable contract and tests only. Zero modifications to `CyberAgreementRegistry`, `DealManager`, `DealManagerStorage`, `LexScrowStorage`, or any deployed protocol component. No deployment, upgrade, merge, external audit launch, or live signing.
- **Objective:** Design, specify, implement, and test a permissionless, non-custodial `PaymentAgreementFinalizer` singleton integrating with `CyberAgreementRegistry` (`createContract(..., finalizer = address(this), expiry)`) to provide atomic onchain ERC-20 sign-and-pay escrow for arbitrary N-party document agreements (personal senders, arbitrary payout recipients, N >= 2 signers, optional `ICondition[]`, Safe/ERC-1271 + `setDelegation` support).
- **Out of scope:** Deploying or verifying on any network, upgrading `CyberAgreementRegistry` or `DealManager`, merging the PR without owner permission, webapp UI wiring, or native ETH / ERC-721 / ERC-1155 settlement.
- **Canonical plan / sources:** [PaymentAgreementFinalizer specification](../../../specs/payment-agreement-finalizer.md), [attestation binding rule](../../../specs/analysis/attestation%20binding%20rule.md), [attestation binding gaps](../../../specs/analysis/attestation%20binding%20gaps.md).
- **Repository / branch:** `MetaLex-Tech/cybercorps-contracts`; base `origin/develop`, working branch `feat/payment-agreement-finalizer`.
- **Verified base / code head:** base `1b6f4a6f9bd9d0931f8124edd294ac3cf616dc6d`; code committed on `feat/payment-agreement-finalizer`.
- **PR / artifact:** Ready-for-review PR opened on `MetaLex-Tech/cybercorps-contracts` targeting `develop` (not merged).

## Acceptance and current state

- [x] Pre-design audit and protocol checks completed (`CyberAgreementRegistry`, `DealManager`, `DealManagerStorage`, `LexScrowStorage`, Hexens report, Pashov AI report, `attestation binding rule.md`, `atomicPaidDeal.ts`).
- [x] Specification, invariants (INV-1..INV-9), past-audit disposition table, and immutable-vs-UUPS tradeoff analysis written in `specs/payment-agreement-finalizer.md`.
- [x] `IPaymentAgreementFinalizer` and `PaymentAgreementFinalizer` implemented (runtime bytecode 18,695 bytes, well under EIP-170 24,576-byte limit; zero changes to `CyberAgreementRegistry` or `DealManager`).
- [x] Unit, refusal, security, Safe/ERC-1271, and fuzz test suite passed (`test/PaymentAgreementFinalizer.t.sol`: 22/22 passed, 256 fuzz runs per fuzz test).
- [x] Stateful invariant test suite passed (`test/PaymentAgreementFinalizerInvariant.t.sol`: 3/3 invariants passed across 64 runs x 64 depth = 4,096 calls, 0 reverts).
- [x] Pinned Base (`61_900_000`) and Ethereum Mainnet (`26_550_000`) fork acceptance tests passed against live `CyberAgreementRegistry` proxy `0xa9E808B8eCBB60Bb19abF026B5b863215BC4c134` and real USDC (`test/PaymentAgreementFinalizerForkTest.t.sol`: 3/3 passed — live unupgraded Base proxy + upgraded v5 Base + upgraded v5 Ethereum Mainnet).
- [ ] Independent external-model / human security review (pending PR review).
- [ ] Merge (blocked on explicit owner permission).
- [ ] Deployment / live acceptance (out of scope; not started).

## Decisions and evidence

- **Architecture (2026-12-04):** Immutable singleton using OpenZeppelin `Ownable2Step` (future fee config only; hard cap `MAX_FEE_BPS = 1_000`; snapshotted per agreement) rather than a UUPS proxy so pooled escrowed funds are strictly non-custodial.
- **Attestation binding:** Every economic and lifecycle parameter (`creator`, `userSalt`, `paymentToken`, `paymentAmount`, `recipient`, `payer`, `expiry`, `maxFeeBps`, `conditions`, `partyValues`, `secretHash`, `chainId`, `address(this)`) is hashed into `derivedSalt`, binding all terms into `agreementId` and every signer's registry `SignatureData`.
- **Safe / ERC-1271 boundary:** Because unmodified `CyberAgreementRegistry._verifySignature` checks ECDSA + `delegations[signer]` (not ERC-1271), Safe parties register an EOA delegate via `registry.setDelegation` (or batch `[setDelegation, approve, signPayAndFinalize, revokeDelegation]` atomically), while `PaymentAgreementFinalizer` natively verifies ERC-1271 via `SignatureChecker.isValidSignatureNow` on relayed `PayerAuthorization` and `VoidAuthorization`. `PayerAuthorization` explicitly excludes registry delegates so a signing-only delegate cannot drain a Safe's ERC-20 allowance.
- **Past audit findings checked and preserved** (full table in `specs/payment-agreement-finalizer.md`):
  - Hexens `MTLX1-4` (Low, Acknowledged): `revoke`/`signToVoid` tear down and refund only when `registry.isVoided(agreementId)` is true; `revoke` is `PENDING`-only; parties in `voidRequestedBy` cannot replay stale signatures (`SignerRequestedVoid`).
  - Hexens `MTLX1-7` & Pashov Finding #4 (Low, Fixed): `expiry == 0` never expires and reverts `AgreementNotExpired` in `voidExpired`.
  - Hexens `MTLX1-11` & Pashov Lead #1 (Informational, Acknowledged): hard `MAX_FEE_BPS = 1_000` cap, signer-bound `maxFeeBps`, and per-agreement fee + `platformPayable` snapshotting.
  - Hexens `MTLX1-13` / `MTLX1-14` (Informational/Low, Acknowledged): `Ownable2Step` replaces `BorgAuth`.
  - Hexens `MTLX1-19` (Informational, Acknowledged): `FeeConfigUpdated` emitted on constructor and `setFeeConfig`.
  - Hexens `MTLX1-30` (Low, Acknowledged, closed in code `9200d689`) & `MTLX1-39` (Medium, Acknowledged, closed in code `9200d689`): `derivedSalt` binds `creator`, `expiry`, `address(this)`, `secretHash`, and all payment/condition terms into `agreementId`.
  - Hexens `MTLX1-37` (Low, Fixed): preserved through registry `SignatureData.signer`.
  - Pashov Leads #2, #7, #8, #13 & `LexScrowStorage.pullExact`: immutable conditions, `nonReentrant` on all payment/finalize/void/refund paths, canonical `this.finalize.selector` passed to `ICondition`, duplicate-party rejection, and balance-delta exact-pull accounting.

## Validation

| Check | Evidence and exact revision | Result / remaining limitation |
| --- | --- | --- |
| Unit, refusal, security, Safe/ERC-1271, and fuzz tests | `forge test --match-path "test/PaymentAgreementFinalizer.t.sol" -vv` on `feat/payment-agreement-finalizer` | Passed (22/22 passed, 256 runs per fuzz test) |
| Stateful invariant tests (INV-1..INV-7) | `forge test --match-path "test/PaymentAgreementFinalizerInvariant.t.sol" -vv` on `feat/payment-agreement-finalizer` | Passed (3/3 invariants, 64 runs x 64 depth = 4,096 calls, 0 reverts) |
| Pinned Base & Ethereum Mainnet fork tests | `RPC_URL_BASE=... RPC_URL_ETHEREUM=... forge test --match-path "test/PaymentAgreementFinalizerForkTest.t.sol" -vv` (Base `61_900_000`, Ethereum `26_550_000`) | Passed (3/3 passed against live `0xa9E808B8eCBB60Bb19abF026B5b863215BC4c134` proxy and real USDC) |
| Independent review / audit | Not yet run | Pending PR review and security review before deployment |
| Deployment / live signing | Not run (out of scope) | Not deployed |

## Review and blockers

- No code blockers.
- PR merge is gated on explicit owner permission and independent review.

## Next action and handoff

- Review the ready-for-review PR on `feat/payment-agreement-finalizer` targeting `develop`. Do not merge or deploy without explicit owner approval.
