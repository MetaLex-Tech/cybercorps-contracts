# Task: browser page that deploys the scrip pool fee hook

- **Status:** Ready for review. Nothing is deployed.
- **Updated:** 2026-12-27 (UTC)
- **Owner:** Claude Code (desktop session)
- **Collaborators / boundaries:** Page, generator, frozen compiler inputs, test and docs only. No contract change and no change to `script/deploy-scrip-pool-fee-hook.s.sol`.
- **Objective:** Deploy `MetalexIssuerFeeHook` and its `BorgAuth` on each chain from a browser wallet.
- **Out of scope:** The deployments.
- **Canonical plan / sources:** `script/deploy-scrip-pool-fee-hook.s.sol`; [hooks reference](../../../docs/reference/hooks.md)
- **Repository / branch:** cybercorps-contracts; base `develop` 6f5650c, branch `claude/pool-hook-deploy-page`

## Files

| File | Use |
| --- | --- |
| `script/browser/deploy-scrip-pool-fee-hook.html` | The page. Serve it from localhost: `python3 -m http.server 8000 -b 127.0.0.1 -d script/browser` |
| `script/browser/scrip-pool-fee-hook/` | The two frozen compiler inputs, and how to verify the source on the explorers |
| `script/browser/generate-scrip-pool-fee-hook-page.py` | Compares the page with the frozen inputs (CI) or with the current source (by hand) |
| `script/browser/scrip-pool-fee-hook-page-data.s.sol` | Prints the data of the current source and runs the deployment script on it |
| `test/DeployScripPoolFeeHookPageTest.t.sol` | Checks the page's own bytes: addresses, arguments, permission bits, deployment and getters |

## Decisions and evidence

- **The page deploys a fixed version.** CI compares the page only with the frozen inputs, so a later change of a contract, a dependency or forge does not affect the page or its test. Run the generator with `--source` by hand before the first deployment. Do not run it with `--write` after the first deployment.
- **Compiler settings.** solc 0.8.28, via IR, optimizer with 15 runs, EVM version prague, IPFS metadata hash, and remappings from `remappings.txt` only (`FOUNDRY_AUTO_DETECT_REMAPPINGS=false`). CREATE2 makes the address from the init code, and the init code ends with a hash of the metadata. By default forge adds a remapping for each checked-out submodule, and some of them contain the full path of the checkout, so an ordinary build gives other addresses in each folder. The executable code is the same.
- **The deployment script** gives the addresses of the page only at the frozen version and with `FOUNDRY_AUTO_DETECT_REMAPPINGS=false`. Otherwise it does not find the contracts of the page and deploys a second pair.
- **Gas.** Sepolia charges about seven times more gas for new code than the other chains (read 2026-12-27), so the page asks the node for the estimate.
- **Past audit findings.** None covers the hook. Sources searched: `audits/`, the audit scope in `specs/analysis/` (which lists an earlier version of the hook as not used) and the AI review report at the repository root. The hook had no outside audit.

## Next action and handoff

Review of the page. Then the deployment, with Base Sepolia first, and the source verification on the explorers.
