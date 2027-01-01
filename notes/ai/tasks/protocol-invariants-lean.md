# cyberCORPs protocol invariants and Lean verification

- **Status** Ready for review, 2027-01-01.
- **Owner** Codex for this catalogue, formal models and local tests. Existing protocol, review, deployment and audit owners retain their roles.
- **Repository** MetaLex-Tech/cybercorps-contracts, [branch](https://github.com/MetaLex-Tech/cybercorps-contracts/tree/codex/protocol-invariants-lean) `codex/protocol-invariants-lean`.
- **Scope** Map the protocol under [src](../../../src/) and start proofs. Contract implementations, releases, upgrades, new audits and live transactions are outside this task.
- **Base** `develop` at `10db2c1f42933198c5b9d9fdd89fd58b1001a649`. The source tree is `33f4aabb3d163b16c2334270a796a7aa2e880381`.
- **Verified code parent** `a5f7d81797d8ae0120222130af6dc8ce330f1e84`. This record is a documentation-only follow-up.

## Scope and decisions

The [source index](../../../formal/sources.md) covers 142 local sources, 570 explicit public or external write declarations and 474 reads with bodies. It lists public fields separately. A reference by file and name can cover several overloads. These references locate code. They do not establish path coverage.

The [catalogue](../../../formal/README.md) separates [41 state invariants](../../../formal/state.md), 146 guards, 104 transition effects, 73 computations and 37 qualifications. Of 401 entries, 138 link to one or more Lean theorems. A link can prove a conditional result or only part of a rule. The other 263 entries have no linked proof. The [assumptions register](../../../specs/protocol-assumptions.md) keeps its own decision status. The guide accounts for its 11 proposed invariants separately.

The [prior findings and responses](../../../formal/history.md) give the Hexens IDs, severities and dispositions, the earlier AI findings and the applicable review history. See in particular MTLX1-5 Medium, fixed, on vault accounting and MTLX1-32 Medium, fixed, on fill prices. The review leaves those dispositions in place. No live deployment or proxy version was verified.

## Validation

| Local check | Verified result |
|---|---|
| [Source and proof check](../../../formal/README.md#reproduce-the-checks) | All 213 compiler inputs matched. Seven pure functions, the trade minimum check and the fill price block matched the terms from the compiler. Lean 4.24.0 checked 188 linked theorems and their axiom dependencies. Kernel replay checked 2,493 logical declarations. |
| [Checker tests](../../../formal/tools/test_checks.py) | All 16 passed, including changed arithmetic, stale inputs, missing theorems and disallowed axioms. |
| [Foundry comparisons](../../../formal/tools/compare.py) | 8,524 cases and steps matched in 20 tests. This includes refused fills and operations at and after escrow expiry. Tests used local fixtures and no network. |
| Existing unit selection | 1,867 passed in 106 suites on the unchanged base implementation. Forge 1.8.5, solc 0.8.28, CI profile, optimizer 15, via IR, seed `0x20270101`. Fork and ad hoc suites were excluded. |

## Review and next action

Start with [OFFER-12–15 and OFFER-30](../../../formal/catalog/deals.md), [ROUND-22 and ROUND-36](../../../formal/catalog/rounds.md) and [PAY-13–26](../../../formal/catalog/agreements.md). Check the observation points, assumptions and source correspondence before relying on a proof. The price equality holds immediately after acceptance and can change after a void. The round minimum concerns commitments. A registry void and a refund can occur in separate transactions.

The next formal step is to connect more of the handwritten lifecycle transitions to source-derived code, including batch commitment updates. No review acceptance, merge, release or company activation is implied.
