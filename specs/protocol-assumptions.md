# cyberCORPs Protocol Assumptions Register

**Initial review 18 December 2026 · revised 19 December 2026 · Governance and capitalization**

Use this register to answer three questions about a feature. What must be true for it to work? Who is responsible if that condition changes? What evidence would show that the condition holds?

This is the shared record for MetaLeX Pro and MetaLeX Labs. Cite an ID such as [GOV-001](#gov-001) from a plan, PR, legal template review or release record. Edit the rule here. Keep implementation details in the [governance plan](../notes/plans/corporate-governance-constraints-plan.md), audit dispositions in their original records and company elections in the company's own records.

**All entries in this first edition are proposed.** They capture review positions for the proposed governance release. Publication or merge alone does not accept a rule, amend the plan, change existing companies or authorize implementation. Some choices already have owner direction in [D1–D13](../notes/plans/corporate-governance-constraints-plan.md#10-decisions-and-remaining-approvals). Those decisions stand. No release or company adoption has been verified here.

| Start here | IDs | Question for review |
| --- | --- | --- |
| [Eligibility and ownership](#eligibility-and-ownership) | ENT, OWN, DOC | Do the instruments, people and governing documents fit? |
| [Voting and approval](#voting-and-approval) | GOV | Who counts, how much and when? |
| [Capitalization and splits](#capitalization-and-splits) | CAP, OPS | What can be issued or changed? |
| [Authority and trust](#authority-and-trust) | AUTH, TRUST | Who can act and whose statements must we trust? |
| [Encumbrances](#encumbrances) | ENC | Who controls encumbered units, and until when? |
| [Deployment scope](#deployment-scope) | TECH | Which deployment governs? |
| [Evidence and change control](#evidence-and-change-control) | All | What remains open, who can approve changes and what ships? |

## How to read an entry

Each heading is a stable link. The next line names the rule, its type, the accountable function and decision status. **Pro** means MetaLeX Pro, **Protocol** means the Labs contracts team and **Product** means the Labs webapp team. These are proposed responsibilities. Name the individual reviewer and link their decision before acceptance. The company identifies its own officers, agents and other trusted actors privately.

An **invariant** needs a contract check. An **eligibility requirement** or **legal prerequisite** needs an onboarding or document review. A **trust assumption** identifies conduct a contract cannot independently verify. An **operational requirement** needs a procedure. A **default** can change by authorized election. A **scope limit** identifies a case the feature cannot handle. Each check below describes evidence to obtain. Verification is pending unless a dated record says otherwise.

Use **Proposed** during review, **Accepted** for a documented decision and **Superseded** for a retired rule. Track implementation and company adoption separately. New IDs use a subject prefix and a three-digit sequence. Never renumber entries when their order changes.

## Eligibility and ownership

### ENT-001

**Unit-based interests · Eligibility requirement · Pro · Proposed**

For native unit-holder governance, participating LLCs and partnerships must express their interests in units. Check the operating or partnership agreement before enrollment. If the only basis is a capital account or a fluctuating profit share, keep the entity out of this voting path. Generic certificate issuance and existing offchain workflows remain separate.

### OWN-001

**Membership and economic title · Legal prerequisite · Pro · Proposed**

An assignment of economic units alone does not establish admission to an electorate. Reconcile the governing documents and admission and cessation records at the cutoff. Test an assignee awaiting admission and an admitted member with no economic units. A wallet, token balance or storage location alone cannot establish which record is the legally definitive securities ledger.

### DOC-001

**Governing documents and configuration · Legal prerequisite · Pro · Proposed**

Check the operative instruments against the proposed authority, voting rules, delivery method, thresholds, protected matters and effective dates. Record the reviewed versions and discrepancies privately. Resolve conflicts before enabling the affected procedure. A document hash identifies evidence. It cannot interpret a provision or supply a missing approval.

## Voting and approval

### GOV-001

**Unit-based voting · Eligibility requirement · Pro · Proposed**

Native voting power must be calculable from eligible units at the record date, the applicable voting ratios and any specified conversion. Capital accounts, contributions and distributions cannot independently change voting weight. Separate economic arrangements may continue offchain. Otherwise the same unit balances could produce different legal outcomes.

| Responsible function | Evidence to obtain for ENT-001, OWN-001 and this rule |
| --- | --- |
| Pro | Review the relevant template and adopted terms. Identify any right that cannot be expressed in units. |
| Product | Show the voting basis before activation. Refuse an incompatible configuration without changing the existing offchain member schedule. |
| Protocol | Test 100 units at one vote and 10 units at ten votes. Neither group alone passes a strict majority. A change to a capital account leaves the tally unchanged. |

For the corporate baseline see [§5.4](../notes/plans/corporate-governance-constraints-plan.md#54-voting-rights-and-written-consents). [§11](../notes/plans/corporate-governance-constraints-plan.md#11-outside-this-release) defers non-stock rules. This proposal does not expand that release scope.

### GOV-002

**Separate governance units · Legal prerequisite · Pro · Proposed**

An agreement may allocate votes to a distinct non-economic class. For equal votes, require one nontransferable governance unit per eligible member. Test admission, duplicate wallets, transfer of economic interests and cessation. If one person can acquire a second vote or retain one after cessation, do not use this configuration. Preserve the webapp's [per-admission alternative][cove] for offchain consents.

### GOV-003

**Native written consents · Scope limit · Protocol · Proposed**

Treat direct transactions and relayed signatures as two ways to deliver the same written consent where the company authorizes them. Bind the resolution and signer capacity. Check that a direct submission and a relay cannot count the same voter twice for one requirement. Native meeting ballots, proxies and delegation remain outside this model.

### GOV-004

**Outstanding denominator · Invariant · Protocol · Proposed**

Measure against outstanding eligible voting power or expressly specified eligible units. Do not reduce the denominator for abstentions or nonresponses. Test an empty electorate, a tie, overlapping groups, fractional weights and a class with zero general votes but a matter-specific right. Under D8, exclude scrip from both voting power and eligible supply. The backing pool still counts toward issuance caps.

### GOV-005

**One representative per governing body · Eligibility requirement · Pro · Proposed**

Identify the authorized address and its capacity for each supported body. Check the authority to act independently of wallet ownership. A member-managed entity with no separate body would require a direct member route. The current plan still requires a board and its acceptance under I11 and D10.

### GOV-006

**Cumulative approvals · Invariant · Protocol · Proposed**

Apply every required approval under the prior policy. A split that changes a class or series cap must satisfy both policies. Count an identical requirement once. Keep different electorates or thresholds distinct. Test a passing split with a failed cap vote and require no change. A purely mechanical conversion adjustment follows its approved terms.

### GOV-007

**Meeting certification off by default · Default · Protocol · Proposed**

Allow no meeting oracle, specified actions only, or general availability subject to policy. Fix the procedure at proposal creation. Require native approval under the current rules to enable, replace or expand the oracle. Test direct calls while disabled, an excluded matter, substitution after solicitation and self-expansion. Reject all four.

This would require an explicit change to D9. Until then, a certification cannot substitute for required votes. Do not promise permanent renunciation unless upgrades and recovery paths preserve it. See [TRUST-003](#trust-003).

### GOV-008

**Consent withdrawal and finality · Invariant · Protocol · Proposed**

Fix the record date, exact action, rules, close, withdrawal conditions and execution deadline before solicitation. Where revocable, let only the consenting holder, authenticated in the same capacity, withdraw its recorded consent before finality. Reverse its weight once and block replay. Test an unused nonce separately from a counted consent. Delayed execution alone cannot reopen voting. The working implementation treats a proposal without withdrawal as final once every requirement passes, before its close. Confirm the governing documents permit this.

### GOV-009

**Jurisdiction-specific procedure · Operational requirement · Product · Proposed**

Document how the company selects the record date, calculates deadlines, accepts delivery and sends notices. Check the cutoff and eligible participants against the reviewed documents. The contract enforces configured values. Test a late submission and retain the delivery record separately from the signature time.

## Capitalization and splits

### CAP-001

**Explicit limits · Invariant · Protocol · Proposed**

Each active class and series needs its own capped or explicitly uncapped declaration. Reject missing declarations. A zero cap permits no issuance. Count raw live units, surviving pool assets and binding unminted reservations once in each relevant scope. Test two printers sharing a limit, an escrow lot without votes and a partially tokenized position. Withhold company-wide capacity until coverage is complete.

### CAP-002

**Issuance authority · Legal prerequisite · Pro · Proposed**

Unused charter capacity alone cannot establish authority to issue. Record whether the issuer relies on officer discretion, transaction-specific approval or a standing mandate. With five million units of capacity and a one-million-unit mandate, check that the mandate cannot authorize a second million. Check timing, minimum consideration and any recipient limits. Identify contract checks and officer confirmations separately. A mandate reserves capacity only when expressly configured. The optional certificate pre-approval in the working implementation limits new certificate types, not units, so it cannot serve as the unit mandate.

### CAP-003

**Fractions · Eligibility requirement · Pro · Proposed**

Prefer one class-wide ratio and fractional units at supported precision. The working D6 rule floors each lot to 18 decimal places, discards only smaller residuals and records them onchain. Apply flooring separately to actual pool assets. Confirm this treatment is permitted for the issuer. Test two lots of five units held by one person in a one-for-ten split. Refuse an unrepresentable result before any rewrite. Check redemption against actual pool backing independently of rounded lot claims.

### CAP-004

**Abort before rewriting · Invariant · Protocol · Proposed**

The original split resolution may authorize an officer or the governing body to abort without a new vote until the first economic write to a certificate or vault. Test failed validation under the lock, discard temporary state and verify unchanged balances. Once rewriting starts, permit resumption only. Verify both boundaries against §§5.3 and 5.5 of the governance plan.

### OPS-001

**Outstanding arrangements · Operational requirement · Product · Proposed**

Before a split, inventory open transactions and review unsubmitted authorizations with the issuer. A checklist cannot identify every signed instruction. The [proposed split rules](../notes/plans/corporate-governance-constraints-plan.md#53-class-wide-forward-and-reverse-splits) bind offers and officer round authorizations to the intended printers and their denomination epochs, independently of any required factory metadata. Show the affected targets and request fresh signatures after a split. Test first submission after a split, including one changed printer in a multi-printer round, and preserve permitted refunds. Verify legacy compatibility only while all applicable epochs are zero. The signed message shows the round terms, printers, new certificate terms and minimum raise as readable fields. The webapp must sign that exact type.

### OPS-002

**Execution timing · Default · Protocol · Proposed**

Select immediate, timelocked or officer-confirmed execution in the approved terms. Prefer officer confirmation for charter amendments that depend on filing. Test a delayed or rejected filing, an expired proposal and a substitute authorized officer. The applicable limit remains unchanged pending execution. A timer alone cannot establish legal effectiveness.

## Authority and trust

### AUTH-001

**Representative authority · Legal prerequisite · Pro · Proposed**

A registered wallet may communicate a decision reached elsewhere. Review the authorization and underlying decision separately from the wallet threshold. Test address replacement without a change of directors, loss of access and retirement of the prior authority. Preserve the stockholder replacement route without an outgoing-board veto wherever the policy requires it.

### AUTH-002

**Protected approvals · Invariant · Protocol · Proposed**

A designated approver satisfies only the named requirement for the exact action. Require the investor's consent to weaken or remove an active veto, including changes to the termination terms or certifier. A grant may expressly allow certification that an original termination condition has occurred ([TRUST-005](#trust-005)). Without that provision the certification route is unavailable. Test attempted removal before a senior issuance and verify that every independent approval remains necessary.

### TRUST-001

**Company records · Trust assumption · Pro · Proposed**

The company relies on authorized officers to maintain accurate ownership records. A correct tally can reflect a false entry. Disclose who can correct, void and reinstate positions. Reconcile a correction with its supporting authority and preserve the history. No additional approval for ordinary corrections is assumed.

### TRUST-002

**Offchain facts · Trust assumption · Pro · Proposed**

The company relies on an authorized officer to report offchain facts truthfully. Identify the fact, actor and affected action, for example the effective time of a filed amendment. Check the evidence and record the confirmation. A signature identifies the signing account. The filing itself remains outside the contract's knowledge.

### TRUST-003

**Certified meetings · Trust assumption · Pro · Proposed**

If [GOV-007](#gov-007) is approved and enabled, the company relies on the appointed oracle to report the meeting accurately. Bind the company, proposal, result, meeting date and evidence hash. Reject replay, a different action and substitution for independent approvals. Review a contested election where the outgoing board could obstruct certification. A dishonest or unavailable oracle can misstate or delay the result.

### TRUST-004

**Transfer agent and security council · Trust assumption · Protocol · Proposed**

An issuer may want an agent for record corrections and a separate council for emergency freezes or recovery. Define each optional power, its limits, appointment, removal and succession. The issuer would rely on the appointee's judgment within those limits. Enforce scope through the governing policy. Test a retired agent, a council attempting to raise a cap and an upgrade without company or reference approval. Grant no power by default.

### TRUST-005

**Termination of a protected investor approval · Trust assumption · Pro · Proposed**

Only applies to an issuer that adopts the optional investor veto in [§5.2](../notes/plans/corporate-governance-constraints-plan.md#52-one-approval-process-for-corporate-actions) with an express certification clause. The company relies on the governing body or other authority identified in the original grant to report truthfully that a named condition has occurred. Examples include a qualified IPO, a minimum holding no longer being met or a specified period ending. The contract verifies authority and records the statement. It cannot establish the underlying fact. An incorrect statement can end a right prematurely. An unavailable certifier may leave it in force.

- **Pro** reviews the grant, operative provision, permitted certifier, succession and effective-time terms. Retain the supporting evidence privately.
- **Product** shows who can certify, what the company is trusting, the effect on pending actions and the recorded outcome. Disclose the procedure for an unavailable certifier or a disputed statement.
- **Protocol** checks the original grant and current authority, records the grant version, provision reference, certifier, evidence hash and dates onchain, and ends only the named right once. Test unauthorized changes, duplicate certification and pending proposals. Preserve [AUTH-002](#auth-002). This authority is distinct from an officer's confirmation under [TRUST-002](#trust-002) and a meeting result under [TRUST-003](#trust-003).

## Encumbrances

These entries support the proposed [control agreement encumbrance](../notes/plans/control-agreement-encumbrance-spec.md). It is optional and not implemented.

### ENC-001

**Consent of all three parties · Invariant · Protocol · Proposed**

An encumbrance starts only after the registered owner, the secured party and the company each accept the same recorded terms. Test each missing acceptance, a changed owner, a passed deadline and terms that differ from those accepted. The submitter must not be able to choose any term that a party did not see.

### ENC-002

**Issuer cannot remove encumbered units · Invariant · Protocol · Proposed**

Only release or foreclosure under the accepted terms reduces encumbered units. No company role may transfer, reassign, void, scripify or reduce them. Test every register entry point, including void and reissue, and a company whose components are on different versions. An upgrade by the company owner to a factory implementation remains a trust assumption.

### ENC-003

**Default and repayment reports · Trust assumption · Pro · Proposed**

If the terms name an attestor, the parties rely on it to report default or repayment truthfully. Identify the attestor, the fact and its evidence in the control agreement. Test a report for another encumbrance and an unavailable attestor. If the terms set no trigger, the contract does not check default at all, and limits on the secured party are contractual.

### ENC-004

**Authority to pledge · Legal prerequisite · Pro · Proposed**

The company's acceptance does not show that a required Board consent, waiver or securities law exemption exists. The recorded authorization hash identifies a document. It does not prove that the document is valid or covers later enforcement transfers. Review the governing documents, transfer restrictions and control agreement before acceptance. Test common stock whose bylaws require Board consent for a pledge.

### ENC-005

**Custody of the secured party's key · Operational requirement · Product · Proposed**

Whoever controls the secured party's address controls release and, once the trigger is met, foreclosure. Loss of the key can leave units locked if the terms have no release condition or expiry. Recommend a multisig wallet and a notice period, and show the consequence before acceptance.

### ENC-006

**Encumbered instrument is an Article 8 security · Legal prerequisite · Pro · Proposed**

Control under UCC §8-106 (control of securities) helps the secured party only if the units are a security under Article 8. Corporate shares are. LLC interests generally need an express election in their terms. SAFEs, notes, options, RSUs and token rights need separate analysis. Confirm the issuer's jurisdiction, that no paper certificate exists, and that no earlier control agreement exists. Test that the app refuses an instrument it cannot classify.

### ENC-007

**Secured party follows UCC Article 9 · Trust assumption · Pro · Proposed**

The contract registers units on the secured party's instruction. It does not check statutory notice, commercial reasonableness, surplus, redemption, the borrower's consent to acceptance in satisfaction, or a bankruptcy stay. The recorded basis is the secured party's statement. Never describe a registration as proof of a completed foreclosure or a discharged debt.

## Vesting schedules

These entries support the proposed [vesting schedules and milestones](../notes/plans/vesting-schedules-and-milestones-spec.md). The contracts are in the MetaVesT repository. Nothing here is implemented.

### VEST-001

**Exact installments · Invariant · Protocol · Proposed**

A scheduled award vests the last listed total whose time has passed, and nothing between dates. Withdrawal, exercise, repurchase, recovery and voting power use that same amount. Test one second before, at and after each date.

### VEST-002

**Signed terms are the executed terms · Invariant · Protocol · Proposed**

Both parties' signatures cover every value that changes the award, including the full schedule, recipient, milestones, conditions, price and deadlines. Change each value alone and require a refusal.

### VEST-003

**Units are conserved · Invariant · Protocol · Proposed**

At each moment, each funded unit is in exactly one group: unvested, vested and still in the award, exercised but not withdrawn (options only), withdrawn, repurchased, or recovered. The groups always add up to the funded amount, including after termination, milestone removal and amendment. The vested total of VEST-001 is cumulative, so it is not one of these groups: it doesn't fall when units are exercised or withdrawn.

### VEST-004

**Dates and rounding come from the app · Trust assumption · Protocol · Proposed**

The contract checks order and totals. It doesn't check that the list matches the agreement's prose. The app builds the list, prints it in the agreement and recomputes it before signing. Test month ends, leap years and every cadence.

### VEST-005

**Milestones and departure reasons are company statements · Trust assumption · Pro · Proposed**

The company states that a milestone was met and why service ended. The contract records the statement and doesn't verify it. The agreement must say who decides and how a dispute is handled.

### VEST-006

**Existing awards keep their behavior · Scope limit · Protocol · Proposed**

Existing awards and pending deals keep their contracts, storage layout, events and continuous vesting. Readers check the award version and refuse an unknown one.

## Deployment scope

### TECH-001

**One governance deployment · Scope limit · Protocol · Proposed**

Identify one authoritative chain and manager for each entity using native governance. Check actual component versions, historical printers and exclusions before activation. Test a signature on another chain and a company that has not opted in. Unsupported or incomplete coverage must not produce a complete electorate. No cross-chain aggregation or change to existing v4/v5 behavior is assumed.

## Evidence and change control

1. **Before a material change**, identify affected IDs and read the current rules, source decisions and audit responses. Add each new material dependency here under a fresh proposed ID in the same change. Update the plan's [alignment table](../notes/plans/corporate-governance-constraints-plan.md#101-protocol-assumptions-register-alignment-pr-233) with the release, owners and any deferred or inapplicable work. Flag conflicts with code or adopted terms to the owner.
2. **For a decision**, record Proposed, Accepted or Superseded, the accountable person, scope, date, rationale and approval link. Obtain explicit owner approval for changes to accepted assumptions. Keep old IDs and link replacements in both directions. Never reassign an ID. A proposal cannot override an accepted decision.
3. **For verification**, link the applicable template review, contract and app checks, disclosure and test evidence. Record missing evidence, failures or inapplicability with a reason. Reviewers should challenge omissions and the consequences of failure even for accepted assumptions. Keep actual audit dispositions with their original owners.
4. **For a release**, pin this register by commit and list the applicable IDs in the release record. Keep source tests, deployment and company activation separate. Recheck affected entries after code, document, policy or deployment changes. Keep company elections and private evidence out of this register.

Suggested release record format, with an illustrative unverified row:

| ID and register revision | Release and scope | Decision | Contract | Webapp | Legal terms | Disclosure | Evidence owner and next step |
| --- | --- | --- | --- | --- | --- | --- | --- |
| GOV-001, revision pending | Native unit voting, unassigned | Proposed | Pending | Pending | Pending | Pending | Pro to compare adopted terms with voting configuration |

### Review sources

- The [governance proposal at review](https://github.com/MetaLex-Tech/cybercorps-contracts/blob/9dab953fea0b1447cf531e2e62b38bbccd48c710/notes/plans/corporate-governance-constraints-plan.md) supplies I1–I11, D1–D13 and the release boundary. [§7](../notes/plans/corporate-governance-constraints-plan.md#7-acceptance-tests) lists future tests. The [attestation guideline](analysis/attestation%20binding%20rule.md) remains a draft.
- [Webapp LLC scope][llc], [admission voting][cove] and [written consents][consents] describe existing app workflows. Their evidence cannot establish native contract support.
- [Governance audit history](../notes/plans/corporate-governance-constraints-plan.md#8-related-audit-findings) records the original findings and responses. Examples relevant to this register include Hexens MTLX1-14 (Low, acknowledged owner handover risk), MTLX1-20 (Low, fixed in `b381240`, authority rotation) and MTLX1-5 (Medium, fixed in `8ee90fe` and `08b9091`, vault attribution). Preserve those controls when testing new paths.
- The [LLC remediation record][remediation] documents V12 [F-280792](https://v12.sh/runs/7947/280792) (High, acknowledged, owner-declared type). [#1254](https://github.com/MetaLex-Tech/metalex-webapp/pull/1254) addressed [F-280720](https://v12.sh/runs/7929/280720) and [F-280732](https://v12.sh/runs/7931/280732) (Low), plus [F-280730](https://v12.sh/runs/7931/280730) and [F-280752](https://v12.sh/runs/7935/280752) (Medium). Verify identity, coverage and approvals independently of the declared form.

[llc]: https://github.com/MetaLex-Tech/metalex-webapp/blob/bf875eec53670856d2e26a088c362d6e655fa281/notes/plans/unit-based-llc-captable.md
[cove]: https://github.com/MetaLex-Tech/metalex-webapp/blob/bf875eec53670856d2e26a088c362d6e655fa281/notes/ai/tasks/cove-llc-voting.md
[consents]: https://github.com/MetaLex-Tech/metalex-webapp/blob/bf875eec53670856d2e26a088c362d6e655fa281/notes/ai/tasks/governance-written-consents.md
[remediation]: https://github.com/MetaLex-Tech/metalex-webapp/blob/bf875eec53670856d2e26a088c362d6e655fa281/notes/plans/llc-audit-remediation.md
