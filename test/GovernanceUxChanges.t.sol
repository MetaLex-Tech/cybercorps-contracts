// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {CapitalizationManager as Cap} from "../src/CapitalizationManager.sol";
import {CyberCorp} from "../src/CyberCorp.sol";
import {CompanyOfficer, CyberCertData, SecurityClass, SecuritySeries} from "../src/CyberCorpConstants.sol";
import {CyberCorpSingleFactory} from "../src/CyberCorpSingleFactory.sol";
import {GovernanceManager as Gov} from "../src/GovernanceManager.sol";
import {IssuanceManager} from "../src/IssuanceManager.sol";
import {RoundManager} from "../src/RoundManager.sol";
import {RoundManagerFactory} from "../src/RoundManagerFactory.sol";
import {CompanyGovernance} from "../src/governance/CompanyGovernance.sol";
import {CapitalizationManagerFactory, GovernanceManagerFactory} from "../src/governance/CompanyModuleFactory.sol";
import {CorporateActions as Actions} from "../src/governance/CorporateActions.sol";
import {GovernanceLens as Lens} from "../src/governance/GovernanceLens.sol";
import {GovernedFormation as Formation} from "../src/governance/GovernedFormation.sol";
import {PolicyBook} from "../src/governance/PolicyBook.sol";
import {PrinterRegistration} from "../src/governance/PrinterRegistration.sol";
import {RoundGovernance} from "../src/governance/RoundGovernance.sol";
import {RoundTargets} from "../src/governance/RoundTargets.sol";
import {Voting} from "../src/governance/Voting.sol";
import {EIP712Lib} from "../src/libs/EIP712Lib.sol";
import {Round, RoundType} from "../src/libs/RoundLib.sol";
import {BorgAuth} from "../src/libs/auth.sol";
import {IssuanceManagerStorage} from "../src/storage/IssuanceManagerStorage.sol";
import {RoundManagerStorage} from "../src/storage/RoundManagerStorage.sol";
import {MinimumRaiseFixture} from "./RoundManagerMinimumRaiseTest.t.sol";
import {IERC1271} from "openzeppelin-contracts/interfaces/IERC1271.sol";
import {ECDSA} from "openzeppelin-contracts/utils/cryptography/ECDSA.sol";

contract BoardWallet is IERC1271 {
    address private immutable signer;

    constructor(address s) {
        signer = s;
    }

    function isValidSignature(bytes32 digest, bytes calldata sig) external view returns (bytes4) {
        return ECDSA.recover(digest, sig) == signer ? IERC1271.isValidSignature.selector : bytes4(0xffffffff);
    }
}

contract NoReceiver {}

/// @notice Acceptance cases U1 to U9 in notes/ai/tasks/corporate-governance-constraints-review.md
contract GovernanceUxChangesTest is MinimumRaiseFixture {
    CyberCorp issuer;
    IssuanceManager im;
    Cap cm;
    Gov gm;
    Lens lens;
    address board;
    uint256 boardKey;
    uint64 cutoff;
    bytes32 constant DOC = keccak256("board minutes");

    function setUp() public {
        _deployFixture(address(0));
        (board, boardKey) = makeAddrAndKey("board");
        lens = new Lens();
        vm.prank(owner);
        RoundManagerFactory(rmFactory).setWhitelistedToken(address(paymentToken), true);
    }

    // ---- helpers ----

    function _requirement(bytes32 group, uint128 classId) internal pure returns (Voting.Requirement memory) {
        Voting.Scope[] memory scopes = new Voting.Scope[](1);
        scopes[0] = Voting.Scope(false, classId);
        return Voting.Requirement(group, scopes, Voting.Basis.Direct, 0, 1, 2, true);
    }

    function _rule(bool body, bool holders) internal pure returns (Actions.Policy memory p) {
        p.body = body;
        p.proposers = body ? Actions.Proposers.AnyAuthorized : Actions.Proposers.Holders;
        if (holders) {
            p.requirements = new Voting.Requirement[](1);
            p.requirements[0] = _requirement("common", 1);
        }
    }

    function _founder(address who, uint256 units) internal pure returns (Formation.Founder memory f) {
        f.recipient = who;
        f.details.unitsRepresented = units;
    }

    function _company(bytes32 salt) internal view returns (Formation.Company memory) {
        return Formation.Company(
            salt, "UxCo", "Corp", "DE", "office", "forum", corpOwner, CompanyOfficer(corpOwner, "Officer", "", "CEO")
        );
    }

    /// Two classes, one printer each. Board-only rules except elections and class 2's cap.
    function _config(address body) internal returns (Formation.Config memory cfg) {
        cfg.references = [address(new Cap()), address(new Gov())];
        cfg.factories = [
            address(new CapitalizationManagerFactory(owner, cfg.references[0])),
            address(new GovernanceManagerFactory(owner, cfg.references[1]))
        ];
        cfg.body = body;
        cfg.deadline = uint64(block.timestamp + 1 days);
        cfg.classes = new Formation.Class[](2);
        cfg.printers = new Formation.Printer[](2);
        cfg.rates = new Voting.Rate[](2);
        for (uint128 i = 1; i <= 2; ++i) {
            cfg.classes[i - 1] = Formation.Class(
                Actions.ClassTerms(i, SecurityClass.CommonStock, "", address(0), ""), Cap.Status.Capped, 100_000 ether
            );
            cfg.printers[i - 1] = Formation.Printer(
                i,
                0,
                CyberCertData(
                    "Common", "COM", "", SecurityClass.CommonStock, SecuritySeries.NA, address(0), "", new string[](0)
                )
            );
            cfg.rates[i - 1] = Voting.Rate(Voting.Scope(false, i), 0, 0, 1, 1);
        }
        cfg.policies = new Formation.Rule[](8);
        cfg.policies[0] = Formation.Rule(Actions.Kind.ReplaceBody, 0, _rule(false, true));
        cfg.policies[1] = Formation.Rule(Actions.Kind.Policy, 0, _rule(true, false));
        cfg.policies[2] = Formation.Rule(Actions.Kind.ClassCap, 0, _rule(true, false));
        cfg.policies[3] = Formation.Rule(Actions.Kind.ClassCap, 2, _rule(true, true));
        cfg.policies[4] = Formation.Rule(Actions.Kind.Split, 0, _rule(true, false));
        cfg.policies[5] = Formation.Rule(Actions.Kind.UpdateClass, 0, _rule(true, false));
        cfg.policies[6] = Formation.Rule(Actions.Kind.PreapproveCertificates, 0, _rule(true, false));
        cfg.policies[7] = Formation.Rule(Actions.Kind.DefineSeries, 0, _rule(true, false));
        cfg.founders = new Formation.Founder[](2);
        cfg.founders[0] = _founder(investors[0], 60 ether);
        cfg.founders[1] = _founder(investors[1], 40 ether);
    }

    function _bind(address company) internal {
        issuer = CyberCorp(company);
        corp = company;
        roundManager = issuer.roundManager();
        im = IssuanceManager(issuer.issuanceManager());
        cm = Cap(issuer.capitalizationManager());
        gm = Gov(issuer.governanceManager());
        cutoff = uint64(block.timestamp);
    }

    function _deploy(Formation.Company memory c, Formation.Config memory cfg, bytes memory acceptance) internal {
        vm.prank(corpOwner);
        (address company,,,,) = corpFactory.deployGovernedCyberCorp(c, abi.encode(cfg), acceptance);
        _bind(company);
    }

    function _refuse(Formation.Company memory c, Formation.Config memory cfg, bytes memory acceptance, bytes4 error)
        internal
    {
        vm.prank(corpOwner);
        vm.expectRevert(error);
        corpFactory.deployGovernedCyberCorp(c, abi.encode(cfg), acceptance);
    }

    /// The founding officer is the board.
    function _founderControlled() internal {
        board = corpOwner;
        _deploy(_company("solo"), _config(corpOwner), "");
        vm.warp(cutoff + 2);
    }

    function _accept(Formation.Company memory c, Formation.Config memory cfg, address factory, uint256 key)
        internal
        view
        returns (bytes memory)
    {
        bytes32 configuration = keccak256(abi.encode(cfg));
        address company = CyberCorpSingleFactory(corpFactory.cyberCorpSingleFactory()).computeCyberCorpSingleAddress(
            corpFactory.computeDeploymentSalt(c, configuration), address(corpFactory)
        );
        bytes32 message = keccak256(
            abi.encode(
                Formation.ACCEPTANCE_TYPEHASH,
                company,
                keccak256(bytes(c.name)),
                corpOwner,
                cfg.body,
                configuration,
                cfg.deadline
            )
        );
        return _sig(key, EIP712Lib.hashTypedData("cyberCORPs Formation", "1", factory, message));
    }

    function _sig(uint256 key, bytes32 digest) internal pure returns (bytes memory) {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(key, digest);
        return abi.encodePacked(r, s, v);
    }

    function _open(address who, Actions.Kind kind, bytes memory data) internal returns (uint256) {
        vm.prank(who);
        return gm.propose(kind, data, DOC, cutoff, uint64(block.timestamp + 100), uint64(block.timestamp + 5000));
    }

    function _now(Actions.Kind kind, bytes memory data) internal returns (uint256) {
        vm.prank(board);
        return gm.proposeAndExecute(kind, data, DOC, uint64(block.timestamp + 5000));
    }

    function _refuseNow(address who, Actions.Kind kind, bytes memory data, bytes4 error) internal {
        vm.prank(who);
        vm.expectRevert(error);
        gm.proposeAndExecute(kind, data, DOC, uint64(block.timestamp + 5000));
    }

    function _vote(uint256 id, uint256 who) internal {
        vm.prank(investors[who]);
        gm.consent(id, new uint256[](1), _yes());
    }

    function _yes() internal pure returns (bool[] memory c) {
        c = new bool[](1);
        c[0] = true;
    }

    function _limit(uint128 id, uint256 amount) internal pure returns (bytes memory) {
        return abi.encode(Actions.Limit(id, Cap.Status.Capped, amount));
    }

    function _changes(Actions.Kind a, Actions.Policy memory pa, Actions.Kind b, Actions.Policy memory pb)
        internal
        pure
        returns (bytes memory)
    {
        Actions.PolicyChange[] memory list = new Actions.PolicyChange[](2);
        list[0] = Actions.PolicyChange(a, 0, pa);
        list[1] = Actions.PolicyChange(b, 0, pb);
        return abi.encode(list);
    }

    function _setRule(Actions.Kind kind, uint128 scope, Actions.Policy memory p) internal {
        Actions.PolicyChange[] memory list = new Actions.PolicyChange[](1);
        list[0] = Actions.PolicyChange(kind, scope, p);
        _now(Actions.Kind.Policy, abi.encode(list));
    }

    function _is(uint256 id, Gov.State s) internal view {
        assertEq(uint256(gm.state(id)), uint256(s));
    }

    // ---- U1 activation ----

    function test_U1_officerBoardLaunchesInOneTransaction() public {
        _deploy(_company("a"), _config(corpOwner), "");
        assertTrue(issuer.governanceActive());
        assertFalse(issuer.formationPending());
        assertEq(issuer.governingBody(), corpOwner);
        (,, uint256 outstanding,) = cm.classCaps(1);
        assertEq(outstanding, 100 ether);
        vm.warp(cutoff + 1);
        assertEq(gm.balanceAt(im.printers(0), investors[0], cutoff), 60 ether);
    }

    function test_U1_signedBoardLaunchesInOneTransaction() public {
        Formation.Config memory cfg = _config(board);
        _deploy(_company("eoa"), cfg, _accept(_company("eoa"), cfg, address(corpFactory), boardKey));
        assertEq(issuer.governingBody(), board);
        cfg.body = address(new BoardWallet(board));
        _deploy(_company("safe"), cfg, _accept(_company("safe"), cfg, address(corpFactory), boardKey));
        assertEq(issuer.governingBody(), cfg.body);
    }

    function test_U1_refusesAcceptanceForAnythingElse() public {
        Formation.Company memory c = _company("x");
        Formation.Config memory cfg = _config(board);
        bytes memory good = _accept(c, cfg, address(corpFactory), boardKey);
        bytes4 bad = CompanyGovernance.InvalidAcceptance.selector;
        _refuse(c, cfg, _accept(c, cfg, address(corpFactory), corpOwnerPrivKey), bad);
        _refuse(c, cfg, _accept(c, cfg, address(0xBEEF), boardKey), bad);
        _refuse(c, cfg, hex"01", bad);
        _refuse(_company("other"), cfg, good, bad);
        cfg.classes[0].authorized += 1;
        _refuse(c, cfg, good, bad);
        cfg.classes[0].authorized -= 1;
        uint256 chain = 31337; // Not block.chainid, which via-IR may re-read after the change
        vm.chainId(chain + 1);
        _refuse(c, cfg, good, bad);
        vm.chainId(chain);
        // via-IR may re-read block.timestamp after a warp, so use the cheatcode
        uint256 start = vm.getBlockTimestamp();
        vm.warp(cfg.deadline);
        _refuse(c, cfg, good, CompanyGovernance.InvalidSetup.selector);
        vm.warp(start);
        _deploy(c, cfg, good);
        assertTrue(issuer.governanceActive());
    }

    function test_U1_unsignedBoardStaysPending() public {
        _deploy(_company("wait"), _config(board), "");
        assertTrue(issuer.formationPending());
        (,, uint256 outstanding,) = cm.classCaps(1);
        assertEq(outstanding, 0);
        (, bytes32 hash,) = issuer.pendingGoverningBody();
        vm.prank(board);
        issuer.acceptGoverningBody(hash);
        assertTrue(issuer.governanceActive());
    }

    // ---- U2 one-step board actions ----

    function test_U2_boardOnlyActionInOneTransaction() public {
        _founderControlled();
        uint256 id = _now(Actions.Kind.ClassCap, _limit(1, 500 ether));
        (, uint256 authorized,,) = cm.classCaps(1);
        assertEq(authorized, 500 ether);
        _is(id, Gov.State.Executed);
        assertEq(gm.proposals(id).bodyApproval, block.timestamp);
        assertEq(gm.proposals(id).document, DOC);
    }

    function test_U2_proposalIsApprovalOnlyForTheBoard() public {
        _founderControlled();
        uint256 id = _open(board, Actions.Kind.ClassCap, _limit(2, 7 ether));
        assertEq(gm.proposals(id).bodyApproval, block.timestamp);
        // Older clients that still approve separately keep working.
        vm.prank(board);
        gm.approveAsBody(id);
        id = _open(investors[0], Actions.Kind.ClassCap, _limit(2, 7 ether));
        assertEq(gm.proposals(id).bodyApproval, 0);
        vm.prank(investors[0]);
        vm.expectRevert();
        gm.approveAsBody(id);
    }

    function test_U2_oneStepRefusals() public {
        // A board that is not an officer, so the two roles can be told apart.
        Formation.Config memory cfg = _config(board);
        _deploy(_company("sep"), cfg, _accept(_company("sep"), cfg, address(corpFactory), boardKey));
        vm.warp(cutoff + 2);
        bytes4 no = Gov.NotApproved.selector;
        _refuseNow(corpOwner, Actions.Kind.ClassCap, _limit(1, 5 ether), no);
        _refuseNow(board, Actions.Kind.ClassCap, _limit(2, 5 ether), no);
        // A split cannot avoid the class 2 cap rule, which needs holders.
        _refuseNow(board, Actions.Kind.Split, abi.encode(Cap.SplitTerms(2, 2, 1, Cap.Status.Capped, 9 ether)), no);
        Actions.Policy memory p = _rule(true, false);
        p.mode = Actions.Mode.OfficerConfirmed;
        _setRule(Actions.Kind.ClassCap, 0, p);
        _refuseNow(board, Actions.Kind.ClassCap, _limit(1, 5 ether), no);
        p.mode = Actions.Mode.Timelock;
        p.delay = 60;
        _setRule(Actions.Kind.ClassCap, 0, p);
        _refuseNow(board, Actions.Kind.ClassCap, _limit(1, 5 ether), no);
        assertEq(cm.registered(), 2);
    }

    // ---- U3 early finality ----

    function test_U3_passesEarlyAndTimelockRunsFromPassage() public {
        _founderControlled();
        Actions.Policy memory p = _rule(true, true);
        p.mode = Actions.Mode.Timelock;
        p.delay = 20;
        _setRule(Actions.Kind.ClassCap, 2, p);
        bytes memory data = _limit(2, 5 ether);
        uint256 id = _open(investors[0], Actions.Kind.ClassCap, data);
        _vote(id, 0);
        _is(id, Gov.State.Open); // The board has not approved
        vm.warp(block.timestamp + 10);
        vm.prank(board);
        gm.approveAsBody(id);
        _is(id, Gov.State.Approved);
        uint256 passed = vm.getBlockTimestamp();
        assertEq(gm.proposals(id).passedAt, passed);
        vm.prank(investors[1]);
        vm.expectRevert(Gov.InvalidConsent.selector);
        gm.consent(id, new uint256[](1), _yes());
        vm.warp(passed + 19);
        vm.expectRevert(Gov.InvalidTime.selector);
        gm.execute(id, data);
        vm.warp(passed + 20);
        gm.execute(id, data);
        assertLt(block.timestamp, gm.proposals(id).close);
    }

    function test_U3_withdrawableVoteStillWaits() public {
        _founderControlled();
        Actions.Policy memory p = _rule(true, true);
        p.withdrawal = true;
        _setRule(Actions.Kind.ClassCap, 2, p);
        bytes memory data = _limit(2, 5 ether);
        uint256 id = _open(board, Actions.Kind.ClassCap, data);
        _vote(id, 0);
        _is(id, Gov.State.Open);
        vm.expectRevert(Gov.NotApproved.selector);
        gm.execute(id, data);
        vm.prank(investors[0]);
        gm.withdraw(id, 0);
        vm.warp(gm.proposals(id).close);
        _is(id, Gov.State.Defeated);
    }

    function test_U3_batchPassingMidwayRecordsEveryConsent() public {
        _founderControlled();
        uint256 id = _open(board, Actions.Kind.ClassCap, _limit(2, 5 ether));
        Gov.Consent[] memory batch = new Gov.Consent[](2);
        for (uint256 i; i < 2; ++i) {
            batch[i] = Gov.Consent(investors[i], 0, true, 0, uint64(block.timestamp + 50), "");
            batch[i].signature = _sig(investorKeys[i], gm.consentDigest(id, batch[i]));
        }
        gm.submitConsents(id, batch);
        (uint256 yes, uint256 eligible,,,) = gm.tally(id, 0);
        assertEq(yes, eligible);
        _is(id, Gov.State.Approved);
    }

    function test_U3_electionCanFinishEarly() public {
        _founderControlled();
        address next = makeAddr("next board");
        uint256 id = _open(investors[1], Actions.Kind.ReplaceBody, abi.encode(next));
        _vote(id, 1);
        _is(id, Gov.State.Open);
        _vote(id, 0);
        gm.execute(id, abi.encode(next));
        (, bytes32 hash,) = issuer.pendingGoverningBody();
        vm.prank(next);
        issuer.acceptGoverningBody(hash);
        assertEq(issuer.governingBody(), next);
    }

    // ---- U4 several rules together ----

    function test_U4_changesSeveralRulesInOneApproval() public {
        _founderControlled();
        uint256 epoch = gm.governanceEpoch();
        Actions.Policy memory both = _rule(true, true);
        _now(Actions.Kind.Policy, _changes(Actions.Kind.ClassCap, both, Actions.Kind.Policy, both));
        assertEq(gm.governanceEpoch(), epoch + 1);
        assertEq(gm.policyFor(Actions.Kind.ClassCap).requirements.length, 1);
        assertEq(gm.policyFor(Actions.Kind.Policy).requirements.length, 1);
        // The new rule for changing rules now applies.
        _refuseNow(
            board,
            Actions.Kind.Policy,
            _changes(Actions.Kind.ClassCap, _rule(true, false), Actions.Kind.Policy, _rule(true, false)),
            Gov.NotApproved.selector
        );
    }

    function test_U4_refusesEmptyDuplicateAndPartlyInvalidLists() public {
        _founderControlled();
        Actions.Policy memory ok = _rule(true, true);
        Actions.Policy memory none;
        bytes4 bad = PolicyBook.InvalidConfiguration.selector;
        _refuseNow(board, Actions.Kind.Policy, abi.encode(new Actions.PolicyChange[](0)), bad);
        _refuseNow(board, Actions.Kind.Policy, _changes(Actions.Kind.Split, ok, Actions.Kind.Split, ok), bad);
        _refuseNow(
            board,
            Actions.Kind.Policy,
            _changes(Actions.Kind.Split, ok, Actions.Kind.UpdateClass, none),
            Actions.BadAction.selector
        );
        assertEq(gm.policyFor(Actions.Kind.Split).requirements.length, 0);
    }

    // ---- U5 narrow cancellation ----

    function test_U5_onlyAffectedProposalsAreCancelled() public {
        _founderControlled();
        uint256 cap1 = _open(corpOwner, Actions.Kind.ClassCap, _limit(1, 900 ether));
        uint256 cap2 = _open(corpOwner, Actions.Kind.ClassCap, _limit(2, 900 ether));
        uint256 rules = _open(
            corpOwner,
            Actions.Kind.Policy,
            _changes(Actions.Kind.UpdateClass, _rule(true, true), Actions.Kind.DefineClass, _rule(true, true))
        );
        uint256 split2 =
            _open(corpOwner, Actions.Kind.Split, abi.encode(Cap.SplitTerms(2, 2, 1, Cap.Status.Undeclared, 0)));
        _now(
            Actions.Kind.UpdateClass, abi.encode(Actions.ClassTerms(1, SecurityClass.CommonStock, "v2", address(0), ""))
        );
        _is(cap1, Gov.State.Invalidated);
        _is(cap2, Gov.State.Open);
        _is(rules, Gov.State.Approved);
        // Changing the cap rule cancels cap votes, competing rule votes, and splits that can carry a cap.
        _setRule(Actions.Kind.ClassCap, 0, _rule(true, true));
        _is(cap2, Gov.State.Invalidated);
        _is(rules, Gov.State.Invalidated);
        _is(split2, Gov.State.Invalidated);
    }

    function test_U5_splitCancelsSameClassVotesOnly() public {
        _founderControlled();
        uint256 cap1 = _open(board, Actions.Kind.ClassCap, _limit(1, 900 ether));
        uint256 cap2 = _open(board, Actions.Kind.ClassCap, _limit(2, 900 ether));
        uint256 epoch = gm.governanceEpoch();
        _now(Actions.Kind.Split, abi.encode(Cap.SplitTerms(1, 2, 1, Cap.Status.Undeclared, 0)));
        // An old-denomination limit must never survive a split.
        _is(cap1, Gov.State.Invalidated);
        _is(cap2, Gov.State.Open);
        // The coarse epoch still expires one-use printer approvals and formation authorizations.
        assertEq(gm.governanceEpoch(), epoch + 1);
        vm.expectRevert(Gov.NotApproved.selector);
        gm.execute(cap1, _limit(1, 900 ether));
        // Class 1 holders decide class 2's cap. Their recorded votes do not change with the split.
        _vote(cap2, 0);
        (uint256 yes, uint256 eligible, uint256 scale,,) = gm.tally(cap2, 0);
        assertEq(yes * 100, eligible * 60);
        assertEq(yes, 60 ether * scale);
        _is(cap2, Gov.State.Approved);
    }

    function test_U5_newBoardCancelsEverythingElse() public {
        _founderControlled();
        uint256 cap2 = _open(board, Actions.Kind.ClassCap, _limit(2, 900 ether));
        test_election(makeAddr("next"));
        _is(cap2, Gov.State.Invalidated);
    }

    function test_election(address next) private {
        uint256 id = _open(investors[0], Actions.Kind.ReplaceBody, abi.encode(next));
        _vote(id, 0);
        gm.execute(id, abi.encode(next));
        (, bytes32 hash,) = issuer.pendingGoverningBody();
        vm.prank(next);
        issuer.acceptGoverningBody(hash);
        board = next;
    }

    // ---- U6 pre-approved certificate types ----

    function _mandate(uint128 classId, uint32 count) internal view returns (bytes memory) {
        return abi.encode(
            IssuanceManagerStorage.CertificateMandate(
                classId,
                0,
                SecurityClass.CommonStock,
                SecuritySeries.NA,
                address(0),
                count,
                uint64(block.timestamp + 10 days)
            )
        );
    }

    function _roundHash(Round memory d) internal view returns (bytes32) {
        bytes memory first =
            abi.encodePacked(d.seriesType, d.raiseCap, d.minTicket, d.maxTicket, uint8(d.roundType), d.startTime);
        bytes memory rest = abi.encodePacked(d.endTime, d.templateId, d.paymentToken, d.pricePerUnit, d.valuation, corp);
        bytes32 id = keccak256(bytes.concat(first, rest));
        return RoundManagerStorage._hashEscrowedSignatureData(
            RoundManagerStorage.EscrowedSignatureData(
                id,
                uint8(d.seriesType),
                d.raiseCap,
                d.minTicket,
                d.maxTicket,
                uint8(d.roundType),
                d.startTime,
                d.endTime,
                d.templateId,
                d.paymentToken,
                d.pricePerUnit,
                d.valuation,
                corp
            )
        );
    }

    /// A signed round that creates a certificate type in class 1.
    function _newRound(uint256 valuation) internal returns (Round memory draft, CyberCertData[] memory data) {
        (draft, data) = _draft(RoundType.FounderApproved, valuation);
        // Read the deterministic address of the next printer, without keeping any change.
        uint256 snap = vm.snapshotState();
        vm.prank(address(gm));
        address next = im.createPrinterForClass(new string[](0), "", "", "", SecuritySeries.NA, address(0), "", 1, 0);
        vm.revertToState(snap);
        bytes32[] memory targets = new bytes32[](1);
        targets[0] = RoundTargets.target(next, 1, 0, cm.currentSplitEpoch(im.printers(0)));
        bytes32 issuance = RoundTargets.hash(targets, data, 0, 0, corpOwner);
        draft.escrowedSignature = _sig(
            corpOwnerPrivKey,
            EIP712Lib.hashTypedData(
                "RoundManager",
                "1",
                roundManager,
                keccak256(abi.encode(RoundTargets.ESCROW_TYPEHASH, _roundHash(draft), issuance))
            )
        );
    }

    function _create(Round memory d, CyberCertData[] memory data) internal returns (bytes32) {
        vm.prank(corpOwner);
        return RoundManager(roundManager).createRound(d, data);
    }

    function _refuseCreate(uint256 valuation) internal {
        (Round memory d, CyberCertData[] memory data) = _newRound(valuation);
        vm.prank(corpOwner);
        vm.expectRevert(PrinterRegistration.GovernanceRequired.selector);
        RoundManager(roundManager).createRound(d, data);
    }

    function test_U6_officerOpensRoundWithinAllowance() public {
        _founderControlled();
        _refuseCreate(1 ether);
        _now(Actions.Kind.PreapproveCertificates, _mandate(1, 1));
        // Direct creation and the wrong series or extension stay refused.
        vm.prank(corpOwner);
        vm.expectRevert(PrinterRegistration.GovernanceRequired.selector);
        im.createCertPrinter(
            new string[](0), "x", "x", "", SecurityClass.CommonStock, SecuritySeries.NA, address(0), ""
        );
        vm.prank(issuer.dealManager());
        vm.expectRevert(PrinterRegistration.GovernanceRequired.selector);
        im.createCertPrinter(
            new string[](0), "x", "x", "", SecurityClass.CommonStock, SecuritySeries.NA, address(0), ""
        );
        (Round memory d, CyberCertData[] memory data) = _newRound(2 ether);
        data[0].securitySeries = SecuritySeries.SeriesA;
        vm.startPrank(corpOwner);
        vm.expectRevert(PrinterRegistration.GovernanceRequired.selector);
        RoundManager(roundManager).createRound(d, data);
        data[0].securitySeries = SecuritySeries.NA;
        data[0].extension = address(this);
        vm.expectRevert(PrinterRegistration.GovernanceRequired.selector);
        RoundManager(roundManager).createRound(d, data);
        data[0].extension = address(0);
        // The officer signed these exact certificate terms.
        data[0].name = "Changed";
        vm.expectRevert(RoundManager.InvalidEscrowedSignature.selector);
        RoundManager(roundManager).createRound(d, data);
        vm.stopPrank();
        data[0].name = "Equity";
        bytes32 id = _create(d, data);
        assertNotEq(RoundManager(roundManager).signedTargets(id), 0);
        assertEq(im.getPrinterClassId(im.printers(2)), 1);
        _refuseCreate(3 ether); // Used up
    }

    function test_U6_allowanceEndsWithItsBasis() public {
        _founderControlled();
        _now(Actions.Kind.PreapproveCertificates, _mandate(1, 5));
        uint256 snap = vm.snapshotState();
        // Revoked
        _now(Actions.Kind.PreapproveCertificates, _mandate(1, 0));
        _refuseCreate(1 ether);
        // Class terms changed
        vm.revertToState(snap);
        snap = vm.snapshotState();
        _now(
            Actions.Kind.UpdateClass, abi.encode(Actions.ClassTerms(1, SecurityClass.CommonStock, "v2", address(0), ""))
        );
        _refuseCreate(1 ether);
        // Cap removed
        vm.revertToState(snap);
        snap = vm.snapshotState();
        _now(Actions.Kind.ClassCap, abi.encode(Actions.Limit(1, Cap.Status.Uncapped, 0)));
        _refuseCreate(1 ether);
        // New board
        vm.revertToState(snap);
        snap = vm.snapshotState();
        address old = board;
        test_election(makeAddr("next"));
        _refuseCreate(1 ether);
        // Expired
        vm.revertToState(snap);
        snap = vm.snapshotState();
        board = old;
        vm.warp(block.timestamp + 11 days);
        _refuseCreate(1 ether);
        // An unrelated class does not affect it
        vm.revertToState(snap);
        _now(
            Actions.Kind.UpdateClass, abi.encode(Actions.ClassTerms(2, SecurityClass.CommonStock, "v2", address(0), ""))
        );
        (Round memory d, CyberCertData[] memory data) = _newRound(1 ether);
        _create(d, data);
    }

    function test_U6_refusesUncappedClassAndUnlistedSigner() public {
        _founderControlled();
        _now(Actions.Kind.ClassCap, abi.encode(Actions.Limit(1, Cap.Status.Uncapped, 0)));
        bytes4 no = PrinterRegistration.GovernanceRequired.selector;
        _refuseNow(board, Actions.Kind.PreapproveCertificates, _mandate(1, 1), no);
        _refuseNow(board, Actions.Kind.PreapproveCertificates, _mandate(2, 33), no);
        _now(Actions.Kind.ClassCap, _limit(1, 900 ether));
        _now(Actions.Kind.PreapproveCertificates, _mandate(1, 1));
        // A role without a listed office cannot authorize a new certificate type.
        (Round memory d, CyberCertData[] memory data) = _newRound(1 ether);
        BorgAuth auth = BorgAuth(address(issuer.AUTH()));
        address other = makeAddr("other officer");
        vm.startPrank(corpOwner);
        issuer.addOfficer(CompanyOfficer(other, "Other", "", "CFO"));
        issuer.removeOfficer(corpOwner);
        vm.stopPrank();
        vm.prank(other);
        auth.updateRole(corpOwner, 200);
        assertFalse(issuer.isGovernanceOfficer(corpOwner));
        vm.prank(corpOwner);
        vm.expectRevert(abi.encodeWithSelector(RoundGovernance.NotCompanyOfficer.selector, corpOwner));
        RoundManager(roundManager).createRound(d, data);
        vm.prank(other);
        issuer.addOfficer(CompanyOfficer(corpOwner, "Officer", "", "CEO"));
        _create(d, data);
    }

    // ---- U7 readable signatures ----

    /// Signatures below come from `cast wallet sign --data` over the full typed data, not from this library.
    function test_U7_matchesIndependentWalletEncoder() public view {
        assertEq(block.chainid, 31337);
        bytes32[] memory targets = new bytes32[](2);
        targets[0] = RoundTargets.target(address(0xA1), 1, 7, 0);
        targets[1] = RoundTargets.target(address(0xA2), 2, 0, 3);
        CyberCertData[] memory data = new CyberCertData[](1);
        string[] memory legend = new string[](2);
        (legend[0], legend[1]) = ("one", "two");
        data[0] = CyberCertData(
            "Series Seed", "SEED", "ipfs://x", SecurityClass(4), SecuritySeries(2), address(0xE1), hex"1234", legend
        );
        bytes32 issuance = RoundTargets.hash(targets, data, 500, 900, address(0x0F));
        bytes32 round = RoundManagerStorage._hashEscrowedSignatureData(
            RoundManagerStorage.EscrowedSignatureData(
                bytes32(uint256(9)),
                2,
                1000,
                10,
                100,
                1,
                11,
                22,
                bytes32(uint256(777)),
                address(0xC0),
                5,
                123456,
                address(0xD0)
            )
        );
        assertEq(
            _sig(
                0xb0b,
                EIP712Lib.hashTypedData(
                    "RoundManager",
                    "1",
                    address(0xB0),
                    keccak256(abi.encode(RoundTargets.ESCROW_TYPEHASH, round, issuance))
                )
            ),
            hex"e6bf372c816466607317ed86b10bb89834b07a9927fe4678cae19803ba417809136d027555b2ac0b9acd3d9a22382e42b45e3a291c00da5f92e57c3e76331c371b"
        );
        assertEq(
            _sig(
                0xb0b,
                EIP712Lib.hashTypedData(
                    "CyberCorpFactory",
                    "1",
                    address(0xFA),
                    keccak256(
                        abi.encode(
                            RoundTargets.SUPPLEMENTAL_TYPEHASH,
                            address(0xD0),
                            address(0xB0),
                            uint256(5),
                            uint256(6),
                            issuance,
                            address(0x0F),
                            uint256(333)
                        )
                    )
                )
            ),
            hex"d8728fd760de886a34e24963ab1559fec96534e96049ca527616472f5dfe29c84ff6462b664d7cf70cf9ab54d91af47132bd2f7645e49c51076fe9f60c79f5511b"
        );
        assertEq(
            _sig(
                0xb0b,
                EIP712Lib.hashTypedData(
                    "cyberCORPs Formation",
                    "1",
                    address(0xFA),
                    keccak256(
                        abi.encode(
                            Formation.ACCEPTANCE_TYPEHASH,
                            address(0xD0),
                            keccak256("Example"),
                            address(0x0F),
                            address(0xBD),
                            uint256(5),
                            uint256(333)
                        )
                    )
                )
            ),
            hex"f962b116ac9d5302f61febd7813232aef03ebf1ee633502e7beff12a06c4e94f41623323584ab12db744003361c53ddf97dadae72fd7524bf28e3c8bf1cd8b731b"
        );
    }

    // ---- U8 founders ----

    function _founders(uint256 count, uint256 each) internal returns (Formation.Config memory cfg) {
        cfg = _config(corpOwner);
        cfg.founders = new Formation.Founder[](count);
        for (uint256 i; i < count; ++i) {
            cfg.founders[i] = _founder(address(uint160(0xF000 + i)), each);
            cfg.founders[i].printerIndex = i % 2;
        }
    }

    function test_U8_eightFoundersFillTheCapTogether() public {
        _deploy(_company("eight"), _founders(8, 25_000 ether), "");
        for (uint256 i = 1; i <= 2; ++i) {
            (, uint256 authorized, uint256 outstanding,) = cm.classCaps(i);
            assertEq(outstanding, authorized);
        }
        // Issued once only
        assertEq(cm.pendingLots(im.printers(0)), 0);
        (, bytes32 hash,) = issuer.pendingGoverningBody();
        vm.prank(corpOwner);
        vm.expectRevert(CompanyGovernance.InvalidAcceptance.selector);
        issuer.acceptGoverningBody(hash);
    }

    function test_U8_refusals() public {
        bytes4 bad = Formation.InvalidFormation.selector;
        _refuse(_company("r"), _founders(9, 1 ether), "", bad);
        _refuse(_company("r"), _founders(8, 25_000 ether + 1), "", bad);
        Formation.Config memory cfg = _founders(8, 1 ether);
        cfg.founders[7].details.unitsRepresented = 0;
        _refuse(_company("r"), cfg, "", bad);
        cfg = _founders(8, 1 ether);
        cfg.founders[3].recipient = address(0);
        _refuse(_company("r"), cfg, "", bad);
        // Combined series limit, although each lot and the class fit
        cfg = _founders(3, 40 ether);
        cfg.series = new Formation.Series[](1);
        cfg.series[0] = Formation.Series(1, Actions.Limit(5, Cap.Status.Capped, 79 ether));
        cfg.printers[0].seriesId = 5;
        _refuse(_company("r"), cfg, "", bad);
        // One recipient that cannot receive stops the whole formation
        cfg = _founders(8, 1 ether);
        cfg.founders[7].recipient = address(new NoReceiver());
        vm.prank(corpOwner);
        vm.expectRevert();
        corpFactory.deployGovernedCyberCorp(_company("r"), abi.encode(cfg), "");
        _deploy(_company("r"), _founders(8, 1 ether), "");
    }

    // ---- U9 lens ----

    function test_U9_matchesManagers() public {
        _founderControlled();
        uint256 id = _open(investors[0], Actions.Kind.ClassCap, _limit(2, 900 ether));
        _vote(id, 1);
        (Lens.Overview memory o, Lens.Limit[] memory c, Lens.PrinterView[] memory p, Lens.ProposalView[] memory v) =
            lens.summary(corp, investors[1], 10);
        assertTrue(o.installed && o.active && !o.formationPending);
        assertEq(o.governingBody, board);
        assertEq(c.length, 2);
        assertEq(c[0].room, 100_000 ether - 100 ether);
        (,, uint256 room) = cm.available(im.printers(0));
        assertEq(p[0].class.room, room);
        assertEq(p[0].certificateUnits, 100 ether);
        assertTrue(p[0].readyToSplit);
        assertEq(v.length, 1);
        assertTrue(v[0].needsBodyApproval);
        assertEq(v[0].tallies[0].affirmative, 40 ether);
        assertEq(uint256(v[0].tallies[0].viewerChoice), uint256(Gov.Participation.For));
        assertEq(v[0].executableAt, 0);
        _vote(id, 0);
        vm.prank(board);
        gm.approveAsBody(id);
        v = lens.proposals(corp, address(0), 0, 1);
        assertEq(uint256(v[0].state), uint256(Gov.State.Approved));
        assertEq(v[0].executableAt, block.timestamp);
        gm.execute(id, _limit(2, 900 ether));
    }

    function test_U9_pagesSplitsAndOtherCompanies() public {
        address legacy = corp;
        _founderControlled();
        uint256 a = _open(board, Actions.Kind.ClassCap, _limit(2, 1 ether));
        uint256 b = _open(board, Actions.Kind.ClassCap, _limit(2, 2 ether));
        assertEq(lens.proposals(corp, address(0), 0, 1)[0].id, b);
        assertEq(lens.proposals(corp, address(0), 1, type(uint256).max)[0].id, a);
        assertEq(lens.proposals(corp, address(0), 2, 1).length, 0);
        assertEq(lens.printers(corp, 1, 9).length, 1);
        assertEq(lens.classes(corp, type(uint256).max, 1).length, 0);
        _now(Actions.Kind.Split, abi.encode(Cap.SplitTerms(1, 2, 1, Cap.Status.Undeclared, 0)));
        Lens.PrinterView[] memory p = lens.printers(corp, 0, 2);
        assertTrue(p[0].splitting && !p[1].splitting);
        assertEq(p[0].class.room, 0);
        assertGt(p[1].class.room, 0);
        assertFalse(lens.overview(legacy).installed);
        assertFalse(lens.overview(address(0xdead)).installed);
        assertFalse(lens.overview(address(paymentToken)).installed);
        (Lens.Overview memory o,,,) = lens.summary(legacy, address(0), 5);
        assertFalse(o.installed);
    }

    function test_U9_pendingFormationShowsNoRoom() public {
        _deploy(_company("wait"), _config(board), "");
        Lens.Overview memory o = lens.overview(corp);
        assertTrue(o.installed && o.formationPending && !o.active);
        assertEq(o.pendingBody, board);
        assertEq(lens.classes(corp, 0, 1)[0].room, 0);
    }
}
