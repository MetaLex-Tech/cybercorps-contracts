# Task: Signatures from Safes and other contract wallets (ERC-1271)

- **Status:** Ready for review
- **Updated:** 2026-12-24
- **Owner:** Claude Code session "Contract wallet signatures"
- **Collaborators / boundaries:** Detoo wrote PR #230 and owns its branch. This task adds a review PR on top of it.
- **Objective:** a Safe can sign agreements, tickets and rounds, with tests on real Safe code, and an upgrade plan.
- **Out of scope:** merge, deployment, live signing, and contract changes beyond PR #230.
- **Canonical plan / sources:** [upgrade plan](../../plans/contract-wallet-signatures-upgrade-plan.md);
  [protection layers](../../plans/eip8151-erc1271/eip8151-protection-layers.html);
  [signer scenarios](../../plans/eip8151-erc1271/registry-signer-scenarios.html);
  [attestation binding rule](../../../specs/analysis/attestation%20binding%20rule.md) (draft)
- **Repository / branch:** base `feat/eip8151-erc1271`, working branch `feat/erc1271-contract-wallet-review`
- **Verified base / code head:** `b87074d` / `8d91432`; also merged with `develop` `9ca721f` in a test checkout

## Acceptance and current state

| Flow, signed by a 2-of-3 Safe | State |
| --- | --- |
| Agreement in the registry, void request | Works. Refusals tested |
| Round creation, first-come and founder-approved rounds, signature renewal | Works from RoundManager 5.3 with the new registry |
| Investor in a round | Works with the new registry |
| Ticket: propose, accept and pay | Works with the new registry. When the ticket also creates its LET contracts, the Safe must send the call, because the contract records the sender as the signer |
| Secondary offer | Works from DealManager 5.2 |
| Company creation with a round or a ticket | Works with the new factories |
| LeXcheX mint and renewal authority | Works with the new minter |

Still not possible:

- An escrowed officer signature in CyberCorp needs role 200. The contract stores the bytes and does not check them.
- A round needs signature bytes. A Safe that approved the message onchain has none, so it cannot sign a round that way.
- A Safe that is not deployed yet (ERC-6492), a Safe with no fallback handler, and a Safe older than 1.3.0 are refused.

## Decisions and evidence

Fixed on top of PR #230, each with a test that failed first:

1. `renewEscrowedSignature` did not check that the round's officer is still an officer. Round creation does.
2. PR #230 kept RoundManager 5.2 and DealManager 5.1. Both numbers are live without this feature, so an app could not
   tell the builds apart. They are now 5.3 and 5.2.

Review results:

- An ordinary wallet still signs by ECDSA only. A malformed signature now gives `SignatureVerificationFailed`, not an
  OpenZeppelin ECDSA error. An app can use this difference to find the registry build with a read-only call.
- An EIP-7702 account can use its own key or its delegate's ERC-1271 check.
- Each check is a static call. A signer contract that reverts, returns wrong or short data, uses all its gas or tries
  to write gets a refusal, and only its own signature fails.
- The Safe's message names the chain and the Safe. The digest names the contract and the agreement or round. Tests
  refuse a signature from another chain, registry, agreement, round or twin Safe.
- The registry stores that a party signed. A later change of the Safe's owners does not undo it. The officer's round
  signature is different: it is checked at each investor agreement, so it can stop working. The round then waits,
  and a company owner stores a new signature over the same terms.
- The officer role is not checked again when a round allocates. This was so before PR #230.
- Storage: no field moves. LeXcheXMinter uses one slot of its gap. A Base fork test upgrades the live minter.
- Size: RoundManager has 114 bytes left, RoundManagerStorage 45 bytes, CyberAgreementRegistry 2,280 bytes.

Related past findings (Hexens, `audits/hexens-metalex-jul-aug26(Final).pdf`):

| Finding | Recorded response | At this revision |
| --- | --- | --- |
| MTLX1-17 (Medium), renewal authorization can be used again | Acknowledged | The owner confirmed the fix in PR #230. A renewal authorization names the token and deadline and works once. |
| MTLX1-24 (Low), escrow signature not checked for partner factories | Acknowledged; owner decision 2026-11-30 | Unchanged |
| MTLX1-26 (Low), MTLX1-41 (High), deployment authorization | Fixed | Holds. Regression tests pass |
| MTLX1-30 (Low), MTLX1-39 (Medium) | Acknowledged; closed in code later | Holds |
| MTLX1-37 (Low), signature does not name the signer | Fixed | Holds. It also stops use of one Safe's signature for another party |
| MTLX1-3 | Fixed | Holds |
| MTLX1-4 (Low) | Acknowledged | Unchanged |

The Zellic MetaVesT report has no finding on signature checks (text search). No `test/Audit*.t.sol` file covers them.

## Validation

| Check | Evidence and exact revision | Result / remaining limitation |
| --- | --- | --- |
| Real Safe 1.3.0 and 1.4.1 code, 2 of 3 | `test/SafeSignature*.t.sol`, `8d91432` | Pass |
| Upgrade order on a Base fork, block 74,650,000 | `SafeSignatureUpgradeForkTest`, `8d91432` | 8 pass |
| Unit suite, merged with `develop` `9ca721f` | `8d91432` | 1,782 pass, 0 fail. The two newest Safe tests are not in this run; they pass on the branch |
| Fork suite, merged with `develop` `9ca721f` | `8d91432`, public RPC | 195 pass, 17 fail, 1 skipped. Each failure is a public RPC that has no state for the old block of the test (`pruned history unavailable`, `Archive requests require a personal token`, `state not available`). These 14 suites need an archive RPC and are **not verified here** |
| Contract sizes, same checkout | `forge build --sizes` | All below the limit |
| Live versions | Public RPC, 2026-12-24 | See the plan |

The December 24 validation record did not include independent external review.

## Review and blockers

The owner confirmed the MTLX1-17 fix and reported reviewer approval of PR #230. The
upgrade decision remains separate.

### Existing-company upgrade checks

- Validated on 2026-12-29 at `4513ef14` with local changes to
  `test/SafeSignatureUpgradeForkTest.t.sol` and `test/createx/UpgradeCoreScriptForkTest.t.sol`.
  All 34 fork tests and 100 unit tests in the selected suites passed. Nothing was skipped.
- Test against the deployed December implementations on Base. Create and sign transactions
  before changing the registry, then reuse those signatures and escrow records after the
  change. Cover paid and partially filled rounds, minimum-raise settlement and refunds,
  tickets, secondary offers, agreement delegation and void requests, and LeXcheX renewal.
- Rehearse the generated core upgrade calls on pinned Ethereum, Base, Arbitrum and Robinhood
  forks. Check the implementations, manager references, and ZKPassport settings after the calls.
  The rollout preserves Arbitrum's empty ZKPassport configuration.
- The fork checks use test keys and execute locally. The testnet sign, simulate and submit
  checks with an ordinary wallet and a Safe remain a separate release gate.
- PR #230 CI run `52534490067` failed both attempts at fork setup for Arbitrum and
  Robinhood. The workflow references `RPC_URL_ARBITRUM` and `RPC_URL_ROBINHOOD`, but
  neither secret was available to CI. After the owner added both secrets, attempt 3
  passed at `909c8610`: 299 fork tests passed, 0 failed, and the existing SAFO
  rollout setup was skipped. Build sizes and unit tests passed.

### Production deployment simulation

On 2026-12-29, `forge script script/upgrade-v5.s.sol:UpgradeV5Script` completed without
broadcast on four local forks at PR #230 head `909c8610`. The script applied the queued
calls as the Safe in simulation and checked each proxy implementation. A control run
at `develop` `476a3cb2` used the same fork blocks and deployer fixture.

Four full-script fork tests also passed at those blocks. They read back RoundManager 5.3
and DealManager 5.2 after applying the batch. The Base test read the same implementation
addresses for the existing v4 company and its RoundManager before and after the run.

| Chain | Fork block | Deployer transactions | Safe calls |
| --- | ---: | ---: | ---: |
| Ethereum | 26,736,388 | 25 | 14 |
| Base | 76,809,616 | 26 | 15 |
| Arbitrum | 537,761,821 | 25 | 14 |
| Robinhood | 149,102,641 | 25 | 14 |

All 99 recorded CREATE2 contracts were already present. Every run deploys 11 linked
libraries with CREATE2 at the same addresses across the four forks. The batch upgrades
CyberAgreementRegistry, LeXcheXMinter, CyberCorpFactory,
RoundManagerFactory, DealManagerFactory, CyberCorpSingleFactory, IssuanceManagerFactory,
ShareExtensionV3, and LeXcheXBadge on all four chains. Base also upgrades PumpCorpFactory.
Every batch sets the RoundManager 5.3, DealManager 5.2, IssuanceManager and LedgerEntryToken
references, and sets the certificate image builder. The control run already queues all
of those targets except LeXcheXMinter. It uses the previous manager versions.

The existing production deployer requires no script change. Its CREATE3 lookup on Robinhood
resolves the existing KillSwitchCondition at `0x456EDAfB7283dB8FDa2A5b3ecE576d9292512435`.
The throwaway deployer resolves a different address, so the Robinhood fork mirrors the
existing runtime at that address. The script then skips the kill switch deployment as it
does with the existing production deployer. No live state changed. The rollout leaves
ParentCoFactory and existing company proxies outside the Safe batch.

## Next action and handoff

PR #242 is already part of PR #230. The app part is in `MetaLex-Tech/metalex-webapp`, task record
`notes/ai/tasks/contract-wallet-signatures.md`.

Webapp PRs #5494 and #8439 are merged. Before production, register the deployed registry
build and update the manager checks for sponsored formation, MetaDAO, and separate LET setup.
The current webapp `develop` still uses the previous manager versions in those checks.
