# Prior findings and scope decisions

[Protocol rules](README.md) · [Source coverage](sources.md) · [Proof index](state.md)

This review follows the [repository instructions](../AGENTS.md#past-audits-and-audit-responses). The status column preserves the report's disposition. An acknowledgement remains a residual risk. Later work on a related path does not change that recorded disposition. The final column identifies the rule, limitation or test to retain in the pinned source. It does not certify an upgrade or change an audit record.

## Hexens

The [July–August 2026 report](../audits/hexens-metalex-jul-aug26%28Final%29.pdf) lists 39 findings and gives [2bf6a3bd](https://github.com/MetaLex-Tech/cybercorps-contracts/commit/2bf6a3bd62fdcee93c4ac5e829104bdb4a2b2131) as its collective remediation revision. That revision was unavailable in the local history. The short commit IDs below identify related changes in the available history. A row without a short commit uses the report's disposition and the current source reference. The IDs follow the report, including its gaps.

| ID | Severity | Recorded response | Source comparison and proof boundary |
|---|---|---|---|
| MTLX1-1 | Medium | Fixed | `69282a8`. The two conversion paths check freezing. A raw token burn and conversion are different operations. See [POOL and SCRIP](catalog/issuance.md). |
| MTLX1-2 | Low | Fixed | `00a924a`, `f9a01c4`. [COND-10](catalog/conditions.md) requires jurisdiction and tests US state presence. The credential query can return an absent field. |
| MTLX1-3 | Medium | Fixed | [FAC-06 and UPG-07](catalog/authority.md) distinguish the factory setup from the helper. Shared mint authority and partner deployments still require trusted wiring. See [signature review](../notes/ai/tasks/contract-wallet-signatures.md). |
| MTLX1-4 | Low | Acknowledged | A request and a registry void differ. [OFFER-24–26](catalog/deals.md) keep the settlement authorization boundary. [PAY-21–22](catalog/agreements.md) use a separate refund rule. |
| MTLX1-5 | Medium | Fixed | `8ee90fe`, `08b9091`. [VAULT-01–11](catalog/issuance.md) cover proportional losses, floors and epoch resets. The proof starts with an empty pool. |
| MTLX1-7 | Low | Fixed | `6a190fc`. [REG-19–21 and PAY-23](catalog/agreements.md) separate expiry from other void grounds. Zero never expires. |
| MTLX1-8 | Medium | Acknowledged | [POOL](catalog/issuance.md) redemption can credit an existing lot. A unit balance cannot establish the acquisition date. |
| MTLX1-9 | Medium | Acknowledged | [ISSUE-11](catalog/issuance.md) copies extension bytes. Holding-period checks can therefore use an earlier anchor. |
| MTLX1-10 | Informational | Fixed | `8d0fcd2`. [URI-04](catalog/periphery.md) covers rendering. The Lean models do not prove calendar conversion. |
| MTLX1-11 | Informational | Acknowledged | [FAC-17–21](catalog/authority.md) and [OFFER-22](catalog/deals.md) use the current rates. [PAY-06](catalog/agreements.md) snapshots a different contract's fee. |
| MTLX1-12 | Low | Fixed | `c5c2ddb`. [OFFER-07](catalog/deals.md) requires a nonzero multisig for administered custody. |
| MTLX1-13 | Informational | Acknowledged | [ACL-08](catalog/authority.md) records the event discrepancy. The authority model uses storage. |
| MTLX1-14 | Low | Acknowledged | [ACL-06](catalog/authority.md) leaves other roles untouched on acceptance, including the prior owner. |
| MTLX1-15 | Low | Fixed | `5293a32`, `a4f7223`. [URI-01–06](catalog/periphery.md) separate effective units, escaping and external data. No claim that every renderer is correct. |
| MTLX1-16 | Informational | Fixed | `51009da`. [CERT-23](catalog/certificates.md) requires an existing ID. |
| MTLX1-17 | Medium | Acknowledged | The later [PR 230](https://github.com/MetaLex-Tech/cybercorps-contracts/pull/230) change `b87074d` restricts a renewal to one use and the specified token. [LXC-08](catalog/credentials.md) does not guarantee allocation progress. |
| MTLX1-18 | Low | Fixed | `43ad888`. [COUNT](catalog/certificates.md) distinguishes sampled values and synchronization. [The tracker](catalog/holders.md) has separate readiness conditions. |
| MTLX1-19 | Informational | Fixed | `a2aa57b`. The report and [governance history](../notes/ai/tasks/corporate-governance-constraints-review.md) say Fixed for component events. The [paid agreement record](../notes/ai/tasks/payment-agreement-finalizer.md) uses a different label. Its fee event is separate. |
| MTLX1-20 | Low | Fixed | `b381240`. [STOP](catalog/conditions.md) checks both current administrators after rotation. |
| MTLX1-21 | Low | Acknowledged | [ROUND-19 and ROUND-29](catalog/rounds.md) retain automatic mint dependencies. A failed dependency can stop allocation. |
| MTLX1-22 | Low | Fixed | `6797314`. [CERT-08–14](catalog/certificates.md) separate custody authorization, manager routes and registration. A custody exemption alone cannot establish a change of registered owner. |
| MTLX1-24 | Low | Acknowledged | [ROUND-04–05](catalog/rounds.md) distinguish the signed fields. The owner retained the legacy finalizer route for the specified MetaDAO and Umia deployments on 2026-11-30. See `f6461e5` and the [attestation record](../specs/analysis/attestation%20binding%20gaps.md). |
| MTLX1-25 | Low | Fixed | `ddc938c`. [OFFER-09 and OFFER-17](catalog/deals.md) check the seller's certificate. |
| MTLX1-26 | Low | Fixed | `8693348`. [FAC-08](catalog/authority.md) checks supplemental formation fields on the combined path. |
| MTLX1-27 | Low | Fixed | `b022a23`. [SCRIP-03](catalog/issuance.md) specifies exactly which current updates, including mint, run hooks. The [whitelist hook](../src/hooks/transfer/WhitelistTransferHook.sol) exempts the zero sender and still checks the recipient. |
| MTLX1-28 | Low | Acknowledged | [ISSUE-10–11](catalog/issuance.md) track units. They do not reconcile partly paid amounts. |
| MTLX1-29 | Low | Acknowledged | [PASS-01–04](catalog/credentials.md) use stored legacy eligibility. A policy edit does not assert a new proof for every investor. |
| MTLX1-30 | Low | Acknowledged | `9200d68` later required the finalizer to call managed creation. `e80ad05` added a deal regression. See [REG-02–03](catalog/agreements.md). |
| MTLX1-31 | Low | Fixed | `9f42758`. [CERT-03–04](catalog/certificates.md) record the order of mint bookkeeping. The proofs observe completed calls. |
| MTLX1-32 | Medium | Fixed | `db4a463`. [OFFER-12–15](catalog/deals.md) check the cumulative target and full price. A void can change the intermediate rounding result. |
| MTLX1-33 | Medium | Acknowledged | [PASS-03](catalog/credentials.md) keeps the legacy limitation. The newer [eligibility condition](../notes/ai/tasks/zkpassport-eligibility-condition.md) has separate gates. |
| MTLX1-34 | Low | Fixed | `d0d488e`. [DEAL](catalog/deals.md) distinguishes cancellation of assets from recording a request. |
| MTLX1-35 | Medium | Fixed | `e9dc4b2`. [COUNT-01–02](catalog/certificates.md) require accurate initialization. The proof does not initialize an existing company. |
| MTLX1-36 | Low | Fixed | `ef0b322`, `869fd1a`. [ISSUE-10–12](catalog/issuance.md) distinguish empty lots from zero active units with an attributed claim. |
| MTLX1-37 | Low | Fixed | `3467086`. [REG-15](catalog/agreements.md) includes the represented signer. Signature verification is an external result in the model. |
| MTLX1-38 | Medium | Acknowledged | [UPG-08](catalog/authority.md) and [VAULT-09](catalog/issuance.md) exclude migration of a populated scrip pool. |
| MTLX1-39 | Medium | Acknowledged | [REG-02–07](catalog/agreements.md) distinguish the later creator-bound path with expiry from managed creation. See `9200d68` and [signature review](../notes/ai/tasks/contract-wallet-signatures.md). |
| MTLX1-40 | Medium | Fixed | `9b28b1b`. [CERT-11–12](catalog/certificates.md) use the endorsement floor and latest recipient. |
| MTLX1-41 | High | Fixed | `0fc1872`. [FAC-01–08](catalog/authority.md) distinguish the deployer, company salt and signed setup. The model assumes distinct derived identities. |

## Earlier AI review

The [Pashov AI report](../cybercorps-contracts-pashov-ai-audit-report-20260723-012132.md) gives confidence scores without severity labels. The response column distinguishes recorded changes and source observations from formal dispositions.

| Finding | Confidence | Response or current scope |
|---|---:|---|
| 1 | 85 | Shared credential authority overlaps MTLX1-3. Preserve the distinction between the authorized factory, component creation and upgrade helper. No independent closure was inferred from the shared role. |
| 2 | 80 | `330473d` replaced the final redemption sweep with epoch invalidation. See the [vault notes](../proportional-scrip-vault-notes.md) and MTLX1-5. |
| 3 | 78 | Stale endorsement handling overlaps MTLX1-40, fixed in `9b28b1b`. |
| 4 | 80 | Zero expiry overlaps MTLX1-7, fixed in `6a190fc`. |
| 5 | 72 | `010de72` prohibits a ratio change while linked scrip is outstanding. See [POOL-02](catalog/issuance.md). |

The report lists 15 additional leads without IDs or severity. The numbers below specify their order of appearance. No new disposition is assigned.

| Positions | Boundaries retained |
|---|---|
| 1–4 | Live fees (MTLX1-11), changeable closing policy (OFFER-21), proportional attribution (VAULT-09–10), and renewal reuse (MTLX1-17). |
| 5–6 | The [legacy shares and converter](catalog/periphery.md) paths have incomplete effects. SHARE-04–05 and EXT-06 exclude conclusions about completed certificate formation or conversion. |
| 7–8 | The [deal routes](catalog/deals.md) use different entry points. The proofs exclude callback behavior and treat selector-sensitive conditions as external inputs. |
| 9–10 | URI-01–06 separate extension content and escaped fields. Hook inputs use the called token's semantics. |
| 11–13 | ACL-02–08 preserve threshold and event semantics. CERT-08 checks custody authorization. REG-04 distinguishes the duplicate-party policies. |
| 14–15 | ROUND-25–27 separate the candidate from actual use. ISSUE-10–12 retain active lots with positive claims (`869fd1a`). |

## Application and review decisions

The review included application verification records, audit responses, task records and plans. This table cites decisions in the contracts repository. Application checks and contract behavior have separate evidence.

| Source | Recorded response and relevance |
|---|---|
| [SAFO integration](../notes/ai/tasks/safo-integration.md) | V12 F-295271 High remains unresolved. The owner accepted the specified authorized-manager risk for that work. The statement about signature counts in the registry model does not prove the officer authorized every term. |
| [Proof scope](../notes/ai/tasks/zkpassport-eligibility-condition.md), [rounds](../notes/ai/tasks/round-minimum-raise.md) and [application recovery](../docs/reference/documentation-status.md) | V12 F-10 Medium fixed in the app in #1611. The round record assigns F-102 and F344 to the application without severity labels. The recovery record lists #2085 and #2213. The proofs here exclude application recovery. |
| [Factory handling and upgrade history](../notes/ai/tasks/corporate-governance-constraints-review.md) | V12 run 8553 F-294740 and F-294741 Medium, F-294733, F-294734 and F-294735 Low addressed in webapp 1b2e6a33d. Run 8792 F-306369, F-306374, F-306375, F-306372 and F-306373 High fixed in #1561 or #1563. F-306368 and F-306370 High and F-306376 Medium acknowledged without changes. F-306382 Low retains historical-manager conversion by decision. F-306380 Low remains open for v4. No upgrade or Safe execution is modeled. |
| [Contracts PR 200](https://github.com/MetaLex-Tech/cybercorps-contracts/pull/200) | F-525, severity absent from the change record. The change in fa31862 checks current officer status on creation. See ROUND-03 and the later renewal check in 8d91432. |
| [Tracker review](../notes/ai/tasks/pr220-review.md) | External review item 4, severity unspecified, remains an unreproduced question about detach notifications. TRACK-10 keeps notification and source assumptions explicit. |

The review also used the [audit scope](../specs/analysis/audit%20scope%20v2%20%E2%80%94%20funds-critical%20surface.md), the [draft binding rule](../specs/analysis/attestation%20binding%20rule.md), [secondary conditions](../specs/analysis/conditions.md), [finalizer review](../notes/ai/tasks/finalizer-escrow-sig-verification.md), [economic regressions](../test/AuditEconomicsScripVoid.t.sol) and [vault regressions](../test/AuditScripRedemptionVsLotClaim.t.sol). The [Zellic report](../audits/Metavest%20-%20Zellic%20Audit%20Report.pdf) concerns MetaVesT, a separate system.

No proxy versions, historical company state or external verifier were checked on a live network. The [proposed governance and capitalization rules](../specs/protocol-assumptions.md) keep their existing status. No proposed rule or audit response becomes an implementation guarantee by appearing here.
