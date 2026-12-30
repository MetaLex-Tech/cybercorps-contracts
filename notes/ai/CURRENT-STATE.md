# Current project orientation

Snapshot: 2026-09-23, `develop` at `643540cf7d1c6d2dd5ea8c96a22502ead5458cd9`.
This is a navigation snapshot, not an audited portfolio or release status report.

## Canonical sources

- [Repository overview](../../README.md) and [protocol docs](../../docs/README.md).
- [Protocol improvement plan](../plans/protocol-improvement-plan.md).
- [Issuer award templates](../plans/issuer-award-templates-plan.md).
- [Control-agreement encumbrance specification](../plans/control-agreement-encumbrance-spec.md).
- [Vesting schedules and milestones specification](../plans/vesting-schedules-and-milestones-spec.md).
- [Additional specifications](../../specs/) and [tests](../../test/).

The three plan headers contain July 2026 status assertions. They were read for
orientation, not revalidated against September code or deployed contracts. Do not
repeat their shipped/proposed claims as current facts without checking evidence.
No `notes/plans/README.md` index exists at this base revision; another branch may
have one. Do not assume another checkout's files are present here.

## Shared tasks

- [Corporate governance and issuance constraints](tasks/corporate-governance-constraints-review.md)
  is in local implementation on `develop` from `a0e5f898`. See the record for the test boundary,
  open approvals and v5 adoption checks. No deployment or publication.
- [Signatures from Safes and other contract wallets](tasks/contract-wallet-signatures.md): December 24; review and
  real-Safe tests on top of PR #230, with an [upgrade plan](../plans/contract-wallet-signatures-upgrade-plan.md);
  owner review pending, no live deployment.
- [Vesting schedules and milestones](tasks/vesting-schedules-and-milestones.md): specification for MetaVesT awards, 2026-12-24; design review and owner approval pending, no contract code.
- [Control agreement encumbrances](tasks/control-agreement-encumbrance.md): specification revised for v5 and legally reviewed (revision 3), 2026-12-23; contract implementation awaits owner approval.
- [SAFE LET image upgrade scripts](tasks/safe-let-image-upgrade.md): November 11;
  four-chain renderer deployment and Safe batch preparation, locally validated,
  uncommitted, no live deployment.

- [November 4 GitBook refresh](tasks/docs-refresh-20261104.md): survey since the published October 27 baseline; docs-only updates and public publication verification in progress.

- [Protocol and webapp documentation refresh](tasks/docs-protocol-webapp-20261027.md): October 27 source comparison and GitBook guide/reference updates; documentation only, review pending.

- [PR #185 deployment scripts and Safe exports](tasks/pr185-deployment-scripts.md): linked registry deployment/export preparation, 2026-10-23; local tests and toy-key rehearsal passed, no live deployment.
- [Signer conditions on creator-bound agreements](tasks/creator-bound-signer-conditions.md): per-party conditions with evidence signed in the registry (ZKPassport first), merged to `develop` via PR #189 (`3e3d374`); read-only onchain checks on 2026-11-22 verified signer conditions are live and ZKPassport-configured on Ethereum and Base (`0xa9E808B8eCBB60Bb19abF026B5b863215BC4c134`; Arbitrum returns an empty ZKPassport config); no live end-to-end signing acceptance recorded here.
- [SAFO Reg D/S rollout](tasks/safo-integration.md): October 18 owner-approved coordinated rollout; Claude review waived; Base Sepolia fork acceptance passed, live signer/quorum and remaining release checks pending.
- [Shared-state setup](tasks/shared-project-state.md): this documentation change.
- [GitBook register paragraph and LeXcheXBadge deployment claims](tasks/gitbook-register-and-badge-corrections.md): docs-only correction, 2026-10-04.
- [LET certificate footer names the issuing company](tasks/let-footer-issuer-name.md): renderer change, 2026-10-11.
- [LET footer all-chain upgrade scripts](tasks/let-footer-all-chain-upgrade.md): script preparation and validation, 2026-10-12; no live deployment.

This seed is not a complete inventory of ongoing tasks. Existing work, PR owners,
review monitors and audit ledgers retain ownership. No protocol task is reassigned
by this setup. Add verified pointers when resuming authorized work.
