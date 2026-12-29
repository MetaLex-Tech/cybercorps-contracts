# Frozen compiler inputs of the scrip pool fee hook

`BorgAuth.input.json` and `MetalexIssuerFeeHook.input.json` are the exact inputs (standard JSON) that solc
0.8.28+commit.7893614a compiles to the creation code in
[`deploy-scrip-pool-fee-hook.html`](../deploy-scrip-pool-fee-hook.html). They contain the source at that version, so
they do not change when a contract, a dependency or forge changes later. Do not edit them, and keep them after the
deployment: the source verification needs them.

- `python3 script/browser/generate-scrip-pool-fee-hook-page.py` compiles them and compares the result with the page.
- The same command with `--source` also compares the page with the current source and with
  `script/deploy-scrip-pool-fee-hook.s.sol`. Run it by hand before the first deployment. Later it can fail, because the
  source can change.

## Verify the source on an explorer

Do these steps for each chain, once for the BorgAuth and once for the hook. The addresses are in the page.

1. Open the contract address in the explorer and select "Verify and Publish".
2. Select "Solidity (Standard-Json-Input)", compiler `v0.8.28+commit.7893614a`, and no license.
3. Upload `BorgAuth.input.json` or `MetalexIssuerFeeHook.input.json`. The contract names are
   `src/libs/auth.sol:BorgAuth` and `src/hooks/uniswap/MetalexIssuerFeeHook.sol:MetalexIssuerFeeHook`.
4. Give the constructor arguments without `0x`. These commands print them, with the values that the page shows:

   ```bash
   cast abi-encode "constructor(address)" RECIPIENT
   cast abi-encode "constructor(address,address,address)" POOL_MANAGER BORG_AUTH RECIPIENT
   ```

| Chain | Explorer |
| --- | --- |
| Base Sepolia | https://sepolia.basescan.org |
| Sepolia | https://sepolia.etherscan.io |
| Base | https://basescan.org |
| Arbitrum | https://arbiscan.io |
| Ethereum | https://etherscan.io |
| Robinhood Chain | https://robin.etherscan.io and https://robinhoodchain.blockscout.com |
| Optimism | https://optimistic.etherscan.io |

Etherscan lists all seven chains in its API (https://api.etherscan.io/v2/chainlist, read 2026-12-27). Robinhood Chain
also has a Blockscout explorer, which is separate: verify there too if you link to it. It refuses requests from scripts,
so use a browser. Nobody has tried this verification yet.
