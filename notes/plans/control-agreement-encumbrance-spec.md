# Control Agreement Encumbrances and Issuer-Independent Enforcement (CAL)

**Status (2026-12-23): `PROPOSED`, revision 3. No contract code is on `develop`.** Implementation needs the owner's approval of [§3](#3-contract-changes-requested). Revision 1 (June 27, commit `93faa94`) was written against v4. Its text stays in git history. A partial build of revision 1 is on `feat/control-agreement` (`9c9968e`, June 29, 0xPrepop, "WIP initial start"): v4 names, 455 commits behind `develop`, no lien tests. This revision replaces that design. It does not change that branch. Revision 3 follows a review against UCC Articles 8 and 9, Delaware corporate law and the federal rules listed in [§13](#13-legal-review). It changes the interface in five places, marked **(r3)**.

| | |
| --- | --- |
| Checked against | `develop` at `95eaa8afc6d5880ce8ffadee479725deecfdeb18`; PR #234 at `69c54d5e4de858d26b8bb7e6ca6c042679e35fc0` |
| Not checked | Deployed implementations on any chain. No RPC was available. This is a blocker for release, not for the design. |
| Legal model | PEB for the UCC, *Report on the "Tokenization" of Securities Transfers* (final, August 10, 2026), Case Study 2; UCC §8-106(c)(2) (control of an uncertificated security by issuer agreement). See [§13](#13-legal-review) for statutes read and gaps. |
| Assumption IDs | OWN-001, DOC-001, CAP-001, AUTH-001, OPS-001, TRUST-001, TECH-001; new: ENC-001 to ENC-007 |

## 1. What it does

A company, a holder and a lender can agree that a stated number of units on a Ledger Entry Token (LET) are encumbered. Until the lender releases them:

- the holder stays registered owner, keeps the LET, and keeps voting and distributions;
- nobody can sell, reassign, void, scripify or otherwise empty those units, including the company;
- when the agreed trigger is met, the lender can have them registered to itself or a buyer. The company does not have to act. It can delay registration only as [§7](#7-known-limits) and decision 5 in [§8](#8-decisions-for-the-owner) describe.

The company consents once, when the encumbrance is created. That consent is the issuer's agreement to follow the lender's instructions.

**What it does not do.** It changes who is registered as owner. It does not decide whether the loan is in default, whether a sale was commercially reasonable, or whether the debt is paid. Those are questions between lender and borrower under UCC Article 9 and their agreement. The contract and the app must not call a registration a completed foreclosure. In this document, "foreclosure" is shorthand for registration under an instruction after the trigger is met.

**It is optional.** It applies only to the lots and units the three parties choose. A company that never uses it sees no change in behavior. MetaLeX does not supply required loan terms, and nothing here changes scrip or its terms.

### Example

Alice holds a LET for 100 units. She pledges 60 to a lender for a loan due June 30, with 10 days' notice. She can still sell or scripify the other 40. She misses the payment. The lender sends her the notice that Article 9 requires, finds a buyer, and instructs registration of 25 units to that buyer. After the 10 days it executes: Alice's LET shows 75 units, and a new LET for 25 units is registered to the buyer. The sale price covers the debt and costs, so the lender releases the remaining 35 and pays Alice any surplus.

## 2. What changed from revision 1

| Revision 1 (June) | Revision 2 | Reason |
| --- | --- | --- |
| Whole-LET lien, stored in the LET | **Units** on a LET, stored by the IssuanceManager | Partial pledges, partial release and partial foreclosure. The LET has 159 bytes of code space left. |
| New transfer gate, guards on seven LET functions | Reuse `unitsReserved`, plus **two** checks in the LET's library | v5 already refuses transfers, reassignment, scripification and sales of reserved units. |
| Foreclosure moves the NFT, using a transient flag to pass the gate | Decrement the holder's lot and issue a new lot, as v5 secondary sales do | No NFT moves. No bypass flag. No dependence on the holder's wallet. |
| Encumbered lots skipped when scrip is redeemed | No change to scrip | Redeemed units arrive as free units. The encumbered count does not move. |
| Agreement must carry matching text fields for cert, token and units; the admin chooses every other term | The holder proposes **all** terms in one transaction; lender and company accept that record | Revision 1 left the default condition, maturity and lender powers unsigned. That fails rule 2 (what) of the [attestation binding rule](../../specs/analysis/attestation%20binding%20rule.md). |
| Holder may not be the company's officer | Allowed | In the MetaDAO credit facility the founder is both pledgor and the issuer's signatory. Revision 1 would refuse it. |
| Default condition always required | Condition, maturity, both or neither | The Issuer Control Agreement is unconditional ("No Conditions; No Inquiry"). Limits on when to instruct are between lender and pledgor. |
| Foreclosure fails if the agreement is later voided in the registry | Agreement checked at creation only | A holder and company could otherwise void an unfinalized, expired agreement to defeat the lien. |
| Lender is fixed | Lender can transfer control to a new secured party that accepts | Loan assignment. The MetaDAO form passes these rights to a Business Transferee. |
| Company transfer hook ignored for every transferee | Lender always allowed; others must pass a condition fixed in the terms, if one was set | Stops a company from blocking foreclosure with a new hook, without dropping agreed transferee checks. |
| Several ranked liens on the same LET | Several lenders on **different** units. Junior liens on the same units deferred | See [§8](#8-decisions-for-the-owner). |
| Arbiter, oracle and repaid conditions as three contracts | One attested condition contract | They were the same contract with different names. |

The legal forms have moved too. `issuer-control-agreement.json` in the webapp's MetaDAO Legal 2.0 pack already refers to a "Control Agreement Encumbrance" on a LET "until the cyberCORP Contract supports one". The term is said to be defined in the Governing Documents. A search of the pack found **no definition there**. Counsel should add one when this ships.

## 3. Contract changes requested

### 3.1 Why current contracts cannot do this

`increaseUnitsReserved` already blocks most exits, but any company admin can release a reservation or void the lot and reissue it. Foreclosure needs `assignCert` or a new issuance, both of which need the company's owner role. Giving a lender or a separate lien contract that role would give it every issuer power. Tests on `develop` reproduced the void and reissue gap.

### 3.2 Changes

| File | Change | Storage |
| --- | --- | --- |
| `src/EncumbranceModule.sol` (new) | Entry points in [§4](#4-interface) and all encumbrance logic. The IssuanceManager runs this code by delegatecall, so it acts as the manager and uses the manager's storage and roles. | New namespaced slot. No existing struct changes. |
| `src/IssuanceManager.sol` | A `fallback` that forwards calls it does not recognize to the module. The module address is an immutable set in the constructor. | None |
| `src/storage/LedgerEntryTokenStorage.sol` | Void refuses while units are encumbered. A reservation cannot drop below the encumbered units. Both ask the manager. | None |
| `src/LedgerEntryToken.sol` | No logic change. Relinked to the new library, so a new implementation address. | None |
| `src/libs/conditions/AttestedCondition.sol` (new) | Named attestor reports a default or repayment for one encumbrance | Own contract |
| `src/CertificateUriBuilder.sol` | Metadata lists each active encumbrance with secured party, units and agreement link | None |
| Interfaces, tests, docs | Match the above | None |

Unchanged: `IssuanceManagerStorage`, scrip, DealManager, RoundManager, the registry, agreement IDs and every existing signature.

**Why a module.** Direct entry points on the IssuanceManager fit on `develop` but exceed the code size limit by 808 bytes on top of PR #234. Forwarding keeps one address and one set of roles. The cost is a fallback that needs careful review: calls the module does not know must still revert, no function selector may exist in both contracts, and the module must keep `AUTH` in storage slot 0, as the manager does. An issuer can change the module only by upgrading its manager.

**Order of upgrade.** The LET library treats a manager without `unitsEncumbered` as having none. Upgrading only the LET leaves voiding and sales working. Upgrading only the manager would create encumbrances the LET does not enforce, so **activation must refuse until the LET implementation supports it**: before activating, the manager reads a capability marker on the LET.

### 3.3 Deployment (separate approval)

New module, IssuanceManager implementation, LET library and LET implementation; new factory references; then each company's owner upgrades. v4 companies and companies that have not upgraded cannot create encumbrances, and the app must say so. If `DEPLOY_VERSION` changes from `"5"`, first fix exact-match checks. The MetaDAO launch preflight is recorded as refusing component references that report anything else.

### 3.4 Size check

A throwaway prototype was compiled with the repository's settings (solc 0.8.28, `via_ir`, 15 runs). It is not part of this change. The limit is 24,576 bytes.

| Contract | `develop` | `develop` + prototype | PR #234 | PR #234 + prototype | Bytes left, last column |
| --- | --- | --- | --- | --- | --- |
| IssuanceManager | 17,940 | 18,233 | 20,802 | 21,482 | 3,094 |
| LedgerEntryToken | 24,417 | 24,417 | 24,118 | 24,118 | 458 |
| LedgerEntryTokenStorage | 23,671 | 23,799 | 22,684 | 24,264 | 312 |
| IssuanceManagerStorage | 24,376 | 24,376 | 22,911 | 22,911 | 1,665 |
| Encumbrance module | | 5,450 | | 5,450 | 19,126 |
| Encumbrance library | | 11,098 | | 11,098 | 13,478 |

`LedgerEntryTokenStorage` has the least room to spare. The prototype splits the new code into a module and a library. The build may merge them.

The prototype omits the capability marker, the expiry check and the metadata change. Those changes will add to these sizes.

## 4. Interface

| Call | Who | Effect |
| --- | --- | --- |
| `proposeEncumbrance(terms)` | Registered owner | Records every term. Reserves nothing. |
| `acceptEncumbrance(id)` | Secured party | Accepts that record |
| `consentToEncumbrance(id, authorizationHash)` **(r3)** | Company admin | The issuer's agreement, with the hash of the Board or other approval. The later of these two acceptances activates. |
| `withdrawEncumbrance(id)`, `declineEncumbrance(id)` | Owner or secured party; company admin | Before activation only |
| `releaseEncumbrance(id, units)` | Secured party any time; anyone when the release condition is met | Full or partial |
| `requestExpiryRelease(id)`, `objectToExpiryRelease(id)` **(r3)** | Anyone after `expiry`; secured party | See Expiry below |
| `instructRegistration(id, units, to, toName, basis, noticeHash)` **(r3)** | Secured party | Starts the notice period. Executes at once if it is zero. |
| `executeRegistration(id)` | Secured party | Checks the trigger and transferee again, then registers |
| `cancelRegistration(id)` | Secured party | |
| `transferEncumbranceControl(id, to, name)`, `acceptEncumbranceControl(id)` | Secured party; new secured party | Cancels a pending instruction |

**Terms:** LET, token ID, units, secured party and its legal name, `defaultCondition`, `maturity`, `releaseCondition`, `transfereeCondition`, `noticePeriod`, `expiry`, `carryHoldingPeriod`, `legalHoldAllowed`, `proposalDeadline`, and the control agreement's registry, ID, hash and link.

**Basis (r3).** Each instruction records why the units move. The contract records the lender's statement and does not test it.

| Basis | Meaning | Article 9 |
| --- | --- | --- |
| `Disposition` | Sale to the transferee | §9-610 (disposition after default) |
| `AcceptedInSatisfaction` | Lender keeps the units for some or all of the debt | §9-620 (acceptance in satisfaction). Needs the borrower's consent after default, or, for full satisfaction only, a proposal and 20 days without objection |
| `TitleOnly` | Units registered to the lender or its nominee while they remain collateral | §9-619(c) (a transfer of record title is not itself a disposition) |

A `TitleOnly` lot states in its metadata that it is held as collateral, and for whom. DGCL §159 (transfers for collateral security) provides for such an entry when both parties request it. A lender that takes title this way becomes an ordinary holder, so its later sale is subject to the company's transfer restrictions. Registering directly to a buyer avoids that.

**Expiry (r3).** Zero means none, and that is the default. After `expiry`, anyone can request release. The secured party then has 30 days to object. An objection cancels the request and keeps the encumbrance. With no objection, anyone can release. Revision 2 released units at `expiry` without asking the lender. That was unsafe: §9-314(c) (when perfection by control ends) ends perfection once the lender loses control of an uncertificated security registered to the borrower, and a lender stayed by the borrower's bankruptcy could lose its collateral while barred from enforcing. The request process still frees units when the lender has lost its key.

**Trigger.** Met if `maturity` has passed **or** `defaultCondition` returns true. If neither is set, the secured party can instruct at any time, as the current Issuer Control Agreement provides. No condition may depend on the registered owner's consent. The app must refuse a condition contract that the owner controls.

**Transferee.** The original secured party always passes. Anyone else, including a later secured party, must pass `transfereeCondition` if it is set.

**Holding period (r3).** The new lot carries the holder's Rule 144 tacking date only if the parties set `carryHoldingPeriod`. Otherwise it starts on registration. See [§13](#13-legal-review).

**Legal hold (r3, decision 5).** If the terms allow it, a company admin can place a hold that names a court order or other legal process. It blocks execution for 30 days, can be renewed, and leaves the encumbrance in place.

**Authorization uses transactions, not signatures.** Each party calls from its own address, so Safes work without ERC-1271 support, there is no signature to replay, and every term is covered. The linked agreement must be fully signed and not void at activation. Its parties need not match these addresses, because all three have accepted this record, which names the agreement.

## 5. Registration step by step

1. Check caller, trigger, transferee, notice period and any legal hold.
2. Reduce the encumbrance. Clear the pending instruction.
3. Release the reservation and reduce the holder's units.
4. Issue a new lot for the same units to the transferee, with the source lot's class terms and extension data and no cost basis. Apply the tacking date rule above.
5. Endorse the **new** lot with the agreement reference and basis. Do not endorse the holder's lot: a live endorsement there could later carry title to the transferee.
6. Emit `RegisteredUnderInstruction` with both token IDs, the basis and the notice hash.

The emptied lot can be voided with the existing `voidEmptyCerts`. Total units never change, and units are removed before they are issued, so PR #234's capacity check sees no increase.

## 6. Invariants

- **E1.** For each lot, `unitsEncumbered` equals the sum of `unitsRemaining` over its active encumbrances.
- **E2.** `unitsEncumbered <= unitsReserved <= unitsRepresented`.
- **E3.** Only release or registration under an instruction reduces `unitsEncumbered`. No company role can.
- **E4.** Creation needs the registered owner, the secured party and the company, each on the same terms.
- **E5.** Until registration, `legalOwnerOf` and `ownerOf` do not change.
- **E6.** Registration conserves units and never touches units outside the encumbrance.
- **E7.** Registration needs no company action and ignores the company's stop-transfer flags and hooks. A legal hold blocks it only if the terms allow holds.
- **E8.** A lot or company with no encumbrance behaves as before.
- **E9.** Time alone never ends an encumbrance if the secured party objects.

## 7. Known limits

| Limit | Effect | Handling |
| --- | --- | --- |
| **Hostile company, before foreclosure** | An admin can attach a holder tracker or badge contract that reverts. This blocks foreclosure, and all other register changes, until removed. Reproduced for the tracker. | The encumbrance survives. The lender relies on the control agreement and its power of attorney. |
| **Hostile company, after foreclosure** | The lender becomes an ordinary holder. The company can void its lot as it can any holder's (TRUST-001). | Disclose. No new protection. |
| **New shares** | The company can issue more units and dilute the collateral. | Loan covenant |
| **Upgrades** | The company owner can upgrade only to an implementation the factory lists. Together they could change these rules. | Same trust as every other v5 record |
| **Stock splits** | PR #234's `beginSplit` refuses while any lot has reserved units. One encumbered lot would block a split of the class. | [§8](#8-decisions-for-the-owner), decision 3 |
| **Holder limits and securities law** | Foreclosure can add a holder. Section 12(g) (Exchange Act registration threshold) and other limits are not checked unless `transfereeCondition` does it. | Parties choose at creation |
| **Holding period** | The contract cannot tell whether tacking is available. | The parties choose at creation. Counsel to advise. |
| **Bankruptcy** | The contract does not know that a borrower has filed. A lender can execute in violation of the automatic stay. | Lender's responsibility. App warns before each instruction. |
| **Distributions** | Dividends go to the holder until registration. The contract does not redirect them. | Loan agreement |
| **Lost lender key** | With no release condition or expiry, the units stay locked. With an expiry, they free 30 days after a request. | App warns. Recommend a Safe. |
| **Stolen lender key** | A thief can foreclose if the trigger is met. The MetaDAO form lets the operator revoke an address before the issuer acts. Here nobody can stop it except the address itself. | Use a Safe and a notice period |
| **Cancellation** | The MetaDAO form lets the lender instruct cancellation. This version only registers transfers. | Lender releases, then the company voids |
| **Scripified units** | Cannot be encumbered. Scrip in a lending pool gains no protection from this feature. | Redeem first |

## 8. Decisions for the owner

1. **Junior liens on the same units.** Recommend deferring. Different units can already secure different lenders. Ranked liens need rules for partial release, and the current Issuer Control Agreement bars the issuer from following anyone else's transfer instructions without the lender's consent.
2. **Reverting tracker.** Recommend accepting and disclosing. Skipping the tracker during foreclosure would leave its counts wrong.
3. **Splits.** Recommend shipping without split support and disclosing it, then adding scaling of encumbered units to PR #234's split process. Until then a lender can hold up a split.
4. **Order with PR #234.** Both change the LET library and IssuanceManager. Recommend landing #234 first and rebasing. Its split process also needs the change in decision 3.
5. **Legal hold.** Recommend including it as a term the parties choose. UCC §8-404(a)(3) (wrongful registration) makes an issuer liable if it registers a transfer to a person not entitled to it after it is served with an order and has had a reasonable opportunity to act. Without a hold, the company cannot comply except by upgrading its contracts or attaching a component that reverts. With one, a hostile company can delay the lender by claiming an order that does not exist. The false claim is public and is a breach of the control agreement.
6. **Eligible instruments.** Recommend offering this at launch only for shares, and for LLC units whose operating agreement opts in to Article 8. The app would enforce it. See [§13](#13-legal-review), row 1.

## 9. Related audit findings

Sources searched: Hexens July to August 2026 report, the AI review report at the repository root, `specs/analysis/`, `test/Audit*.t.sol`, `proportional-scrip-vault-notes.md`, and webapp `notes/`. None covers encumbrances directly.

| Finding | Severity, response | Bearing on this design |
| --- | --- | --- |
| MTLX1-40, stale endorsements let former owners retake title | Medium, fixed | Foreclosure must not leave a live endorsement on the holder's lot (§5, step 5) |
| MTLX1-25, void lots used in secondary sales | Low, fixed | Activation refuses void lots |
| MTLX1-31, mint callback reuses an approval | Low, fixed | The encumbrance is reduced and the instruction cleared before the new lot is issued |
| MTLX1-35, printer upgrade froze legacy custody | Medium, fixed | New LET code must tolerate an older manager |
| MTLX1-9, buyer inherits tacking date | Medium, acknowledged | This design carries the date only if the parties choose it. Existing sale behavior is not reopened. |
| MTLX1-28, partly paid balances not preserved when units move | Low, acknowledged | Applies to partial foreclosure |
| MTLX1-14, ownership transfer leaves the old owner's role | Low, acknowledged | A former owner may still be able to give the company's consent |
| MTLX1-39, standalone agreement signatures outlive expiry | Medium, acknowledged | Agreement checked once, at activation, and never the sole authority |

## 10. Acceptance and refusal tests

The prototype's 20 tests pass on `develop` at `95eaa8a`. They are the starting point for the real suite, not evidence about an implementation that does not exist yet.

| Area | Covered |
| --- | --- |
| Creation | Each of the three acceptances missing; more units than are free |
| Escapes | Every known route for the holder or company reverts, including void and reissue; a sale's own reservation still releases; an issuer settlement cannot take encumbered units |
| Holder | Keeps title, possession and use of free units |
| Foreclosure | Refused before default; works at maturity, on a condition, and with no trigger; works with a hostile transfer hook and transfers frozen; partial amounts conserve units; notice period and cure |
| Transferee | Condition applies to others after control moves, never to the original lender |
| Release | Repaid holder releases without the lender when the condition is met |
| Scrip | Redemption onto an encumbered lot adds free units only |
| Several lenders | Different units on one LET |
| Compatibility | New LET code with an older manager still voids |
| Known limit | A reverting tracker delays foreclosure |

Gas: about 473,000 for all three creation calls together, 714,000 for a foreclosure.

Existing suites: with the module form, 436 selected existing tests pass. With the earlier form (same logic, entry points directly on the manager), the secondary trade, secondary transfer, holder tracker, proportional vault and legal owner suites also pass. Fork tests did not run because no RPC was available. The full suite did not run. On top of PR #234 the prototype was only compiled, not tested.

The prototype and its sizes predate revision 3. The r3 calls go in the new module and library, which have room, but the build must measure all contracts again.

**Still to write for the implementation:** expiry request, objection and release; an objection during a pending instruction; each basis and its metadata; both holding period choices; legal hold allowed and not allowed, renewal and lapse; consent without an authorization hash; selector clash and unknown selector checks for the fallback; direct calls to the module; invariant tests for E1 to E3 over random sequences of sales, scripification, redemption and foreclosure; fuzzed partial amounts; activation refused on an older LET; metadata output; an attestor cannot affect another encumbrance; condition and hook contracts that revert or re-enter; transferee contract that cannot receive NFTs; storage layout check; upgrade of a populated v5 company; fork tests against deployed implementations; gas.

## 11. App and indexer (webapp repository, after the contracts)

- Badge and details on the cap table and My Holdings, using "encumbered". The holder remains registered owner.
- Create flow for the three parties, linked to the control agreement. Lender view for release, notice and foreclosure.
- Disable sale, transfer, void and scripify for encumbered units, with the reason.
- Offer the feature only when both the company's IssuanceManager and LET report support. Refuse on unknown or failed reads.
- Index encumbrances. Indexing changes need the owner's approval under the webapp's rules.
- Common stock bylaws require Board consent for a pledge and subject later transfers to consent and a right of first refusal. The app should collect the approval described in [§13](#13-legal-review), row 5, before the company accepts.
- Offer only eligible instruments. Show the lender the Article 9 steps for the chosen basis before each instruction, and warn about bankruptcy.
- Ask whether the borrower is an individual borrowing for personal purposes. If so, refuse until counsel has approved a consumer process.

## 12. Work order

1. Module, manager fallback, LET library checks and tests.
2. `AttestedCondition` and metadata.
3. Independent review as `AGENTS.md` requires.
4. Testnet rehearsal and fork checks, then release approval.
5. App and indexer.

## 13. Legal review

Done 2026-12-23. This is an issue list for counsel, not an opinion. Section numbers are uniform UCC numbers as enacted in Delaware.

**Read:** the final PEB report; Delaware UCC Articles 8 and 9 (the sections cited here); DGCL §§159, 160 and 202; Regulation U §§221.2 and 221.3; Rule 144(d) and (e); Securities Act §4(a)(7); Rule 12g5-1; 11 U.S.C. §362(a); 16 CFR §802.63; *Rubin v. United States*, 449 U.S. 424 (1981); the MetaDAO control, pledge and credit agreements; the bylaws and LLC templates.

**Not reviewed:** the UCC Official Comments; case law on control or commercial reasonableness; enactments outside Delaware; non-U.S. issuers or parties; state lending licenses, usury and consumer credit law; broker-dealer status; tax; bankruptcy avoidance; CFIUS; control agreements used by other lenders.

### Findings

| # | Requirement | Result | Handling |
| --- | --- | --- | --- |
| 1 | **The collateral must be an Article 8 security.** §8-103(a) covers corporate shares. §8-103(c) covers LLC and partnership interests only if traded, or if their terms opt in, or if issued by an investment company. §8-102(a)(15) sets the test for other interests. | **Gap.** LETs can also represent SAFEs, notes, options, RSUs and token rights. Control under §8-106 does nothing for an instrument that is not a security. | Decision 6. The standalone LLC template opts in. The DAO LLC template has no such election. |
| 2 | **Control.** §8-106(c)(2): the issuer agrees to follow the lender's instructions without further consent by the owner. | **Fits**, including the default trigger, in Delaware. §8-106(i) says conditions other than the owner's further consent do not defeat control. The uniform text we read has no subsection (i). | For issuers outside Delaware, counsel should confirm the trigger or the parties should use the unconditional setting. §8-110(d) and §9-305(a)(2) point to the issuer's jurisdiction. |
| 3 | **Delaware's second route.** §8-106(c)(3): a three-party record "conspicuously denominated a control agreement". | **Available, but not enough alone.** §8-107(b)(2) (who can give an effective instruction) names a person with control under (c)(2), not (c)(3). | Agreement titled "Control Agreement", with the issuer's (c)(2) promise and an express power for the lender |
| 4 | **Perfection must last.** §9-314(c). | **Defect in revision 2.** Automatic expiry could end perfection. | Fixed: expiry needs a request and no objection |
| 5 | **Transfer restrictions.** DGCL §202; UCC §8-204 and §8-401(a)(5). The bylaws void any transfer without Board consent and add a right of first refusal. Their pledge exemption covers "a pledge approved by the Board", not clearly the later sale. | **Gap.** A company admin's transaction does not prove Board approval. A registration under instruction could be void under the bylaws. | `authorizationHash`. The approval must cover the pledge, registration to the lender, sale to a buyer, waiver of the right of first refusal, and how a buyer becomes bound. |
| 6 | **Enforcement duties.** §§9-610 to 9-615: commercially reasonable sale, signed notice, surplus and deficiency. §9-610(c): the lender can buy at a private sale only if the collateral is customarily sold on a recognized market or has widely distributed standard price quotations. §9-602 bars advance waiver of most of these. | **Defect in revision 2's wording.** It treated registration to the lender as covering the debt. | Fixed: basis and notice hash. The onchain notice period is not the statutory notice. §9-612(b) treats 10 days as enough outside consumer transactions. |
| 7 | **Keeping the collateral.** §§9-620 to 9-622. | Consent cannot be given in the loan agreement. It must follow default. | `AcceptedInSatisfaction`, with the signed record or proposal linked |
| 8 | **Redemption.** §9-623: the borrower can redeem until the lender collects, sells, contracts to sell or accepts the collateral. §9-624(c) allows waiver only after default. | A `TitleOnly` lot stays redeemable. The contract does not enforce this. | Metadata, agreement terms, and court relief under §9-625 |
| 9 | **Release after payment.** §9-208(b) lists duties to release control. It names control of security entitlements under §8-106(d)(2). It does **not** name uncertificated securities under §8-106(c)(2). | **Gap.** The borrower may have no specific statutory right to a prompt release. | The control agreement must require release within a set time. Recommend a release condition. |
| 10 | **Legal process and stop demands.** §8-403, §8-404. | **Gap.** The contract had no way to obey an order. | Decision 5. The agreement should cover the owner's right to demand that transfer stop. |
| 11 | **Priority.** §9-328: control beats filing, and earlier control beats later. | Control starts at activation. The contract cannot see an earlier offchain control agreement or paper certificate. | Issuer represents there is none. Lender searches filings and may file as a backup. |
| 12 | **Proceeds.** §9-315. | Dividends, conversions and shares issued in exchange are not encumbered onchain. | Agreement covers them. New lots need a new encumbrance. |
| 13 | **Bankruptcy.** 11 U.S.C. §362(a)(3) to (a)(6) (automatic stay on enforcing liens and collecting debts). | The contract cannot detect a filing. | App warning; expiry change in row 4 |
| 14 | **Securities law on the pledge and the sale.** *Rubin* holds that a pledge of stock for a loan is an "offer or sale" under §17(a) (antifraud). A registration gives no exemption for the resale. | Applies to both steps. | Private sale process. §4(a)(7) (accredited investor resales) is one possible exemption with its own conditions. |
| 15 | **Holding period.** Rule 144(d)(3)(iv) (pledged securities): a pledgee or purchaser after default can tack to an affiliate's acquisition date, but not if the pledge was without recourse. | **Defect in revision 2.** It always copied the date. | Fixed: `carryHoldingPeriod`. Sales may also be aggregated under Rule 144(e)(3)(ii). |
| 16 | **Margin rules.** Regulation U covers loans secured by margin stock. | Unlisted private company shares generally fall outside. A listed issuer's shares, or shares convertible into them, can fall inside, with registration and purpose forms for nonbank lenders. | Do not offer for listed classes without counsel |
| 17 | **Holders of record.** Rule 12g5-1. | The lender counts as a holder only once registered. | Transferee condition |
| 18 | **Antitrust filing.** 16 CFR §802.63(a) exempts a creditor's acquisition in foreclosure in a bona fide ordinary course credit transaction. | The exemption does not cover the later sale. | Counsel for large or controlling positions |
| 19 | **Company as lender.** DGCL §160 limits a corporation's dealings in, and voting of, its own shares. | Not designed for. | App refuses the company as secured party until counsel reviews |

### Terms the control agreement or loan documents need

1. Title "Control Agreement", identifying the LET, token ID and units, and stating that the onchain record is how instructions are given.
2. The issuer's promise to follow the lender's instructions without the owner's further consent, and the owner's consent to that promise, which §8-106(g) requires.
3. A signed security agreement that describes the collateral and grants the security interest, which §9-203(b) requires. The encumbrance is not itself that grant.
4. The Board approval and waivers in row 5.
5. The issuer waives its own liens and setoff, confirms no earlier control agreement or certificate, agrees to none later, and reports legal process and adverse claims promptly.
6. Release within a set time after payment.
7. When the lender may instruct, if the encumbrance is unconditional or broader than the loan default.
8. Voting after default, distributions, conversions, splits, new shares, and compromised keys.
9. Recourse or nonrecourse, matching `carryHoldingPeriod`.

The MetaDAO forms already cover items 2, 3 and 5 and most of 7 and 8. They do not define "Control Agreement Encumbrance". These are requirements for whatever documents the parties use, not a MetaLeX lending form.
