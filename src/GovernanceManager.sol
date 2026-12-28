// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {CapitalizationManager} from "./CapitalizationManager.sol";
import {CompanyModule} from "./governance/CompanyModule.sol";
import {CorporateActions as Actions} from "./governance/CorporateActions.sol";
import {PolicyBook} from "./governance/PolicyBook.sol";
import {Voting} from "./governance/Voting.sol";
import {EIP712Upgradeable} from "openzeppelin-contracts-upgradeable/utils/cryptography/EIP712Upgradeable.sol";
import {SignatureChecker} from "openzeppelin-contracts/utils/cryptography/SignatureChecker.sol";

/// @notice Direct and relayed written consents share one participation record per electorate.
contract GovernanceManager is CompanyModule, EIP712Upgradeable {
    using Voting for Voting.Tally;

    enum Participation {
        None,
        For,
        Against,
        Withdrawn
    }
    enum State {
        Open,
        Defeated,
        Approved,
        Cancelled,
        Executed,
        Invalidated,
        Expired
    }

    struct Proposal {
        Actions.Kind kind;
        address proposer;
        address target;
        uint256 epoch;
        uint64 recordDate;
        uint64 close;
        uint64 deadline;
        uint64 bodyApproval;
        bytes32 document;
        bytes32 payloadHash;
        bytes32 rulesHash;
        bool cancelled;
        bool executed;
        // When every requirement passed before close. Zero if votes can be withdrawn.
        uint64 passedAt;
        uint128 classA;
        uint128 classB;
        uint128 scope;
    }

    struct Consent {
        address voter;
        uint256 requirement;
        bool support;
        uint256 nonce;
        uint64 expiry;
        bytes signature;
    }

    error InvalidTime();
    error InvalidProposal();
    error InvalidConsent();
    error AlreadyParticipated();
    error NotEligible();
    error NotApproved();

    bytes32 public constant CONSENT_TYPEHASH = keccak256(
        "WrittenConsent(address company,address voter,uint256 epoch,uint256 proposalId,uint8 action,address target,uint256 value,bytes32 payloadHash,bytes32 document,bytes32 rulesHash,uint256 requirement,bool support,uint256 nonce,uint64 expiry)"
    );
    uint64 public constant MAX_RECORD_AGE = 60 days;
    uint64 public constant MAX_ELECTION_RECORD_AGE = 5 minutes;

    uint64 public baseline;
    // Coarse expiry for one-use printer approvals and formation offers and rounds. Proposals use
    // the narrower versions in PolicyBook.
    uint256 public governanceEpoch;
    uint256 public proposalCount;
    Voting.Book private book;
    PolicyBook.Book private policies;
    mapping(uint256 => Proposal) private _proposals;
    mapping(uint256 => Voting.Tally[]) private tallies;
    mapping(uint256 => mapping(uint256 => mapping(address => Participation))) public participation;
    mapping(address => uint256) public nonces;
    mapping(uint256 => bytes) private rules;

    event PolicyChanged(
        Actions.Kind indexed kind, uint128 indexed scope, bytes32 previous, bytes32 current, uint256 epoch
    );
    event Proposed(
        uint256 indexed proposal,
        Actions.Kind indexed kind,
        address indexed proposer,
        bytes data,
        bytes32 document,
        bytes32 rulesHash
    );
    event BodyApproved(uint256 indexed id, address indexed body);
    event ConsentRecorded(
        uint256 indexed id, uint256 indexed requirement, address indexed holder, Participation choice, uint256 weight
    );
    event NonceChanged(address indexed holder, uint256 nonce);
    event Cancelled(uint256 indexed id);
    event Executed(uint256 indexed id, address indexed executor);
    event EpochChanged(uint256 epoch);

    modifier onlyCapitalization() {
        if (msg.sender != company.capitalizationManager()) revert Unauthorized();
        _;
    }

    function _cm() private view returns (CapitalizationManager) {
        return CapitalizationManager(company.capitalizationManager());
    }

    function checkpoint(address printer, address from, uint256 oldUnits, address to, uint256 units)
        external
        onlyCapitalization
    {
        Voting.checkpoint(book, printer, from, oldUnits, to, units);
        if (active && book.printers.length > Voting.MAX_VOTING_PRINTERS) revert Voting.TooManyPrinters();
    }

    function setMembership(address printer, uint256 c, uint256 s) external onlyCapitalization {
        Voting.membership(book, printer, c, s);
    }

    function setInitialRate(Voting.Rate calldata rate) external configuring {
        Voting.setRate(book, rate, _cm());
    }

    function setInitialPolicy(Actions.Kind kind, Actions.Policy calldata policy) external configuring {
        PolicyBook.set(policies, kind, 0, policy, 0);
    }

    function setInitialScopePolicy(Actions.Kind kind, uint128 scope, Actions.Policy calldata policy)
        external
        configuring
    {
        if (scope == 0) revert InvalidConfiguration();
        PolicyBook.set(policies, kind, scope, policy, 0);
    }

    function policyFor(Actions.Kind kind) public view returns (Actions.Policy memory) {
        return scopePolicy(kind, 0);
    }

    function scopePolicy(Actions.Kind kind, uint128 scope) public view returns (Actions.Policy memory) {
        return PolicyBook.read(policies, kind, scope);
    }

    function _initializeModule() internal override {
        __EIP712_init("cyberCORPs Governance", "1");
    }

    function _activate() internal override {
        if (book.defaultCount != _cm().declaredClasses() || book.printers.length > Voting.MAX_VOTING_PRINTERS) {
            revert InvalidConfiguration();
        }
        // Missing policies disable their action. An issuer must always have a way to amend policy
        // and elect a successor without relying on the incumbent body or an officer.
        policyFor(Actions.Kind.ReplaceBody);
        policyFor(Actions.Kind.Policy);
        policyFor(Actions.Kind.ClassCap);
        baseline = uint64(block.timestamp);
        governanceEpoch = 1;
        policies.bodyEpoch = 1;
        policies.authorityEpoch = 1;
    }

    function proposals(uint256 id) external view returns (Proposal memory) {
        return _proposals[id];
    }

    function bodyEpoch() external view returns (uint256) {
        return policies.bodyEpoch;
    }

    /// @notice Changes when anything that an approval for this action relies on has changed.
    function authorizationEpoch(Actions.Kind kind, uint256 classA, uint256 classB) external view returns (uint256) {
        return PolicyBook.version(policies, kind, 0, classA, classB);
    }

    function rotateBody() external onlyCompany {
        ++policies.bodyEpoch;
        ++policies.authorityEpoch;
        emit EpochChanged(++governanceEpoch);
    }

    function balanceAt(address printer, address holder, uint64 time) external view returns (uint256) {
        _checkTime(time);
        return Voting.at(book.balances[printer][holder], time);
    }

    function _checkTime(uint64 time) private view {
        if (!active) revert Inactive();
        if (time < baseline || time >= block.timestamp || !_cm().validRecordDate(time)) revert InvalidTime();
    }

    function matter(Actions.Kind kind) public pure returns (bytes32) {
        return keccak256(abi.encode(kind));
    }

    function propose(
        Actions.Kind kind,
        bytes calldata data,
        bytes32 document,
        uint64 recordDate,
        uint64 close,
        uint64 deadline
    ) external returns (uint256) {
        return _propose(kind, data, document, recordDate, close, deadline);
    }

    /// @notice Decide a board-only action in one transaction, still recorded as a board decision.
    /// @dev Holder votes, delays and officer confirmation keep the normal path.
    function proposeAndExecute(Actions.Kind kind, bytes calldata data, bytes32 document, uint64 deadline)
        external
        returns (uint256 id)
    {
        id = _propose(kind, data, document, uint64(block.timestamp - 1), uint64(block.timestamp + 1), deadline);
        if (
            _proposals[id].bodyApproval == 0 || tallies[id].length != 0
                || proposalPolicy(id).mode != Actions.Mode.Immediate
        ) revert NotApproved();
        _execute(id, data);
    }

    function _latestRecordDate() private view returns (uint64) {
        CapitalizationManager cm = _cm();
        CapitalizationManager.Phase ph = cm.phase();
        if (ph == CapitalizationManager.Phase.Validating || ph == CapitalizationManager.Phase.Applying) {
            (,, uint64 lockedAt,,) = cm.splits(cm.splitProposal());
            return lockedAt == 0 ? 0 : lockedAt - 1;
        }
        return uint64(block.timestamp - 1);
    }

    function _propose(
        Actions.Kind kind,
        bytes calldata data,
        bytes32 document,
        uint64 recordDate,
        uint64 close,
        uint64 deadline
    ) private returns (uint256 id) {
        _checkTime(recordDate);
        if (block.timestamp - recordDate > MAX_RECORD_AGE) revert InvalidTime();
        // Holder elections remain available during an unfinished pre-write split so a stalled split
        // cannot freeze board replacement.
        if (_cm().phase() != CapitalizationManager.Phase.Idle && (kind != Actions.Kind.ReplaceBody || _cm().wrote())) {
            revert InvalidProposal();
        }
        uint64 checkLatest;
        if (kind == Actions.Kind.ReplaceBody) {
            checkLatest = _latestRecordDate();
            if (recordDate > checkLatest || checkLatest - recordDate > MAX_ELECTION_RECORD_AGE) revert InvalidTime();
        }
        id = ++proposalCount;
        Proposal storage p = _proposals[id];
        uint128 scope;
        bool compound;
        // The limit being amended selects its own policy. A caller cannot supply a different scope.
        (scope, compound, p.classA, p.classB) = Actions.scopes(company, kind, data);
        Actions.Policy memory policy = scopePolicy(kind, scope);
        if (close <= block.timestamp || deadline <= uint256(close) + policy.delay) revert InvalidTime();
        if (data.length == 0 || data.length > 16384 || document == 0) revert InvalidProposal();
        p.kind = kind;
        p.proposer = msg.sender;
        p.target = Actions.target(company, kind, data);
        p.scope = scope;
        p.epoch = PolicyBook.version(policies, kind, scope, p.classA, p.classB);
        p.recordDate = recordDate;
        p.close = close;
        p.deadline = deadline;
        p.document = document;
        p.payloadHash = keccak256(data);
        (, bool holder) =
            Voting.collect(book, tallies[id], policy.requirements, _cm(), matter(kind), recordDate, checkLatest, msg.sender);
        _checkProposer(policy.proposers, holder);
        if (compound) {
            Actions.Kind extraKind = kind == Actions.Kind.Split ? Actions.Kind.ClassCap : Actions.Kind.ReplaceBody;
            Actions.Policy memory extraPolicy = scopePolicy(extraKind, kind == Actions.Kind.Split ? scope : 0);
            (Voting.Requirement[] memory extra, bool extraHolder) = Voting.collect(
                book, tallies[id], extraPolicy.requirements, _cm(), matter(extraKind), recordDate, 0, msg.sender
            );
            if (kind == Actions.Kind.Split) _checkProposer(extraPolicy.proposers, extraHolder);
            policy = Actions.combine(policy, extraPolicy, extra, tallies[id].length, kind == Actions.Kind.Policy);
            if (deadline <= uint256(close) + policy.delay) revert InvalidTime();
        }
        rules[id] = abi.encode(policy);
        bytes32 digest = keccak256(abi.encode(policy, recordDate, close, deadline, msg.sender));
        for (uint256 i; i < tallies[id].length; ++i) {
            digest = keccak256(abi.encode(digest, tallies[id][i].ruleHash));
        }
        p.rulesHash = digest;
        emit Proposed(id, kind, msg.sender, data, document, digest);
        // Proposing is the body's own decision on the exact action, so it needs no second call.
        if (policy.body && msg.sender == company.governingBody()) _approveAsBody(id);
    }

    function _checkProposer(Actions.Proposers who, bool holder) private view {
        bool body = msg.sender == company.governingBody();
        bool officer = company.isGovernanceOfficer(msg.sender);
        if (
            !(
                who == Actions.Proposers.Body
                    ? body
                    : who == Actions.Proposers.Officers
                        ? officer
                        : who == Actions.Proposers.Holders ? holder : body || officer || holder
            )
        ) revert Unauthorized();
    }

    function tally(uint256 id, uint256 requirement)
        external
        view
        returns (uint256 affirmative, uint256 eligible, uint256 scale, bool passed, bytes32 hash)
    {
        Voting.Tally storage t = tallies[id][requirement];
        return (t.affirmative, t.eligible, t.scale, t.passed(), t.ruleHash);
    }

    function proposalPolicy(uint256 id) public view returns (Actions.Policy memory) {
        if (_proposals[id].epoch == 0) revert InvalidProposal();
        return abi.decode(rules[id], (Actions.Policy));
    }

    function state(uint256 id) public view returns (State) {
        Proposal storage p = _proposals[id];
        if (p.epoch == 0) revert InvalidProposal();
        if (p.executed) return State.Executed;
        if (p.cancelled) return State.Cancelled;
        if (p.epoch != PolicyBook.version(policies, p.kind, p.scope, p.classA, p.classB)) return State.Invalidated;
        if (block.timestamp > p.deadline) return State.Expired;
        if (p.passedAt != 0) return State.Approved;
        Actions.Policy memory policy = proposalPolicy(id);
        bool complete = !policy.body || p.bodyApproval != 0;
        if (block.timestamp < p.close && (!complete || tallies[id].length != 0)) return State.Open;
        return complete && _passed(id) ? State.Approved : State.Defeated;
    }

    function approveAsBody(uint256 id) external {
        if (msg.sender != company.governingBody() || !proposalPolicy(id).body) revert Unauthorized();
        State current = state(id);
        if (current != State.Open && current != State.Approved) revert InvalidProposal();
        // Harmless in a batch that proposes and approves, because the proposal already counted.
        if (_proposals[id].bodyApproval != 0) return;
        _approveAsBody(id);
        _finalize(id);
    }

    function _approveAsBody(uint256 id) private {
        _proposals[id].bodyApproval = uint64(block.timestamp);
        emit BodyApproved(id, msg.sender);
    }

    /// @dev Voting power is fixed at the record date and support cannot fall without withdrawal,
    /// so a result that has passed cannot change. Any timelock starts here.
    function _finalize(uint256 id) private {
        Proposal storage p = _proposals[id];
        Actions.Policy memory policy = proposalPolicy(id);
        if (policy.withdrawal || (policy.body && p.bodyApproval == 0) || !_passed(id)) return;
        p.passedAt = uint64(block.timestamp);
    }

    function _passed(uint256 id) private view returns (bool) {
        Voting.Tally[] storage list = tallies[id];
        for (uint256 i; i < list.length; ++i) {
            if (!list[i].passed()) return false;
        }
        return true;
    }

    function consent(uint256 id, uint256[] calldata requirements, bool[] calldata choices) external {
        if (requirements.length == 0 || requirements.length != choices.length || requirements.length > 8) {
            revert InvalidConsent();
        }
        for (uint256 i; i < choices.length; ++i) {
            _record(id, requirements[i], msg.sender, choices[i]);
        }
        _finalize(id);
    }

    function _record(uint256 id, uint256 requirement, address voter, bool support) private {
        if (state(id) != State.Open || requirement >= tallies[id].length) revert InvalidConsent();
        if (participation[id][requirement][voter] != Participation.None) revert AlreadyParticipated();
        Voting.Tally storage t = tallies[id][requirement];
        uint256 weight = Voting.weight(book, t, voter, _proposals[id].recordDate);
        if (weight == 0 || voter == address(0)) revert NotEligible();
        if (support) t.affirmative += weight;
        Participation choice = support ? Participation.For : Participation.Against;
        participation[id][requirement][voter] = choice;
        emit ConsentRecorded(id, requirement, voter, choice, weight);
    }

    function withdraw(uint256 id, uint256 requirement) external {
        if (state(id) != State.Open || !proposalPolicy(id).withdrawal) revert InvalidConsent();
        Participation previous = participation[id][requirement][msg.sender];
        if (previous != Participation.For && previous != Participation.Against) revert InvalidConsent();
        Voting.Tally storage t = tallies[id][requirement];
        uint256 weight = Voting.weight(book, t, msg.sender, _proposals[id].recordDate);
        if (previous == Participation.For) t.affirmative -= weight;
        participation[id][requirement][msg.sender] = Participation.Withdrawn;
        emit ConsentRecorded(id, requirement, msg.sender, Participation.Withdrawn, weight);
    }

    function invalidateNonce() external {
        emit NonceChanged(msg.sender, ++nonces[msg.sender]);
    }

    function consentDigest(uint256 id, Consent calldata c) public view returns (bytes32) {
        Proposal storage p = _proposals[id];
        return _hashTypedDataV4(
            keccak256(
                abi.encode(
                    CONSENT_TYPEHASH,
                    address(company),
                    c.voter,
                    p.epoch,
                    id,
                    p.kind,
                    p.target,
                    uint256(0),
                    p.payloadHash,
                    p.document,
                    p.rulesHash,
                    c.requirement,
                    c.support,
                    c.nonce,
                    c.expiry
                )
            )
        );
    }

    function submitConsents(uint256 id, Consent[] calldata batch) external {
        if (batch.length == 0 || batch.length > 32) revert InvalidConsent();
        for (uint256 i; i < batch.length; ++i) {
            Consent calldata c = batch[i];
            if (
                c.expiry == 0 || block.timestamp > c.expiry || c.nonce != nonces[c.voter]
                    || !SignatureChecker.isValidSignatureNow(c.voter, consentDigest(id, c), c.signature)
            ) revert InvalidConsent();
            emit NonceChanged(c.voter, ++nonces[c.voter]);
            _record(id, c.requirement, c.voter, c.support);
        }
        // Only after the whole batch, so passing midway cannot reject the remaining consents.
        _finalize(id);
    }

    function cancel(uint256 id) external {
        Proposal storage p = _proposals[id];
        Actions.Policy memory policy = proposalPolicy(id);
        State current = state(id);
        bool byBody = policy.bodyCancel && msg.sender == company.governingBody();
        bool byProposer = policy.proposerCancel && msg.sender == p.proposer;
        if (
            !(current == State.Open && (byBody || byProposer))
                && !(current == State.Approved && byBody && policy.mode == Actions.Mode.OfficerConfirmed)
        ) revert Unauthorized();
        p.cancelled = true;
        emit Cancelled(id);
    }

    function execute(uint256 id, bytes calldata data) external {
        _execute(id, data);
    }

    function _execute(uint256 id, bytes calldata data) private {
        Proposal storage p = _proposals[id];
        if (
            state(id) != State.Approved
                || (
                    _cm().phase() != CapitalizationManager.Phase.Idle
                        && (p.kind != Actions.Kind.ReplaceBody || _cm().wrote())
                )
        ) revert NotApproved();
        if (keccak256(data) != p.payloadHash || Actions.target(company, p.kind, data) != p.target) {
            revert InvalidProposal();
        }
        Actions.Policy memory policy = proposalPolicy(id);
        uint256 finalAt = tallies[id].length == 0 ? p.bodyApproval : p.passedAt != 0 ? p.passedAt : p.close;
        if (block.timestamp < finalAt + policy.delay) revert InvalidTime();
        if (policy.mode == Actions.Mode.OfficerConfirmed && !company.isGovernanceOfficer(msg.sender)) {
            revert Unauthorized();
        }
        p.executed = true;
        Actions.Kind kind = p.kind;
        if (kind == Actions.Kind.Policy) {
            PolicyBook.change(policies, data, governanceEpoch);
        } else {
            // One-use printer approvals expire with the coarse epoch. Elections and standing
            // permissions expire with the same counters as this proposal.
            Actions.execute(
                company,
                book,
                kind,
                data,
                id,
                p.deadline,
                kind == Actions.Kind.CreatePrinter ? governanceEpoch : p.epoch
            );
        }
        if (PolicyBook.invalidate(policies, kind, p.scope, p.classA, p.classB)) {
            emit EpochChanged(++governanceEpoch);
        }
        emit Executed(id, msg.sender);
    }
}
