---
description: Open a Uniswap v4 pool for a company's scrip with MetalexIssuerFeeHook, name who receives the company's fees, and pay the fees out
---

# Deploy a LiquiLeX pool

**LiquiLeX** is a Uniswap v4 pool for a company's scrip that uses the
**`MetalexIssuerFeeHook`**. The hook takes 1% of each swap and splits it
equally between MetaLeX and the company.

{% hint style="warning" %}
LiquiLeX pools are not available yet. MetaLeX has not deployed the hook on
any chain. The steps below describe the contracts in the repository.
{% endhint %}

## Know what the pool checks

You need a cyberCORP with a deployed `CyberScrip` for the class you want to
trade (see [Scripify and settle a secondary
trade](scripify-and-settle.md)).

The hook does no compliance check. It does not read a zkPassport proof or a
LeXcheX credential when someone swaps. Two other checks apply:

* **The scrip's own transfer rules** run on each transfer of scrip into or
  out of the pool. Without a transfer hook on the scrip, anyone can trade in
  the pool and add liquidity to it. With a `WhitelistTransferHook`, only
  whitelisted addresses can send or receive the scrip.
* **The conversion conditions** run when a holder converts scrip back into a
  Ledger Entry Token (LET).

## Open the pool

1. **Register the pool.** From an address that is an owner on the company's
   `BorgAuth`, call `registerPool(key, recipient)` on the hook. `key` is the
   Uniswap v4 pool key with `hooks` set to the hook's address, and
   `recipient` is the address that receives the company's half of the fees.
   Only that recipient can later change it with `setIssuerRecipient`, so
   check the address first.
2. **Whitelist the custody addresses, if the scrip has a
   `WhitelistTransferHook`.** Whitelist the `PoolManager`, which holds the
   balances of every v4 pool, and every router or position manager that takes
   custody of the scrip. Also whitelist the two fee recipients, because a
   payout in scrip fails without that.
3. **Initialize the pool and add liquidity.** Initialize the pool at your
   starting price and add the liquidity in one transaction, for example with
   `multicall` on Uniswap's `PositionManager`. After step 1 anyone can
   initialize the pool at any price. Set the maximum amounts of both tokens
   so that the transaction reverts if the price is not the one you chose.

The pool cannot be initialized before step 1. The hook reverts with
`PoolNotRegistered`.

## Pay out the fees

A swap does not move the fees to the recipients. The hook holds them until
someone calls a payout:

* `payIssuer(id, currency)` pays the company's half to its recipient.
* `payMetalex(id, currency)` pays the MetaLeX half to MetaLeX.

Anyone can call either function, and the money goes only to the recorded
recipient. A pool can collect fees in both of its currencies, so call the
function once for each currency.

## Know who can change the fee

Nobody can raise the fee or change the split. MetaLeX can call
`switchOffMetalexFee`, which ends its own half for new swaps in every pool of
that hook. The company still gets its half, computed as before, and the
trader pays only that half. Nobody can switch the company's half off, or
switch MetaLeX's half on again. Fees collected before that call stay payable
to both.

See also [Hooks](../reference/hooks.md),
[CyberScrip](../reference/contracts/CyberScrip.md) and
[Composability](../explanation/composability.md).
