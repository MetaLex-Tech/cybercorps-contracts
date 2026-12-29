# Vesting Schedules and Milestones That Match the Signed Agreement

**Status (2026-12-24): `PROPOSED`. Documents only.** Nothing here is approved for implementation, merge, deployment or upgrade. The contracts this changes live in [MetaLex-Tech/MetaVesT](https://github.com/MetaLex-Tech/MetaVesT), not in this repository. The spec lives here because awards use this repository's `CyberAgreementRegistry` and certificates, and because the review and release records are here.

| | |
| --- | --- |
| Checked against | MetaVesT `feat/grants-deploy` at [`80a56af`](https://github.com/MetaLex-Tech/MetaVesT/tree/80a56af); this repository's `develop` at `9ca721f` |
| Not checked | Deployed implementations on any chain, including which registry version each controller uses. This blocks release, not design review. |
| Extends | [MetaVesT issue 20](https://github.com/MetaLex-Tech/MetaVesT/issues/20) (installments in one restricted stock award). Its requirements and acceptance cases still apply. This spec adds options, RSUs, milestones, exercise deadlines and rollout. |
| Assumption IDs | AUTH-001, OPS-001, TRUST-001, TECH-001; new: VEST-001 to VEST-006 |

## 1. The problem

Most award agreements vest in steps: 25% on the first anniversary, then an equal amount each month. MetaVesT adds a little every second after the cliff. The two disagree on every day that isn't an installment date.

Take 100,000 units over four years with a 25% cliff. Each monthly installment is about 2,083 units. Just before an installment date, MetaVesT counts almost that whole installment as vested, while the agreement counts none of it. If service ends that day, the contract and the agreement give different answers about who owns those units.

The app therefore refuses to put these awards in escrow:

| Award term | Why it is refused today |
| --- | --- |
| Monthly installments | The contract has one rate per second. It can't hold a step. |
| "Three months after you leave, twelve if you die or become disabled" | An option has one fixed number of seconds for every departure. |
| "Expires ten years after grant" | The contract can't hold an expiration date for an option. |
| Milestones | Confirmation depends entirely on condition contracts, and the repository has no production condition that says "the company confirmed this". |
| An award with milestones only | The constructors require a time-based amount above zero. |

A separate allocation for each installment would give the right numbers, but turns one award into 37 contracts, each to fund, sign and terminate.

## 2. What we want

1. One award has one agreement, one funded contract and one termination.
2. The contract vests exactly the amounts on exactly the dates in the signed agreement, for options, restricted stock and RSUs.
3. Monthly, quarterly, annual and custom schedules all use the same mechanism.
4. Milestones vest when the company confirms them, and only then.
5. An option stops being exercisable on the date the agreement says.
6. Existing awards, pending deals and the continuous schedule keep working unchanged.

**Out of scope:** tax treatment, exercise payment, transferability rules, new legal forms, moving existing awards to a new schedule, and any change to scrip, certificates or `CyberAgreementRegistry`.

### Example

Alice gets 100,000 restricted shares starting January 31, 2027. 25% vests after 12 months, then 36 monthly installments.

| Date | Vested in total |
| --- | --- |
| January 30, 2028 | 0 |
| January 31, 2028 | 25,000 |
| February 28, 2028 | 25,000 |
| February 29, 2028 | 27,083 |
| March 31, 2028 | 29,166 |
| January 31, 2031 | 100,000 |

The February and March 2028 rows show the date rule: a shorter month uses its last day, and the next month returns to the 31st. If Alice leaves on March 15, 2028, she keeps 27,083 and the company can repurchase 72,917.

## 3. Schedule

### 3.1 Recommended form: a list of dates and totals

A schedule is an ordered list. Each entry is a UTC timestamp and the **total** vested from that moment. The vested amount is the last total whose time has passed, or zero before the first entry.

The app builds the list from the agreement's terms before anyone signs. The contract does no calendar math for vesting. It checks that:

- there are 1 to 240 entries (20 years of monthly dates);
- times strictly increase, and totals strictly increase;
- the last total equals the time-based amount of the award;
- amounts are in the token's base units. The app converts shares to scrip at the class ratio and must refuse a conversion that isn't exact.

A past date is allowed, so an award can recognize earlier service.

### 3.2 Date and rounding rules for the app

- Count every date from the original start date. Use the last day of a shorter month. Never count from the previous installment, and never treat a month as 30 days.
- Dates start at 00:00 UTC.
- After the cliff, installment `k` of `n` brings the total to `cliff + floor((total − cliff) × k / n)`, in whole shares. The last entry is the full amount.

**Rounding needs a decision.** Some wording rounds each installment down and releases the remainder at the end. That gives a different total between dates. For 10,000 shares with a 25% cliff, after 35 of 36 installments it gives 9,780 against 9,791 here. A schedule can hold either result, but not one rule during service and another at termination. The agreement must use the same rule as the list. See [§10](#10-decisions), decision 2.

### 3.3 Storage

Two forms were compared:

| | List in contract code | Rule (start, months, count, amounts) |
| --- | --- | --- |
| Custom schedules | Yes | No |
| Calendar math onchain | None for vesting | Needed on every read |
| Reader can check it against the agreement | Directly, row by row | Must repeat the contract's math |
| Creation cost | Grows with length | Small and fixed |

**Recommendation: the list, written once as the bytecode of a small data contract.** Scratch measurements for creating the list alone:

| Entries | Ordinary storage | Contract code |
| --- | --- | --- |
| 37 (four years, one-year cliff) | 1,048,369 gas | 472,522 gas |
| 48 | 1,301,159 | 549,375 |
| 60 | 1,576,671 | 632,940 |
| 240 | 5,709,099 | 1,887,346 |

A read is a binary search. It took about 5,200 gas for 37 entries with the data contract already accessed in that transaction.

### 3.4 Unlocking

Vesting and unlocking stay separate. A scheduled award supports two choices: units unlock when they vest, or they follow the linear unlock that exists today. A stepped unlock list is not proposed. The current minimum unlock rate must not apply when there is no separate lock.

## 4. Award contracts

Add new scheduled versions of the vesting, option and restricted award contracts. Don't change the existing three.

- `getVestedTokenAmount` and `getAmountExercisable` read the schedule. Governing power, withdrawal, repurchase and recovery must use that same number.
- `scheduleVersion()`, `scheduleLength()` and `scheduleEntry(i)` let anyone rebuild the schedule from the chain. Creation emits the schedule hash and version.
- Existing getters stay, with a zero vesting rate. A reader that doesn't know `scheduleVersion()` would show such an award as unvested. The app and indexer must check the version and refuse an unknown one.
- Setting a vesting rate on a scheduled award must revert.

### 4.1 Termination

- Vesting freezes at termination. An installment due at exactly that second counts as vested.
- Today termination takes effect when the transaction is mined. If a company files it a week late, one more installment can vest. Proposed: the company can give an earlier effective time only with the grantee's signature. It can never be later than now, or leave less vested than the grantee has already withdrawn or exercised.

### 4.2 Changes after signing

| Change | Consent |
| --- | --- |
| Accelerate some or all unvested units | Company and grantee. It favors the grantee, but can affect their tax. See decision 4. |
| Replace future entries | Company and grantee. Units already vested can't decrease. |
| Change a schedule by majority vote of a set | Refused for scheduled awards. |

Each amendment covers the hash of the full new schedule and can be used once.

## 5. Signed terms

Both signatures must cover every value that changes the result, as the [attestation binding rule](../../specs/analysis/attestation%20binding%20rule.md) requires.

**Recommended design.** The agreement ID already includes a `salt`, and every signature covers the ID. For scheduled awards the controller requires the salt to equal a hash of:

- a version tag, the chain ID and the controller address;
- the award type, grantee, recipient, token and amounts;
- the full schedule, unlock terms, milestones and their conditions;
- payment token, price, exercise deadlines and repurchase window;
- the proposal's expiry and a nonce.

The controller recomputes it at proposal and again before it creates the award. This needs no registry change, no new template field and no change to what a signature means. It works with both agreement ID formulas we read: the one MetaVesT is built against (`e2afc8b`) and the one on `develop`, which adds the secret hash and the finalizer.

- The recipient at creation is the one in the hash. The grantee can change it afterwards with `updateRecipient`.
- The signing page must recompute the hash from the terms it shows and refuse a mismatch. A wallet shows the hash only as a number.
- The agreement must print the same schedule in words or as a table. The hash proves which list was signed. It doesn't prove the list matches the prose.

## 6. Milestones

### 6.1 Company confirmation

Add one production condition contract, `AuthorityMilestoneConfirmation`. The controller's current authority calls `confirm(award, index, expectedAmount)`. It checks the caller, checks that the milestone is open and has the expected amount, and completes it in that same transaction. At any other time the condition answers no.

Confirming in one transaction matters. Removing a milestone moves the last one into its place, so a stored "index 0 is approved" could later apply to a different milestone.

**This part works with the current award contracts, without an upgrade.** A scratch test completed one milestone through it. It refused the grantee, an outside caller and a wrong amount.

### 6.2 In the scheduled contracts

- Give each milestone a permanent ID that is never reused.
- Refuse a milestone that has no condition.
- Allow a milestone-only award. At least one of the schedule and the milestone list must be non-empty.
- Let a milestone stay open for a signed number of days after termination, with a default of zero. Today nothing can be confirmed after termination. "Change of control, then dismissal without cause" and similar terms can need that order. Units held for an open milestone return to the company when its window ends.
- Keep the limit of 20 milestones.

An outside fact, such as a revenue target, remains the company's statement that it was met. The contract doesn't verify it. An independent confirmer could be another condition contract later.

## 7. Option deadlines

Two limits apply, and the earlier one wins:

1. **Expiration.** A fixed time in the signed terms. It applies while the option holder still works there.
2. **Window after leaving.** The signed terms list up to four reasons, each with a number of calendar months. For example: ordinary 3, death or disability 12, cause 0. When the company terminates, it names one reason and the contract calculates the deadline.

This is the one place that needs calendar math onchain, because nobody knows the departure date at signing. Use the date rule in [§3.2](#32-date-and-rounding-rules-for-the-app). The holder can exercise until the end of the last day, in UTC. With a window of zero, exercise ends at termination.

The company chooses the reason, and the contract can't judge it. The choice is emitted in an event, and a dispute is for the parties. A company can correct a reason only if that gives the holder more time.

`updateStopTimes` currently writes its input into the duration field, although the controller describes it as a deadline. The scheduled contracts should have separate names for a deadline and a duration, and shouldn't carry that function over.

## 8. Contract changes requested

All in the MetaVesT repository:

| File | Change | Storage |
| --- | --- | --- |
| `src/scheduled/` (new) | Three scheduled award contracts and a shared base | Own contracts |
| `src/lib/` (new libraries) | Schedule reading and checks; terms hash; month math; creation of scheduled awards | None |
| `src/conditions/AuthorityMilestoneConfirmation.sol` (new) | [§6.1](#61-company-confirmation) | At most a flag during the call |
| `src/MetaVesTController.sol` and its storage library | New propose, finalize, terminate, accelerate and amend calls for scheduled awards; new `DEPLOY_VERSION` | New mapping for scheduled deals, added after the last field |
| `src/MetaVesTControllerFactory.sol` | None | None |

`MetaVestDeal`, `Allocation` and `Milestone` must not change. Pending deals are stored in that layout, and the existing events and interfaces use it.

**Size.** With the repository's build settings, against the 24,576-byte limit:

| Contract | Now | Prototype with a schedule |
| --- | --- | --- |
| Vesting award | 7,312 | 7,573 |
| Option | 8,934 | 9,176 |
| Restricted award | 9,201 | 9,443 |
| Controller | 19,558 | Not prototyped; 5,018 bytes left |
| Controller storage library | 11,190 | Not prototyped; 13,386 bytes left |

The prototype has the schedule only. It doesn't include milestones, deadlines or amendments.

## 9. Rollout

Four factories need the change: Ethereum, Base, Arbitrum One and Robinhood Chain. Each deployment and upgrade needs separate approval.

A controller can upgrade only to its factory's current reference implementation, and only its company can do it. But the factory also uses that reference to **predict** controller addresses. Changing it moves the predicted address of every company that hasn't deployed yet, and prediction no longer finds controllers that are already deployed.

| Option | Effect |
| --- | --- |
| **A. New reference on the existing factories (recommended)** | A company keeps one controller. First, every reader must find deployed controllers from a record or the deployment event, not by prediction. |
| B. New factories | Existing predictions stay valid. A company that already has a controller needs a second one for scheduled awards. |

Order: independent review, testnet rehearsal, fork checks against each deployed controller version, owner approval, deployment, then the app. A company that hasn't upgraded keeps continuous awards, and the app must say that scheduled awards need the upgrade.

## 10. Decisions

| # | Question | Recommendation | Who |
| --- | --- | --- | --- |
| 1 | List in contract code, or a rule? | List | Reviewers |
| 2 | Which rounding rule do the agreements use? | One cumulative rule during service and at termination | Owner |
| 3 | Can termination take effect earlier than its transaction? | Only with the grantee's signature | Owner |
| 4 | Can the company accelerate alone? | No. Require the grantee's consent. | Owner |
| 5 | Can milestones stay open after termination? | Yes, for a signed number of days | Owner |
| 6 | Is the salt the right place to bind the terms? | Yes | Reviewers |
| 7 | New reference or new factories? | New reference, after readers stop predicting | Reviewers |
| 8 | Release the milestone condition first? | Release it with the scheduled path, so signed terms cover its address and amounts from the start | Both |
| 9 | Build order | Restricted stock and RSUs, then options, then milestones | Owner |

## 11. Related audit findings

Source: [Zellic, September 20, 2024](../../audits/Metavest%20-%20Zellic%20Audit%20Report.pdf). It predates the current controller and factory. Every fix commit in the table is an ancestor of `80a56af`. The fixes were not tested again for this spec.

| Finding | Severity | Response | Effect here |
| --- | --- | --- | --- |
| 3.2 Tokens bought for free | High | Fixed, `2d59bb00` | The scheduled option must keep the payment checks |
| 3.3 Wrong calculation in terminate | High | Fixed, `033ab663` | Recovery must use the scheduled amount |
| 3.4 Removed milestone tokens locked | Critical | Fixed, `dfe46863` | Test conservation when a milestone is removed or its window ends |
| 3.5 Completed milestone can't unlock | High | Fixed, `c1f26e06` | Test both unlock choices |
| 3.6 Consent can't be revoked | Medium | Fixed, `ffdc5180` | Applies to schedule amendments |
| 3.7 Majority proposals with arbitrary data | High | Fixed, `a2ba02ae` | Majority changes are refused for scheduled awards |
| 3.8 Confirmed milestones can be removed | High | Fixed, `2c739437` | Same rule for permanent IDs |
| 3.10 Voting power calculation | Medium | Fixed, `5e207170`, `b614405e`, `23919b23` | Voting power must use the scheduled amount |
| 3.11 Missing repurchase deadline check | Medium | Fixed, `e425c905` | Keep it in the scheduled restricted award |
| 3.12 Vested or unlocked tokens after a rate change | Medium | Acknowledged | A scheduled award has no vesting rate. Linear unlock keeps this known risk. |
| 3.16 Removed milestones stay in the array | Low | Fixed, `dfe46863` | Permanent IDs must not bring it back |

Findings 3.1 (fixed, `9ba40730`) and 3.9 (fixed, `c62b8c25`), both High, concern majority votes, which scheduled awards refuse. The other findings (3.13 to 3.15, 3.17 and 3.18) are Low or Informational and don't change this design.

Also relevant: the M-01 governing power regression ([`d206cc0`](https://github.com/MetaLex-Tech/MetaVesT/commit/d206cc0)). The Hexens report (July to August 2026) and the AI review report in this repository don't name MetaVesT. Hexens MTLX1-39 (standalone agreement signatures, acknowledged) concerns the registry. `develop` answers it with creator-bound IDs. Scheduled awards don't use the standalone path.

## 12. Acceptance tests

| Area | Tests |
| --- | --- |
| Amounts | The 100,000-unit case in issue 20: 25,000 at month 12, then `floor(75,000 × k / 36)`, and exactly 100,000 at month 48. One second before, at and after every date. |
| Dates | Starts on the 29th, 30th and 31st; leap years; quarterly, annual and custom lists; one entry; 240 entries |
| Refusals | Empty or oversized list; equal or unordered dates; totals that repeat, fall or don't reach the award; a rate change |
| Conservation | Each funded unit is in exactly one group: unvested, vested and still in the award, exercised but not withdrawn (options only), withdrawn, repurchased, or recovered. The groups always add up to the funded amount. The cumulative vested total of §3.1 is not a group. Example: 100,000 funded, 25,000 vested in total and 10,000 withdrawn gives 75,000 + 15,000 + 10,000. Invariant tests with random actions. |
| Termination | Before the first date, between dates, on a date and after the last; early effective time with and without the grantee's signature |
| Signed terms | Change each value in [§5](#5-signed-terms) on its own, and the award must be refused. Replay, expiry, another chain and another controller. A grantee who signed directly in the registry. |
| Milestones | Wrong caller, wrong amount, removed and reused positions, milestone-only award, confirmation inside and after the window |
| Options | Every departure reason; expiration before and after the window ends; month-end departures; the last second of the last day |
| Voting | All three governing power types, before and after termination; M-01 |
| Compatibility | Existing awards and pending deals before and after a controller upgrade; storage layout check; unchanged event signatures |
| Real scrip | Transfer hooks and restricted scrip: the award contract and the grantee both need to pass |

## 13. Evidence

Scratch code on `80a56af`, not committed anywhere:

- **Schedule:** all entries of lists with 37, 48, 60 and 240 rows returned the expected totals, in both storage forms. A scheduled vesting award kept its amount after termination, returned the rest and paid out in full. A duplicate date and a wrong total were refused.
- **Milestones:** the confirmation condition worked on an unmodified vesting award.
- **Signed terms:** changing a date or the recipient changed the salt. A signature for the original agreement failed on an agreement with a changed date. This used the registry version MetaVesT is built against, not `develop`.
- **Not done:** real calendar dates in the contract tests (they used 30-day steps), behavior tests of the scheduled option and restricted award, exercise deadlines, amendments, a controller build, fork tests and the full existing suite.

## 14. After the contracts

The app would build and show the schedule before signing, offer escrow for monthly, quarterly, annual, custom and milestone awards, and add actions to confirm a milestone, accelerate and terminate with a reason. It must check the company's controller and award versions and refuse unknown ones. The agreement templates need a schedule table, milestone fields and the chosen rounding rule, with legal review. Indexing changes need the owner's approval.
