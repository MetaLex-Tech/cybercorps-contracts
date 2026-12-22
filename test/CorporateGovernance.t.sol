// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {CapitalizationManager as Cap} from "../src/CapitalizationManager.sol";
import {CyberCorp} from "../src/CyberCorp.sol";
import {GovernanceManager as Gov} from "../src/GovernanceManager.sol";
import "../src/IssuanceManagerFactory.sol";
import {SplitMath} from "../src/governance/SplitMath.sol";

import {CompanyGovernance} from "../src/governance/CompanyGovernance.sol";
import {CompanyModule} from "../src/governance/CompanyModule.sol";
import "../src/governance/CompanyModuleFactory.sol";
import {CorporateActions as Actions} from "../src/governance/CorporateActions.sol";
import {Voting} from "../src/governance/Voting.sol";
import {Test} from "forge-std/Test.sol";
import {IERC1271} from "openzeppelin-contracts/interfaces/IERC1271.sol";
import {ERC1967Proxy} from "openzeppelin-contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {IERC721Receiver} from "openzeppelin-contracts/token/ERC721/IERC721Receiver.sol";
import {ECDSA} from "openzeppelin-contracts/utils/cryptography/ECDSA.sol";

contract RecordHolder is IERC1271, IERC721Receiver {
    address public signer;
    uint256 public observed;
    Cap public cap;

    constructor(address key, Cap cm) {
        signer = key;
        cap = cm;
    }

    function rotate(address key) external {
        signer = key;
    }

    function isValidSignature(bytes32 digest, bytes calldata sig) external view returns (bytes4) {
        return ECDSA.recover(digest, sig) == signer ? IERC1271.isValidSignature.selector : bytes4(0xffffffff);
    }

    function onERC721Received(address, address, uint256, bytes calldata) external returns (bytes4) {
        (,, observed) = cap.available(msg.sender);
        return IERC721Receiver.onERC721Received.selector;
    }
}

contract CorporateGovernanceTest is Test {
    CyberCorp corp;
    IssuanceManager im;
    IssuanceManagerFactory imFactory;
    GovernanceManagerFactory govFactory;
    BorgAuth auth;
    Cap cm;
    Gov gm;
    LedgerEntryToken first;
    LedgerEntryToken second;
    address body = makeAddr("board");
    address officer = makeAddr("officer");
    address alice = vm.addr(0xA11CE);
    address bob = makeAddr("bob");
    address successor = makeAddr("successor");
    bytes32 constant EVIDENCE = keccak256("reconciled opening register and governing documents");
    uint64 cutoff;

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
        first.setGlobalLegalTransferable(true);
        second.setGlobalLegalTransferable(true);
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

    function _policy(bool replacement) internal pure returns (Actions.Policy memory policy) {
        policy.body = !replacement;
        policy.withdrawal = true;
        policy.mode = replacement ? Actions.Mode.Immediate : Actions.Mode.OfficerConfirmed;
        policy.proposers = replacement ? Actions.Proposers.Holders : Actions.Proposers.Body;
        policy.requirements = new Voting.Requirement[](1);
        Voting.Scope[] memory scopes = new Voting.Scope[](1);
        scopes[0] = Voting.Scope(false, 1);
        policy.requirements[0] = Voting.Requirement(bytes32("class"), scopes, Voting.Basis.Direct, 0, 1, 2, true);
    }

    function _install(uint256 limit, uint256 seriesLimit) internal {
        Cap capRef = new Cap();
        Gov govRef = new Gov();
        CapitalizationManagerFactory factory = new CapitalizationManagerFactory(address(this), address(capRef));
        govFactory = new GovernanceManagerFactory(address(this), address(govRef));
        corp.installGovernance([address(factory), address(govFactory)], [address(capRef), address(govRef)], EVIDENCE);
        cm = Cap(corp.capitalizationManager());
        gm = Gov(corp.governanceManager());
        assertEq(address(gm), govFactory.predict(EVIDENCE, address(corp)));
        cm.declareClassCap(1, Cap.Status.Capped, limit, 0);
        cm.defineSeries(7, 1, Cap.Status.Capped, seriesLimit, 0);
        cm.attach(0, 7);
        cm.attach(1, 7);
        gm.setInitialRate(Voting.Rate(Voting.Scope(false, 1), 0, 0, 1, 1));
        gm.setInitialPolicy(Actions.Kind.ReplaceBody, _policy(true));
        gm.setInitialPolicy(Actions.Kind.Policy, _policy(false));
        gm.setInitialPolicy(Actions.Kind.ClassCap, _policy(false));
        gm.setInitialPolicy(Actions.Kind.SeriesCap, _policy(false));
    }

    function _proposeSetup() internal returns (bytes32 expected) {
        uint64 end = uint64(block.timestamp + 1 days);
        expected = corp.activationHash(body, EVIDENCE, end);
        corp.proposeGovernance(body, EVIDENCE, end, expected);
    }

    function _activate() internal {
        cm.backfill(address(first), 100);
        cm.backfill(address(second), 100);
        bytes32 hash = _proposeSetup();
        vm.prank(body);
        corp.acceptGoverningBody(hash);
        cutoff = uint64(block.timestamp);
        vm.warp(cutoff + 1);
    }

    function _propose(Actions.Kind kind, bytes memory data) internal returns (uint256 id) {
        vm.prank(kind == Actions.Kind.ReplaceBody ? alice : body);
        id = gm.propose(kind, data, EVIDENCE, cutoff, uint64(block.timestamp + 100), uint64(block.timestamp + 500));
    }

    function _vote(uint256 id, address voter, uint256 group) internal {
        uint256[] memory groups = new uint256[](1);
        bool[] memory choices = new bool[](1);
        groups[0] = group;
        choices[0] = true;
        vm.prank(voter);
        gm.consent(id, groups, choices);
    }

    function _limit(uint256 value) internal pure returns (bytes memory) {
        return abi.encode(Actions.Limit(1, Cap.Status.Capped, value));
    }

    function _used(uint256 expected) internal view {
        (,, uint256 amount,) = cm.classCaps(1);
        assertEq(amount, expected);
        (,, amount,) = cm.seriesCaps(7);
        assertEq(amount, expected);
    }

    function test_backfillConcurrentEditsAndExactAcceptance() public {
        _mint(first, alice, 30);
        _mint(first, bob, 50);
        _install(80, 100);
        cm.backfill(address(first), 1);
        im.assignCert(address(first), bob, 1, bob, _details(55), "Bob");
        _mint(second, alice, 5);
        (bool ready,, uint256 room) = cm.available(address(first));
        assertFalse(ready);
        assertEq(room, 0);
        bytes32 hash = _proposeSetup();
        vm.expectRevert(CompanyGovernance.InvalidAcceptance.selector);
        corp.acceptGoverningBody(hash);
        vm.expectRevert(Cap.IncompleteRegister.selector);
        vm.prank(body);
        corp.acceptGoverningBody(hash);
        cm.backfill(address(first), 1);
        cm.backfill(address(first), 1);
        _used(90);
        vm.expectRevert(Cap.IncompleteRegister.selector);
        vm.prank(body);
        corp.acceptGoverningBody(hash);
        cm.declareClassCap(1, Cap.Status.Capped, 90, 0);
        vm.expectRevert(CompanyGovernance.InvalidAcceptance.selector);
        vm.prank(body);
        corp.acceptGoverningBody(hash);
        _activate();
        assertEq(gm.balanceAt(address(first), bob, cutoff), 55);
        vm.expectRevert(Gov.InvalidTime.selector);
        gm.balanceAt(address(first), alice, cutoff - 1);
        vm.expectRevert(Gov.InvalidTime.selector);
        gm.balanceAt(address(first), alice, cutoff + 1);
    }

    function test_sharedCapSameOwnerCallbacksAndReinstatement() public {
        _install(140, 100);
        _activate();
        _mint(first, alice, 70);
        RecordHolder wallet = new RecordHolder(alice, cm);
        _mint(second, address(wallet), 30);
        assertEq(wallet.observed(), 0);
        _used(100);
        vm.expectRevert(abi.encodeWithSelector(Cap.CapExceeded.selector, true, 7, 100, 101));
        im.assignCert(address(first), alice, 0, alice, _details(71), "");
        first.increaseUnitsReserved(0, 1);
        vm.expectRevert(ILedgerEntryToken.CertificateReserved.selector);
        first.voidCert(0);
        vm.expectRevert(ILedgerEntryToken.CertificateReserved.selector);
        im.assignCert(address(first), alice, 0, alice, _details(50), "");
        first.decreaseUnitsReserved(0, 1);
        first.voidCert(0);
        first.voidCert(0);
        _used(30);
        vm.expectRevert(ILedgerEntryToken.VoidCertificate.selector);
        first.increaseUnitsReserved(0, 1);
        _mint(second, bob, 1);
        vm.expectRevert(abi.encodeWithSelector(Cap.CapExceeded.selector, true, 7, 100, 101));
        first.unvoidCert(0);
        second.voidCert(1);
        first.unvoidCert(0);
        vm.expectRevert(LedgerEntryTokenStorage.NotVoided.selector);
        first.unvoidCert(0);
        _used(100);
    }

    function test_reclassificationAndIndependentCommonClasses() public {
        _install(100, 80);
        uint256 other = im.defineSecurityClass(SecurityClass.CommonStock, "", address(0), "");
        assertEq(other, 2);
        cm.declareClassCap(2, Cap.Status.Capped, 0, 0);
        gm.setInitialRate(Voting.Rate(Voting.Scope(false, 2), 0, 0, 10, 1));
        im.assignPrinterScope(address(second), 2, 0);
        _activate();
        _mint(first, alice, 75);
        vm.expectRevert(abi.encodeWithSelector(Cap.CapExceeded.selector, false, 2, 0, 1));
        _mint(second, bob, 1);
        vm.expectRevert(IssuanceManager.GovernanceRequired.selector);
        _printer("ambiguous");
        vm.expectRevert(IssuanceManager.GovernanceRequired.selector);
        im.setPrinterClass(address(first), 2);
        vm.expectRevert(CompanyModule.Unauthorized.selector);
        vm.prank(officer);
        cm.declareClassCap(2, Cap.Status.Uncapped, 0, 1);
        vm.expectRevert(Cap.UnknownPrinter.selector);
        cm.onLotUnitsChange(0, alice, 7, 0, alice);
    }

    function test_actualPoolAtCapAndForcedBurn() public {
        _mint(first, alice, 100 ether);
        im.deployCyberScrip(
            address(first),
            new ITransferRestrictionHook[](0),
            new ICondition[](0),
            new ICondition[](0),
            0,
            1,
            1,
            new uint256[](0),
            false,
            false,
            true,
            false
        );
        _install(100 ether, 100 ether);
        _activate();
        vm.prank(alice);
        im.scripifyCert(address(first), 0, 30 ether, alice);
        _used(100 ether);
        assertEq(first.getActiveCertificateDetails(0).unitsRepresented, 70 ether);
        assertEq(first.getCertificateDetails(0).unitsRepresented, 100 ether);
        vm.prank(alice);
        im.convertScripToCert(address(first), 20 ether);
        _used(100 ether);
        im.forceScripBurn(address(first), alice, 10 ether);
        _used(90 ether);
    }

    function test_capRequiresAllTalliesAndCurrentOfficer() public {
        _mint(first, alice, 60);
        _mint(second, bob, 40);
        _install(100, 200);
        _activate();
        bytes memory data = _limit(150);
        uint256 id = _propose(Actions.Kind.ClassCap, data);
        vm.prank(body);
        gm.approveAsBody(id);
        _vote(id, alice, 0);
        im.assignCert(address(first), alice, 0, bob, _details(60), "Bob");
        assertEq(gm.balanceAt(address(first), alice, cutoff), 60);
        vm.warp(block.timestamp + 101);
        vm.expectRevert(abi.encodeWithSelector(Cap.CapExceeded.selector, false, 1, 100, 101));
        _mint(first, bob, 1);
        vm.expectRevert(Gov.InvalidProposal.selector);
        gm.execute(id, _limit(151));
        vm.expectRevert(CompanyModule.Unauthorized.selector);
        vm.prank(bob);
        gm.execute(id, data);
        vm.prank(officer);
        gm.execute(id, data);
        _mint(second, bob, 50);
        _used(150);
        vm.expectRevert(Gov.NotApproved.selector);
        gm.execute(id, data);
    }

    function test_weakeningAndElectionRequireOldRules() public {
        _mint(first, alice, 60);
        _mint(second, bob, 40);
        _install(100, 200);
        _activate();
        uint256 pending = _propose(Actions.Kind.ClassCap, _limit(150));
        bytes memory data = abi.encode(successor);
        uint256 id = _propose(Actions.Kind.ReplaceBody, data);
        _vote(id, alice, 0);
        vm.prank(body);
        vm.expectRevert(CompanyModule.Unauthorized.selector);
        gm.cancel(id);
        vm.warp(block.timestamp + 100);
        gm.execute(id, data);
        assertEq(corp.governingBody(), body);
        (, bytes32 hash,) = corp.pendingGoverningBody();
        vm.prank(successor);
        corp.acceptGoverningBody(hash);
        assertEq(corp.governingBody(), successor);
        assertEq(uint256(gm.state(pending)), uint256(Gov.State.Invalidated));
    }

    function _signed(uint256 id, address holder, uint256 key) internal view returns (Gov.Consent[] memory list) {
        list = new Gov.Consent[](1);
        list[0] = Gov.Consent(holder, 0, true, gm.nonces(holder), uint64(block.timestamp + 90), "");
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(key, gm.consentDigest(id, list[0]));
        list[0].signature = abi.encodePacked(r, s, v);
    }

    function test_relayedEOAAnd1271WithdrawalFinality() public {
        _install(100, 200);
        RecordHolder wallet = new RecordHolder(alice, cm);
        _mint(first, alice, 40);
        _mint(second, address(wallet), 60);
        _activate();
        uint256 id = _propose(Actions.Kind.ClassCap, _limit(140));
        Gov.Consent[] memory revoked = _signed(id, alice, 0xA11CE);
        vm.prank(alice);
        gm.invalidateNonce();
        vm.expectRevert(Gov.InvalidConsent.selector);
        gm.submitConsents(id, revoked);
        Gov.Consent[] memory signatures = _signed(id, alice, 0xA11CE);
        gm.submitConsents(id, signatures);
        vm.expectRevert(Gov.AlreadyParticipated.selector);
        _vote(id, alice, 0);
        vm.prank(alice);
        gm.withdraw(id, 0);
        vm.expectRevert(Gov.InvalidConsent.selector);
        gm.submitConsents(id, signatures);
        vm.expectRevert(Gov.AlreadyParticipated.selector);
        _vote(id, alice, 0);
        gm.submitConsents(id, _signed(id, address(wallet), 0xA11CE));
        wallet.rotate(bob);
        vm.warp(block.timestamp + 100);
        vm.prank(address(wallet));
        vm.expectRevert(Gov.InvalidConsent.selector);
        gm.withdraw(id, 0);
        (uint256 yes, uint256 total,, bool passed,) = gm.tally(id, 0);
        assertEq(yes, 60);
        assertEq(total, 100);
        assertTrue(passed);
    }

    function testFuzz_ratioAndOutstandingThreshold(uint72 a, uint72 b) public {
        _mint(first, alice, uint256(a) + 1);
        _mint(second, bob, uint256(b) + 1);
        _install(type(uint128).max, type(uint128).max);
        gm.setInitialRate(Voting.Rate(Voting.Scope(true, 7), 0, 0, 1, 10));
        _activate();
        uint256 id = _propose(Actions.Kind.ClassCap, _limit(10));
        _vote(id, alice, 0);
        (uint256 yes, uint256 total, uint256 scale, bool passed,) = gm.tally(id, 0);
        assertEq(yes, uint256(a) + 1);
        assertEq(total, uint256(a) + uint256(b) + 2);
        assertEq(scale, 10);
        assertEq(passed, a > b);
    }

    function test_jointAndSeparateMajoritiesAndDuplicateScope() public {
        _mint(first, alice, 60);
        _mint(first, bob, 40);
        _mint(second, alice, 41);
        _mint(second, bob, 59);
        _install(200, 200);
        im.defineSecurityClass(SecurityClass.PreferredStock, "", address(0), "");
        cm.declareClassCap(2, Cap.Status.Capped, 100, 0);
        im.assignPrinterScope(address(first), 2, 0);
        // High direct weight should never be multiplied into an as-converted vote.
        gm.setInitialRate(Voting.Rate(Voting.Scope(false, 2), 0, 0, 10, 1));
        cm.setConversion(false, 2, 1, 1, 1, 0);
        Actions.Policy memory policy = _policy(false);
        Voting.Requirement[] memory groups = new Voting.Requirement[](3);
        Voting.Scope[] memory pooled = new Voting.Scope[](3);
        pooled[0] = Voting.Scope(false, 1);
        pooled[1] = Voting.Scope(true, 7);
        pooled[2] = Voting.Scope(false, 2);
        groups[0] = Voting.Requirement(bytes32("combined"), pooled, Voting.Basis.Converted, 1, 1, 2, true);
        groups[1] = policy.requirements[0];
        Voting.Scope[] memory preferred = new Voting.Scope[](1);
        preferred[0] = Voting.Scope(false, 2);
        groups[2] = Voting.Requirement(bytes32("preferred"), preferred, Voting.Basis.Units, 0, 1, 2, true);
        policy.requirements = groups;
        gm.setInitialPolicy(Actions.Kind.ClassCap, policy);
        _activate();
        uint256 id = _propose(Actions.Kind.ClassCap, _limit(300));
        vm.prank(body);
        gm.approveAsBody(id);
        _vote(id, alice, 0);
        _vote(id, alice, 1);
        _vote(id, alice, 2);
        (uint256 yes, uint256 total,, bool pooledPassed,) = gm.tally(id, 0);
        assertEq(yes, 101);
        assertEq(total, 200);
        assertTrue(pooledPassed);
        (yes, total,, pooledPassed,) = gm.tally(id, 1);
        assertEq(yes, 41);
        assertEq(total, 100);
        assertFalse(pooledPassed);
        vm.warp(block.timestamp + 101);
        assertEq(uint256(gm.state(id)), uint256(Gov.State.Defeated));
        vm.expectRevert(Gov.NotApproved.selector);
        vm.prank(officer);
        gm.execute(id, _limit(300));
    }

    function test_explicitZeroMatterOverrideAndEmptyDenominator() public {
        _mint(first, alice, 2);
        _mint(second, bob, 1);
        _install(100, 100);
        gm.setInitialRate(Voting.Rate(Voting.Scope(true, 7), 0, 0, 0, 1));
        gm.setInitialRate(Voting.Rate(Voting.Scope(false, 1), gm.matter(Actions.Kind.ClassCap), bytes32("class"), 3, 2));
        Actions.Policy memory policy = _policy(false);
        policy.requirements[0].strict = false;
        policy.requirements[0].numerator = 2;
        policy.requirements[0].denominator = 3;
        gm.setInitialPolicy(Actions.Kind.ClassCap, policy);
        _activate();
        uint256 id = _propose(Actions.Kind.ClassCap, _limit(300));
        _vote(id, alice, 0);
        (uint256 yes, uint256 total, uint256 scale, bool passed,) = gm.tally(id, 0);
        assertEq(yes, 6);
        assertEq(total, 9);
        assertEq(scale, 2);
        assertTrue(passed);
        uint256 other = _propose(Actions.Kind.SeriesCap, abi.encode(Actions.Limit(7, Cap.Status.Capped, 150)));
        (,,, passed,) = gm.tally(other, 0);
        assertFalse(passed);
        vm.expectRevert(Gov.NotEligible.selector);
        _vote(other, alice, 0);
    }

    function test_adminCannotOverridePoliciesOrPublishedReferences() public {
        _mint(first, alice, 1);
        _install(100, 100);
        Actions.Policy memory policy = _policy(false);
        policy.mode = Actions.Mode.Timelock;
        policy.delay = 60;
        gm.setInitialPolicy(Actions.Kind.Upgrade, policy);
        _activate();
        Gov next = new Gov();
        vm.expectRevert(CompanyModule.Unauthorized.selector);
        gm.upgradeToAndCall(address(next), "");
        vm.expectRevert(IssuanceManager.GovernanceRequired.selector);
        im.upgradeCertPrinterBeaconImplementation(address(first));
        vm.expectRevert(IssuanceManager.GovernanceRequired.selector);
        im.upgradeScripBeaconImplementation(address(first));
        vm.expectRevert(IssuanceManager.GovernanceRequired.selector);
        im.upgradeToAndCall(address(next), "");
        vm.expectRevert(CompanyGovernance.Unauthorized.selector);
        corp.upgradeToAndCall(address(next), "");
        vm.expectRevert(CompanyGovernance.Unauthorized.selector);
        corp.setIssuanceManager(bob);
        bytes memory data = abi.encode(Actions.Component.Governance, address(next), bytes(""));
        uint256 id = _propose(Actions.Kind.Upgrade, data);
        vm.prank(body);
        gm.approveAsBody(id);
        _vote(id, alice, 0);
        vm.warp(block.timestamp + 100);
        vm.expectRevert(Gov.InvalidTime.selector);
        gm.execute(id, data);
        vm.warp(block.timestamp + 60);
        vm.expectRevert(CompanyModule.InvalidReference.selector);
        gm.execute(id, data);
        govFactory.setRefImplementation(address(next));
        gm.execute(id, data);
        assertEq(gm.governanceEpoch(), 2);
        assertEq(gm.balanceAt(address(first), alice, cutoff), 1);
        assertEq(address(gm.company()), address(corp));
    }

    function _split(uint64 n, uint64 d, Cap.Status status, uint256 amount) internal returns (uint256 id) {
        bytes memory data = abi.encode(Cap.SplitTerms(1, n, d, status, amount));
        id = _propose(Actions.Kind.Split, data);
        vm.prank(body);
        gm.approveAsBody(id);
        _vote(id, alice, 0);
        vm.warp(block.timestamp + 101);
        vm.prank(officer);
        gm.execute(id, data);
    }

    function test_fixedCapRefusalThenCompoundSplitWithResume() public {
        _mint(first, alice, 40);
        _mint(second, alice, 40);
        _install(100, 200);
        gm.setInitialPolicy(Actions.Kind.Split, _policy(false));
        _activate();
        _split(2, 1, Cap.Status.Undeclared, 0);
        cm.beginSplit();
        vm.expectRevert(abi.encodeWithSelector(Cap.CapExceeded.selector, false, 1, 100, 160));
        cm.validateSplitBatch(10);
        _used(80);
        assertEq(first.getActiveCertificateDetails(0).unitsRepresented, 40);
        vm.prank(officer);
        cm.abortSplit();
        assertEq(cm.currentSplitEpoch(address(first)), 0);
        uint256 id = _split(2, 1, Cap.Status.Capped, 200);
        assertEq(gm.proposalPolicy(id).requirements.length, 1);
        cm.beginSplit();
        uint64 during = uint64(block.timestamp);
        cm.validateSplitBatch(1);
        cm.validateSplitBatch(3);
        assertEq(cm.projectedClass(id), 160);
        vm.expectRevert(Cap.Locked.selector);
        first.voidCert(0);
        vm.expectRevert(Cap.Locked.selector);
        first.setAcquisitionTimestamp(0, 1);
        vm.expectRevert(Cap.Locked.selector);
        vm.prank(alice);
        first.transferFrom(alice, bob, 0);
        cm.processSplitBatch(1);
        assertEq(first.getActiveCertificateDetails(0).unitsRepresented, 80);
        assertEq(second.getActiveCertificateDetails(0).unitsRepresented, 40);
        (bool ready,,) = cm.available(address(first));
        assertFalse(ready);
        vm.prank(body);
        vm.expectRevert(Cap.SplitState.selector);
        cm.abortSplit();
        vm.warp(block.timestamp + 1);
        vm.expectRevert(Gov.InvalidTime.selector);
        gm.balanceAt(address(first), alice, during);
        vm.prank(bob);
        cm.processSplitBatch(5);
        _used(160);
        assertEq(cm.currentSplitEpoch(address(second)), 1);
        vm.warp(during + 2);
        assertEq(gm.balanceAt(address(first), alice, cutoff), 40);
        assertEq(gm.balanceAt(address(first), alice, during + 1), 80);
        _mint(second, alice, 40);
        vm.expectRevert(abi.encodeWithSelector(Cap.CapExceeded.selector, false, 1, 200, 201));
        _mint(first, bob, 1);
    }

    function test_reverseSplitRoundsDownSubWeiAndKeepsVoidAndZeroLots() public {
        _mint(first, alice, 5 ether + 9);
        _mint(first, alice, 5 ether + 9);
        _mint(second, bob, 9);
        _mint(second, bob, 100);
        second.voidCert(1);
        _install(100 ether, 100 ether);
        gm.setInitialPolicy(Actions.Kind.Split, _policy(false));
        _activate();
        uint64 issue = first.issueTimestamp(0);
        _split(1, 10, Cap.Status.Undeclared, 0);
        cm.beginSplit();
        cm.validateSplitBatch(10);
        cm.processSplitBatch(10);
        _used(1 ether);
        assertEq(first.getActiveCertificateDetails(0).unitsRepresented, 0.5 ether);
        assertEq(first.getActiveCertificateDetails(1).unitsRepresented, 0.5 ether);
        assertEq(first.issueTimestamp(0), issue);
        assertFalse(second.isVoided(0));
        assertTrue(second.isVoided(1));
        second.unvoidCert(1);
        _used(1 ether + 10);
    }

    function test_reverseSplitRejectsEliminatingAllBackingBeforeFirstWrite() public {
        _mint(first, alice, 1);
        _mint(second, alice, 100);
        im.deployCyberScrip(
            address(first),
            new ITransferRestrictionHook[](0),
            new ICondition[](0),
            new ICondition[](0),
            0,
            1,
            1,
            new uint256[](0),
            false,
            false,
            true,
            false
        );
        _install(101, 101);
        gm.setInitialPolicy(Actions.Kind.Split, _policy(false));
        vm.prank(alice);
        im.scripifyCert(address(first), 0, 1, alice);
        _activate();
        _split(1, 10, Cap.Status.Undeclared, 0);
        vm.expectRevert(SplitMath.InsolventVault.selector);
        cm.beginSplit();
        vm.prank(body);
        cm.abortSplit();
        _used(101);
        assertEq(second.getActiveCertificateDetails(0).unitsRepresented, 100);
        assertEq(cm.currentSplitEpoch(address(first)), 0);
        vm.prank(alice);
        im.convertScripToCert(address(first), 1);
        _used(101);
    }

    function test_timelockStartsAtFinalityAndCannotReopenVoting() public {
        _mint(first, alice, 100);
        _install(100, 200);
        Actions.Policy memory policy = _policy(false);
        policy.mode = Actions.Mode.Timelock;
        policy.delay = 20;
        gm.setInitialPolicy(Actions.Kind.ClassCap, policy);
        _activate();
        bytes memory data = _limit(175);
        uint256 id = _propose(Actions.Kind.ClassCap, data);
        _vote(id, alice, 0);
        vm.prank(body);
        gm.approveAsBody(id);
        vm.warp(cutoff + 101);
        assertEq(uint8(gm.state(id)), uint8(Gov.State.Approved));
        vm.prank(alice);
        vm.expectRevert(Gov.InvalidConsent.selector);
        gm.withdraw(id, 0);
        vm.warp(cutoff + 120);
        vm.expectRevert(Gov.InvalidTime.selector);
        gm.execute(id, data);
        vm.warp(cutoff + 121);
        vm.prank(bob);
        gm.execute(id, data);
        (, uint256 amount,,) = cm.classCaps(1);
        assertEq(amount, 175);
    }

    function test_splitVaultAndConversionPreserveBacking() public {
        _mint(first, alice, 100 ether);
        _mint(second, alice, 20 ether);
        im.deployCyberScrip(
            address(first),
            new ITransferRestrictionHook[](0),
            new ICondition[](0),
            new ICondition[](0),
            0,
            1,
            1,
            new uint256[](0),
            false,
            false,
            true,
            false
        );
        _install(500 ether, 500 ether);
        im.defineSecurityClass(SecurityClass.PreferredStock, "", address(0), "");
        cm.declareClassCap(2, Cap.Status.Uncapped, 0, 0);
        gm.setInitialRate(Voting.Rate(Voting.Scope(false, 2), 0, 0, 1, 1));
        cm.setConversion(false, 1, 2, 1, 1, 0);
        cm.setConversion(false, 2, 1, 1, 1, 0);
        gm.setInitialPolicy(Actions.Kind.Split, _policy(false));
        vm.prank(alice);
        im.scripifyCert(address(first), 0, 100 ether, alice);
        _activate();
        assertEq(gm.balanceAt(address(first), alice, cutoff), 0);
        assertEq(gm.balanceAt(address(first), address(0), cutoff), 0);
        _split(2, 1, Cap.Status.Undeclared, 0);
        cm.beginSplit();
        cm.validateSplitBatch(10);
        cm.processSplitBatch(1);
        assertEq(first.getCertificateDetails(0).unitsRepresented, 0);
        cm.processSplitBatch(10);
        assertFalse(first.isVoided(0));
        assertEq(first.getCertificateDetails(0).unitsRepresented, 200 ether);
        (uint64 a, uint64 b) = cm.conversionAt(false, 1, 2, uint64(block.timestamp));
        assertEq(a, 1);
        assertEq(b, 2);
        (a, b) = cm.conversionAt(false, 2, 1, uint64(block.timestamp));
        assertEq(a, 2);
        assertEq(b, 1);
        vm.prank(alice);
        im.convertScripToCert(address(first), 100 ether);
        assertEq(first.getActiveCertificateDetails(0).unitsRepresented, 200 ether);
        _used(240 ether);
    }
}
