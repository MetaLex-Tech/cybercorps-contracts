// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {CapitalizationManager as Cap} from "../src/CapitalizationManager.sol";
import {CyberCorp} from "../src/CyberCorp.sol";
import {CompanyOfficer, CyberCertData, SecurityClass, SecuritySeries} from "../src/CyberCorpConstants.sol";

import {CyberCorpFactory} from "../src/CyberCorpFactory.sol";
import {CyberCorpSingleFactory} from "../src/CyberCorpSingleFactory.sol";

import {DealManager} from "../src/DealManager.sol";
import {GovernanceManager as Gov} from "../src/GovernanceManager.sol";
import {IssuanceManager} from "../src/IssuanceManager.sol";
import {IssuanceManagerFactory} from "../src/IssuanceManagerFactory.sol";
import {LedgerEntryToken} from "../src/LedgerEntryToken.sol";
import {PumpCorpFactory} from "../src/PumpCorpFactory.sol";

import {RoundManager} from "../src/RoundManager.sol";
import {FormationRounds} from "../src/governance/FormationRounds.sol";

import {GovernedFormation as Formation} from "../src/governance/GovernedFormation.sol";
import {RoundTargets} from "../src/governance/RoundTargets.sol";
import {CertificateDetails} from "../src/interfaces/ILedgerEntryToken.sol";

import {EIP712Lib} from "../src/libs/EIP712Lib.sol";
import {Round, RoundType} from "../src/libs/RoundLib.sol";
import {EOI, RoundManagerStorage} from "../src/storage/RoundManagerStorage.sol";
import {ERC1967Proxy} from "openzeppelin-contracts/proxy/ERC1967/ERC1967Proxy.sol";

import {CompanyGovernance} from "../src/governance/CompanyGovernance.sol";

import {CompanyModule} from "../src/governance/CompanyModule.sol";
import {CapitalizationManagerFactory, GovernanceManagerFactory} from "../src/governance/CompanyModuleFactory.sol";
import {CorporateActions as Actions} from "../src/governance/CorporateActions.sol";
import {Voting} from "../src/governance/Voting.sol";
import {BorgAuth} from "../src/libs/auth.sol";
import {MinimumRaiseFixture} from "./RoundManagerMinimumRaiseTest.t.sol";
import {CyberAgreementUtils} from "./libs/CyberAgreementUtils.sol";

import {GovernancePreflight as Check} from "../script/GovernancePreflight.s.sol";
import {LedgerEntryTokenStorage} from "../src/storage/LedgerEntryTokenStorage.sol";

contract GovernedMinimumRaiseTest is MinimumRaiseFixture {
    Cap cm;
    Gov gm;
    bytes32 constant EVIDENCE = keccak256("reconciliation");
    address board = makeAddr("governing body");

    function setUp() public {
        _deployFixture(address(0));
    }

    function _adopt(uint256 authorized, bytes32 roundId, bytes32[] memory opening) private {
        CyberCorp issuer = CyberCorp(corp);
        IssuanceManager im = IssuanceManager(issuer.issuanceManager());
        address[2] memory refs = [address(new Cap()), address(new Gov())];
        address[2] memory factories = [
            address(new CapitalizationManagerFactory(owner, refs[0])),
            address(new GovernanceManagerFactory(owner, refs[1]))
        ];
        vm.expectRevert(CompanyGovernance.Unauthorized.selector);
        vm.prank(address(corpFactory));
        issuer.installGovernance(factories, refs, EVIDENCE);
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
        if (opening.length == 0) {
            cm.seedCommitments(bytes32(0), new bytes32[](0));
        }
        uint64 end = uint64(block.timestamp + 1 days);
        bytes32 hash = issuer.activationHash(board, EVIDENCE, end);
        issuer.proposeGovernance(board, EVIDENCE, end, hash);
        vm.stopPrank();
        if (opening.length != 0) {
            vm.prank(board);
            vm.expectRevert(RoundManager.GovernanceRequired.selector);
            issuer.acceptGoverningBody(hash);
            assertFalse(cm.active());
            vm.startPrank(corpOwner);
            cm.seedCommitments(roundId, opening);
            bytes32 reconciled = issuer.activationHash(board, EVIDENCE, end);
            assertNotEq(reconciled, hash);
            hash = reconciled;
            issuer.proposeGovernance(board, EVIDENCE, end, hash);
            vm.stopPrank();
        }
        vm.prank(board);
        issuer.acceptGoverningBody(hash);
    }

    function _check(uint256 expectedUnits, uint256 expectedReserved) internal view {
        (,, uint256 units, uint256 reserved) = cm.classCaps(1);
        assertEq(units, expectedUnits);
        assertEq(reserved, expectedReserved);
        (,, units, reserved) = cm.seriesCaps(1);
        assertEq(units, expectedUnits);
        assertEq(reserved, expectedReserved);
    }

    function test_bindingCapacityAndSettlementDespiteChangedDecimals() public {
        bytes32 roundId = _createMinimumRound(MIN_RAISE);
        _adopt(20000 ether, roundId, new bytes32[](0));
        bytes32 a = _submitEOI(roundId, 0);
        bytes32 b = _submitEOI(roundId, 1);
        (bytes32[] memory ids, uint256[] memory values) = _batch(a, b, MAX_TICKET, MAX_TICKET);
        _commit(ids, values);
        _check(0, 0);
        _markMet(roundId, ids);
        _check(0, 20000 ether);
        (uint256 committed, uint8 decimals) = RoundManager(roundManager).getCommittedUnits(a);
        assertEq(committed, 10000 ether);
        assertEq(decimals, 6);
        vm.mockCall(address(paymentToken), abi.encodeWithSignature("decimals()"), abi.encode(uint8(18)));
        RoundManager(roundManager).settle(_one(a));
        _assertAllocated(a);
        _check(10000 ether, 10000 ether);
        RoundManager(roundManager).settle(_one(b));
        _assertAllocated(b);
        _check(20000 ether, 0);
        vm.expectRevert(abi.encodeWithSelector(RoundManager.NotCommitted.selector, b));
        RoundManager(roundManager).settle(_one(b));
    }

    function test_pendingPrimaryWithoutExpiryBlocksSplitAndHasNoVotes() public {
        bytes32 roundId = _createPlainRound(VALUATION);
        _adopt(100 ether, roundId, new bytes32[](0));
        DealManager dm = DealManager(CyberCorp(corp).dealManager());
        address[] memory printers = new address[](2);
        printers[0] = IssuanceManager(CyberCorp(corp).issuanceManager()).printers(0);
        printers[1] = printers[0];
        address[] memory parties = new address[](2);
        parties[0] = corpOwner;
        parties[1] = investors[0];
        string[][] memory values = new string[][](2);
        values[0] = new string[](2);
        values[1] = new string[](2);
        CertificateDetails[] memory certificates = new CertificateDetails[](2);
        certificates[0].unitsRepresented = 100 ether;
        // Slot one is a live zero-unit escrow. It still blocks a split.
        vm.prank(corpOwner);
        (, uint256[] memory ids) = dm.proposeDeal(
            printers,
            address(paymentToken),
            MIN_TICKET,
            bytes32(uint256(777)),
            99,
            new string[](1),
            parties,
            certificates,
            values,
            new address[](0),
            0,
            0
        );
        _check(100 ether, 0);
        assertEq(cm.pendingLots(printers[0]), 2);
        uint64 record = uint64(block.timestamp);
        vm.warp(record + 1);
        assertEq(gm.balanceAt(printers[0], address(dm), record), 0);
        assertEq(gm.balanceAt(printers[0], address(0), record), 0);
        bytes memory action = abi.encode(Cap.SplitTerms(1, 1, 10, Cap.Status.Undeclared, 0));
        vm.startPrank(board);
        uint256 id = gm.propose(Actions.Kind.Split, action, EVIDENCE, record, record + 100, record + 500);
        gm.approveAsBody(id);
        gm.execute(id, action);
        vm.stopPrank();
        vm.prank(corpOwner);
        vm.expectRevert(CompanyModule.Unauthorized.selector);
        LedgerEntryToken(printers[0]).voidCert(ids[0]);
        vm.expectRevert(abi.encodeWithSelector(Cap.OpenObligations.selector, printers[0]));
        cm.beginSplit();
        // Model the terminal callbacks independently so the last zero-unit position is observable.
        vm.prank(address(dm));
        LedgerEntryToken(printers[0]).voidCert(ids[0]);
        _check(0, 0);
        assertEq(cm.pendingLots(printers[0]), 1);
        vm.expectRevert(abi.encodeWithSelector(Cap.OpenObligations.selector, printers[0]));
        cm.beginSplit();
        vm.prank(address(dm));
        LedgerEntryToken(printers[0]).voidCert(ids[1]);
        cm.beginSplit();
    }

    function test_metBeforeAdoptionAndExpiryRelease() public {
        bytes32 roundId = _createMinimumRound(MAX_TICKET);
        bytes32 a = _submitEOI(roundId, 0);
        _commit(_one(a), _oneAmount(MAX_TICKET));
        _markMet(roundId, _one(a));
        _adopt(10000 ether, roundId, _one(a));
        _check(0, 10000 ether);
        vm.prank(corpOwner);
        vm.expectRevert(abi.encodeWithSelector(RoundManager.CommitmentLocked.selector, a));
        RoundManager(roundManager).reject(a);
        _check(0, 10000 ether);
        vm.warp(RoundManager(roundManager).getEscrowDetails(a).expiry + 1);
        vm.prank(corpOwner);
        RoundManager(roundManager).reject(a);
        _check(0, 0);
    }

    function test_competingRoundsCannotBindLastUnitsTwice() public {
        bytes32 first = _createMinimumRound(MAX_TICKET);
        vm.warp(block.timestamp + 1);
        bytes32 second = _createMinimumRound(MAX_TICKET);
        _adopt(10000 ether, first, new bytes32[](0));
        bytes32 a = _submitEOI(first, 0);
        bytes32 b = _submitEOI(second, 1);
        _commit(_one(a), _oneAmount(MAX_TICKET));
        _commit(_one(b), _oneAmount(MAX_TICKET));
        _markMet(first, _one(a));
        vm.expectRevert(abi.encodeWithSelector(Cap.CapExceeded.selector, false, 1, 10000 ether, 20000 ether));
        _markMet(second, _one(b));
        _check(0, 10000 ether);
        _assertPaid(b);
    }

    function _build(address proxy, address factory, address implementation, string memory version)
        private
        view
        returns (Check.Build memory)
    {
        Check.Code memory code = Check.Code(implementation, implementation.codehash);
        return Check.Build(proxy, factory, code, code, version);
    }

    function _component(address proxy, address factory, string memory version)
        private
        view
        returns (Check.Build memory)
    {
        address installed =
            address(uint160(uint256(vm.load(proxy, bytes32(uint256(keccak256("eip1967.proxy.implementation")) - 1)))));
        return _build(proxy, factory, installed, version);
    }

    function test_preflightUsesBoundFactoriesAndRejectsWrongCode() public {
        _createMinimumRound(MAX_TICKET);
        vm.roll(100);
        vm.setBlockhash(99, EVIDENCE);
        CyberCorp issuer = CyberCorp(corp);
        IssuanceManager im = IssuanceManager(issuer.issuanceManager());
        Check check = new Check();
        Check.Inventory memory m;
        m.chainId = block.chainid;
        m.height = block.number;
        m.parentHash = blockhash(99);
        m.reconciliation = EVIDENCE;
        m.issuer = _component(corp, issuer.upgradeFactory(), "5");
        m.issuance = _component(address(im), im.getUpgradeFactory(), "5");
        m.deals = _component(issuer.dealManager(), corpFactory.dealManagerFactory(), "5.2");
        m.rounds = _component(roundManager, rmFactory, "5.3");
        m.printerBeacon = _build(
            address(im.cyberCertPrinterBeacon()), im.getUpgradeFactory(), im.getCertPrinterBeaconImplementation(), "5"
        );
        m.scripBeacon =
            _build(address(im.cyberScripBeacon()), im.getUpgradeFactory(), im.getScripBeaconImplementation(), "5");
        m.printers = new address[](1);
        m.printers[0] = im.printers(0);
        m.scrip = new address[](1);
        m.classIds = new uint256[](1);
        m.classIds[0] = 1;
        m.libraries = new Check.Code[](1);
        m.libraries[0] = Check.Code(address(LedgerEntryTokenStorage), address(LedgerEntryTokenStorage).codehash);
        assertEq(check.run(m), keccak256(abi.encode(m)));
        _checkBatches(check, m);
        m.rounds.factory = address(corpFactory);
        vm.expectRevert(abi.encodeWithSelector(Check.IncorrectBinding.selector, roundManager));
        check.run(m);
        m.rounds.factory = rmFactory;
        m.issuance.installed.runtimeHash = bytes32(0);
        vm.expectRevert(abi.encodeWithSelector(Check.UnsupportedBuild.selector, m.issuance.installed.account));
        check.run(m);
    }

    function _checkBatches(Check check, Check.Inventory memory m) private {
        Check.Modules memory modules;
        address cap = address(new Cap());
        address gov = address(new Gov());
        modules.factories =
            [address(new CapitalizationManagerFactory(owner, cap)), address(new GovernanceManagerFactory(owner, gov))];
        modules.references = [Check.Code(cap, cap.codehash), Check.Code(gov, gov.codehash)];
        modules.salt = EVIDENCE;
        address im = m.issuance.proxy;
        IssuanceManagerFactory factory = IssuanceManagerFactory(m.issuance.factory);
        address nextIssuer = address(new IssuanceManager());
        address nextPrinter = address(new LedgerEntryToken());
        vm.startPrank(owner);
        factory.setRefImplementation(nextIssuer);
        factory.setCyberCertPrinterRefImplementation(nextPrinter);
        vm.stopPrank();
        m.issuance.published = Check.Code(nextIssuer, nextIssuer.codehash);
        m.printerBeacon.published = Check.Code(nextPrinter, nextPrinter.codehash);
        bytes memory printer =
            _packed(im, abi.encodeCall(IssuanceManager.upgradeCertPrinterBeaconImplementation, (nextPrinter)));
        bytes memory issuance =
            _packed(im, abi.encodeWithSignature("upgradeToAndCall(address,bytes)", nextIssuer, bytes("")));
        bytes memory installation =
            _packed(corp, abi.encodeCall(CyberCorp.installGovernance, (modules.factories, [cap, gov], modules.salt)));
        (bytes32 snapshot, bytes memory batch) = check.installationBatch(m, modules, true);
        assertEq(snapshot, keccak256(abi.encode(m)));
        assertEq(batch, bytes.concat(printer, issuance, installation));
        this.rehearseInstallation(batch, nextIssuer, nextPrinter);
        (, batch) = check.installationBatch(m, modules, false);
        assertEq(batch, bytes.concat(issuance, printer, installation));
        this.rehearseInstallation(batch, nextIssuer, nextPrinter);
        assertEq(CyberCorp(corp).governanceManager(), address(0));
    }

    // Decode and exercise the generated zero-value CALLs as the local company signer.
    // The fixture uses local implementations on both sides. A pinned deployed v5 fork is separate.
    function rehearseInstallation(bytes calldata batch, address nextIssuer, address nextPrinter) external {
        uint256 snapshot = vm.snapshotState();
        CyberCorp issuer = CyberCorp(corp);
        IssuanceManager im = IssuanceManager(issuer.issuanceManager());
        LedgerEntryToken printer = LedgerEntryToken(im.printers(0));
        CertificateDetails memory cert;
        cert.unitsRepresented = 42 ether;
        vm.prank(corpOwner);
        uint256 id = im.createCertAndAssign(address(printer), investors[0], cert);
        uint256 i;
        while (i < batch.length) {
            assertEq(uint8(batch[i]), 0);
            address target = address(bytes20(batch[i + 1:i + 21]));
            assertTrue(target == address(im) || target == corp);
            assertEq(uint256(bytes32(batch[i + 21:i + 53])), 0);
            uint256 size = uint256(bytes32(batch[i + 53:i + 85]));
            i += 85;
            vm.prank(corpOwner);
            (bool ok, bytes memory reason) = target.call(batch[i:i + size]);
            if (!ok) {
                assembly ("memory-safe") {
                    revert(add(reason, 32), mload(reason))
                }
            }
            i += size;
        }
        assertEq(im.getCertPrinterBeaconImplementation(), nextPrinter);
        assertEq(_component(address(im), im.getUpgradeFactory(), "5").installed.account, nextIssuer);
        assertNotEq(issuer.governanceManager(), address(0));
        assertFalse(issuer.governanceActive());
        assertEq(printer.ownerOf(id), investors[0]);
        assertEq(printer.getActiveCertificateDetails(id).unitsRepresented, 42 ether);
        assertTrue(vm.revertToStateAndDelete(snapshot));
    }

    function _packed(address target, bytes memory data) private pure returns (bytes memory) {
        return abi.encodePacked(uint8(0), target, uint256(0), data.length, data);
    }

    function _signTargets(Round memory draft, address[] memory printers) private view returns (bytes memory) {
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
            ordered[i] = RoundTargets.target(printers[i], 1, 1, cm.currentSplitEpoch(printers[i]));
        }
        bytes32 targets = RoundTargets.hash(ordered, new CyberCertData[](0), 0, 0, corpOwner);
        bytes32 digest = EIP712Lib.hashTypedData(
            "RoundManager", "1", roundManager, keccak256(abi.encode(RoundTargets.ESCROW_TYPEHASH, original, targets))
        );
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(corpOwnerPrivKey, digest);
        return abi.encodePacked(r, s, v);
    }

    function test_signedTargetsBindOrderAndDenominationAcrossFirstSubmission() public {
        bytes32 oldRound = _createMinimumRound(MAX_TICKET);
        _createPlainRound(VALUATION + 1);
        _adopt(100000 ether, oldRound, new bytes32[](0));
        RoundManager rm = RoundManager(roundManager);
        IssuanceManager im = IssuanceManager(CyberCorp(corp).issuanceManager());
        address[] memory printers = new address[](2);
        printers[0] = im.printers(0);
        printers[1] = im.printers(1);
        (Round memory draft,) = _draft(RoundType.FounderApproved, VALUATION + 2);
        draft.legalDetails = new string[](2);
        draft.extensionData = new bytes[](2);
        bytes memory legacy = draft.escrowedSignature;
        draft.escrowedSignature = _signTargets(draft, printers);
        vm.warp(block.timestamp + 1);
        bytes memory action = abi.encode(Cap.SplitTerms(1, 1, 10, Cap.Status.Undeclared, 0));
        uint64 t = uint64(block.timestamp);
        vm.startPrank(board);
        uint256 id = gm.propose(Actions.Kind.Split, action, EVIDENCE, t - 1, t + 100, t + 500);
        gm.approveAsBody(id);
        gm.execute(id, action);
        vm.stopPrank();
        cm.beginSplit();
        cm.validateSplitBatch(10);
        cm.processSplitBatch(10);
        // Denomination is checked before registering any investor agreement.
        EOI memory eoi;
        eoi.minAmount = MIN_TICKET;
        eoi.maxAmount = MAX_TICKET;
        eoi.expiry = type(uint64).max;
        vm.prank(investors[0]);
        vm.expectRevert(RoundManagerStorage.StaleRound.selector);
        rm.submitEOI(oldRound, eoi, new string[](1), new string[](2), "", 1, conditionsNext, bytes32(0));
        vm.startPrank(corpOwner);
        vm.expectRevert(RoundManager.InvalidEscrowedSignature.selector);
        rm.createRoundWithPrinters(draft, printers);
        draft.escrowedSignature = legacy;
        vm.expectRevert(RoundManager.InvalidEscrowedSignature.selector);
        rm.createRoundWithPrinters(draft, printers);
        draft.escrowedSignature = _signTargets(draft, printers);
        (printers[0], printers[1]) = (printers[1], printers[0]);
        vm.expectRevert(RoundManager.InvalidEscrowedSignature.selector);
        rm.createRoundWithPrinters(draft, printers);
        (printers[0], printers[1]) = (printers[1], printers[0]);
        bytes32 current = rm.createRoundWithPrinters(draft, printers);
        assertNotEq(rm.signedTargets(current), bytes32(0));
        rm.setRoundEndTime(current, draft.endTime + 1 days);
        vm.stopPrank();
        bytes32 agreement = _submitEOI(current, 1);
        vm.prank(corpOwner);
        rm.allocate(agreement, MAX_TICKET);
        _assertAllocated(agreement);
        _check(20000 ether, 0);
    }

    function _formation() private returns (Formation.Company memory c, Formation.Config memory cfg) {
        c = Formation.Company(
            bytes32("seed"),
            "Example",
            "Corp",
            "DE",
            "office",
            "forum",
            corpOwner,
            CompanyOfficer(corpOwner, "Officer", "office", "CEO")
        );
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
        cfg.series = new Formation.Series[](1);
        cfg.series[0] = Formation.Series(1, Actions.Limit(1, Cap.Status.Capped, 80 ether));
        cfg.printers = new Formation.Printer[](1);
        cfg.printers[0] = Formation.Printer(
            1,
            1,
            CyberCertData(
                "Common", "COM", "", SecurityClass.CommonStock, SecuritySeries.SeriesA, address(0), "", new string[](0)
            )
        );
        cfg.rates = new Voting.Rate[](1);
        cfg.rates[0] = Voting.Rate(Voting.Scope(false, 1), 0, 0, 2, 1);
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
        cfg.founders[0].details.unitsRepresented = 80 ether;
    }

    function _verifyFormation(CyberCorpFactory factory) private {
        (Formation.Company memory c, Formation.Config memory cfg) = _formation();
        FormationRounds.Terms memory t;
        (t.draft,) = _draft(RoundType.FounderApproved, VALUATION);
        t.draft.escrowedSignature = "";
        t.printerIndices = new uint256[](1);
        cfg.roundTerms = keccak256(abi.encode(t));
        bytes memory data = abi.encode(cfg);
        bytes32 salt = factory.computeDeploymentSalt(c, keccak256(data));
        cfg.founders[0].details.unitsRepresented++;
        assertNotEq(salt, factory.computeDeploymentSalt(c, keccak256(abi.encode(cfg))));
        vm.expectRevert(Formation.InvalidFormation.selector);
        factory.deployGovernedCyberCorp(c, data, "");
        vm.prank(corpOwner);
        vm.expectRevert(Formation.InvalidFormation.selector);
        factory.deployGovernedCyberCorp(c, abi.encode(cfg), "");
        cfg.founders[0].details.unitsRepresented--;
        vm.prank(corpOwner);
        (address company,, address issuance,,) = factory.deployGovernedCyberCorp(c, data, "");
        CyberCorp issuer = CyberCorp(company);
        IssuanceManager im = IssuanceManager(issuance);
        cm = Cap(issuer.capitalizationManager());
        gm = Gov(issuer.governanceManager());
        assertTrue(issuer.formationPending());
        if (factory.lexchexAuth() != address(0)) {
            assertEq(BorgAuth(factory.lexchexAuth()).userRoles(issuer.roundManager()), 0);
        }
        (address incoming, bytes32 commitment,) = issuer.pendingGoverningBody();
        assertEq(incoming, board);
        assertEq(commitment, issuer.activationHash(board, keccak256(data), cfg.deadline));
        address printer = im.printers(0);
        vm.expectRevert(FormationRounds.InvalidRoundAuthorization.selector);
        factory.completeGovernedRound(company, abi.encode(t), "", "");
        vm.prank(corpOwner);
        vm.expectRevert(Cap.Locked.selector);
        im.createCertAndAssign(printer, investors[0], cfg.founders[0].details);
        vm.prank(corpOwner);
        vm.expectRevert(CompanyGovernance.InvalidAcceptance.selector);
        issuer.acceptGoverningBody(commitment);
        vm.prank(board);
        issuer.acceptGoverningBody(commitment);
        assertFalse(issuer.formationPending());
        _check(80 ether, 0);
        vm.prank(board);
        vm.expectRevert(CompanyGovernance.InvalidAcceptance.selector);
        issuer.acceptGoverningBody(commitment);
        uint64 time = uint64(block.timestamp);
        vm.warp(time + 1);
        assertEq(gm.balanceAt(printer, investors[0], time), 80 ether);
        vm.prank(address(factory));
        vm.expectRevert(IssuanceManager.GovernanceRequired.selector);
        im.assignPrinterScope(printer, 1, 0);
        corp = company;
        roundManager = issuer.roundManager();
        _verifyDeferred(factory, printer, t, keccak256(data), cfg.deadline);
        _verifySignedFormation(factory);
    }

    /// A board signature starts governance in the deployment, and the deferred round still completes.
    function _verifySignedFormation(CyberCorpFactory factory) private {
        (Formation.Company memory c, Formation.Config memory cfg) = _formation();
        c.salt = "signed";
        uint256 key;
        (cfg.body, key) = makeAddrAndKey("signing board");
        FormationRounds.Terms memory t;
        (t.draft,) = _draft(RoundType.FounderApproved, VALUATION);
        t.draft.escrowedSignature = "";
        t.printerIndices = new uint256[](1);
        cfg.roundTerms = keccak256(abi.encode(t));
        bytes32 hash = keccak256(abi.encode(cfg));
        address expected = CyberCorpSingleFactory(factory.cyberCorpSingleFactory()).computeCyberCorpSingleAddress(
            factory.computeDeploymentSalt(c, hash), address(factory)
        );
        bytes32 message = keccak256(
            abi.encode(
                Formation.ACCEPTANCE_TYPEHASH,
                expected,
                keccak256(bytes(c.name)),
                corpOwner,
                cfg.body,
                hash,
                cfg.deadline
            )
        );
        (uint8 v, bytes32 r, bytes32 s) =
            vm.sign(key, EIP712Lib.hashTypedData("cyberCORPs Formation", "1", address(factory), message));
        vm.prank(corpOwner);
        (address company, address companyAuth, address issuance,,) =
            factory.deployGovernedCyberCorp(c, abi.encode(cfg), abi.encodePacked(r, s, v));
        assertEq(company, expected);
        assertEq(BorgAuth(companyAuth).userRoles(address(factory)), 0, "factory must renounce OWNER_ROLE");
        assertEq(CyberCorp(company).governingBody(), cfg.body);
        cm = Cap(CyberCorp(company).capitalizationManager());
        _check(80 ether, 0);
        corp = company;
        roundManager = CyberCorp(company).roundManager();
        // Round signatures bind this company, so they are made again.
        (t.draft,) = _draft(RoundType.FounderApproved, VALUATION);
        t.draft.escrowedSignature = "";
        _verifyDeferred(factory, IssuanceManager(issuance).printers(0), t, hash, cfg.deadline);
    }

    function _verifyDeferred(
        CyberCorpFactory factory,
        address printer,
        FormationRounds.Terms memory t,
        bytes32 configuration,
        uint64 deadline
    ) private {
        bytes32[] memory ordered = new bytes32[](1);
        ordered[0] = RoundTargets.target(printer, 1, 1, 0);
        bytes32 targets = RoundTargets.hash(ordered, new CyberCertData[](0), 0, 0, corpOwner);
        bytes memory terms = abi.encode(t);
        bytes32 message = keccak256(
            abi.encode(
                RoundTargets.SUPPLEMENTAL_TYPEHASH,
                corp,
                roundManager,
                configuration,
                keccak256(terms),
                targets,
                corpOwner,
                deadline
            )
        );
        string memory domain = address(factory) == address(corpFactory) ? "CyberCorpFactory" : "PumpCorpFactory";
        (uint8 v, bytes32 r, bytes32 s) =
            vm.sign(corpOwnerPrivKey, EIP712Lib.hashTypedData(domain, "1", address(factory), message));
        bytes memory metadata = abi.encodePacked(r, s, v);
        address[] memory printers = new address[](1);
        printers[0] = printer;
        bytes memory escrow = _signTargets(t.draft, printers);
        vm.expectRevert(FormationRounds.InvalidRoundAuthorization.selector);
        factory.completeGovernedRound(corp, terms, escrow, escrow);
        vm.expectRevert(RoundManager.InvalidEscrowedSignature.selector);
        factory.completeGovernedRound(corp, terms, metadata, metadata);
        t.draft.maxTicket -= 1;
        vm.expectRevert(FormationRounds.InvalidRoundAuthorization.selector);
        factory.completeGovernedRound(corp, abi.encode(t), escrow, metadata);
        vm.expectRevert(Formation.InvalidFormation.selector);
        CyberCorp(corp).executeFormationRound(keccak256(terms), t.draft, printers, 0, 0);
        bytes32 created = factory.completeGovernedRound(corp, terms, escrow, metadata);
        assertEq(RoundManager(roundManager).signedTargets(created), targets);
        vm.expectRevert(FormationRounds.InvalidRoundAuthorization.selector);
        factory.completeGovernedRound(corp, terms, escrow, metadata);
        vm.prank(address(factory));
        vm.expectRevert(Formation.InvalidFormation.selector);
        CyberCorp(corp).executeFormationRound(keccak256(terms), t.draft, printers, 0, 0);
    }

    function _verifyFormationOffer(CyberCorpFactory factory, bool immediate) private {
        (Formation.Company memory c, Formation.Config memory cfg) = _formation();
        delete cfg.founders;
        if (immediate) (c.salt, cfg.body) = ("immediate", corpOwner);
        Formation.Offer memory offer;
        offer.printerIndices = new uint256[](1);
        offer.paymentToken = address(paymentToken);
        offer.payment = MIN_TICKET;
        offer.expiry = block.timestamp + 1 days;
        offer.salt = 459;
        offer.templateId = bytes32(uint256(777));
        offer.globals = new string[](1);
        offer.parties = new address[](2);
        offer.parties[0] = corpOwner;
        offer.parties[1] = investors[0];
        offer.partyValues = new string[][](2);
        offer.partyValues[0] = new string[](2);
        offer.partyValues[1] = new string[](2);
        offer.certificates = new CertificateDetails[](1);
        offer.certificates[0].unitsRepresented = 80 ether;
        bytes memory terms = abi.encode(offer);
        cfg.offerTerms = keccak256(terms);
        vm.prank(corpOwner);
        (address company,, address issuance, address dm,) = factory.deployGovernedCyberCorp(c, abi.encode(cfg), "");
        CyberCorp issuer = CyberCorp(company);
        bytes32 agreement =
            keccak256(abi.encode(offer.templateId, offer.salt, offer.globals, offer.parties, offer.secret, dm));
        (string memory uri,, string[] memory globals, string[] memory fields) =
            registry.getTemplateDetails(offer.templateId);
        bytes memory signature = CyberAgreementUtils.signAgreementTypedData(
            vm,
            registry.DOMAIN_SEPARATOR(),
            registry.SIGNATUREDATA_TYPEHASH(),
            agreement,
            uri,
            globals,
            fields,
            offer.globals,
            offer.partyValues[0],
            corpOwnerPrivKey
        );

        if (!immediate) {
            vm.prank(corpOwner);
            vm.expectRevert(Formation.InvalidFormation.selector);
            issuer.completeGovernedOffer(terms, signature);
            (, bytes32 hash,) = issuer.pendingGoverningBody();
            vm.prank(board);
            issuer.acceptGoverningBody(hash);
        }
        vm.startPrank(corpOwner);
        offer.certificates[0].unitsRepresented--;
        vm.expectRevert(Formation.InvalidFormation.selector);
        issuer.completeGovernedOffer(abi.encode(offer), signature);
        (bytes32 result,) = issuer.completeGovernedOffer(terms, signature);
        assertEq(result, agreement);
        vm.expectRevert(Formation.InvalidFormation.selector);
        issuer.completeGovernedOffer(terms, signature);
        vm.stopPrank();
        cm = Cap(issuer.capitalizationManager());
        _check(80 ether, 0);
        assertEq(cm.pendingLots(IssuanceManager(issuance).printers(0)), 1);
    }

    function test_formationOfferIsExactAndDeferred() public {
        _verifyFormationOffer(corpFactory, false);
        _verifyFormationOffer(corpFactory, true);
    }

    function test_officerFormationAndOneTimeFounder() public {
        _verifyFormation(corpFactory);
    }

    function test_pumpFormationAndOneTimeFounder() public {
        PumpCorpFactory pump = PumpCorpFactory(
            address(
                new ERC1967Proxy(
                    address(new PumpCorpFactory()),
                    abi.encodeCall(
                        PumpCorpFactory.initialize,
                        (
                            address(corpFactory.AUTH()),
                            address(registry),
                            corpFactory.issuanceManagerFactory(),
                            corpFactory.cyberCorpSingleFactory(),
                            corpFactory.dealManagerFactory(),
                            rmFactory,
                            corpFactory.uriBuilder()
                        )
                    )
                )
            )
        );
        vm.prank(owner);
        pump.setLexchexAuth(address(0));
        _verifyFormation(CyberCorpFactory(address(pump)));
        _verifyFormationOffer(CyberCorpFactory(address(pump)), false);
        _verifyFormationOffer(CyberCorpFactory(address(pump)), true);
    }
}
