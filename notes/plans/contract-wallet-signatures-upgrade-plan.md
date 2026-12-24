# Upgrade plan: signatures from Safes and other contract wallets

- **Updated:** 2026-12-24
- **Status:** plan only. Nothing is deployed, and no transaction was sent.
- **Code:** PR #230 and the review PR on `feat/erc1271-contract-wallet-review`. Task record:
  [contract-wallet-signatures](../ai/tasks/contract-wallet-signatures.md).

## What is live now

Read on 2026-12-24 from public RPC endpoints. All six chains run the December 2026 release. No live contract
accepts an ERC-1271 signature.

| Chain | CyberAgreementRegistry | RoundManager reference | DealManager reference | LeXcheXMinter | CyberCorpFactory |
| --- | --- | --- | --- | --- | --- |
| Ethereum (1) | `0xac56d0bc3e1be97d41a643809db0f8664a422dea` | 5.2 `0xAb80612659530F9bfa91f0cb1EBefb86E79A508D` | 5.1 `0x605e9291fA32BaE6Bf8255D91D59D635a4F4beD9` | `0x74724dcfa62fa1b7f8337a0fba5b060b0684379d` | `0xa154f78f048a3dfda0397f852956391996d2e3fe` |
| Base (8453) | `0xc831e929f72192959113fb33eb49e9c6c212be41` | 5.2 `0x08aaFd3c5cB2b0f6CC1e4e7447B3Fc029997FE88` | 5.1 `0x4aD59d961D5ea4d8851341695979e97f54946a2e` | `0x1bab1c9afbffd3f44a858b919b0843218f4cda6a` | `0x6fed738bccabad350f6f840c43c6557b7b05c92c` |
| Arbitrum (42161) | `0x62ac314be94b68f1d47c4b8e947c9d3e226a74a4` | 5.2 `0x605e9291fA32BaE6Bf8255D91D59D635a4F4beD9` | 5.1 `0xB2960faf3FF4Cd0d79923cc01D95b83FF252f163` | `0xbc3de2d9c980187995c77aabf97f9de27a037b75` | `0x6160b0084a7ee71e7ba8a10568d2f82671c3e518` |
| Robinhood (4663) | `0x3eeedccdddab393541901e90b1b43a0b511d69cf` | 5.2 `0x4d25483f805B2eAB535fbED149D22E099DfF22e9` | 5.1 `0xC77Aba9512821A839bDB74D7b43CF8dffD70ecA6` | `0xd6d889becbd19bfdfb43ac5df6d64b0028cb5247` | `0xa154f78f048a3dfda0397f852956391996d2e3fe` |
| Ethereum Sepolia | `0x8ac11518a163858f10d7ba0288e6a743abe1763c` | 5.2 `0xEE408AF3317a29E4D9e2826416e822aA897863FA` | 5.1 `0x53f2315E1b91D7EC797FF0f1f22613932BAD688B` | `0x4323267017a031c1066804a98df901f35de9351a` | `0xa1041e38bc4fbc5f31962da9b9e50dace2bbbc61` |
| Base Sepolia | `0x1c3330141cbbaec5e7801f84e88423476d3cddd6` | 5.2 `0x3fa07B82e8B1df002B3f18247304618C0BA09663` | 5.1 `0x9fb50C7AB1529A60f3896d3259293a2Bc67e0E68` | `0x18c9b373e5a09749b3ee42da88eb81e053e9f7fc` | `0xa1041e38bc4fbc5f31962da9b9e50dace2bbbc61` |

- PumpCorpFactory exists on Base only: implementation `0x4db9c851fdd456cb90bb12a4150190a02292dacc`.
- ParentCoFactory (Umia): Ethereum `0x6111678298ff45e7da9dca9cc764cb7804e978cb`, both testnets
  `0xc9657a9c4000ae4d78a594ef15670191e3623c1c`.
- The MetaLeX Safe `0x68Ab3F79622cBe74C9683aA54D7E1BBdCAE8003C` holds the owner role on the core AUTH and on the
  LeXcheX AUTH on all four mainnets.
- The testnet of Robinhood Chain is not in `DeploymentConstants`, so it is not in this plan.

## What must change

| Contract | Change | Who sends it on a mainnet |
| --- | --- | --- |
| CyberAgreementRegistry (one for all companies) | Implementation. Accepts ERC-1271 for agreements, tickets, round investors, voids and the officer's stored round signature | MetaLeX Safe |
| RoundManager 5.3 | Factory reference for new companies. Accepts a Safe officer and adds `renewEscrowedSignature` | MetaLeX Safe |
| DealManager 5.2 | Factory reference for new companies. Accepts a Safe that posts a secondary offer or acts through a relayer | MetaLeX Safe |
| CyberCorpFactory, PumpCorpFactory (Base) | Implementation. Accepts a Safe officer's signature when it creates a company and a round | MetaLeX Safe |
| LeXcheXMinter | Implementation. **`requestMint` and `requestRenewal` take new arguments.** Renewal authorizations work once (MTLX1-17) | MetaLeX Safe |
| ParentCoFactory | Not in this release. Umia's factory keeps working. Umia upgrades it only if one of its officers becomes a Safe | Umia's factory owner |
| CyberCorp, IssuanceManager, LedgerEntryToken, CyberScrip | No change | - |

`script/upgrade-v5.s.sol` already covers the first five rows. `upgrade-core.s.sol` puts the RoundManager and
DealManager references before the registry in one Safe batch. The batch is atomic on a mainnet, so no transaction
can run between the two. On a testnet the deployer sends separate transactions, so a round that a Safe signs in
that short time waits for the registry.

## Order

1. Merge the review PR into PR #230, then PR #230 into `develop`.
2. Prepare the app before any chain changes:
   - `apps/cybercorps-web/src/app/(frame-layout)/metadao/_constants/metaDAOconstants.ts` pins the DealManager
     reference to `5.1`. The MetaDAO pack stops when the reference becomes 5.2, until the app accepts 5.2.
   - `apps/cybercorps-web/src/features/entityFormation/server/formationSponsor.ts` pins the RoundManager reference to
     `5.2` and the DealManager reference to `5.1`. Company formation that MetaLeX pays for stops when a reference
     changes, until the app accepts the new pair.
   - `apps/cybercorps-web/src/features/rounds/launch/prepareRoundPrinter.ts` requires RoundManager `5.2` exactly, for
     the separate LET setup on Sepolia.
   - `packages/document-signing/src/server/registryMatrix.ts` lists the reviewed registry builds. Document signing
     stops on a chain when its registry has a build that is not listed.
   - The app reads the LeXcheXMinter version already and sends the matching arguments.
3. Run `upgrade-v5` on both testnets with the testnet deployer. Do the sign, simulate and submit checks there with
   a real 2-of-3 Safe and with an ordinary wallet.
4. For each mainnet: the deployer deploys the new implementations, then writes the Safe batch file. Review the
   batch. Add the new registry build to the app's list and deploy the app.
5. The MetaLeX Safe signs and executes the batch on that mainnet. Start with one chain. Read each implementation and
   each reference version back before the next chain.
6. Tell company owners about their own upgrade.

**The registry must never be older than a company's RoundManager.** With RoundManager 5.3 and the live registry, a
Safe can sign a round, but no investor agreement can complete until the registry upgrades. The fork test
`test_LiveRegistry_NewRoundManager_StopsAtTheRegistry` shows this.

## What an existing company must do

| Company now | Ordinary officer wallets | To let a Safe sign |
| --- | --- | --- |
| RoundManager 5.2 and DealManager 5.1 | Nothing. All flows work with the new registry | Its owner upgrades RoundManager to 5.3 for rounds and DealManager to 5.2 for secondary offers. Tickets and agreements need only the new registry |
| v5 before the December release, or v4 | The December release already made its upgrade necessary for allocations and secondary acceptance | The usual six-call company upgrade (`corpUpgradeCalls`), which picks up 5.3 and 5.2 |
| v3 beacon companies | No change | Not supported |

A company owner sends its own upgrade. MetaLeX cannot send it. When a Safe owns the company, the Safe sends it.

A round that an ordinary wallet signed stays valid through both upgrades. A round that a Safe signed needs a new
signature if the Safe removes one of the owners who signed, or raises its threshold. The Safe signs the same terms
again, and a company owner calls `renewEscrowedSignature`.

## Conflicts with open contract PRs

| PR | Shared files | Effect |
| --- | --- | --- |
| [#234](https://github.com/MetaLex-Tech/cybercorps-contracts/pull/234) corporate governance | CyberCorpFactory, PumpCorpFactory, RoundManager, DealManager, RoundManagerStorage, SecondaryTradeStorage | Largest conflict. RoundManager has 114 bytes and RoundManagerStorage 45 bytes left below the size limit. #234 must make room or move code out. Release this work first |
| [#215](https://github.com/MetaLex-Tech/cybercorps-contracts/pull/215) factory role removal | CyberCorpFactory, PumpCorpFactory, ParentCoFactory | Different functions. Both can go in one release |
| [#190](https://github.com/MetaLex-Tech/cybercorps-contracts/pull/190) registry as a diamond (placeholder) | CyberAgreementRegistry | Moves the code that this work changes. Port the signature check if #190 continues |
| [#154](https://github.com/MetaLex-Tech/cybercorps-contracts/pull/154) deals with only PDFs | CyberAgreementRegistry, DealManager | Its new signing paths must use `EIP712Lib.isValidSignatureNow` |

## Rollback

Each proxy can go back to its current implementation in the table above. No storage moves. After a rollback, stored
Safe signatures stay in storage, but the old registry refuses them. The affected rounds and unsigned agreements then
wait, and a refund or recall still works. The minter's old build ignores the new mapping, and old authorizations
can then renew again (MTLX1-17).
