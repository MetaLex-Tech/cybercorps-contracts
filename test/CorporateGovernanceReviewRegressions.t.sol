// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {CapitalizationManager as Cap} from "../src/CapitalizationManager.sol";
import {CyberCorp} from "../src/CyberCorp.sol";
import {CompanyOfficer, CyberCertData, SecurityClass, SecuritySeries} from "../src/CyberCorpConstants.sol";
import {CyberCorpFactory} from "../src/CyberCorpFactory.sol";
import {CyberScrip} from "../src/CyberScrip.sol";
import {DealManager} from "../src/DealManager.sol";
import {GovernanceManager as Gov} from "../src/GovernanceManager.sol";
import {IssuanceManager} from "../src/IssuanceManager.sol";
import {IssuanceManagerFactory} from "../src/IssuanceManagerFactory.sol";
import {LedgerEntryToken} from "../src/LedgerEntryToken.sol";
import {RoundManager} from "../src/RoundManager.sol";
import {RoundManagerFactory} from "../src/RoundManagerFactory.sol";
import {CompanyGovernance} from "../src/governance/CompanyGovernance.sol";
import {CompanyModule} from "../src/governance/CompanyModule.sol";
import {CapitalizationManagerFactory, GovernanceManagerFactory} from "../src/governance/CompanyModuleFactory.sol";
import {CorporateActions as Actions} from "../src/governance/CorporateActions.sol";
import {FormationRounds} from "../src/governance/FormationRounds.sol";

import {GovernedFormation as Formation} from "../src/governance/GovernedFormation.sol";
import {RoundTargets} from "../src/governance/RoundTargets.sol";
import {Voting} from "../src/governance/Voting.sol";
import {ICondition} from "../src/interfaces/ICondition.sol";
import {CertificateDetails} from "../src/interfaces/ILedgerEntryToken.sol";
import {ILexChex} from "../src/interfaces/ILexChex.sol";
import {ILexScrowStorage} from "../src/interfaces/ILexScrowStorage.sol";
import {ITransferRestrictionHook} from "../src/interfaces/ITransferRestrictionHook.sol";
import {EIP712Lib} from "../src/libs/EIP712Lib.sol";
import {Round, RoundType} from "../src/libs/RoundLib.sol";
import {BorgAuth} from "../src/libs/auth.sol";
import {IssuanceManagerStorage} from "../src/storage/IssuanceManagerStorage.sol";
import {EOI, ILexChexMinter, RoundManagerStorage} from "../src/storage/RoundManagerStorage.sol";
import {MinimumRaiseFixture} from "./RoundManagerMinimumRaiseTest.t.sol";
import {Test} from "forge-std/Test.sol";
import {ERC1967Proxy} from "openzeppelin-contracts/proxy/ERC1967/ERC1967Proxy.sol";

/// @notice Regression tests for PR #234 review findings #1, #2, #5, #6, #8 (standalone governance fixture).
contract CorporateGovernanceReviewRegressionsTest is Test {
    CyberCorp corp;
    IssuanceManager im;
    IssuanceManagerFactory imFactory;
    BorgAuth auth;
    Cap cm;
    Gov gm;
    LedgerEntryToken first;
    LedgerEntryToken second;
    address body = makeAddr("board");
    address officer = makeAddr("officer");
    address alice = vm.addr(0xA11CE);
    address bob = makeAddr("bob");
    address nomineeA = makeAddr("nomineeA");
    address nomineeB = makeAddr("nomineeB");
    bytes32 constant EVIDENCE = keccak256("review regressions");
    uint64 cutoff;
    bool boardSetsRules;

    function setUp() public {
        vm.warp(10000);
        auth = new BorgAuth(address(this));
        auth.updateRole(officer, 200);
        imFactory = IssuanceManagerFactory(
            address(
                new ERC1967Proxy(
                    address(new IssuanceManagerFactory()),
                    abi.encodeCall(
                        IssuanceManagerFactory.initialize,
                        (
                            address(auth),
                            address(new IssuanceManager()),
                            address(new LedgerEntryToken()),
                            address(new CyberScrip())
                        )
                    )
                )
            )
        );
        im = IssuanceManager(imFactory.deployIssuanceManager(EVIDENCE));
        corp = CyberCorp(address(new ERC1967Proxy(address(new CyberCorp()), "")));
        corp.initialize(
            address(auth),
            "Example",
            "Corp",
            "DE",
            "contact",
            "forum",
            address(im),
            alice,
            CompanyOfficer(officer, "Officer", "", "CEO"),
            address(1),
            address(0)
        );
        auth.updateRole(address(corp), 200);
        corp.addOfficer(CompanyOfficer(address(this), "Second officer", "", "CFO"));
        im.initialize(address(auth), address(corp), address(1), address(imFactory));
        first = _printer("A");
        second = _printer("B");
    }

    function _printer(string memory name) internal returns (LedgerEntryToken) {
        return LedgerEntryToken(
            im.createCertPrinter(
                new string[](0), name, name, "", SecurityClass.CommonStock, SecuritySeries.SeriesA, address(0), ""
            )
        );
    }

    function _details(uint256 amount) internal pure returns (CertificateDetails memory d) {
        d.unitsRepresented = amount;
    }

    function _mint(LedgerEntryToken printer, address who, uint256 amount) internal returns (uint256) {
        return im.createCert(address(printer), who, _details(amount));
    }

    function _holderPolicy(bool bodyRequired) internal pure returns (Actions.Policy memory policy) {
        policy.body = bodyRequired;
        policy.withdrawal = true;
        policy.mode = Actions.Mode.Immediate;
        policy.proposers = Actions.Proposers.Holders;
        policy.requirements = new Voting.Requirement[](1);
        Voting.Scope[] memory scopes = new Voting.Scope[](1);
        scopes[0] = Voting.Scope(false, 1);
        policy.requirements[0] = Voting.Requirement(bytes32("class"), scopes, Voting.Basis.Direct, 0, 1, 2, true);
    }

    function _boardOnlyPolicy() internal pure returns (Actions.Policy memory policy) {
        policy.body = true;
        policy.mode = Actions.Mode.Immediate;
        policy.proposers = Actions.Proposers.Body;
    }

    function _installAndActivate(uint256 limit) internal {
        Cap capRef = new Cap();
        Gov govRef = new Gov();
        CapitalizationManagerFactory capFactory = new CapitalizationManagerFactory(address(this), address(capRef));
        GovernanceManagerFactory govFactory = new GovernanceManagerFactory(address(this), address(govRef));
        corp.installGovernance([address(capFactory), address(govFactory)], [address(capRef), address(govRef)], EVIDENCE);
        cm = Cap(corp.capitalizationManager());
        gm = Gov(corp.governanceManager());
        cm.declareClassCap(1, Cap.Status.Capped, limit, 0);
        cm.attach(0, 0);
        cm.attach(1, 0);
        gm.setInitialRate(Voting.Rate(Voting.Scope(false, 1), 0, 0, 1, 1));
        gm.setInitialPolicy(Actions.Kind.ReplaceBody, _holderPolicy(false));
        gm.setInitialPolicy(Actions.Kind.Policy, _holderPolicy(true));
        gm.setInitialPolicy(Actions.Kind.ClassCap, _holderPolicy(true));
        gm.setInitialPolicy(Actions.Kind.UpdateClass, _boardOnlyPolicy());
        gm.setInitialPolicy(Actions.Kind.Split, _boardOnlyPolicy());
        gm.setInitialPolicy(Actions.Kind.CreatePrinter, _boardOnlyPolicy());
        // The contract may accept or refuse a rule that lets the board change rules alone.
        if (boardSetsRules) try gm.setInitialPolicy(Actions.Kind.Policy, _boardOnlyPolicy()) {} catch {}
        cm.backfill(address(first), 100);
        cm.backfill(address(second), 100);
        uint64 end = uint64(block.timestamp + 1 days);
        bytes32 hash = corp.activationHash(body, EVIDENCE, end);
        corp.proposeGovernance(body, EVIDENCE, end, hash);
        vm.prank(body);
        corp.acceptGoverningBody(hash);
        cutoff = uint64(block.timestamp);
        vm.warp(cutoff + 1);
    }

    function _vote(uint256 id, address voter) internal {
        uint256[] memory groups = new uint256[](1);
        bool[] memory choices = new bool[](1);
        groups[0] = 0;
        choices[0] = true;
        vm.prank(voter);
        gm.consent(id, groups, choices);
    }

    /// @notice Finding #1: An unrelated board-only action (UpdateClass) must NOT invalidate an
    /// open ReplaceBody vote or a won election awaiting successor acceptance, while a ReplaceBody
    /// policy amendment DOES invalidate it.
    function test_finding1_boardActionDoesNotCancelReplaceBodyVoteOrPendingNomination() public {
        _mint(first, alice, 60);
        _mint(second, bob, 40);
        _installAndActivate(100);

        // Open a ReplaceBody vote and an unrelated ClassCap proposal.
        bytes memory replaceData = abi.encode(nomineeA);
        vm.prank(alice);
        uint256 replaceId = gm.propose(
            Actions.Kind.ReplaceBody,
            replaceData,
            EVIDENCE,
            cutoff,
            uint64(block.timestamp + 100),
            uint64(block.timestamp + 500)
        );
        vm.prank(alice);
        uint256 capId = gm.propose(
            Actions.Kind.ClassCap,
            abi.encode(Actions.Limit(1, Cap.Status.Capped, 200)),
            EVIDENCE,
            cutoff,
            uint64(block.timestamp + 100),
            uint64(block.timestamp + 500)
        );

        // Incumbent board executes a board-only UpdateClass action to bump governanceEpoch.
        bytes memory updateData = abi.encode(Actions.ClassTerms(1, SecurityClass.CommonStock, "v2", address(0), ""));
        vm.startPrank(body);
        uint256 updateId = gm.propose(
            Actions.Kind.UpdateClass,
            updateData,
            EVIDENCE,
            cutoff,
            uint64(block.timestamp + 50),
            uint64(block.timestamp + 500)
        );
        gm.approveAsBody(updateId);
        gm.execute(updateId, updateData);
        vm.stopPrank();

        assertEq(gm.governanceEpoch(), 2);
        assertEq(gm.bodyEpoch(), 1);
        // Unrelated proposal is invalidated, but ReplaceBody stays Open.
        assertEq(uint256(gm.state(capId)), uint256(Gov.State.Invalidated));
        assertEq(uint256(gm.state(replaceId)), uint256(Gov.State.Open));

        // Holders pass ReplaceBody and nominate nomineeA.
        _vote(replaceId, alice);
        uint64 afterClose = cutoff + 101;
        vm.warp(afterClose);
        gm.execute(replaceId, replaceData);
        (, bytes32 acceptHash,) = corp.pendingGoverningBody();

        // Incumbent board runs ANOTHER UpdateClass before nomineeA accepts.
        bytes memory updateData2 = abi.encode(Actions.ClassTerms(1, SecurityClass.CommonStock, "v3", address(0), ""));
        vm.startPrank(body);
        uint256 updateId2 =
            gm.propose(Actions.Kind.UpdateClass, updateData2, EVIDENCE, cutoff, afterClose + 50, afterClose + 500);
        gm.approveAsBody(updateId2);
        gm.execute(updateId2, updateData2);
        vm.stopPrank();

        assertEq(gm.governanceEpoch(), 3);
        assertEq(gm.bodyEpoch(), 1);

        // Nominee can still accept and take office; acceptance advances both epochs.
        vm.prank(nomineeA);
        corp.acceptGoverningBody(acceptHash);
        assertEq(corp.governingBody(), nomineeA);
        assertEq(gm.governanceEpoch(), 4);
        assertEq(gm.bodyEpoch(), 2);
    }

    function test_finding1_replaceBodyPolicyChangeInvalidatesPendingReplaceBody() public {
        _mint(first, alice, 60);
        _mint(second, bob, 40);
        _installAndActivate(100);

        bytes memory replaceData = abi.encode(nomineeA);
        vm.prank(alice);
        uint256 replaceId = gm.propose(
            Actions.Kind.ReplaceBody,
            replaceData,
            EVIDENCE,
            cutoff,
            uint64(block.timestamp + 100),
            uint64(block.timestamp + 500)
        );

        // Amend the ReplaceBody policy itself under the existing Policy rule.
        Actions.Policy memory nextReplace = _holderPolicy(false);
        nextReplace.withdrawal = false;
        Actions.PolicyChange[] memory changes = new Actions.PolicyChange[](1);
        changes[0] = Actions.PolicyChange(Actions.Kind.ReplaceBody, 0, nextReplace);
        bytes memory policyData = abi.encode(changes);
        vm.prank(alice);
        uint256 policyId = gm.propose(
            Actions.Kind.Policy,
            policyData,
            EVIDENCE,
            cutoff,
            uint64(block.timestamp + 50),
            uint64(block.timestamp + 500)
        );
        vm.prank(body);
        gm.approveAsBody(policyId);
        _vote(policyId, alice);
        vm.warp(block.timestamp + 50);
        gm.execute(policyId, policyData);

        assertEq(gm.bodyEpoch(), 2);
        assertEq(uint256(gm.state(replaceId)), uint256(Gov.State.Invalidated));
    }

    /// @notice Finding #2: An unfinished pre-write split does not block ReplaceBody elections,
    /// and anyone can abort a stalled pre-write split after SPLIT_ABORT_TIMEOUT.
    function test_finding2_unfinishedSplitExemptsReplaceBodyAndAllowsTimeoutAbort() public {
        _mint(first, alice, 60);
        _mint(second, bob, 40);
        _installAndActivate(100);

        // Start a 2-for-1 split at fixed cap 100 (can never validate: 200 > 100).
        bytes memory splitData = abi.encode(Cap.SplitTerms(1, 2, 1, Cap.Status.Undeclared, 0));
        vm.startPrank(body);
        uint256 splitId = gm.propose(
            Actions.Kind.Split, splitData, EVIDENCE, cutoff, uint64(block.timestamp + 10), uint64(block.timestamp + 100)
        );
        gm.approveAsBody(splitId);
        gm.execute(splitId, splitData);
        vm.stopPrank();
        cm.beginSplit();
        vm.expectRevert(abi.encodeWithSelector(Cap.CapExceeded.selector, false, 1, 100, 200));
        cm.validateSplitBatch(10);

        // Ordinary proposals are blocked during the split.
        vm.prank(alice);
        vm.expectRevert(Gov.InvalidProposal.selector);
        gm.propose(
            Actions.Kind.ClassCap,
            abi.encode(Actions.Limit(1, Cap.Status.Capped, 200)),
            EVIDENCE,
            cutoff,
            uint64(block.timestamp + 100),
            uint64(block.timestamp + 500)
        );

        // ReplaceBody is exempt before writing starts: holders elect nomineeA and nomineeA aborts.
        bytes memory replaceData = abi.encode(nomineeA);
        vm.prank(alice);
        uint256 replaceId = gm.propose(
            Actions.Kind.ReplaceBody,
            replaceData,
            EVIDENCE,
            cutoff,
            uint64(block.timestamp + 100),
            uint64(block.timestamp + 500)
        );
        _vote(replaceId, alice);
        vm.warp(block.timestamp + 100);
        gm.execute(replaceId, replaceData);
        (, bytes32 hash,) = corp.pendingGoverningBody();
        vm.prank(nomineeA);
        corp.acceptGoverningBody(hash);
        assertEq(corp.governingBody(), nomineeA);

        // Non-body / non-officer cannot abort before SPLIT_ABORT_TIMEOUT.
        vm.prank(bob);
        vm.expectRevert(CompanyModule.Unauthorized.selector);
        cm.abortSplit();

        // Warp to SPLIT_ABORT_TIMEOUT: now anyone can abort the stalled pre-write split.
        (, uint64 started,,,) = cm.splits(splitId);
        vm.warp(started + cm.SPLIT_ABORT_TIMEOUT());
        vm.prank(bob);
        cm.abortSplit();
        assertEq(uint256(cm.phase()), uint256(Cap.Phase.Idle));
    }

    /// @notice Finding #5: A newer passed ReplaceBody election replaces an unresponsive nominee
    /// regardless of the old nominee's deadline, while an older proposal cannot overwrite a newer one.
    function test_finding5_newerElectionReplacesUnresponsiveNominee() public {
        _mint(first, alice, 60);
        _mint(second, bob, 40);
        _installAndActivate(100);

        // Proposal 1 nominates nomineeA with a 10-year deadline.
        uint64 t = cutoff + 1;
        bytes memory dataA = abi.encode(nomineeA);
        vm.prank(alice);
        uint256 idA = gm.propose(Actions.Kind.ReplaceBody, dataA, EVIDENCE, cutoff, t + 50, t + 3650 days);
        _vote(idA, alice);
        t += 50;
        vm.warp(t);
        gm.execute(idA, dataA);
        (address incomingA, bytes32 hashA,) = corp.pendingGoverningBody();
        assertEq(incomingA, nomineeA);

        // nomineeA never accepts. Holders pass Proposal 2 for nomineeB.
        bytes memory dataB = abi.encode(nomineeB);
        vm.prank(alice);
        uint256 idB = gm.propose(Actions.Kind.ReplaceBody, dataB, EVIDENCE, cutoff, t + 50, t + 500);
        // Also pass Proposal 3 (idC) for nomineeA, and Proposal 4 (idD) for nomineeB to check ordering.
        vm.prank(alice);
        uint256 idC = gm.propose(Actions.Kind.ReplaceBody, dataA, EVIDENCE, cutoff, t + 50, t + 500);
        _vote(idB, alice);
        _vote(idC, alice);
        t += 50;
        vm.warp(t);

        // Newer proposal idC executes first, replacing idA's unresponsive nomination.
        gm.execute(idC, dataA);
        // Older proposal idB (idB < idC) cannot clobber the newer active nomination.
        vm.expectRevert(CompanyGovernance.InvalidSetup.selector);
        gm.execute(idB, dataB);

        // A brand-new proposal idD (idD > idC) replaces it with nomineeB.
        vm.prank(alice);
        uint256 idD = gm.propose(Actions.Kind.ReplaceBody, dataB, EVIDENCE, cutoff, t + 50, t + 500);
        _vote(idD, alice);
        t += 50;
        vm.warp(t);
        gm.execute(idD, dataB);

        // Old hashA is rejected; nomineeB accepts.
        vm.prank(nomineeA);
        vm.expectRevert(CompanyGovernance.InvalidAcceptance.selector);
        corp.acceptGoverningBody(hashA);

        (address incomingB, bytes32 hashB,) = corp.pendingGoverningBody();
        assertEq(incomingB, nomineeB);
        vm.prank(nomineeB);
        corp.acceptGoverningBody(hashB);
        assertEq(corp.governingBody(), nomineeB);
    }

    /// @notice Finding #6: Reject unusable policy with body=true, requirements=[], proposers=Holders.
    function test_finding6_unusableHoldersProposerWithoutRequirementsRejected() public {
        Cap capRef = new Cap();
        Gov govRef = new Gov();
        CapitalizationManagerFactory capFactory = new CapitalizationManagerFactory(address(this), address(capRef));
        GovernanceManagerFactory govFactory = new GovernanceManagerFactory(address(this), address(govRef));
        corp.installGovernance([address(capFactory), address(govFactory)], [address(capRef), address(govRef)], EVIDENCE);
        gm = Gov(corp.governanceManager());

        Actions.Policy memory dead;
        dead.body = true;
        dead.mode = Actions.Mode.Immediate;
        dead.proposers = Actions.Proposers.Holders;
        vm.expectRevert(Actions.BadAction.selector);
        gm.setInitialPolicy(Actions.Kind.Policy, dead);

        // Body / Officers / AnyAuthorized with body=true and no requirements stay valid.
        dead.proposers = Actions.Proposers.Body;
        gm.setInitialPolicy(Actions.Kind.Policy, dead);
        dead.proposers = Actions.Proposers.Officers;
        gm.setInitialPolicy(Actions.Kind.Policy, dead);
        dead.proposers = Actions.Proposers.AnyAuthorized;
        gm.setInitialPolicy(Actions.Kind.Policy, dead);
    }

    /// @notice Finding #8: Residual 1 wei rounding dust after full scrip redemption must not block
    /// setScripRatio (for both non-governed and governed companies), while nonzero scrip supply still reverts.
    function test_finding8_scripRoundingDustAllowsSetScripRatioOnceSupplyIsZero() public {
        // Non-governed company first.
        _mint(first, alice, 100);
        address scripAddr = im.deployCyberScrip(
            address(first),
            new ITransferRestrictionHook[](0),
            new ICondition[](0),
            new ICondition[](0),
            0,
            1,
            3,
            new uint256[](0),
            false,
            false,
            true,
            false
        );
        // Scripify 10 units at ratio 1/3 -> mints 3 scrip, deposits 10 units.
        vm.prank(alice);
        im.scripifyCert(address(first), 0, 10, alice);
        assertEq(CyberScrip(scripAddr).totalSupply(), 3);

        // Still blocked while scrip supply > 0 (Pashov AI #5).
        vm.expectRevert(IssuanceManagerStorage.ScripOutstanding.selector);
        im.setScripRatio(address(first), 2, 1);

        // Redeem all 3 scrip -> withdraws 9 units, leaving 1 wei dust in pool and 0 supply.
        vm.prank(alice);
        im.convertScripToCert(address(first), 3);
        assertEq(CyberScrip(scripAddr).totalSupply(), 0);
        (uint256 assets,) = im.getCertScripUnitVault(address(first));
        assertEq(assets, 1);

        // Ratio change succeeds despite 1 wei dust, and effective units remain conserved.
        im.setScripRatio(address(first), 2, 1);
        (uint256 num, uint256 den) = im.getScripRatio(address(first));
        assertEq(num, 2);
        assertEq(den, 1);
        assertEq(first.getCertificateDetails(0).unitsRepresented, 100);

        // Also verify on a governed company.
        _installAndActivate(100);
        im.setScripRatio(address(first), 1, 3);
        vm.prank(alice);
        im.scripifyCert(address(first), 0, 10, alice);
        vm.prank(alice);
        im.convertScripToCert(address(first), 3);
        assertEq(CyberScrip(scripAddr).totalSupply(), 0);
        im.setScripRatio(address(first), 5, 1);
        (num, den) = im.getScripRatio(address(first));
        assertEq(num, 5);
        assertEq(den, 1);
        (,, uint256 outstanding,) = cm.classCaps(1);
        assertEq(outstanding, 100);
    }

    function _propose(Actions.Kind kind, bytes memory data, uint64 recordDate) private returns (uint256) {
        return gm.propose(
            kind, data, EVIDENCE, recordDate, uint64(block.timestamp + 100), uint64(block.timestamp + 500)
        );
    }

    /// @notice Only people who hold shares near the time of an election can choose the board.
    function test_formerHolderCannotElectBoardWithOldRecordDate() public {
        uint256 lot = _mint(first, alice, 100);
        _installAndActivate(100);
        first.setGlobalLegalTransferable(true);
        im.assignCert(address(first), alice, lot, bob, _details(100), "Bob");
        vm.warp(block.timestamp + 365 days);

        // Alice sold every share a year ago. Any step may refuse this election.
        bytes memory data = abi.encode(nomineeA);
        vm.prank(alice);
        try gm.propose(
            Actions.Kind.ReplaceBody,
            data,
            EVIDENCE,
            cutoff,
            uint64(block.timestamp + 100),
            uint64(block.timestamp + 500)
        ) returns (uint256 id) {
            vm.prank(alice);
            try gm.consent(id, new uint256[](1), _yes()) {} catch {}
            vm.warp(block.timestamp + 101);
            try gm.execute(id, data) {} catch {}
        } catch {}
        (address nominee,,) = corp.pendingGoverningBody();
        assertEq(nominee, address(0), "a former holder elected a board");

        // Bob holds every share now, so Bob can elect a board.
        data = abi.encode(nomineeB);
        uint64 recent = uint64(block.timestamp - 1);
        vm.prank(bob);
        uint256 current = _propose(Actions.Kind.ReplaceBody, data, recent);
        _vote(current, bob);
        vm.warp(block.timestamp + 101);
        gm.execute(current, data);
        (nominee,,) = corp.pendingGoverningBody();
        assertEq(nominee, nomineeB);
    }

    /// @notice The company's latest cap decision stays in force.
    function test_olderCapApprovalCannotReplaceNewerCap() public {
        _mint(first, alice, 100);
        _installAndActivate(1000);
        bytes memory olderCap = abi.encode(Actions.Limit(1, Cap.Status.Capped, 2000));
        bytes memory newerCap = abi.encode(Actions.Limit(1, Cap.Status.Capped, 500));
        vm.prank(alice);
        uint256 older = _propose(Actions.Kind.ClassCap, olderCap, cutoff);
        _vote(older, alice);
        vm.prank(body);
        gm.approveAsBody(older);
        vm.warp(block.timestamp + 10);
        vm.prank(alice);
        uint256 newer = _propose(Actions.Kind.ClassCap, newerCap, cutoff);
        _vote(newer, alice);
        vm.prank(body);
        gm.approveAsBody(newer);

        vm.warp(block.timestamp + 101);
        gm.execute(newer, newerCap);
        (, uint256 authorized,,) = cm.classCaps(1);
        assertEq(authorized, 500);

        vm.prank(makeAddr("anyone"));
        try gm.execute(older, olderCap) {} catch {}
        (, authorized,,) = cm.classCaps(1);
        assertEq(authorized, 500, "an older approval replaced the newer cap");
    }

    /// @notice The board cannot stop an election to replace it, or make that election harder to win.
    function test_boardCannotCancelElectionByChangingElectionRule() public {
        _mint(first, alice, 60);
        _mint(first, bob, 40);
        boardSetsRules = true;
        _installAndActivate(100);
        bytes memory data = abi.encode(nomineeA);
        vm.prank(alice);
        uint256 election = _propose(Actions.Kind.ReplaceBody, data, cutoff);
        _vote(election, alice);

        // The board tries to require consent from every share.
        Actions.PolicyChange[] memory changes = new Actions.PolicyChange[](1);
        changes[0] = Actions.PolicyChange(Actions.Kind.ReplaceBody, 0, _holderPolicy(false));
        changes[0].policy.requirements[0].denominator = 1;
        changes[0].policy.requirements[0].strict = false;
        vm.prank(body);
        try gm.proposeAndExecute(
            Actions.Kind.Policy, abi.encode(changes), EVIDENCE, uint64(block.timestamp + 500)
        ) {} catch {}
        assertEq(
            gm.policyFor(Actions.Kind.ReplaceBody).requirements[0].denominator, 2, "the board changed the election rule"
        );

        // Alice's majority still decides the election.
        vm.warp(block.timestamp + 101);
        gm.execute(election, data);
        (address nominee,,) = corp.pendingGoverningBody();
        assertEq(nominee, nomineeA);
    }

    /// @notice Certificate types that hold no shares do not stop a company from adding another one.
    function test_companyCanAddPrinterAfter32() public {
        _mint(first, alice, 100);
        _installAndActivate(100);
        CyberCertData memory cert;
        cert.name = "Common";
        cert.symbol = "COM";
        cert.defaultLegend = new string[](0);
        bytes memory data = abi.encode(cert, uint128(1), uint128(0), address(0));
        vm.startPrank(body);
        for (uint256 i = im.printersLength(); i < 32; ++i) {
            gm.proposeAndExecute(Actions.Kind.CreatePrinter, data, EVIDENCE, uint64(block.timestamp + 500));
        }
        assertEq(im.printersLength(), 32);
        gm.proposeAndExecute(Actions.Kind.CreatePrinter, data, EVIDENCE, uint64(block.timestamp + 500));
        vm.stopPrank();
        assertEq(im.printersLength(), 33);
    }

    /// @notice Series-scoped proposals must reject undefined series (and zero class IDs) at proposal
    /// time so stale classA=0 cannot survive a parent-class split or bump classEpoch[0] on execution.
    function test_unresolvedSeriesScopeRejectedAndDoesNotInvalidateClassZero() public {
        _mint(first, alice, 100);
        boardSetsRules = true;
        _installAndActivate(1000);

        // Enable DefineClass, DefineSeries, SeriesCap, VotingRate, Conversion, PreapproveCertificates.
        Actions.PolicyChange[] memory changes = new Actions.PolicyChange[](6);
        changes[0] = Actions.PolicyChange(Actions.Kind.DefineClass, 0, _boardOnlyPolicy());
        changes[1] = Actions.PolicyChange(Actions.Kind.DefineSeries, 0, _boardOnlyPolicy());
        changes[2] = Actions.PolicyChange(Actions.Kind.SeriesCap, 0, _boardOnlyPolicy());
        changes[3] = Actions.PolicyChange(Actions.Kind.VotingRate, 0, _boardOnlyPolicy());
        changes[4] = Actions.PolicyChange(Actions.Kind.Conversion, 0, _boardOnlyPolicy());
        changes[5] = Actions.PolicyChange(Actions.Kind.PreapproveCertificates, 0, _boardOnlyPolicy());
        uint64 t = uint64(block.timestamp);
        vm.startPrank(body);
        gm.proposeAndExecute(Actions.Kind.Policy, abi.encode(changes), EVIDENCE, t + 500);

        // Define class 2 so we can test cross-class isolation.
        gm.proposeAndExecute(
            Actions.Kind.DefineClass,
            abi.encode(
                Actions.ClassTerms(2, SecurityClass.PreferredStock, "", address(0), ""),
                Actions.Limit(2, Cap.Status.Capped, 1000),
                uint64(1),
                uint64(1)
            ),
            EVIDENCE,
            t + 500
        );

        // Undefined series 99 must be rejected at propose time for SeriesCap, VotingRate, Conversion.
        bytes memory seriesCapData = abi.encode(Actions.Limit(99, Cap.Status.Capped, 500));
        bytes memory seriesRateData = abi.encode(Voting.Rate(Voting.Scope(true, 99), 0, 0, 2, 1));
        bytes memory seriesConvData = abi.encode(Voting.Scope(true, 99), uint128(2), uint64(1), uint64(1));
        bytes memory zeroClassRateData = abi.encode(Voting.Rate(Voting.Scope(false, 0), 0, 0, 2, 1));
        bytes memory zeroClassConvData = abi.encode(Voting.Scope(false, 0), uint128(2), uint64(1), uint64(1));

        vm.expectRevert(Actions.BadAction.selector);
        gm.propose(Actions.Kind.SeriesCap, seriesCapData, EVIDENCE, t - 1, t + 100, t + 500);
        vm.expectRevert(Actions.BadAction.selector);
        gm.propose(Actions.Kind.VotingRate, seriesRateData, EVIDENCE, t - 1, t + 100, t + 500);
        vm.expectRevert(Actions.BadAction.selector);
        gm.propose(Actions.Kind.Conversion, seriesConvData, EVIDENCE, t - 1, t + 100, t + 500);
        vm.expectRevert(Actions.BadAction.selector);
        gm.propose(Actions.Kind.VotingRate, zeroClassRateData, EVIDENCE, t - 1, t + 100, t + 500);
        vm.expectRevert(Actions.BadAction.selector);
        gm.propose(Actions.Kind.Conversion, zeroClassConvData, EVIDENCE, t - 1, t + 100, t + 500);

        // Now define series 99 under parent class 1.
        gm.proposeAndExecute(
            Actions.Kind.DefineSeries,
            abi.encode(Actions.Limit(99, Cap.Status.Capped, 400), uint128(1)),
            EVIDENCE,
            t + 500
        );

        // Open an unrelated proposal on class 2 and snapshot PreapproveCertificates epoch on class 2.
        uint256 class2Update = gm.propose(
            Actions.Kind.UpdateClass,
            abi.encode(Actions.ClassTerms(2, SecurityClass.PreferredStock, "ipfs://v2", address(0), "")),
            EVIDENCE,
            t - 1,
            t + 100,
            t + 500
        );
        uint256 preapproveEpochBefore = gm.authorizationEpoch(Actions.Kind.PreapproveCertificates, 2, 0);

        // Once series 99 exists, SeriesCap, VotingRate, and Conversion resolve classA = 1.
        uint256 seriesRate = gm.propose(Actions.Kind.VotingRate, seriesRateData, EVIDENCE, t - 1, t + 100, t + 500);
        assertEq(gm.proposals(seriesRate).classA, 1);

        // Executing series 99's VotingRate bumps classEpoch[1] only, leaving class 2 and classEpoch[0] untouched.
        gm.execute(seriesRate, seriesRateData);
        assertEq(uint256(gm.state(class2Update)), uint256(Gov.State.Approved));
        assertEq(gm.authorizationEpoch(Actions.Kind.PreapproveCertificates, 2, 0), preapproveEpochBefore);

        // SeriesCap and Conversion proposals for series 99 bind to parent class 1 and are invalidated by a class 1 split.
        uint256 seriesCap = gm.propose(Actions.Kind.SeriesCap, seriesCapData, EVIDENCE, t - 1, t + 100, t + 500);
        uint256 seriesConv = gm.propose(Actions.Kind.Conversion, seriesConvData, EVIDENCE, t - 1, t + 100, t + 500);
        assertEq(gm.proposals(seriesCap).classA, 1);
        assertEq(gm.proposals(seriesConv).classA, 1);

        gm.proposeAndExecute(
            Actions.Kind.Split,
            abi.encode(Cap.SplitTerms(1, 2, 1, Cap.Status.Undeclared, 0)),
            EVIDENCE,
            t + 500
        );
        vm.stopPrank();

        assertEq(uint256(gm.state(seriesCap)), uint256(Gov.State.Invalidated));
        assertEq(uint256(gm.state(seriesConv)), uint256(Gov.State.Invalidated));
        assertEq(uint256(gm.state(class2Update)), uint256(Gov.State.Approved));
    }

    function _yes() private pure returns (bool[] memory choices) {
        choices = new bool[](1);
        choices[0] = true;
    }
}

/// @dev Leaves a met round as RoundManager 5.2 left it before governance: no opening-reconciliation marker.
contract RoundMetBeforeUpgrade {
    function clearMarker(bytes32 roundId) external {
        RoundManagerStorage.RoundManagerData storage ds = RoundManagerStorage.roundManagerStorage();
        delete ds.unseeded[roundId];
        delete ds.unseededRounds;
    }
}

/// @notice Regression tests for PR #234 review findings #3, #4, #7, #9, #10 (round/deal/formation fixture).
contract GovernedRoundReviewRegressionsTest is MinimumRaiseFixture {
    Cap cm;
    Gov gm;
    bytes32 constant EVIDENCE = keccak256("round review regressions");
    address board = makeAddr("governing body");
    address recoveryBoard = makeAddr("recovery board");

    function setUp() public {
        _deployFixture(address(0));
    }

    function _adopt(uint256 authorized) private {
        _proposeAdoption(authorized);
        CyberCorp issuer = CyberCorp(corp);
        uint64 end = uint64(block.timestamp + 1 days);
        vm.startPrank(corpOwner);
        cm.seedCommitments(bytes32(0), new bytes32[](0));
        bytes32 hash = issuer.activationHash(board, EVIDENCE, end);
        issuer.proposeGovernance(board, EVIDENCE, end, hash);
        vm.stopPrank();
        vm.prank(board);
        issuer.acceptGoverningBody(hash);
    }

    function _proposeAdoption(uint256 authorized) private returns (bytes32 hash) {
        CyberCorp issuer = CyberCorp(corp);
        IssuanceManager im = IssuanceManager(issuer.issuanceManager());
        address[2] memory refs = [address(new Cap()), address(new Gov())];
        address[2] memory factories = [
            address(new CapitalizationManagerFactory(owner, refs[0])),
            address(new GovernanceManagerFactory(owner, refs[1]))
        ];
        vm.startPrank(corpOwner);
        issuer.installGovernance(factories, refs, EVIDENCE);
        cm = Cap(issuer.capitalizationManager());
        gm = Gov(issuer.governanceManager());
        cm.declareClassCap(1, Cap.Status.Capped, authorized, 0);
        cm.defineSeries(1, 1, Cap.Status.Uncapped, 0, 0);
        for (uint256 i; i < im.printersLength(); ++i) {
            cm.attach(i, 1);
        }
        gm.setInitialRate(Voting.Rate(Voting.Scope(false, 1), 0, 0, 1, 1));
        Actions.Policy memory policy;
        policy.proposers = Actions.Proposers.Holders;
        policy.requirements = new Voting.Requirement[](1);
        Voting.Scope[] memory scopes = new Voting.Scope[](1);
        scopes[0] = Voting.Scope(false, 1);
        policy.requirements[0] = Voting.Requirement(bytes32("common"), scopes, Voting.Basis.Direct, 0, 1, 2, true);
        gm.setInitialPolicy(Actions.Kind.ReplaceBody, policy);
        policy.body = true;
        gm.setInitialPolicy(Actions.Kind.Policy, policy);
        gm.setInitialPolicy(Actions.Kind.ClassCap, policy);
        Actions.Policy memory boardPolicy;
        boardPolicy.body = true;
        gm.setInitialPolicy(Actions.Kind.Split, boardPolicy);
        uint64 end = uint64(block.timestamp + 1 days);
        hash = issuer.activationHash(board, EVIDENCE, end);
        issuer.proposeGovernance(board, EVIDENCE, end, hash);
        vm.stopPrank();
    }

    function _signV2(Round memory draft, address[] memory printers, uint256 minimum, uint256 deadline)
        private
        view
        returns (bytes memory)
    {
        bytes32 roundId = keccak256(
            abi.encodePacked(
                draft.seriesType,
                draft.raiseCap,
                draft.minTicket,
                draft.maxTicket,
                uint8(draft.roundType),
                draft.startTime,
                draft.endTime,
                draft.templateId,
                draft.paymentToken,
                draft.pricePerUnit,
                draft.valuation,
                corp
            )
        );
        bytes32 original = RoundManagerStorage._hashEscrowedSignatureData(
            RoundManagerStorage.EscrowedSignatureData(
                roundId,
                uint8(draft.seriesType),
                draft.raiseCap,
                draft.minTicket,
                draft.maxTicket,
                uint8(draft.roundType),
                draft.startTime,
                draft.endTime,
                draft.templateId,
                draft.paymentToken,
                draft.pricePerUnit,
                draft.valuation,
                corp
            )
        );
        bytes32[] memory ordered = new bytes32[](printers.length);
        for (uint256 i; i < printers.length; ++i) {
            (uint256 cls, uint256 ser) = cm.scopeOf(printers[i]);
            ordered[i] = RoundTargets.target(printers[i], cls, ser, cm.currentSplitEpoch(printers[i]));
        }
        bytes32 targets = RoundTargets.hash(ordered, new CyberCertData[](0), minimum, deadline, corpOwner);
        bytes32 digest = EIP712Lib.hashTypedData(
            "RoundManager", "1", roundManager, keccak256(abi.encode(RoundTargets.ESCROW_TYPEHASH, original, targets))
        );
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(corpOwnerPrivKey, digest);
        return abi.encodePacked(r, s, v);
    }

    /// @notice Finding #3: Committed round allocations must settle during split Preparing so
    /// beginSplit can proceed, while unrelated new escrow mints remain Locked.
    function test_finding3_committedRoundSettlesDuringSplitPreparing() public {
        bytes32 roundId = _createMinimumRound(MAX_TICKET);
        _adopt(20000 ether);
        bytes32 a = _submitEOI(roundId, 0);
        _commit(_one(a), _oneAmount(MAX_TICKET));
        _markMet(roundId, _one(a));

        // Enter split Preparing (2-for-1 within the 20000 ether class cap).
        uint64 record = uint64(block.timestamp);
        vm.warp(record + 1);
        bytes memory splitAction = abi.encode(Cap.SplitTerms(1, 2, 1, Cap.Status.Undeclared, 0));
        vm.startPrank(board);
        uint256 splitId = gm.propose(Actions.Kind.Split, splitAction, EVIDENCE, record, record + 100, record + 500);
        gm.approveAsBody(splitId);
        gm.execute(splitId, splitAction);
        vm.stopPrank();
        assertEq(uint256(cm.phase()), uint256(Cap.Phase.Preparing));

        address printer = IssuanceManager(CyberCorp(corp).issuanceManager()).printers(0);
        vm.expectRevert(abi.encodeWithSelector(Cap.OpenObligations.selector, printer));
        cm.beginSplit();

        // Direct new escrow mint without reservation is still blocked during Preparing.
        IssuanceManager im = IssuanceManager(CyberCorp(corp).issuanceManager());
        address dm = CyberCorp(corp).dealManager();
        CertificateDetails memory d;
        d.unitsRepresented = 100 ether;
        vm.prank(corpOwner);
        vm.expectRevert(Cap.Locked.selector);
        im.createCert(printer, dm, d);

        // Committed round allocation settles cleanly during Preparing and clears the reservation.
        address capFactory = cm.upgradeFactory();
        assertTrue(capFactory != address(0));
        RoundManager(roundManager).settle(_one(a));
        _assertAllocated(a);
        // Guard against Solidity 0.8.28 transient `delete` corrupting persistent slot 1 (upgradeFactory + active).
        assertTrue(CyberCorp(corp).governanceActive());
        assertTrue(gm.active());
        assertTrue(cm.active());
        assertEq(cm.upgradeFactory(), capFactory);
        (,, uint256 outstanding, uint256 reserved) = cm.classCaps(1);
        assertEq(outstanding, 10000 ether);
        assertEq(reserved, 0);
        assertEq(cm.pendingLots(printer), 0);

        // Now beginSplit and completion succeed, keeping all three active and caps enforced.
        cm.beginSplit();
        cm.validateSplitBatch(10);
        cm.processSplitBatch(10);
        assertTrue(CyberCorp(corp).governanceActive());
        assertTrue(gm.active());
        assertTrue(cm.active());
        assertEq(cm.upgradeFactory(), capFactory);
        (,, outstanding, reserved) = cm.classCaps(1);
        assertEq(outstanding, 20000 ether);
        assertEq(reserved, 0);
        d.unitsRepresented = 1;
        vm.prank(corpOwner);
        vm.expectRevert(abi.encodeWithSelector(Cap.CapExceeded.selector, false, 1, 20000 ether, 20000 ether + 1));
        im.createCert(printer, investors[1], d);
    }

    /// @notice Finding #4: Missed formation acceptance deadline can be recovered by a governance
    /// officer re-proposing governance after expiry, without unlocking setup or allowing pre-expiry hijack.
    function test_finding4_missedFormationAcceptanceDeadlineRecovery() public {
        Formation.Company memory c = Formation.Company(
            bytes32("recover"),
            "RecoverCo",
            "Corp",
            "DE",
            "office",
            "forum",
            corpOwner,
            CompanyOfficer(corpOwner, "Officer", "office", "CEO")
        );
        Formation.Config memory cfg;
        cfg.references = [address(new Cap()), address(new Gov())];
        cfg.factories = [
            address(new CapitalizationManagerFactory(owner, cfg.references[0])),
            address(new GovernanceManagerFactory(owner, cfg.references[1]))
        ];
        cfg.body = board;
        cfg.deadline = uint64(block.timestamp + 1 days);
        cfg.classes = new Formation.Class[](1);
        cfg.classes[0] = Formation.Class(
            Actions.ClassTerms(1, SecurityClass.CommonStock, "", address(0), ""), Cap.Status.Capped, 100 ether
        );
        cfg.printers = new Formation.Printer[](1);
        cfg.printers[0] = Formation.Printer(
            1,
            0,
            CyberCertData(
                "Common", "COM", "", SecurityClass.CommonStock, SecuritySeries.SeriesA, address(0), "", new string[](0)
            )
        );
        cfg.rates = new Voting.Rate[](1);
        cfg.rates[0] = Voting.Rate(Voting.Scope(false, 1), 0, 0, 1, 1);
        cfg.policies = new Formation.Rule[](3);
        Actions.Policy memory policy;
        policy.proposers = Actions.Proposers.Holders;
        policy.requirements = new Voting.Requirement[](1);
        Voting.Scope[] memory scopes = new Voting.Scope[](1);
        scopes[0] = Voting.Scope(false, 1);
        policy.requirements[0] = Voting.Requirement(bytes32("common"), scopes, Voting.Basis.Direct, 0, 1, 2, true);
        cfg.policies[0] = Formation.Rule(Actions.Kind.ReplaceBody, 0, policy);
        cfg.policies[1] = Formation.Rule(Actions.Kind.Policy, 0, policy);
        cfg.policies[2] = Formation.Rule(Actions.Kind.ClassCap, 0, policy);
        cfg.founders = new Formation.Founder[](1);
        cfg.founders[0].recipient = investors[0];
        cfg.founders[0].details.unitsRepresented = 50 ether;

        bytes memory encoded = abi.encode(cfg);
        vm.prank(corpOwner);
        (address company,,,,) = corpFactory.deployGovernedCyberCorp(c, encoded, "");
        CyberCorp issuer = CyberCorp(company);
        (, bytes32 initialHash,) = issuer.pendingGoverningBody();

        // Officer cannot hijack/re-propose BEFORE the initial deadline expires.
        uint64 earlyDeadline = uint64(block.timestamp + 2 days);
        bytes32 earlyHash = issuer.activationHash(recoveryBoard, EVIDENCE, earlyDeadline);
        vm.prank(corpOwner);
        vm.expectRevert(CompanyGovernance.Unauthorized.selector);
        issuer.proposeGovernance(recoveryBoard, EVIDENCE, earlyDeadline, earlyHash);

        // Miss the deadline.
        vm.warp(cfg.deadline + 1);
        vm.prank(board);
        vm.expectRevert(CompanyGovernance.InvalidAcceptance.selector);
        issuer.acceptGoverningBody(initialHash);

        // Non-officers (board, factory, stranger) still cannot re-propose.
        uint64 newDeadline = cfg.deadline + 1 days;
        bytes32 newHash = issuer.activationHash(recoveryBoard, keccak256(encoded), newDeadline);
        vm.prank(board);
        vm.expectRevert(CompanyGovernance.Unauthorized.selector);
        issuer.proposeGovernance(recoveryBoard, keccak256(encoded), newDeadline, newHash);
        vm.prank(address(corpFactory));
        vm.expectRevert(CompanyGovernance.Unauthorized.selector);
        issuer.proposeGovernance(recoveryBoard, keccak256(encoded), newDeadline, newHash);

        // Officer still cannot mutate the committed formation setup.
        Cap capMgr = Cap(issuer.capitalizationManager());
        vm.prank(corpOwner);
        vm.expectRevert(CompanyModule.Unauthorized.selector);
        capMgr.declareClassCap(1, Cap.Status.Uncapped, 0, 0);

        // Founding officer recovers by re-proposing with a new deadline and incoming body.
        vm.prank(corpOwner);
        issuer.proposeGovernance(recoveryBoard, keccak256(encoded), newDeadline, newHash);

        // New body accepts: governance activates, founder cert is issued, formationHash stays set.
        vm.prank(recoveryBoard);
        issuer.acceptGoverningBody(newHash);
        assertTrue(issuer.governanceActive());
        assertEq(issuer.governingBody(), recoveryBoard);
        assertEq(issuer.formationHash(), keccak256(encoded));
        (,, uint256 outstanding,) = Cap(issuer.capitalizationManager()).classCaps(1);
        assertEq(outstanding, 50 ether);
    }

    /// @notice Finding #7: An admin cannot reinstate a voided escrow certificate (or assign a live
    /// certificate into an escrow), preventing stranded unvoidable escrow lots that block splits.
    function test_finding7_adminCannotUnvoidEscrowCertificateOrAssignToEscrow() public {
        _createPlainRound(VALUATION);
        _adopt(200 ether);
        DealManager dm = DealManager(CyberCorp(corp).dealManager());
        IssuanceManager im = IssuanceManager(CyberCorp(corp).issuanceManager());
        address printer = im.printers(0);

        // Mint an escrow certificate via DealManager.proposeDeal and void it from DealManager.
        address[] memory printers = new address[](1);
        printers[0] = printer;
        address[] memory parties = new address[](2);
        parties[0] = corpOwner;
        parties[1] = investors[0];
        string[][] memory values = new string[][](2);
        values[0] = new string[](2);
        values[1] = new string[](2);
        CertificateDetails[] memory certs = new CertificateDetails[](1);
        certs[0].unitsRepresented = 50 ether;
        vm.prank(corpOwner);
        (, uint256[] memory ids) = dm.proposeDeal(
            printers,
            address(paymentToken),
            MIN_TICKET,
            bytes32(uint256(777)),
            123,
            new string[](1),
            parties,
            certs,
            values,
            new address[](0),
            0,
            0
        );
        vm.prank(address(dm));
        LedgerEntryToken(printer).voidCert(ids[0]);
        assertEq(cm.pendingLots(printer), 0);

        // Admin attempting to unvoid the voided escrow certificate is refused.
        vm.prank(corpOwner);
        vm.expectRevert(CompanyModule.Unauthorized.selector);
        LedgerEntryToken(printer).unvoidCert(ids[0]);
        assertTrue(LedgerEntryToken(printer).isVoided(ids[0]));
        assertEq(cm.pendingLots(printer), 0);

        // Admin also cannot assign a holder's live certificate into DealManager escrow.
        vm.startPrank(corpOwner);
        LedgerEntryToken(printer).setGlobalLegalTransferable(true);
        uint256 liveId = im.createCertAndAssign(printer, investors[0], certs[0]);
        vm.expectRevert(CompanyModule.Unauthorized.selector);
        im.assignCert(printer, investors[0], liveId, address(dm), certs[0], "Escrow");
        vm.stopPrank();
        assertEq(cm.pendingLots(printer), 0);
    }

    /// @notice Finding #9: Large investors ($200k+ natural person / $1M+ entity) without a LeXcheX
    /// credential settle cleanly in governed rounds without calling requestMintFor, and any attached
    /// LeXcheXCondition is enforced up front at setCommitments rather than skipped.
    function test_finding9_governedRoundSkipsLexChexAutoMintAndEnforcesConditionUpFront() public {
        // Deploy governed company with a real lexchexAuth configured on factory (RoundManager gets no role).
        address factoryAuth = address(corpFactory.AUTH());
        vm.prank(owner);
        corpFactory.setLexchexAuth(factoryAuth);
        vm.prank(owner);
        RoundManagerFactory(rmFactory).setWhitelistedToken(address(paymentToken), true);

        Formation.Company memory c = Formation.Company(
            bytes32("lexchex"),
            "BigRoundCo",
            "Corp",
            "DE",
            "office",
            "forum",
            corpOwner,
            CompanyOfficer(corpOwner, "Officer", "office", "CEO")
        );
        Formation.Config memory cfg;
        cfg.references = [address(new Cap()), address(new Gov())];
        cfg.factories = [
            address(new CapitalizationManagerFactory(owner, cfg.references[0])),
            address(new GovernanceManagerFactory(owner, cfg.references[1]))
        ];
        cfg.body = board;
        cfg.deadline = uint64(block.timestamp + 1 days);
        cfg.classes = new Formation.Class[](1);
        cfg.classes[0] = Formation.Class(
            Actions.ClassTerms(1, SecurityClass.CommonStock, "", address(0), ""), Cap.Status.Uncapped, 0
        );
        cfg.printers = new Formation.Printer[](1);
        cfg.printers[0] = Formation.Printer(
            1,
            0,
            CyberCertData(
                "Common", "COM", "", SecurityClass.CommonStock, SecuritySeries.SeriesA, address(0), "", new string[](0)
            )
        );
        cfg.rates = new Voting.Rate[](1);
        cfg.rates[0] = Voting.Rate(Voting.Scope(false, 1), 0, 0, 1, 1);
        cfg.policies = new Formation.Rule[](3);
        Actions.Policy memory policy;
        policy.proposers = Actions.Proposers.Holders;
        policy.requirements = new Voting.Requirement[](1);
        Voting.Scope[] memory scopes = new Voting.Scope[](1);
        scopes[0] = Voting.Scope(false, 1);
        policy.requirements[0] = Voting.Requirement(bytes32("common"), scopes, Voting.Basis.Direct, 0, 1, 2, true);
        cfg.policies[0] = Formation.Rule(Actions.Kind.ReplaceBody, 0, policy);
        cfg.policies[1] = Formation.Rule(Actions.Kind.Policy, 0, policy);
        cfg.policies[2] = Formation.Rule(Actions.Kind.ClassCap, 0, policy);

        vm.prank(corpOwner);
        (address company,, address issuance,, address rmAddr) =
            corpFactory.deployGovernedCyberCorp(c, abi.encode(cfg), "");
        CyberCorp issuer = CyberCorp(company);
        assertEq(BorgAuth(corpFactory.lexchexAuth()).userRoles(rmAddr), 0);
        (, bytes32 hash,) = issuer.pendingGoverningBody();
        vm.prank(board);
        issuer.acceptGoverningBody(hash);

        corp = company;
        roundManager = rmAddr;
        cm = Cap(issuer.capitalizationManager());
        address[] memory printers = new address[](1);
        printers[0] = IssuanceManager(issuance).printers(0);

        // Mock: investor has NO LeXcheX credential, and requestMintFor would revert if invoked.
        address lexChex = RoundManager(roundManager).getLexChex();
        address lexChexMinter = address(0x0dD1a2a89eC172ac322B6a7a6c869180CBD0F960);
        address lexChexCondition = address(0x4a08547d57C8d01e59bA8F884aB90CEe0d6d5b42);
        vm.mockCall(lexChex, abi.encodeWithSelector(ILexChex.hasValidLexCheX.selector), abi.encode(false));
        vm.mockCallRevert(lexChexMinter, abi.encodeWithSelector(ILexChexMinter.requestMintFor.selector), "NO_ROLE");
        vm.mockCall(lexChexCondition, abi.encodeWithSelector(ICondition.checkCondition.selector), abi.encode(false));

        // Fund investor[0] with $250,000 USDC (6 decimals) and approve RoundManager.
        uint256 bigTicket = 250_000 * 10 ** 6;
        paymentToken.mint(investors[0], bigTicket * 2);
        vm.prank(investors[0]);
        paymentToken.approve(roundManager, type(uint256).max);

        // Case A: Round without LeXcheXCondition -> large natural person ($250k) & entity ($1.2M) settle cleanly.
        (Round memory draftA,) = _draft(RoundType.FounderApproved, VALUATION);
        draftA.raiseCap = 3_000_000 * 10 ** 6;
        draftA.maxTicket = 1_500_000 * 10 ** 6;
        draftA.escrowedSignature = _signV2(draftA, printers, 0, 0);
        vm.prank(corpOwner);
        bytes32 roundA = RoundManager(roundManager).createRoundWithPrinters(draftA, printers);

        naturalPersonNext = true;
        bytes32 agA = _submitEOIAs(roundA, investors[0], investorKeys[0], 1001, MIN_TICKET, bigTicket);
        vm.prank(corpOwner);
        RoundManager(roundManager).allocate(agA, bigTicket);
        _assertAllocated(agA);

        uint256 entityTicket = 1_200_000 * 10 ** 6;
        paymentToken.mint(investors[1], entityTicket);
        vm.prank(investors[1]);
        paymentToken.approve(roundManager, type(uint256).max);
        naturalPersonNext = false;
        bytes32 agEntity = _submitEOIAs(roundA, investors[1], investorKeys[1], 1002, MIN_TICKET, entityTicket);
        vm.prank(corpOwner);
        RoundManager(roundManager).allocate(agEntity, entityTicket);
        _assertAllocated(agEntity);

        // Case B: Minimum-raise round WITH LeXcheXCondition -> refused up front at setCommitments.
        (Round memory draftB,) = _draft(RoundType.FounderApproved, VALUATION + 1);
        draftB.raiseCap = 2_000_000 * 10 ** 6;
        draftB.maxTicket = 1_500_000 * 10 ** 6;
        draftB.roundConditions = new address[](1);
        draftB.roundConditions[0] = lexChexCondition;
        uint256 minDeadline = draftB.endTime + 1 days;
        draftB.escrowedSignature = _signV2(draftB, printers, bigTicket, minDeadline);
        vm.prank(corpOwner);
        bytes32 roundB =
            RoundManager(roundManager).createRoundWithPrintersAndMinimum(draftB, printers, bigTicket, minDeadline);

        naturalPersonNext = true;
        bytes32 agB = _submitEOIAs(roundB, investors[0], investorKeys[0], 1003, MIN_TICKET, bigTicket);
        vm.prank(corpOwner);
        vm.expectRevert(ILexScrowStorage.AgreementConditionsNotMet.selector);
        RoundManager(roundManager).setCommitments(_one(agB), _oneAmount(bigTicket));
    }

    /// @notice Finding #10: On a v2-signed round with targetCommitment != 0 (officer signed
    /// minimum=0, deadline=0), setRoundMinimum must be rejected, while createRoundWithPrintersAndMinimum
    /// with matching signed terms succeeds.
    function test_finding10_setRoundMinimumRejectedWhenOfficerSignedNoMinimum() public {
        _createPlainRound(VALUATION);
        _adopt(200000 ether);
        IssuanceManager im = IssuanceManager(CyberCorp(corp).issuanceManager());
        address[] memory printers = new address[](1);
        printers[0] = im.printers(0);

        // Officer signs v2 round with minimum=0, deadline=0.
        (Round memory draft,) = _draft(RoundType.FounderApproved, VALUATION + 10);
        draft.escrowedSignature = _signV2(draft, printers, 0, 0);
        vm.prank(corpOwner);
        bytes32 roundId = RoundManager(roundManager).createRoundWithPrinters(draft, printers);
        assertNotEq(RoundManager(roundManager).signedTargets(roundId), bytes32(0));

        // Owner tries to unilaterally attach minimum-raise terms -> must revert InvalidMinimum.
        vm.prank(corpOwner);
        vm.expectRevert(RoundManager.InvalidMinimum.selector);
        RoundManager(roundManager).setRoundMinimum(roundId, MIN_RAISE, draft.endTime + 1 days);

        // When the officer actually signs (MIN_RAISE, deadline), creation with minimum succeeds.
        (Round memory minDraft,) = _draft(RoundType.FounderApproved, VALUATION + 11);
        uint256 minDeadline = minDraft.endTime + 1 days;
        minDraft.escrowedSignature = _signV2(minDraft, printers, MIN_RAISE, minDeadline);
        vm.prank(corpOwner);
        bytes32 minRoundId =
            RoundManager(roundManager).createRoundWithPrintersAndMinimum(minDraft, printers, MIN_RAISE, minDeadline);
        (uint256 minRaise, uint256 deadline, bool met,,) = RoundManager(roundManager).getRoundMinimum(minRoundId);
        assertEq(minRaise, MIN_RAISE);
        assertEq(deadline, minDeadline);
        assertFalse(met);
    }

    /// @notice An investor in a round that met its minimum before the upgrade still receives shares.
    function test_roundMetBeforeUpgradeKeepsItsCapacity() public {
        bytes32 roundId = _createMinimumRound(MAX_TICKET);
        bytes32 a = _submitEOI(roundId, 0);
        _commit(_one(a), _oneAmount(MAX_TICKET));
        _markMet(roundId, _one(a));
        bytes memory code = roundManager.code;
        vm.etch(roundManager, type(RoundMetBeforeUpgrade).runtimeCode);
        RoundMetBeforeUpgrade(roundManager).clearMarker(roundId);
        vm.etch(roundManager, code);

        // The cap has room for this commitment only.
        CyberCorp issuer = CyberCorp(corp);
        bytes32 hash = _proposeAdoption(10000 ether);
        vm.prank(board);
        try issuer.acceptGoverningBody(hash) {}
        catch {
            // Activation may require the officer to list the round first.
            uint64 end = uint64(block.timestamp + 1 days);
            vm.startPrank(corpOwner);
            cm.seedCommitments(roundId, _one(a));
            hash = issuer.activationHash(board, EVIDENCE, end);
            issuer.proposeGovernance(board, EVIDENCE, end, hash);
            vm.stopPrank();
            vm.prank(board);
            issuer.acceptGoverningBody(hash);
        }
        assertTrue(cm.active());

        IssuanceManager im = IssuanceManager(issuer.issuanceManager());
        address printer = im.printers(0);
        CertificateDetails memory d;
        d.unitsRepresented = 10000 ether;
        vm.prank(corpOwner);
        try im.createCert(printer, recoveryBoard, d) {} catch {}

        try RoundManager(roundManager).settle(_one(a)) {} catch {}
        _assertAllocated(a);
    }

    /// @notice Renewing the escrowed signature of a v2-bound governed round must preserve the
    /// targetCommitment (reject v1 signatures that omit it, accept v2 signatures over the original
    /// signed endTime even after setRoundEndTime extends the round).
    function test_v2GovernedRoundRenewEscrowedSignature() public {
        _createPlainRound(VALUATION);
        _adopt(200000 ether);
        IssuanceManager im = IssuanceManager(CyberCorp(corp).issuanceManager());
        address[] memory printers = new address[](1);
        printers[0] = im.printers(0);

        (Round memory draft,) = _draft(RoundType.FounderApproved, VALUATION + 12);
        uint256 originalEndTime = draft.endTime;
        draft.escrowedSignature = _signV2(draft, printers, 0, 0);
        vm.prank(corpOwner);
        bytes32 roundId = RoundManager(roundManager).createRoundWithPrinters(draft, printers);
        assertNotEq(RoundManager(roundManager).signedTargets(roundId), bytes32(0));

        // Extend the round end time so _signedEndTime(round) differs from round.endTime.
        vm.prank(corpOwner);
        RoundManager(roundManager).setRoundEndTime(roundId, originalEndTime + 3 days);

        // A v1 signature (omitting targetCommitment) must be rejected on a v2-bound round.
        bytes32 v1Base = RoundManagerStorage._hashEscrowedSignatureData(
            RoundManagerStorage.EscrowedSignatureData({
                roundId: roundId,
                seriesType: uint8(draft.seriesType),
                raiseCap: draft.raiseCap,
                minTicket: draft.minTicket,
                maxTicket: draft.maxTicket,
                roundType: uint8(draft.roundType),
                startTime: draft.startTime,
                endTime: originalEndTime,
                templateId: draft.templateId,
                paymentToken: draft.paymentToken,
                pricePerUnit: draft.pricePerUnit,
                valuation: draft.valuation,
                companyAddress: corp
            })
        );
        (uint8 v1, bytes32 r1, bytes32 s1) =
            vm.sign(corpOwnerPrivKey, EIP712Lib.hashTypedData("RoundManager", "1", roundManager, v1Base));
        vm.prank(corpOwner);
        vm.expectRevert(RoundManager.InvalidEscrowedSignature.selector);
        RoundManager(roundManager).renewEscrowedSignature(roundId, abi.encodePacked(r1, s1, v1));

        // A v2 signature covering the original signedEndTime and targetCommitment succeeds.
        bytes memory v2Renewed = _signV2(draft, printers, 0, 0);
        vm.prank(corpOwner);
        RoundManager(roundManager).renewEscrowedSignature(roundId, v2Renewed);
        assertEq(RoundManager(roundManager).getRound(roundId).escrowedSignature, v2Renewed);

        // Subsequent allocation still succeeds with the renewed signature.
        bytes32 ag = _submitEOI(roundId, 0);
        vm.prank(corpOwner);
        RoundManager(roundManager).allocate(ag, MIN_TICKET);
        _assertAllocated(ag);
    }
}
