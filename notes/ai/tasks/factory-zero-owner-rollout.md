# Factory `zeroOwner` Deployment & Legacy Auth Renunciation Runbook

- **Status:** Pre-deployment runbook; PR #215 (`fix/factory-zero-owner`, head `3dbf45efad2505ff448cf0d394e8731c7d7ab7cb`) CI green; independent external review, merge, live factory upgrades, and legacy renunciation pending.
- **Updated:** 2026-12-29
- **PR / branch:** [#215](https://github.com/MetaLex-Tech/cybercorps-contracts/pull/215) (`fix/factory-zero-owner`, merged with `origin/develop` at `476a3cb2`).
- **Scope:** Post-merge deployment checklist for upgrading the four company-deploying factories (`CyberCorpFactory`, `PumpCorpFactory`, `ParentCoFactory`, `MetaDAOFactory`) and revoking their standing `OWNER_ROLE` (`99`) on all previously deployed company `BorgAuth` contracts via `renounceAuthOwnership(address[] calldata auths)`.

> [!IMPORTANT]
> **Order of operations matters.** Upgrade each factory proxy **before** running `renounceAuthOwnership` for that factory. Once the proxy is upgraded, every newly deployed company atomically drops the factory's `OWNER_ROLE` at deployment (`BorgAuth(authAddress).zeroOwner()`), permanently capping the set of legacy `BorgAuth` contracts at the upgrade block.

---

## 1. Pre-deployment gates

Before deploying implementations or queuing Safe batches on any production chain:

1. **Independent external review** of PR #215 (`CyberCorpFactory`, `PumpCorpFactory`, `ParentCoFactory`, `MetaDAOFactory`) is completed and any findings are resolved.
2. **PR #215 is merged** into `develop` with passing CI (`Build sizes`, `Unit tests`, `Fork tests`).
3. **Storage & ABI check:** Confirm no storage layout change on any of the four UUPS factories (PR #215 adds zero state variables and preserves all CREATE2 salts).
4. **Partner coordination:** `ParentCoFactory` (Umia) and `MetaDAOFactory` (MetaDAO) proxies may use partner-controlled `BorgAuth` contracts rather than the MetaLeX Safe (`0x68Ab3F79622cBe74C9683aA54D7E1BBdCAE8003C`). Verify `factory.AUTH()` and its `OWNER_ROLE` holders onchain for every target proxy before preparing upgrade or renunciation batches.

---

## 2. Target factory inventory

Verify each proxy's current ERC-1967 implementation slot and `AUTH()` onchain before broadcasting. Source: [DeploymentConstants.sol](../../../script/libs/DeploymentConstants.sol) and [deployment-addresses.md](../../../script/res/deployment-addresses.md).

| Factory contract | Chains | Recorded proxy address(es) | Expected owner / `AUTH` to verify |
| --- | --- | --- | --- |
| `CyberCorpFactory` | Ethereum (1), Base (8453), Arbitrum (42161), Robinhood (4663), Eth Sepolia (11155111), Base Sepolia (84532) | `0x51413048f3Dfc4516e95BC8e249341B1D53B6cB2` | Core `AUTH` (`0x033012a1eDA6e2E00D12CD37c5b63B9440ef5E01`); MetaLeX Safe (`0x68Ab3F79622cBe74C9683aA54D7E1BBdCAE8003C`) on prod |
| `PumpCorpFactory` | Base (8453) | `0xe73Ea052c2891cE1668742142a6634Df09c88512` *(also check whether historical Base proxy `0xd426…487f` from [v5-upgrade-plan.md](../../../specs/analysis/v5-upgrade-plan.md) still has active/legacy companies)* | Verify `factory.AUTH()` onchain |
| `ParentCoFactory` | Ethereum (1) | `0x5c6D411600774c8fE1Aa805d78F03202d7FCD47F` | Partner `AUTH` (verify onchain; coordinate with Umia) |
| `ParentCoFactory` | Eth Sepolia (11155111) / Base Sepolia (84532) | `0x0c6Fc81BEd7f91f7a3b3594CCc66484893634Bf9` / `0xC1304898FAfF45cA2B07C0f4E10B77843eD5a47B` *(also check if any Base mainnet proxy `0x5051…1df1` has legacy corps)* | Verify `factory.AUTH()` onchain |
| `MetaDAOFactory` | Base (8453) | `0x734aE2b36f663D0F4233Ce4a02c13b5EB8ec959D` (standard), `0x3e512edEe95594CBdFA5D49B589668c854e0c623` (credit facility), plus any additional proxy deployed via `MetaDAOPackFactoryDeployer` | Partner `AUTH` per proxy (verify onchain; coordinate with MetaDAO) |
| `MetaDAOFactory` | Base Sepolia (84532) | `0x734aE2b36f663D0F4233Ce4a02c13b5EB8ec959D`, `0x8113DdAD07d278A671B0C114df4c84597bF3141e` | Verify `factory.AUTH()` onchain |

> [!NOTE]
> If any legacy factory proxy is retired and will not be upgraded, companies deployed by it still hold `factory` at `OWNER_ROLE` unless either (a) that retired proxy is upgraded to expose `renounceAuthOwnership` and cleared, or (b) each company owner revokes it directly via `BorgAuth(companyAuth).updateRole(factory, 0)`.

---

## 3. Step-by-step deployment & upgrade procedure

Run on testnets (**Base Sepolia**, **Eth Sepolia**) first, verify end-to-end, then repeat per production chain (**Ethereum**, **Base**, **Arbitrum**, **Robinhood**).

### 3.1 Deploy and verify new factory implementations

1. Build with the exact pinned compiler settings from `foundry.toml` / CI (`solc 0.8.28`, `--via-ir --optimize --optimizer-runs 15`).
2. Deploy only the implementation contracts needed for that chain (`CyberCorpFactory`, and where applicable `PumpCorpFactory`, `ParentCoFactory`, `MetaDAOFactory`).
   - Note: `MetaDAOFactory` proxies on the same chain (standard, credit facility, pack) can all point to the same newly deployed `MetaDAOFactory` implementation contract.
   - Note: on Ethereum Sepolia (Glamsterdam), pass `--gas-estimate-multiplier 900` if Forge underestimates creation gas (see [deployment-addresses.md](../../../script/res/deployment-addresses.md#L180-L185)).
3. Verify every deployed implementation contract on the chain's block explorer before queuing Safe upgrade calls.

### 3.2 Upgrade each factory proxy (`sign -> simulate -> submit`)

1. For each target factory proxy on the chain, build a Safe Transaction Builder call:
   - **To:** `<factoryProxy>`
   - **Value:** `0`
   - **Calldata:** `upgradeToAndCall(address newImplementation, bytes "")`
2. **Simulate** the Safe batch on a chain fork before signing:
   - Confirm `upgradeToAndCall` succeeds for the Safe owner and reverts `BorgAuth_NotAuthorized` for a non-owner.
   - Confirm existing storage pointers are unchanged after upgrade (`AUTH()`, `registryAddress()`, `issuanceManagerFactory()`, `cyberCorpSingleFactory()`, `dealManagerFactory()`, `roundManagerFactory()`, `uriBuilder()`, and `lexchexAuth()` / `parentCorp()` / `parentAuth()` where applicable).
   - Smoke-test a fresh deployment on the fork and confirm:
     - `BorgAuth(newAuth).userRoles(factoryProxy) == 0`
     - Officer holds `200`, `CyberCorp` holds `200`, managers hold `99`
     - `lexchexAuth.userRoles(newRoundManager) == 99` (where configured)
     - A follow-up `BorgAuth(newAuth).updateRole(...)` from `factoryProxy` reverts with `BorgAuth_NotAuthorized(99, factoryProxy)`.
3. **Sign and execute** the Safe batch. Record the upgrade transaction hash and **upgrade block number `B_upgrade`** for each factory proxy.

---

## 4. Revoking ownership on previously deployed `BorgAuth` contracts

After a factory proxy is upgraded at block `B_upgrade`, no *new* company deployed after `B_upgrade` grants the factory standing `OWNER_ROLE`. All remaining legacy exposure is bounded to companies deployed at or before `B_upgrade`.

### 4.1 Discover every historical company `BorgAuth` per factory

Query event logs emitted by each `<factoryProxy>` from its deployment block through `B_upgrade` (inclusive). In every factory, the deployed company's `auth` address is **indexed topic 2** (`topics[2]`):

| Factory | Event(s) to query | Where `auth` lives |
| --- | --- | --- |
| `CyberCorpFactory` | `CyberCorpDeployed(address indexed cyberCorp, address indexed auth, address indexed issuanceManager, address dealManager, string cyberCORPName, string cyberCORPType, string cyberCORPContactDetails, string cyberCORPJurisdiction, string defaultDisputeResolution, address _companyPayable)` | `topics[2]` (`auth`) |
| `PumpCorpFactory` | `CyberCorpDeployed(address indexed cyberCorp, address indexed auth, address indexed issuanceManager, address dealManager, string cyberCORPName, string cyberCORPType, string cyberCORPContactDetails, string cyberCORPJurisdiction, string defaultDisputeResolution, address _companyPayable)` | `topics[2]` (`auth`) |
| `ParentCoFactory` | `CorpDeployed(address indexed cyberCorp, address indexed auth, address indexed issuanceManager, address dealManager, address roundManager, address certPrinter, uint256 certTokenId, address ownerEOA)` **and** `ParentCorpCreated(address indexed corp, address indexed auth, address indexed issuanceManager, address dealManager, address roundManager)` | `topics[2]` (`auth`); also verify `factory.parentAuth()` |
| `MetaDAOFactory` | `MetaCorpDeployed(address indexed cyberCorp, address indexed auth, address indexed issuanceManager, address dealManager, address roundManager, address certPrinter, uint256 certTokenId, address ownerEOA)` **and** `ParentCorpCreated(address indexed corp, address indexed auth, address indexed issuanceManager, address dealManager, address roundManager)` | `topics[2]` (`auth`); also verify `factory.parentAuth()` |

Cross-check the raw RPC log scan against the `cybercorps-indexer` database (where indexed) to verify no block-range gaps or missed deployments.

### 4.2 Filter, validate, and build the candidate list

For each `<factoryProxy>`'s collected `auth` addresses:

1. **Deduplicate** addresses (e.g., `ParentCorpCreated` emits the same `parentAuth` that `CorpDeployed` / `MetaCorpDeployed` emitted inside `createParentCorp`).
2. **Exclude protected addresses explicitly** (passing any of these reverts the entire `renounceAuthOwnership` call with `CannotRenounceProtectedAuth(auth)`):
   - `address(0)`
   - `factoryProxy.AUTH()` (the factory's own admin `BorgAuth`)
   - `factoryProxy.lexchexAuth()` (on `CyberCorpFactory` and `PumpCorpFactory`, when nonzero)
3. **Check `parentAuth` explicitly** on `ParentCoFactory` and `MetaDAOFactory`: if `parentCorpCreated() == true` and `parentAuth() != address(0)`, make sure `parentAuth()` **is included** in the candidate list (the factory intentionally allows renouncing `parentAuth`).
4. **Preflight every candidate via `eth_call`:**
   - Verify `eth_getCode(auth)` is non-empty.
   - Read `ownerRole = BorgAuth(auth).OWNER_ROLE()` (expected `99`) and `role = BorgAuth(auth).userRoles(factoryProxy)`.
   - **Keep** only candidates where `role >= ownerRole`.
   - **Log separately** any candidate where `0 < role < ownerRole` (unexpected for factory-deployed auths; `zeroOwner()` requires `>= OWNER_ROLE`, so `renounceAuthOwnership` skips these and they would need the company's own owner to clear).
   - **Skip** candidates where `role == 0` (already renounced or revoked by the company owner).
   - **Never include** any address whose `userRoles(address)` or `OWNER_ROLE()` call reverts — a single bad/non-`BorgAuth` address reverts the entire batch.

### 4.3 Chunk, simulate, and execute `renounceAuthOwnership`

1. **Chunk into gas-safe batches:** Split each factory's filtered `auths[]` list into chunks of **50–100 addresses per transaction**.
   - Rough gas cost: ~20k–30k gas per `auth` (cold account access + `userRoles` / `OWNER_ROLE` reads + `zeroOwner()` SSTORE clearing non-zero to zero + `RoleUpdated` log), so 100 addresses is ~2.5M–3.5M gas — comfortably below block gas limits on all target chains.
2. **Encode Safe batch calls:**
   - **To:** `<factoryProxy>`
   - **Value:** `0`
   - **Calldata:** `renounceAuthOwnership(address[] calldata auths)`
3. **Simulate every batch on a fork** (from the factory's owning Safe):
   - Confirm each call succeeds with zero reverts.
   - Confirm `factoryProxy.AUTH()` and `factoryProxy.lexchexAuth()` roles are untouched (`lexchexAuth.userRoles(factoryProxy)` unchanged).
   - Confirm every `auth` in the batch ends with `BorgAuth(auth).userRoles(factoryProxy) == 0` and emits `RoleUpdated(factoryProxy, 0)` while company officers (`200`), `CyberCorp` (`200`), and managers (`99`) retain their roles.
   - Confirm non-owner submission reverts with `BorgAuth_NotAuthorized`.
4. **Sign and execute** the Safe batch(es).
   - Note: `renounceAuthOwnership` is idempotent. If a company owner self-revokes between snapshot and execution (`BorgAuth(auth).updateRole(factoryProxy, 0)`), `renounceAuthOwnership` sees `userRoles < OWNER_ROLE` and skips that entry without reverting the batch.

### 4.4 Independent self-service option for existing companies

Any existing company does **not** have to wait for the factory upgrade or MetaLeX's batch cleanup. Any current company owner (`role >= 99`, e.g., officer wallet at `200`) can immediately revoke the factory on their own `BorgAuth`:

```solidity
BorgAuth(companyAuth).updateRole(factoryProxy, 0);
```

---

## 5. Post-deployment verification & follow-ups

1. **Zero-residual audit query:** Re-run the read-only sweep over **100%** of discovered historical `auth` addresses (including `parentAuth`) for every upgraded factory on every chain, plus a spot-check of any new company deployed after `B_upgrade`. Verify `BorgAuth(auth).userRoles(factoryProxy) == 0` for all of them.
2. **Verify protected roles survived:** Confirm `factoryProxy.AUTH()` owners and `lexchexAuth.userRoles(factoryProxy)` (on `CyberCorpFactory` / `PumpCorpFactory`) are intact.
3. **Record deployment evidence:** Update [script/res/deployment-addresses.md](../../../script/res/deployment-addresses.md) (and `notes/ai/CURRENT-STATE.md` if applicable) with:
   - Exact deployed implementation addresses and verification links per chain
   - Upgrade tx hashes and `B_upgrade` block numbers
   - `renounceAuthOwnership` tx hashes, total legacy `auth` count cleared per factory/chain, and any skipped/un-upgraded partner factories.
4. **Update protocol documentation** (only after production proxies are upgraded and legacy renunciation status is known; keep any un-upgraded partner proxies or un-renounced legacy companies accurately described):
   - [docs/explanation/upgrades-and-control.md](../../../docs/explanation/upgrades-and-control.md)
   - [docs/how-to/configure-roles.md](../../../docs/how-to/configure-roles.md)
   - [docs/how-to/incorporate-a-cybercorp.md](../../../docs/how-to/incorporate-a-cybercorp.md)
   - [docs/reference/access-control.md](../../../docs/reference/access-control.md)
   - [docs/reference/factories.md](../../../docs/reference/factories.md)
   - [docs/reference/upgrade-model.md](../../../docs/reference/upgrade-model.md)
5. **Update partner factory deployer scripts before deploying any *new* `MetaDAOFactory` proxies:**
   - [script/CreditFacilityFactoryDeployer.sol](../../../script/CreditFacilityFactoryDeployer.sol) and [script/MetaDAOPackFactoryDeployer.sol](../../../script/MetaDAOPackFactoryDeployer.sol) pin `IMPLEMENTATION` and `IMPLEMENTATION_CODE_HASH` to an earlier `MetaDAOFactory` implementation. Update those constants (or upgrade newly deployed proxies immediately) so new partner proxies inherit `zeroOwner()`.
6. **Reconcile PR #234 (`corp-gov-constraints`):**
   - When PR #234 rebases onto `develop` after PR #215 merges, resolve the `_deployCyberCorp` signature conflict in `CyberCorpFactory` and `PumpCorpFactory`, and ensure `deployGovernedCyberCorp` also drops factory `OWNER_ROLE` without breaking `completeGovernedRound` (which currently calls `RoundManager.createRoundWithPrinters*` as `onlyOwner` from the factory address).
