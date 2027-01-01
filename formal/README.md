# cyberCORPs protocol invariants

[State invariants](state.md) · [Source coverage](sources.md) · [Prior findings and decisions](history.md) · [Reproduce the checks](#reproduce-the-checks)

Start with the [state invariants](state.md). Each row links to Solidity declarations and Lean theorems about the corresponding model. The ten chapters below also cover when a call can succeed, what it changes, how it computes a result and what it needs from another system.

The source is [develop at 10db2c1](https://github.com/MetaLex-Tech/cybercorps-contracts/tree/10db2c1f42933198c5b9d9fdd89fd58b1001a649/src). At that revision CyberCorp, IssuanceManager, LedgerEntryToken and CyberScrip declare version 5. DealManager declares 5.2, RoundManager 5.3 and PaymentAgreementFinalizer 1.0. An individual company can run different code. No live proxy, chain state or company records were checked.

## How to read the count

A state invariant holds in every reachable state of a specified model. For example, after any sequence of modeled deposits and withdrawals, the sum of rounded claims cannot exceed vault assets. A guard says when a transition is allowed. A step describes the effect of that transition. A value rule describes a computation. A safe balance alone does not tell us who can withdraw, how much they receive or whether a withdrawal ever completes.

<!-- counts:start -->

| Kind | Entries | With a Lean link | Question |
|---|---:|---:|---|
| State | 41 | 41 | What stays true at the specified observation points? |
| Guard | 146 | 29 | What must hold for this action or branch? |
| Step | 104 | 33 | What does the successful action change or preserve? |
| Value | 73 | 24 | What value does the function compute? |
| Limit | 22 | 10 | Which stronger interpretation fails or exceeds the implementation? |
| Trust | 12 | 1 | Which premise depends on a caller, another system or the initial state? |
| Progress | 3 | 0 | Which later action or response is needed? |

There are **364 rules about the implementation** and **37 limits, assumptions and progress requirements**. The counting unit is one reviewable rule about a particular operation or relationship. Related clauses sometimes share a row. A single quantified formula could combine many rows. The count gives no minimum specification size and no proof that the list characterizes every observable behavior.

| Chapter | Entries | State | With a Lean link |
|---|---:|---:|---:|
| [Agreements, evidence and paid documents](catalog/agreements.md) | 58 | 8 | 23 |
| [Authority, formation and upgrades](catalog/authority.md) | 52 | 2 | 9 |
| [Certificates, custody and registration](catalog/certificates.md) | 35 | 4 | 14 |
| [Conditions on transfers, settlements and conversions](catalog/conditions.md) | 22 | 2 | 5 |
| [LeXcheX, badges and eligibility](catalog/credentials.md) | 36 | 3 | 7 |
| [Primary deals and secondary trades](catalog/deals.md) | 52 | 6 | 20 |
| [Holder tracking and caps](catalog/holders.md) | 21 | 4 | 14 |
| [Issuance, scrip and pooled backing](catalog/issuance.md) | 47 | 8 | 21 |
| [Transfer hooks, pool fees, extensions and legacy shares](catalog/periphery.md) | 42 | 1 | 12 |
| [Fundraising rounds](catalog/rounds.md) | 36 | 3 | 13 |
| **Total** | **401** | **41** | **138** |

The catalogue links 188 distinct Lean theorems. A link may cover one part of an entry.

<!-- counts:end -->

## What the checks established

**The fee ceiling permits more than one payout.** The [written INV-2](../specs/payment-agreement-finalizer.md#L161) allows a zero fee on every payment. On 10,000 base units at 100 basis points, both (10,000, 0) and (9,900, 100) meet its bounds. For distinct nonzero recipients the implementation returns the second pair. [Lean proves both the counterexample and uniqueness under the exact formula](Cyber/Fees.lean). It also [checks that formula against the extracted function](Cyber/FeeProof.lean), including short circuits and checked arithmetic.

**A void can change the price per surviving unit.** For an offer of three units priced at five base units, accept one unit twice. The first costs one and the second costs two. Void the first. One unit remains accepted for two, although the standalone floor is one. A subsequent successful acceptance restores the cumulative floor. With a positive price and quantity, the full price is recorded exactly when the full quantity is accepted. Taking all remaining units bypasses the two ticket minima. The [extracted price block](Cyber/QuoteProof.lean) accepts that quantity exactly when total price times total units fits a uint256. Other guards can still refuse the trade. See [OFFER-12 through OFFER-15 and OFFER-30](catalog/deals.md), [the general proof](Cyber/Trade.lean) and [both buy and sell replays](CompareLifecycle.t.sol).

**A payment can remain in custody after the registry voids the agreement.** In the [two-party example](Cyber/Payment.lean), both parties request void directly at the registry. Local status stays PAID until cleanup. The [connection to the pool and registry models](Cyber/Settlement.lean) accounts for that balance and the subsequent refund. For a successful call with exact token movements, the surplus over posted obligations stays constant.

**A round can meet its commitment minimum and finish below it.** Suppose the minimum is 100 base units and one investor commits exactly 100. With a unit price of 3 × 10¹⁸ and six token decimals the allocation uses 99 and refunds one. If the same commitment expires unsettled, all 100 can be released. The flag stays true in both cases. [ROUND-36](catalog/rounds.md) and its [proof](Cyber/Minimum.lean) account for every unit of the marked commitments. Gross amounts raised can also include separate allocations.

**Rounding affects vault claims and split terms.** [VAULT-10](catalog/issuance.md) leaves one asset backing two zero rounded claims. [EXT-15](catalog/periphery.md) shows a two-for-one split of three authorized units at par one. The pure helper returns six at par zero, which fails the separate validator. This example changes no printer or company record.

## Where the specification needs a qualification

The [secondary trade analysis](../specs/analysis/dealManager%20secondary%20trades.md#L260) lists pricing, reservations, custody, fees, deadlines and conditions. Use [OFFER-01 through OFFER-30](catalog/deals.md) for the reviewed source. The unconditional running-price equality needs the qualification above. The settlement window sets the stored expiry at acceptance. The threshold and closing conditions are read from current configuration. The existing [acceptance](../test/DealManagerSecondaryTradeTest.t.sol#L1737) and [finalization](../test/DealManagerSecondaryTradeTest.t.sol#L4141) regressions exercise configuration changes after posting. A stored expiry does not freeze the current condition policy.

The [payment specification](../specs/payment-agreement-finalizer.md#L156) already numbers nine requirements. These are the corresponding [catalogue entries](catalog/agreements.md#paymentagreementfinalizer).

| Original | Rules | Proof boundary |
|---|---|---|
| INV-1 | PAY-13, 14, 24, 26 | Per-token obligations, exact debits and credits, unrelated deposits and surplus. |
| INV-2 | PAY-15–17 | The exact split and failure conditions strengthen the written bounds. |
| INV-3 | PAY-06 | Entries retain their proposed terms through fee changes and cash movements. |
| INV-4 | PAY-18, 19, 21, 22 | Terminal implications, no double collection or disposal and delayed cleanup. |
| INV-5 | REG-21, PAY-08, 21, 22 | A request must produce registry void before refund. The named two-party model also checks refusal after a request. |
| INV-6 | PAY-23 | Strict expiry with a zero sentinel. |
| INV-7 | PAY-08, 09 | Arbitrary slot counts, unique signatures and a named payer or a reserved vacancy. |
| INV-8 | PAY-12 | Exact balance delta. Failed calls use transaction rollback. |
| INV-9 | PAY-10 | The payer gate requires direct caller equality or separate authority. The signature result is an input. |

The three [existing stateful Foundry checks](../test/PaymentAgreementFinalizerInvariant.t.sol#L292) cover pooled balances, registry correspondence, deadlock, fee snapshots and payout bounds. All three passed in the local nonfork suite.

## Which proposed rules remain separate?

The [assumptions register](../specs/protocol-assumptions.md) at this revision contains 39 proposals. Eleven have the label “Invariant”. The table identifies the closest evidence in this catalogue and the question it leaves open. These proposals do not add to the implemented rule count.

| Proposed rule | Related evidence | Separate obligation |
|---|---|---|
| [GOV-004](../specs/protocol-assumptions.md#gov-004) | [TRACK-08](catalog/holders.md) and [COUNT-08](catalog/certificates.md) check holder counts. | Who has voting power at the cutoff, including those who do not respond? |
| [GOV-006](../specs/protocol-assumptions.md#gov-006) | [ACL-02 and CORP-03](catalog/authority.md) check role levels. | Did every required body approve under the prior rules? |
| [GOV-008](../specs/protocol-assumptions.md#gov-008) | [REG-19–24](catalog/agreements.md) cover agreement deadlines, voids and finality. | When can a holder withdraw consent to a resolution? |
| [CAP-001](../specs/protocol-assumptions.md#cap-001) | [ISSUE-04 and POOL-14–15](catalog/issuance.md) cover classes and backing. | Is each class or series explicitly capped or uncapped, and does every issuance fit? |
| [CAP-004](../specs/protocol-assumptions.md#cap-004) | [EXT-05, 14 and 15](catalog/periphery.md) check split calculations on data. | Which event ends the right to abort an approved split? |
| [AUTH-002](../specs/protocol-assumptions.md#auth-002) | [ACL-04 and CORP-02](catalog/authority.md) identify who can change authority and managers. | Who must approve the removal or amendment of a protected veto? |
| [ENC-001](../specs/protocol-assumptions.md#enc-001) | [REG-13 and REG-23](catalog/agreements.md) cover signatures and finality. | Did the registered owner, company and secured party agree to the same control terms? |
| [ENC-002](../specs/protocol-assumptions.md#enc-002) | [CERT-05, 10 and 18–20](catalog/certificates.md) cover reservations. | Can any action outside release or foreclosure reduce encumbered units? |
| [VEST-001](../specs/protocol-assumptions.md#vest-001) | [REG-19](catalog/agreements.md) checks a deadline. | Which cumulative installment has vested at each time? |
| [VEST-002](../specs/protocol-assumptions.md#vest-002) | [REG-03 and REG-05](catalog/agreements.md) describe agreement identity. | Do the signed fields determine every executable award term? |
| [VEST-003](../specs/protocol-assumptions.md#vest-003) | [POOL-14](catalog/issuance.md) conserves units across scrip conversions. | Does each funded award unit belong to exactly one award category? |

The other 28 entries concern prerequisites, eligibility, trust, defaults, operations or scope. Their owners and decision status remain in the register.

## Models and assumptions

The [source index](sources.md) covers 142 local Solidity files. Every declared public or external function with a body has a file-and-name reference. The 570 write and 474 read declarations count overloads separately. One reference can cover multiple overloads. The index also reports 216 public fields, static links to internal functions and 69 internal helpers outside those links. An index entry locates code. It does not prove every path in that code.

Seven pure functions, the minimum-trade test and the pricing block inside offer acceptance have **source-derived Lean terms**. The check recompiles the sources with solc, reads the typed abstract syntax tree and compares the generated terms byte for byte.

| Solidity function | Generated term and proof | Boundary |
|---|---|---|
| PaymentAgreementFinalizer.computeFee | [Term](Cyber/PaymentFee.lean), [checked operations](Cyber/Checked.lean), [proof](Cyber/FeeProof.lean) | ABI values, checked multiplication, subtraction, division and exemption branches. |
| ProportionalVaultMath.balance and reduce | [Terms](Cyber/VaultMath.lean), [word operations](Cyber/Word.lean), [proof](Cyber/VaultProof.lean) | Normalized indices, valid reduction inputs and explicit word bounds. Math.log2 and Math.mulDiv use their mathematical specifications. |
| SecondaryTradeStorage._checkMinTradeThreshold and the [price block in _acceptOffer](../src/storage/SecondaryTradeStorage.sol#L359) | [Terms](Cyber/Quote.lean), [proofs](Cyber/QuoteProof.lean) | Selected offer and minimum fields, after the pathway check and before expiry. Checks the arithmetic, both ticket floors and the last-fill exception. Later calls and writes are outside the block. |
| ShareCertDataLayerLib._deriveContributors, ShareExtensionLogic._validateSeriesTermsInternal and _validateCertificateDataInternal, SAFOExtension._validate | [Terms](Cyber/LayerChecks.lean), [proofs](Cyber/Layers.lean) | Boolean contributors and acceptance on decoded fields. Enum tags use declaration order. Error strings, serialization and the list-copy loops are outside the translation. |

The compiler, the restricted [fee](tools/fee_ast.py), [vault](tools/vault_ast.py), [pricing](tools/quote_ast.py) and [extension](tools/layer_ast.py) translators, and the semantics assigned to their primitives are trusted. No proof checks the translation itself, compiler correctness, deployed bytecode or library linking. The other definitions are handwritten projections. Each theorem proves its Lean statement under its own hypotheses. A link can support one clause, a conditional consequence or a counterexample.

Most arithmetic uses natural numbers for successful checked Solidity calls. Each relevant intermediate must fit unless the theorem explicitly handles failure. Addresses and identifiers are opaque. Signatures, proof verification, hook outcomes, token behavior and external facts enter as assumptions where indicated. The models observe completed calls and omit gas, adversarial callbacks, storage layout and proxy upgrades.

| Model | What the proof uses |
|---|---|
| [Access](Cyber/Access.lean), [Enumeration](Cyber/Enumeration.lean) | Role level and adapter result, officer changes, class IDs and inverse indices. A storage role and membership in the officer array are distinct. |
| [Registry](Cyber/Registry.lean), [Once](Cyber/Once.lean) | Signature and request counts, completion and void flags, key consumption and persistent evidence bindings. The registry projection admits extra sequences. |
| [Pending](Cyber/Pending.lean), [Payment](Cyber/Payment.lean), [Closing](Cyber/Closing.lean) | The slot argument generalizes beyond two parties. The executable lifecycle uses two named parties, a named payer, valid direct signatures and no conditions. |
| [Fees](Cyber/Fees.lean), [Escrow](Cyber/Escrow.lean), [Settlement](Cyber/Settlement.lean) | Valid stored terms, an initially empty pool per token, exact transfers and optional donations. The two-party model projects into the registry and cash models. |
| [Primary](Cyber/Primary.lean), [Trade](Cyber/Trade.lean), [Round](Cyber/Round.lean), [Minimum](Cyber/Minimum.lean) | Fresh deals, stable component identity and successful calls. The offer projection isolates cash and reservations per offer. The round proof checks capacity and exact coverage of positive commitments. After the minimum is marked met, the proof tracks the original commitments separately from other deposits and allocations. |
| [Certificate](Cyber/Certificate.lean) | A minted lot with endorsements required. Custody and the printer's registered owner can differ. Registration is a protocol field. Legal title depends on the governing records. |
| [Scrip](Cyber/Scrip.lean), [Index](Cyber/Index.lean), [Vault](Cyber/Vault.lean) | One printer, positive ratios, no unrelated issuance or edits, and one current snapshot per position. An epoch reset removes prior positions. The backing proof retains fractional exposure before rounding. |
| [Holders](Cyber/Holders.lean), [Lots](Cyber/Lots.lean), [Tally](Cyber/Tally.lean) | One class book per attached generation. The separate weighted tally assumes completed migration, one row per holder and positive expiries for non-US samples. A completed scan cannot certify its data source. |
| [Badge](Cyber/Badge.lean), [Eligibility](Cyber/Eligibility.lean) | Fixed credential filter responses, monotone time, verified identifiers and correct updates to the binding maps. Policy overrides and proofs of identity are separate. |
| [Switch](Cyber/Switch.lean), [Pool fees](Cyber/PoolFee.lean) | Two distinct administrators per switch. For each pool and currency the manager honors the requested claims and payments. |
| [Layers](Cyber/Layers.lean) | Decoded class, series and certificate fields. The split proof covers pure arithmetic, separate from any governing approval or implementation of a split. |

The [prior findings](history.md) retain their recorded dispositions. The [assumptions register](../specs/protocol-assumptions.md) and the [governance proposal](https://github.com/MetaLex-Tech/cybercorps-contracts/pull/234) do not define the behavior of this source revision. The webapp, historical contract versions, scripts, external services, third-party implementations and legal effectiveness are outside this catalogue.

## Reproduce the checks

Use the repository root. Install Lean and Lake 4.24.0, Python 3.11 or later, native solc 0.8.28 and Forge. The local run used Python 3.14.10 and Forge 1.8.5. Lean uses the standard library with no external packages. Initialize the pinned submodules, including the nested v4-core and solmate imports. Set `SOLC` to the native compiler path if it is outside the usual search locations.

```bash
git submodule update --init --recursive
(cd formal && lake build Cyber)
python3 formal/tools/catalog.py
python3 -m unittest discover -s formal/tools -v
python3 formal/tools/catalog.py --coverage-only --locate OFFER-15
python3 formal/tools/catalog.py --export "$(mktemp -d)/rules.json"
unshare --user --map-root-user --net python3 formal/tools/compare.py
```

The default catalogue check pins the 213 Solidity compiler inputs, checks the source translations and the generated indexes, builds the Lean library and inspects every linked theorem's transitive axiom dependencies. It allows only `propext`, `Quot.sound` and `Classical.choice`. A separate [kernel replay](Replay.lean) imports only Init and Std as its base. It checks the compiled declarations again with Lean's kernel and rejects project axioms. On this revision it rechecked 2,493 declarations. It omits five compiler-generated executable copies of recursive functions and checks their logical definitions. This is a second pass through the same kernel. The coverage-only option skips the build, axiom check and replay. The optional JSON export includes paths and lines for each rule and refuses to replace an existing file.

The [comparison runner](tools/compare.py) packs [Lean-generated cases](Vectors.lean) and runs only the dedicated tests in an isolated temporary project. It uses local test keys, mocks and the checkout's Solidity. The Linux command above also disables network access. No fork, hosted chain or production credentials are needed.

| Foundry tests | Compared cases or steps | Observations |
|---|---:|---|
| [Fees, balance, reduction](Compare.t.sol) | 468 + 2,250 + 620 | Return values and arithmetic refusals, including large shifts and overflow. |
| [Roles, switches, vault](Compare.t.sol) | 891 + 104 + 207 | Threshold and exact role checks, rotation and stop transitions, deposits, losses, checkpoints and reset. |
| [Offers and rounds](CompareLifecycle.t.sol) | 62 + 302 + 36 + 18 | Buy and sell reservations, refunds, voids, cancellation, 94 accepted and 208 refused price attempts, unit transfers, six-decimal allocations and settlement, rejection or recall before, at and after expiry. |
| [Payments and pooled balances](ComparePayment.t.sol) | 1,276 + 23 | Eleven actions from each reachable control state in four deadline settings. Five agreements interleave payments, settlement and voids with distinct terms. |
| [Tracker, scrip, weighted tally](CompareHolders.t.sol) | 127 + 223 + 116 | Generation changes, plan labels, cap and freeze behavior, sampled weights, lapsed deadlines and batch refreshes. |
| [Share layers, series, certificate, SAFO, split](CompareLayers.t.sol) | 216 + 896 + 96 + 512 + 81 | Precedence, empty overrides, validation, computed payment percentage, encoded terms and split arithmetic. |

The 20 tests compared **8,524** cases or steps. They include selected inputs, refusals and successive states of a trace. They do not exhaust Solidity inputs, executions or caller combinations. The independent nonfork selection passed 1,867 tests across 106 suites at the same source revision. These results do not establish deployment or integration acceptance.

## Updating the catalogue

Keep stable IDs and append new entries in each group. The source field uses `FileStem.function,otherFunction`. The selectors `@locked`, `@initializer` and `@upgrade` identify exact initializer-disabling constructor bodies, initialize functions with the initializer modifier, and owner-gated upgrade authorizations. A dash in the Lean column means no linked proof. Preserve open obligations even if a source check passes.

On a source change, review the affected code, callers, prior findings, assumptions, compiler inputs and generated terms. Update the reviewed base and source digest in the [checker](tools/catalog.py) only after reconciling the differences. The `--index` option refreshes the coverage table and indexes. It never updates that digest or accepts a changed translation. Run the default check and the replay again.
