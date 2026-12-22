// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {CapitalizationManager} from "./CapitalizationManager.sol";
import {CompanyModule} from "./governance/CompanyModule.sol";
import {CorporateActions as Actions} from "./governance/CorporateActions.sol";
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

    uint64 public baseline;
    uint256 public governanceEpoch;
    uint256 public proposalCount;
    Voting.Book private book;
    mapping(Actions.Kind => mapping(uint128 => bytes)) private policies;
    mapping(uint256 => Proposal) public proposals;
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
    }

    function setMembership(address printer, uint256 c, uint256 s) external onlyCapitalization {
        Voting.membership(book, printer, c, s);
        if (active && book.printers.length > 32) revert Voting.TooManyPrinters();
    }

    function setInitialRate(Voting.Rate calldata rate) external configuring {
        Voting.setRate(book, rate, _cm());
    }

    function setInitialPolicy(Actions.Kind kind, Actions.Policy calldata policy) external configuring {
        _setPolicy(kind, 0, policy);
    }

    function setInitialScopePolicy(Actions.Kind kind, uint128 scope, Actions.Policy calldata policy)
        external
        configuring
    {
        if (scope == 0) revert InvalidConfiguration();
        _setPolicy(kind, scope, policy);
    }

    function _setPolicy(Actions.Kind kind, uint128 scope, Actions.Policy memory policy) private {
        if (scope != 0 && kind != Actions.Kind.ClassCap && kind != Actions.Kind.SeriesCap && kind != Actions.Kind.Split)
        {
            revert InvalidConfiguration();
        }
        Actions.validate(kind, policy);
        bytes32 old = keccak256(policies[kind][scope]);
        policies[kind][scope] = abi.encode(policy);
        emit PolicyChanged(kind, scope, old, keccak256(policies[kind][scope]), governanceEpoch);
    }

    function policyFor(Actions.Kind kind) public view returns (Actions.Policy memory) {
        return scopePolicy(kind, 0);
    }

    function scopePolicy(Actions.Kind kind, uint128 scope) public view returns (Actions.Policy memory) {
        if (policies[kind][scope].length == 0) scope = 0;
        if (policies[kind][scope].length == 0) revert InvalidConfiguration();
        return abi.decode(policies[kind][scope], (Actions.Policy));
    }

    function _initializeModule() internal override {
        __EIP712_init("cyberCORPs Governance", "1");
    }

    function _activate() internal override {
        if (book.defaultCount != _cm().declaredClasses() || book.printers.length > 32) revert InvalidConfiguration();
        // Missing policies disable their action. An issuer must always have a way to amend policy
        // and elect a successor without relying on the incumbent body or an officer.
        policyFor(Actions.Kind.ReplaceBody);
        policyFor(Actions.Kind.Policy);
        policyFor(Actions.Kind.ClassCap);
        baseline = uint64(block.timestamp);
        governanceEpoch = 1;
    }

    function rotateBody() external onlyCompany {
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
    ) external returns (uint256 id) {
        _checkTime(recordDate);
        // The limit being amended selects its own policy. A caller cannot supply a different scope.
        if (_cm().phase() != CapitalizationManager.Phase.Idle) revert InvalidProposal();
        uint128 scope;
        bool compound;
        if (kind == Actions.Kind.Split) {
            CapitalizationManager.SplitTerms memory terms = abi.decode(data, (CapitalizationManager.SplitTerms));
            scope = terms.classId;
            compound = terms.newStatus != CapitalizationManager.Status.Undeclared;
        }
        if (kind == Actions.Kind.ClassCap || kind == Actions.Kind.SeriesCap) {
            Actions.Limit memory limit = abi.decode(data, (Actions.Limit));
            scope = limit.id;
            if (scope == 0) revert InvalidConfiguration();
        }
        Actions.Policy memory policy = scopePolicy(kind, scope);
        if (close <= block.timestamp || deadline <= uint256(close) + policy.delay) revert InvalidTime();
        if (data.length == 0 || data.length > 16384 || document == 0) revert InvalidProposal();
        id = ++proposalCount;
        Proposal storage p = proposals[id];
        p.kind = kind;
        p.proposer = msg.sender;
        p.target = Actions.target(company, kind, data);
        p.epoch = governanceEpoch;
        p.recordDate = recordDate;
        p.close = close;
        p.deadline = deadline;
        p.document = document;
        p.payloadHash = keccak256(data);
        (, bool holder) = _collect(id, kind, policy.requirements, recordDate);
        _checkProposer(policy.proposers, holder);
        if (compound) {
            Actions.Policy memory cap = scopePolicy(Actions.Kind.ClassCap, scope);
            (Voting.Requirement[] memory extra, bool capHolder) =
                _collect(id, Actions.Kind.ClassCap, cap.requirements, recordDate);
            _checkProposer(cap.proposers, capHolder);
            // Neither constituent approval can be weakened by combining it with a split.
            if (policy.withdrawal != cap.withdrawal && policy.requirements.length != 0 && cap.requirements.length != 0)
            {
                revert InvalidConfiguration();
            }
            if (policy.requirements.length == 0) policy.withdrawal = cap.withdrawal;
            policy.body = policy.body || cap.body;
            policy.proposerCancel = policy.proposerCancel && cap.proposerCancel;
            policy.bodyCancel = policy.bodyCancel && cap.bodyCancel;
            if (cap.delay > policy.delay) policy.delay = cap.delay;
            if (cap.mode > policy.mode) policy.mode = cap.mode;
            if (deadline <= uint256(close) + policy.delay) revert InvalidTime();
            uint256 primary = policy.requirements.length;
            Voting.Requirement[] memory combined = new Voting.Requirement[](tallies[id].length);
            if (combined.length > 8) revert InvalidConfiguration();
            for (uint256 i; i < primary; ++i) {
                combined[i] = policy.requirements[i];
            }
            for (uint256 i = primary; i < combined.length; ++i) {
                combined[i] = extra[i - primary];
            }
            policy.requirements = combined;
        }
        rules[id] = abi.encode(policy);
        bytes32 digest = keccak256(abi.encode(policy, recordDate, close, deadline, msg.sender));
        for (uint256 i; i < tallies[id].length; ++i) {
            digest = keccak256(abi.encode(digest, tallies[id][i].ruleHash));
        }
        p.rulesHash = digest;
        emit Proposed(id, kind, msg.sender, data, document, digest);
    }

    function _collect(uint256 id, Actions.Kind kind, Voting.Requirement[] memory reqs, uint64 recordDate)
        private
        returns (Voting.Requirement[] memory extra, bool holder)
    {
        uint256 added;
        extra = new Voting.Requirement[](reqs.length);
        for (uint256 i; i < reqs.length; ++i) {
            Voting.Tally storage t = tallies[id].push();
            Voting.snapshot(book, t, reqs[i], _cm(), matter(kind), recordDate);
            if (Voting.weight(book, t, msg.sender, recordDate) != 0) holder = true;
            bool duplicate;
            for (uint256 j; j + 1 < tallies[id].length; ++j) {
                if (t.ruleHash == tallies[id][j].ruleHash) duplicate = true;
            }
            if (duplicate) tallies[id].pop();
            else extra[added++] = reqs[i];
        }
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
        if (proposals[id].epoch == 0) revert InvalidProposal();
        return abi.decode(rules[id], (Actions.Policy));
    }

    function state(uint256 id) public view returns (State) {
        Proposal storage p = proposals[id];
        if (p.epoch == 0) revert InvalidProposal();
        if (p.executed) return State.Executed;
        if (p.cancelled) return State.Cancelled;
        if (p.epoch != governanceEpoch) return State.Invalidated;
        if (block.timestamp > p.deadline) return State.Expired;
        Actions.Policy memory policy = proposalPolicy(id);
        bool complete = !policy.body || p.bodyApproval != 0;
        if (block.timestamp < p.close && (!complete || tallies[id].length != 0)) return State.Open;
        if (!complete) return State.Defeated;
        for (uint256 i; i < tallies[id].length; ++i) {
            if (!tallies[id][i].passed()) return State.Defeated;
        }
        return State.Approved;
    }

    function approveAsBody(uint256 id) external {
        if (msg.sender != company.governingBody() || !proposalPolicy(id).body) revert Unauthorized();
        if (state(id) != State.Open || proposals[id].bodyApproval != 0) revert InvalidProposal();
        proposals[id].bodyApproval = uint64(block.timestamp);
        emit BodyApproved(id, msg.sender);
    }

    function consent(uint256 id, uint256[] calldata requirements, bool[] calldata choices) external {
        if (requirements.length == 0 || requirements.length != choices.length || requirements.length > 8) {
            revert InvalidConsent();
        }
        for (uint256 i; i < choices.length; ++i) {
            _record(id, requirements[i], msg.sender, choices[i]);
        }
    }

    function _record(uint256 id, uint256 requirement, address voter, bool support) private {
        if (state(id) != State.Open || requirement >= tallies[id].length) revert InvalidConsent();
        if (participation[id][requirement][voter] != Participation.None) revert AlreadyParticipated();
        Voting.Tally storage t = tallies[id][requirement];
        uint256 weight = Voting.weight(book, t, voter, proposals[id].recordDate);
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
        uint256 weight = Voting.weight(book, t, msg.sender, proposals[id].recordDate);
        if (previous == Participation.For) t.affirmative -= weight;
        participation[id][requirement][msg.sender] = Participation.Withdrawn;
        emit ConsentRecorded(id, requirement, msg.sender, Participation.Withdrawn, weight);
    }

    function invalidateNonce() external {
        emit NonceChanged(msg.sender, ++nonces[msg.sender]);
    }

    function consentDigest(uint256 id, Consent calldata c) public view returns (bytes32) {
        Proposal storage p = proposals[id];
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
    }

    function cancel(uint256 id) external {
        Proposal storage p = proposals[id];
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
        Proposal storage p = proposals[id];
        if (state(id) != State.Approved || _cm().phase() != CapitalizationManager.Phase.Idle) revert NotApproved();
        if (keccak256(data) != p.payloadHash || Actions.target(company, p.kind, data) != p.target) {
            revert InvalidProposal();
        }
        Actions.Policy memory policy = proposalPolicy(id);
        uint256 finalAt = tallies[id].length == 0 ? p.bodyApproval : p.close;
        if (block.timestamp < finalAt + policy.delay) revert InvalidTime();
        if (policy.mode == Actions.Mode.OfficerConfirmed && !company.isGovernanceOfficer(msg.sender)) {
            revert Unauthorized();
        }
        p.executed = true;
        if (p.kind == Actions.Kind.Policy) {
            (Actions.Kind kind, uint128 scope, Actions.Policy memory next) =
                abi.decode(data, (Actions.Kind, uint128, Actions.Policy));
            _setPolicy(kind, scope, next);
        } else {
            Actions.execute(company, book, p.kind, data, id, p.deadline, p.epoch);
        }
        if (
            p.kind != Actions.Kind.ClassCap && p.kind != Actions.Kind.SeriesCap && p.kind != Actions.Kind.CreatePrinter
                && p.kind != Actions.Kind.ReplaceBody
        ) {
            emit EpochChanged(++governanceEpoch);
        }
        emit Executed(id, msg.sender);
    }
}
