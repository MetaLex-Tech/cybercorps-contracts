# v5 Registry Release Report

- **Updated:** 2026-12-02 (mainnet code deployed; the Safe batches wait for signatures)
- **Branch:** `chore/upgrade-registry-misc` (base develop `0765ae71`). The legacy escrow commits (`f6461e54`, `7e3f08cd`, `fce32c2a`) are also on PR #223 (`feat/registry-backward-compatibility`); the HolderLimitTracker step, `metadao()` and the credit-facility tests are only on this branch.
- **Scope:** what changed for the CyberAgreementRegistry release, and what `script/upgrade-v5.s.sol` deploys, upgrades and sets when it runs.

## Deployment status

| Chain | State | Registry implementation | HolderLimitTracker |
| --- | --- | --- | --- |
| Eth Sepolia | deployed 2026-12-01 (30/30 txs) | `0x8aC11518a163858f10D7BA0288e6a743AbE1763C` | `0xA490bf27C41dFBCCfB391f29AcC9F0e4880ddD68` |
| Base Sepolia | deployed 2026-12-01 (32/32 txs) | `0x1C3330141CbbAec5e7801F84E88423476d3cDdD6` | `0xA490bf27C41dFBCCfB391f29AcC9F0e4880ddD68` |
| Ethereum | code deployed 2026-12-02 (20/20 txs); Safe batch (10 calls) not signed | `0xAC56D0BC3E1bE97d41a643809DB0f8664A422dEa` (after the Safe batch) | `0xA490bf27C41dFBCCfB391f29AcC9F0e4880ddD68` (set after the Safe batch) |
| Base | code deployed 2026-12-02 (20/20 txs); Safe batch (11 calls) not signed | `0xc831e929F72192959113Fb33EB49e9C6C212bE41` (after the Safe batch) | `0xA490bf27C41dFBCCfB391f29AcC9F0e4880ddD68` (set after the Safe batch) |
| Arbitrum | code deployed 2026-12-02 (20/20 txs); Safe batch (9 calls) not signed | `0x62aC314Be94B68F1D47c4b8e947c9D3E226a74A4` (after the Safe batch) | `0xA490bf27C41dFBCCfB391f29AcC9F0e4880ddD68` (set after the Safe batch) |
| Robinhood | code deployed 2026-12-02 (26/26 txs); Safe batch (15 calls) not signed | `0x3EEEDcCdDdaB393541901E90B1b43a0b511d69Cf` (after the Safe batch) | `0xA490bf27C41dFBCCfB391f29AcC9F0e4880ddD68` (set after the Safe batch) |

Both testnets ran from develop `2241930a` with the testnet deployer `0x5ff4e90Efa2B88cf3cA92D63d244a78a88219Abf`.
The values read back on chain match the plan: the registry implementation, each allowed factory, the tracker on
HolderCapCondition (core AUTH), and RoundManager 5.2 and DealManager 5.1 as the factory references. Full addresses
are in `script/res/deployment-addresses.md`.

The four mainnets ran from develop `d5fc2439` with the same deployer, which holds no role there. The Safe
batches are `script/res/gnosis-batch-upgrade-v5-<chainId>.json`. Each target and each address argument in them has
code on its chain. Each tracker proxy uses the core AUTH. All new contracts are verified on the explorers. The webapp has no review for these registry implementations yet, so
signing on the preview app stops until it does.

## Summary

- The registry upgrade makes `createContract` finalizer-only and makes `signContractWithEscrow` check the party's signature (both on develop).
- MetaDAO's and Umia's deployed factories call the old escrow function, and their stored officer signatures cannot pass the new check. The registry keeps the old function for an allowlist of these factories. The release sets the allowlist in the same batch as the upgrade.
- The release deploys the new `HolderLimitTracker` and names it on `HolderCapCondition`.
- Partners sign and send nothing. The MetaLeX Safe signs one batch on each mainnet. Each company signs its own 6-call upgrade batch, as before.

## What changed in the code

| Change | Where | State |
| --- | --- | --- |
| Registry keeps the old `signContractWithEscrow(…, bytes, …)` (old selector). It checks no signature and works only for a finalizer that the owner allows with `setLegacyEscrowFinalizer`. The allowlist names factories only, so a partner can change officers. | `src/CyberAgreementRegistry.sol`, interface | `f6461e54` |
| `MetaDAOFactory` and `ParentCoFactory` source returns to the deployed code (before `1f4fff96`). It compiles to the live implementations except their own address and the metadata hash of the embedded BorgAuth code. | `src/MetaDAOFactory.sol`, `src/ParentCoFactory.sol` | `f6461e54` |
| The core upgrade allows the factories in `DeploymentConstants.legacyEscrowFinalizers` right after the registry upgrade. | `script/upgrade-core.s.sol`, `DeploymentConstants` | `f6461e54` |
| MetaDAO's credit-facility factories added to the allowlist (review finding). | `DeploymentConstants` | `7e3f08cd` |
| Core upgrade fork test expects the allowlist call. | `test/createx/UpgradeCoreScriptForkTest.t.sol` | `fce32c2a` |
| `HolderLimitTracker` proxy deployed with CREATE3 under the core AUTH; `setHolderTracker` queued on `HolderCapCondition` after its upgrade. | `script/deploy-secondary-conditions.s.sol`, `DeploymentConstants.holderLimitTracker` | committed on `chore/upgrade-registry-misc` |
| `DeploymentConstants.metadao(chainId)` holds MetaDAO's standard and credit-facility factories, like `umia(chainId)`. `legacyEscrowFinalizers` reads both functions. | `DeploymentConstants` | committed on `chore/upgrade-registry-misc` |
| Fork tests for the credit-facility factory on Base. | `test/createx/LegacyEscrowPartnerFactoriesForkTest.t.sol` | committed on `chore/upgrade-registry-misc` |

## What upgrade-v5 does when it runs

On a testnet the deployer holds the roles and sends every call. On a mainnet the deployer deploys the new code, and the owner calls go to one MetaLeX Safe batch, in the same order.

| Part | Contract | Action | Effect |
| --- | --- | --- | --- |
| UpgradeCoreScript | RoundManager | new implementation | default for new companies |
| | DealManager | new implementation | default for new companies |
| | IssuanceManager | new implementation | default for new companies |
| | LedgerEntryToken | new implementation | default for new LET contracts |
| | CyberAgreementRegistry | upgrade | proxy `0xa9E808B8eCBB60Bb19abF026B5b863215BC4c134`, then the ZKPassport config where it differs |
| | legacy escrow allowlist | set | one `setLegacyEscrowFinalizer` call per partner factory |
| DeployBuildersScript | CertificateImageBuilder | new + switch | new image builder set on the URI builder |
| DeployExtensionsV3Script | ShareExtensionV3 | upgrade | proxy `0xa21C434379CC44bfeD6e3c1342e49951804ec30f` |
| DeploySecondaryConditionsScript | HolderCapCondition | upgrade | proxy `0xA8422D5fFE6b697152aEE19d13910302dE1E0576`; adds `setHolderTracker` |
| | HolderLimitTracker | new proxy | CREATE3, owned by the core AUTH; the address depends on the deployer key; the release used `0x5ff4…9Abf` on all six chains, so it is `0xA490…dD68` on each |
| | HolderCapCondition tracker | set | `setHolderTracker(tracker)` after the condition upgrade |

### Dry-runs (no broadcast, dev deployer key)

| Item | Ethereum | Base | Arbitrum | Robinhood | Base Sepolia |
| --- | --- | --- | --- | --- | --- |
| Result | pass | pass | pass | pass | pass |
| New implementations | all of the table above | all of the table above | all of the table above | all of the table above, and see the note below | all of the table above |
| Legacy escrow allowlist | Umia `0x5c6D…D47F` | MetaDAO `0x734a…959D`, credit facility `0x3e51…c623` | none | none | MetaDAO `0x734a…959D`, credit facility `0x8113…141e`, Umia `0xC130…a47B` |
| ZKPassport config | already current | already current | no verifier | already current | no verifier |
| MetaLeX Safe batch | 10 calls | 11 calls | 9 calls | 15 calls | none (deployer sends) |

All four mainnets ran again on 2026-12-02 at develop `d5fc2439` with Forge 1.8.5. On each chain all 99 recorded
CREATE2 contracts exist, and the run first deploys 10 new linked libraries with CREATE2. On Robinhood the batch also
upgrades the five factory proxies (RoundManager, CyberCorpSingle, IssuanceManager, DealManager, CyberCorp) and
LeXcheXBadge. Their live code on Robinhood is the same as the live code on Ethereum, except the contract's own
address, the metadata hashes (also of embedded code) and, for the badge, the address of a render library that differs
only in its metadata hash. These six upgrades do not change behavior.

The dev key holds no role on mainnet, so the mainnet runs queue every owner call for the Safe, as the production run does. The script then runs the batch as the Safe and checks each upgrade. A mainnet dry-run rewrites the tracked files `script/res/gnosis-batch-upgrade-v5-<chainId>.json`; restore them after a dry-run.

## Legacy escrow allowlist per chain

| Chain | Factory | Partner | Stored officer signature |
| --- | --- | --- | --- |
| Base | `0x734aE2b36f663D0F4233Ce4a02c13b5EB8ec959D` | MetaDAO (standard) | old form, registry domain |
| Base | `0x3e512edEe95594CBdFA5D49B589668c854e0c623` | MetaDAO (credit facility) | old form, registry domain (verified) |
| Ethereum | `0x5c6D411600774c8fE1Aa805d78F03202d7FCD47F` | Umia (ParentCo) | EscrowAuthorization, factory domain |
| Base Sepolia | `0x734aE2b36f663D0F4233Ce4a02c13b5EB8ec959D` | MetaDAO (standard) | — |
| Base Sepolia | `0x8113DdAD07d278A671B0C114df4c84597bF3141e` | MetaDAO (credit facility) | none stored yet |
| Base Sepolia | `0xC1304898FAfF45cA2B07C0f4E10B77843eD5a47B` | Umia (ParentCo) | — |
| Ethereum Sepolia | `0x0c6Fc81BEd7f91f7a3b3594CCc66484893634Bf9` | Umia (ParentCo) | — |
| Arbitrum, Robinhood | none | — | — |

## Who signs what

- **MetaLeX deployer:** deploys every new implementation, the CertificateImageBuilder and the HolderLimitTracker proxy. On a testnet it also sends every owner call.
- **MetaLeX Safe (mainnet):** one batch per chain. The registry upgrade and the partner allowlist go live in the same transaction.
- **MetaDAO, Umia:** nothing. Their factories keep their deployed code and stored signatures.
- **Each company owner:** its own 6-call batch (`corpUpgradeCalls`): CyberCorp, IssuanceManager, DealManager and RoundManager upgrades, then the LET and CyberScrip beacons.

## Order on each mainnet

1. Run `upgrade-v5` with the production deployer. It deploys the new code and the HolderLimitTracker proxy, and writes the Safe batch JSON. On a chain whose blocks show Glamsterdam fields (`blockAccessListHash`), Forge sets contract-creation gas limits 5–7x too low: add `--slow --gas-estimate-multiplier 900`, as on Eth Sepolia.
2. The MetaLeX Safe signs the batch.
3. `DeploymentConstants.holderLimitTracker` holds `0xA490…dD68` for all six chains (done 2026-12-02).
4. Each company runs its own upgrade batch. The webapp's upgrade page holds the manager upgrades until the registry is upgraded.
5. The webapp adds the reviewed-runtime entry for the new registry build.

## Evidence

| Check | Source | Result |
| --- | --- | --- |
| Real MetaDAO formation (Base) and real Umia formation (Ethereum) replayed on the upgraded registry, factories untouched | `LegacyEscrowPartnerFactoriesForkTest`, fixtures in `test/res` | pass; both revert when the factory is not allowed |
| Formation on MetaDAO's credit-facility factory (Base, block 64,790,000) with its real stored officer signature and templates; the founder is a test key, because the factory has no formation on chain | `test_MetaDAOCreditFacility…` | pass; reverts when the factory is not allowed |
| Release batch allows every deployed partner factory (addresses written in the test) | `test_ReleaseAllows…` | pass |
| HolderLimitTracker deployed, owned by the core AUTH, set on HolderCapCondition; a second run sends nothing | `DeployHolderLimitTrackerForkTest` (Base) | pass; test removed 2026-12-02, when the tracker address went into `DeploymentConstants` for all six chains |
| Unit suite | `forge test --nmc '(ForkTest\|AdhocTest)'` | 1,672 pass |
| Full fork suite at PR #223 head `fce32c2a` | `forge test --mc ForkTest --nmc AdhocTest` | 230 pass, 1 skip |
| PR #223 CI | Unit tests, Fork tests, Build sizes | pass |
| Registry size | `forge build --sizes` | 21,831 B (2,745 B margin) |
| Mainnet Safe batches (2026-12-02), each run on an anvil fork through the real Safe: owners approve the hash up to the threshold, then `execTransaction` delegatecalls MultiSendCallOnly 1.3.0, as Transaction Builder does | committed `gnosis-batch-upgrade-v5-<chainId>.json` | pass on all four chains: `ExecutionSuccess`, the Safe nonce moves by one, every call reads back its new value, and the factory references are RoundManager 5.2 and DealManager 5.1 |

## Accepted risk and open items

- **Accepted risk (owner decision 2026-11-30):** the legacy escrow call checks no signature. It trusts each allowed factory, and each owner who can upgrade it (mostly partner EOAs), to record only parties who agreed. This is the missing check of Hexens MTLX1-24 (Low, Acknowledged), kept for these factories only.
- **Existing companies:** their current RoundManager and DealManager call the old escrow function. EOI, allocation and secondary acceptance revert after the registry upgrade until each company upgrades, including the companies that MetaDAO and Umia created.
- **HolderLimitTracker wiring:** the release names the tracker on HolderCapCondition only. Each LET contract points at the tracker on its own; until then the 12(g) limits read no counts for that printer.
- **MetaDAO on Base Sepolia:** its factory uses old RoundManager and IssuanceManager factories that the release does not update (testnet only).
- **Test hygiene:** a test from 2026-11-17 deletes four tracked `script/res/gnosis-batch-safe-let-image-*.unverified.json` files on each unit run.

Sources: dry-runs of `upgrade-v5.s.sol`, fork tests, on-chain reads of the partner factories, and [the escrow task record](../ai/tasks/finalizer-escrow-sig-verification.md).
