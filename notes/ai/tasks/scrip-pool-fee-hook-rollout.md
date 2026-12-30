# Scrip Pool Fee Hook (`MetalexIssuerFeeHook`) — Deployment & Usage Plan

- **Status:** Pre-deployment plan; PR #250 (`claude/pool-page-wallet-names`, head `cd67179c7572201e7d3271d21638321669ba1870`) CI green (`Build sizes`, `Unit tests`, `Fork tests`) and ready to merge. No live deployment executed on any chain.
- **Updated:** 2026-12-30
- **PR / related sources:** [#250](https://github.com/MetaLex-Tech/cybercorps-contracts/pull/250), [MetalexIssuerFeeHook.sol](../../../src/hooks/uniswap/MetalexIssuerFeeHook.sol), [deploy-scrip-pool-fee-hook.html](../../../script/browser/deploy-scrip-pool-fee-hook.html), [deploy-scrip-pool-fee-hook.s.sol](../../../script/deploy-scrip-pool-fee-hook.s.sol), [scrip-pool-fee-hook-deploy-page.md](scrip-pool-fee-hook-deploy-page.md), [hooks.md](../../../docs/reference/hooks.md).
- **Scope:** End-to-end deployment, source verification, testnet rehearsal, webapp integration, and operational usage plan for the LiquiLeX Uniswap v4 scrip pool fee hook (`MetalexIssuerFeeHook`) and its dedicated `BorgAuth`.

> [!IMPORTANT]
> **Upgrades needed: None.** `MetalexIssuerFeeHook` is standalone, non-upgradeable, and works with all existing `CyberScrip` contracts and live Uniswap v4 `PoolManager` deployments.
>
> **Audit status:** No external audit covers `MetalexIssuerFeeHook` (confirmed across `audits/`, `specs/analysis/`, and the root AI review report). Obtain explicit owner risk acceptance or an external security review before broadcasting to mainnets.

---

## 1. Pre-deployment gates

1. **Merge PR #250** into `develop` (isolates the classic `<script>` block of `deploy-scrip-pool-fee-hook.html` inside an IIFE so multi-wallet browsers do not abort script parsing on global `wallet` name collisions).
2. **Confirm frozen inputs match current source (once, before the first deployment):**
   ```bash
   python3 script/browser/generate-scrip-pool-fee-hook-page.py --source
   ```
   > [!CAUTION]
   > **Never run `--write` after the first chain is deployed.** If source or compiler metadata changes, `--write` changes the `CREATE2` addresses and disconnects the page from already-deployed contracts.
3. **Confirm signer & Safe posture:**
   - **No Safe signature is required to deploy.** Use any funded ordinary EOA (not a Safe). The deploying EOA pays gas only and receives **zero** role on `BorgAuth` or the hook.
   - On every mainnet, the MetaLeX Treasury Safe (`0x68Ab3F79622cBe74C9683aA54D7E1BBdCAE8003C`) must already have code onchain; the page checks this before sending anything.
4. **Confirm build consistency if using CLI instead of the browser page:**
   - Use **one method** across all chains. The browser page deploys the frozen Standard JSON build (`solc 0.8.28+commit.7893614a`, `viaIR: true`, `runs: 15`, `prague`, `ipfs`, `FOUNDRY_AUTO_DETECT_REMAPPINGS=false`). Running `forge script` without `FOUNDRY_AUTO_DETECT_REMAPPINGS=false` produces different `CREATE2` addresses.

---

## 2. Target chains & deterministic `CREATE2` addresses

All chains deploy via Foundry's deterministic `CREATE2` factory (`0x4e59b44847b379578588920cA78FbF26c0B4956C`):
- **Step 1 (`BorgAuth`):** salt `0x2abdbda284965613c4727ee030722098d500f774f15f0d662495d63917ed476a` (`keccak256("MetaLexCyberCorp.ScripPoolFeeHook.Auth.V1")`)
- **Step 2 (`MetalexIssuerFeeHook`):** mined salt per chain producing low 14-bit Uniswap v4 hook permission mask `0x2044` (`beforeInitialize | afterSwap | afterSwapReturnDelta`)

### Testnets (recipient & `BorgAuth` owner: `0x3B12Bfc36931155A8Dc26c6636D0C888E9a3F55C`)

| Chain | Chain ID | Uniswap v4 `PoolManager` | `BorgAuth` | `MetalexIssuerFeeHook` |
| --- | --- | --- | --- | --- |
| Base Sepolia | `84532` | `0x05E73354cFDd6745C338b50BcFDfA3Aa6fA03408` | `0xAD05FB5110F53E874467F249A539f19bcEc696E2` | `0x8Fb56611086396A77eC1A8aFfB41a528eAaFE044` |
| Ethereum Sepolia | `11155111` | `0xE03A1074c86CFeDd5C142C4F04F1a1536e203543` | `0xAD05FB5110F53E874467F249A539f19bcEc696E2` | `0x2A4a6D667b33350E45AB24B1Ab5d5b02BD9ae044` |

### Mainnets (recipient & `BorgAuth` owner: MetaLeX Safe `0x68Ab3F79622cBe74C9683aA54D7E1BBdCAE8003C`)

| Chain | Chain ID | Uniswap v4 `PoolManager` | `BorgAuth` | `MetalexIssuerFeeHook` | Notes |
| --- | --- | --- | --- | --- | --- |
| Base | `8453` | `0x498581fF718922c3f8e6A244956aF099B2652b2b` | `0xa2F1AdBc222b2A261D1B8bC18f5Dc972E4e1336C` | `0x2AC4892417A15226289Fc2852DB6CA857326A044` | Primary mainnet |
| Arbitrum | `42161` | `0x360E68faCcca8cA495c1B759Fd9EEe466db9FB32` | `0xa2F1AdBc222b2A261D1B8bC18f5Dc972E4e1336C` | `0x0D02382320bf1D69e16D739eCebf2185115f6044` | Supported |
| Ethereum | `1` | `0x000000000004444c5dc75cB358380D2e3dE08A90` | `0xa2F1AdBc222b2A261D1B8bC18f5Dc972E4e1336C` | `0xF864a6f2ba08aB401c06c89291BeF7624d126044` | Supported |
| Robinhood Chain | `4663` | `0x8366a39CC670B4001A1121B8F6A443A643e40951` | `0xa2F1AdBc222b2A261D1B8bC18f5Dc972E4e1336C` | `0x4A34C8E177B65C222af408949951ac360F44A044` | Verify on both Etherscan & Blockscout |
| Optimism | `10` | `0x9a13F98Cb987694C9F086b1F5eB990EeA8264Ec3` | `0xa2F1AdBc222b2A261D1B8bC18f5Dc972E4e1336C` | `0x9392150603A58228c0dA844cc0A3b2a27862E044` | Optional (webapp does not support yet) |

---

## 3. Phase 1 — Deploy on testnets & rehearse end-to-end

### 3.1 Browser deployment (recommended)

1. Serve `script/browser/` on loopback only:
   ```bash
   python3 -m http.server 8000 -b 127.0.0.1 -d script/browser
   ```
2. Open `http://localhost:8000/deploy-scrip-pool-fee-hook.html` and connect your EOA via EIP-6963.
3. Deploy **Base Sepolia (`84532`)** first, then **Sepolia (`11155111`)**:
   - First click switches chain, verifies prerequisites (`PoolManager`, `CREATE2` factory), simulates, and displays estimated gas cost (note: Sepolia contract-creation gas is significantly higher than Base Sepolia).
   - Second click sends Step 1 (`BorgAuth`) and Step 2 (`MetalexIssuerFeeHook`), waits for receipts, and runs all 7 post-deployment onchain checks automatically (`hasCode`, hook permission bits, `poolManager()`, `AUTH()`, `metalexRecipient()`, `metalexFeeSwitchedOff() == false`, and `BorgAuth.userRoles(recipient) == OWNER_ROLE()`).
4. Copy the JSON block in the **Result** card (contains `hook`, `borgAuth`, `recipient`, `deploymentBlock`, and tx hashes).

### 3.2 End-to-end testnet acceptance (Base Sepolia gate before mainnets)

Do not broadcast to mainnets until every check below succeeds on Base Sepolia:

1. **Unregistered pool refusal:** Call `PoolManager.initialize(poolKey, sqrtPriceX96)` with `hooks = MetalexIssuerFeeHook` before registration → must revert `PoolNotRegistered`.
2. **Unauthorized registration refusal:** Call `hook.registerPool(poolKey, issuerRecipient)` from a non-owner wallet → must revert via the scrip's `BorgAuth.onlyRole(OWNER_ROLE, msg.sender)`.
3. **Transfer-hook compatibility (if scrip uses `WhitelistTransferHook`):** Whitelist Uniswap v4 `PoolManager` (and `PositionManager` / swap router if routed through them) on the scrip's transfer hook before seeding liquidity.
4. **Authorized registration & pool launch:** Company `OWNER_ROLE` calls `hook.registerPool(poolKey, issuerRecipient)`, then initializes the pool and seeds liquidity.
5. **Exact-input & exact-output swaps:** Execute swaps in both directions and verify `hook.accruedFees(poolId, currency)` accrues **1.00% (`100 bps`)** rounded up on the unspecified swap side, split 50/50 with odd wei credited to `issuer`.
6. **Permissionless fee payout:** Call `hook.payIssuer(poolId, currency)` and `hook.payMetalex(poolId, currency)` from an unrelated EOA; confirm tokens arrive at `issuerRecipient` and `metalexRecipient`, and `accruedFees` resets to `0`.
7. **Recipient rotation & shutoff rehearsal (on one testnet only, e.g., Sepolia):**
   - Current `issuerRecipient` calls `hook.setIssuerRecipient(poolId, newRecipient)`; confirm non-recipient reverts `NotIssuerRecipient` and subsequent payouts go to `newRecipient`.
   - *(Sepolia only if testing shutoff)* `ADMIN_ROLE` calls `hook.switchOffMetalexFee()`; confirm new swaps charge only the 0.50% issuer half and `metalexAmount == 0` (remember this is permanent on that deployment).

---

## 4. Phase 2 — Production deployment & explorer verification

1. **Deploy mainnets via the same browser page** in order: **Base → Arbitrum → Ethereum → Robinhood Chain** (skip Optimism unless needed).
2. Confirm every chain card reaches **`Deployed and checked`** with all 7 post-deployment assertions green and copy the **Result** JSON.
3. **Verify source on block explorers** for both `BorgAuth` and `MetalexIssuerFeeHook` on every deployed chain using the frozen inputs in [script/browser/scrip-pool-fee-hook/README.md](../../../script/browser/scrip-pool-fee-hook/README.md):
   - Compiler: `v0.8.28+commit.7893614a`, Standard JSON Input, no license.
   - Contract names: `src/libs/auth.sol:BorgAuth` and `src/hooks/uniswap/MetalexIssuerFeeHook.sol:MetalexIssuerFeeHook`.
   - Constructor args (strip `0x`):
     ```bash
     cast abi-encode "constructor(address)" <RECIPIENT>
     cast abi-encode "constructor(address,address,address)" <POOL_MANAGER> <BORG_AUTH> <RECIPIENT>
     ```
   - On Robinhood Chain (`4663`), verify in-browser on both `robin.etherscan.io` and `robinhoodchain.blockscout.com`.
4. **Record deployment evidence** in [script/res/deployment-addresses.md](../../../script/res/deployment-addresses.md) and [script/libs/DeploymentConstants.sol](../../../script/libs/DeploymentConstants.sol) with exact chain IDs, addresses, deployment blocks, and tx hashes.

---

## 5. Webapp & indexer implementation (`metalex-webapp`)

1. **Per-chain config:** Store `{ hook, borgAuth, poolManager, metalexRecipient, deploymentBlock }` from the deploy page's Result JSON.
2. **Company LiquiLeX pool creation flow:**
   - Inputs: company `CyberScrip` token, quote currency (`USDC` / `WETH` / native `ETH`), Uniswap v4 `lpFee`, `tickSpacing`, initial price (`sqrtPriceX96`), and `issuerRecipient` (default to the company's treasury/Safe).
   - **Pre-flight transfer-hook check:** Inspect `CyberScrip` restriction hooks; if active (e.g., `WhitelistTransferHook`), prompt the company admin to whitelist Uniswap v4 `PoolManager` (and `PositionManager`/router as applicable) so LP minting and swaps do not revert with `RestrictedTransfer`.
   - **UX warning on `issuerRecipient`:** Clarify before signing that **only `issuerRecipient` itself** can later call `setIssuerRecipient(poolId, newRecipient)` (not the `CyberScrip`'s `BorgAuth` owner), and that `issuerRecipient` must satisfy any scrip transfer hook when claiming scrip-denominated fees.
   - **Transaction sequence:**
     1. Company `OWNER_ROLE` calls `hook.registerPool(poolKey, issuerRecipient)`.
     2. Initialize the pool and add initial liquidity via Uniswap v4 `PoolManager` / `PositionManager`.
3. **Swap UI & routing:**
   - Include `hooks: metalexIssuerFeeHook` in `PoolKey` lookups and swap quotes.
   - Disclose the combined fee: **LP fee + 1.00% hook fee** (0.50% company + 0.50% MetaLeX; or **0.50% company only** if `hook.metalexFeeSwitchedOff()` is `true`), taken from the unspecified swap side and rounded up.
4. **Fee indexing & claim dashboard:**
   - Index `PoolRegistered`, `FeesAccrued`, `FeesPaid`, `IssuerRecipientChanged`, and `MetalexFeeSwitchedOff` from `deploymentBlock`.
   - Read live claimable fees via `hook.accruedFees(poolId, currency)` for both currencies in each registered pool.
   - Expose one-click claim buttons calling `hook.payIssuer(poolId, currency)` (company dashboard) and `hook.payMetalex(poolId, currency)` (MetaLeX ops). Both are permissionless and route strictly to the stored recipients.
   - Expose `hook.setIssuerRecipient(poolId, newRecipient)` exclusively when the connected wallet matches `hook.issuerRecipient(poolId)`.

---

## 6. Operational governance & invariants

- **Immutable terms:** `FEE_BPS = 100`, the 50/50 split (odd wei to issuer), `poolManager`, `AUTH`, and `metalexRecipient` are immutable. Nobody can raise fees, change the split, or disable the company's 0.50% half.
- **No swap DoS from recipient restrictions:** Swaps only mint ERC-6909 claims to the hook inside `PoolManager` and never transfer tokens to recipients; a blocked or non-whitelisted recipient cannot halt trading.
- **One-way MetaLeX fee shutoff (MetaLeX Treasury Safe):** Calling `hook.switchOffMetalexFee()` via an `ADMIN_ROLE` / `OWNER_ROLE` on the hook's dedicated `BorgAuth` permanently waives MetaLeX's 0.50% share across all pools on that chain's hook. Traders save 0.50%, companies keep their 0.50%, and previously accrued MetaLeX fees remain claimable via `payMetalex`.
- **Two-scrip pools:** If both `currency0` and `currency1` expose `AUTH()`, `registerPool` requires `msg.sender` to hold `OWNER_ROLE` on **both** scrips' `BorgAuth` contracts.
