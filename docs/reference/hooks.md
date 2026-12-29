# Hooks

The protocol uses two kinds of hook: **transfer-restriction hooks**,
consulted on token transfers and register changes, and a **Uniswap v4
hook** for LiquiLeX pools.

## Transfer-restriction hooks

### `ITransferRestrictionHook`

```solidity
interface ITransferRestrictionHook {
    // Delivery: may the token move between these addresses?
    function checkTransferRestriction(
        address from,
        address to,
        uint256 tokenId,   // token id for LETs; amount for scrip
        bytes memory data
    ) external view returns (bool allowed, string memory reason);

    // Registration: may the holder of record change from `from` to `to`?
    function checkLegalTransferRestriction(
        address from,      // current holder of record (never address(0))
        address to,        // incoming holder of record
        uint256 tokenId,
        bytes memory data
    ) external view returns (bool allowed, string memory reason);
}
```

The two checks answer different questions. `checkTransferRestriction`
governs possession; `checkLegalTransferRestriction` governs the register
and is never called at original issuance. `BaseTransferHook` answers the
registration check with the delivery answer unless a hook overrides it, so
a registration is at least as restricted as a delivery. A hook used by a
v5 LET contract must implement both functions: a hook that implements only
`checkTransferRestriction` reverts when the LET contract asks it about a
registration.

`LedgerEntryToken`, `CyberScrip` and `CyberShares` consult these hooks:

* `CyberScrip` holds an **array** of hooks (`setRestrictionHook` replaces
  the whole list). Every hook must allow the transfer, or it reverts
  `RestrictedTransfer(reason)`. The hooks run on transfers **and mints**
  (any move to a nonzero address), so scripifying to a recipient needs
  that recipient to pass them. Burns skip them.
* `LedgerEntryToken` holds per-LET hooks (`setRestrictionHook(id, hook)`)
  and a `globalRestrictionHook` (`setGlobalRestrictionHook`). It calls
  `checkTransferRestriction` when a token moves between two nonzero
  addresses and `checkLegalTransferRestriction` when the holder of record
  changes after issuance, alongside its own stop-transfer flags (set with
  `setGlobalLegalTransferable` / `setTokenLegalTransferable`). A failing
  hook reverts `TransferRestricted(reason)`.
* `CyberShares` checks its global hook on `transfer` and `transferFrom`.

### Implementations

In [`src/hooks/transfer/`](https://github.com/MetaLex-Tech/cybercorps-contracts/tree/develop/src/hooks/transfer):

| Hook | Purpose |
|---|---|
| `BaseTransferHook` | Abstract base: an admin `setEnabled` switch (a disabled hook allows everything) and the default registration check. |
| `WhitelistTransferHook` | Allows a transfer when both sender and recipient are whitelisted, and a mint when the recipient is whitelisted. Admin functions `setWhitelisted` / `batchSetWhitelisted`. |

For per-LET switches, use the LET contract's own `setTokenTransferable`
(delivery) and `setTokenLegalTransferable` (registration); see
[LedgerEntryToken](contracts/LedgerEntryToken.md#delivery-and-registration-gates).

## Uniswap v4 hook

### `MetalexIssuerFeeHook`

In [`src/hooks/uniswap/`](https://github.com/MetaLex-Tech/cybercorps-contracts/tree/develop/src/hooks/uniswap).
A Uniswap v4 hook for **LiquiLeX** pools. It takes 1% of each swap and
splits it equally between MetaLeX and the company that issued the scrip.
MetaLeX has not deployed it on any chain yet.

* **Fixed fee.** `FEE_BPS` is a constant 100 basis points of the swap side
  that the trader did not fix: the output of an exact-input swap, or the
  input of an exact-output swap. The fee rounds up, and an odd base unit goes
  to the company. No function raises the fee or changes the split.
* **One-way switch-off of MetaLeX's half.** `switchOffMetalexFee()` (admins on
  the hook's own `BorgAuth`) ends MetaLeX's half for new swaps in all pools of
  the hook. The company's half does not change, and the trader pays only that
  half. It cannot be undone, and no function ends the company's half.
* **Registration.** `registerPool(key, recipient)` must run before a pool is
  initialized. The caller must be an owner on the `BorgAuth` of every scrip
  in the pool. `setIssuerRecipient(id, recipient)` is open only to the
  current recipient.
* **Payouts.** The hook holds fees as ERC-6909 claims on the `PoolManager`,
  recorded per pool, currency and recipient in `accruedFees`. Anyone can call
  `payIssuer(id, currency)` or `payMetalex(id, currency)`, which pay only the
  recorded recipients.
* **No compliance check.** The hook reads no credential and no zkPassport
  proof. The scrip's own transfer rules apply to each transfer.

The hook extends `BaseHook` from OpenZeppelin's `uniswap-hooks` and uses the
`beforeInitialize`, `afterSwap` and `afterSwapReturnDelta` permissions.

Uniswap v4 reads a hook's permissions from the low 14 bits of its address.
[`script/deploy-scrip-pool-fee-hook.s.sol`](https://github.com/MetaLex-Tech/cybercorps-contracts/blob/develop/script/deploy-scrip-pool-fee-hook.s.sol)
finds a CREATE2 salt that gives a matching address.
[`script/browser/deploy-scrip-pool-fee-hook.html`](https://github.com/MetaLex-Tech/cybercorps-contracts/blob/develop/script/browser/deploy-scrip-pool-fee-hook.html)
does the same from a browser wallet, with a fixed version of the contracts. At
that version, the script gives the addresses of the page only with
`FOUNDRY_AUTO_DETECT_REMAPPINGS=false`, because the compiler metadata otherwise
contains the folder of the checkout.
