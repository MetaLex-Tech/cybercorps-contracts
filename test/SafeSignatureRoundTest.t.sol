// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {CyberAgreementRegistry} from "../src/CyberAgreementRegistry.sol";
import {CyberCorp} from "../src/CyberCorp.sol";
import {CyberCorpFactory} from "../src/CyberCorpFactory.sol";
import {LedgerEntryToken} from "../src/LedgerEntryToken.sol";
import {RoundManager} from "../src/RoundManager.sol";
import {RoundManagerFactory} from "../src/RoundManagerFactory.sol";
import {CyberCertData} from "../src/interfaces/IRoundManager.sol";
import {Round, RoundType} from "../src/libs/RoundLib.sol";
import {BorgAuth} from "../src/libs/auth.sol";
import {EIP712Lib} from "../src/libs/EIP712Lib.sol";
import {EscrowStatus} from "../src/storage/LexScrowStorage.sol";
import {EOI} from "../src/storage/RoundManagerStorage.sol";
import {CyberCorpHelper, MockPaymentToken} from "./RoundManagerTest.t.sol";
import {SafeRoundFixture} from "./libs/SafeRoundFixture.sol";
import {ISafe, SafeTestLib} from "./libs/SafeTestLib.sol";

/// @notice Rounds where the company officer, the investor or both are real 2-of-3 Safes. The officer's round
/// signature is checked at round creation and again each time an investor's agreement is signed.
///
/// | Case                                                  | Result                                    |
/// |-------------------------------------------------------|-------------------------------------------|
/// | Safe officer signs; round created by a Safe transaction | created                                 |
/// | One Safe owner signs, or other round terms            | InvalidEscrowedSignature                  |
/// | Safe officer, founder-approved and first-come rounds  | investor's agreement and LET complete     |
/// | Safe investor                                         | EOI accepted, LET goes to the Safe        |
/// | Safe investor with one signer                         | SignatureVerificationFailed               |
/// | Safe officer changes signers during the round         | allocate refused until the owner renews   |
/// | Renewal: one signer, or the old signature             | InvalidEscrowedSignature                  |
/// | Renewal after the officer lost the officer role       | NotCompanyOfficer                         |
/// | Renewal by a wallet that is not a company owner       | BorgAuth_NotAuthorized                    |
contract SafeSignatureRoundTest is SafeRoundFixture {
    address private auth;
    address private investorSafe;

    function setUp() public {
        start = 1_700_000_000;
        vm.warp(start);
        SafeTestLib.install(vm);
        _createSafeOwners();
        officerSafe = SafeTestLib.deploy(owners, 2, 1);
        investorSafe = SafeTestLib.deploy(owners, 2, 2);
        (investor, investorKey) = makeAddrAndKey("investor");
        address admin = makeAddr("admin");

        paymentToken = new MockPaymentToken();
        CyberCorpFactory corpFactory;
        address rmFactory;
        (registry, corpFactory,,,, rmFactory,,) = CyberCorpHelper.deployRegistryAndFactories(admin);
        vm.startPrank(admin);
        CyberCorpHelper.createTemplate(registry);
        RoundManagerFactory(rmFactory).setPlatformPayable(admin);
        RoundManagerFactory(rmFactory).setDefaultFeeRatio(25);
        vm.stopPrank();

        address rm;
        (corp, auth,,, rm) = CyberCorpHelper.deployCorp(corpFactory, "Safe Corp", officerSafe, officerSafe);
        roundManager = RoundManager(rm);

        paymentToken.transfer(investor, MAX_TICKET);
        paymentToken.transfer(investorSafe, MAX_TICKET);
        vm.prank(investor);
        paymentToken.approve(rm, type(uint256).max);
        SafeTestLib.exec(
            vm, investorSafe, address(paymentToken), abi.encodeCall(paymentToken.approve, (rm, type(uint256).max)), _keys(0, 1)
        );
    }

    function test_SafeOfficer_CreatesRoundWithASafeTransaction() public {
        (Round memory draft, CyberCertData[] memory certs) = _draft(RoundType.FounderApproved);
        draft.escrowedSignature = _roundSignature(RoundType.FounderApproved, RAISE_CAP, _keys(0, 1));
        SafeTestLib.exec(
            vm, officerSafe, address(roundManager), abi.encodeCall(RoundManager.createRound, (draft, certs)), _keys(1, 2)
        );
        Round memory round = roundManager.getRound(_roundId(RoundType.FounderApproved));
        assertEq(round.authorityOfficer, officerSafe);
        assertEq(round.escrowedSignature, draft.escrowedSignature);
    }

    function test_RevertIf_SafeOfficer_TooFewSigners() public {
        _expectCreateRefused(_roundSignature(RoundType.FounderApproved, RAISE_CAP, _keys(0)));
    }

    function test_RevertIf_SafeOfficer_SignsOtherTerms() public {
        _expectCreateRefused(_roundSignature(RoundType.FounderApproved, RAISE_CAP * 2, _keys(0, 1)));
    }

    function test_RevertIf_SafeOfficer_EmptySignature() public {
        _expectCreateRefused("");
    }

    function test_SafeOfficer_FounderApprovedRoundCompletes() public {
        bytes32 roundId = _createRound(RoundType.FounderApproved);
        bytes32 agreementId = _submitAsInvestor(roundId);
        vm.prank(officerSafe);
        roundManager.allocate(agreementId, MAX_TICKET);
        _assertComplete(roundId, agreementId, investor);
    }

    function test_SafeOfficer_FirstComeRoundCompletes() public {
        bytes32 roundId = _createRound(RoundType.FCFS);
        bytes32 agreementId = _submitAsInvestor(roundId);
        _assertComplete(roundId, agreementId, investor);
    }

    function test_SafeInvestor_Completes() public {
        bytes32 roundId = _createRound(RoundType.FounderApproved);
        bytes32 agreementId = _submitAsSafe(roundId, investorSafe);
        vm.prank(officerSafe);
        roundManager.allocate(agreementId, MAX_TICKET);
        _assertComplete(roundId, agreementId, investorSafe);
    }

    function test_Safe150Investor_SettlesAtMinimumAfterOwnerRotation() public {
        bytes32 roundId = _createRound(RoundType.FounderApproved);
        vm.prank(officerSafe);
        roundManager.setRoundMinimum(roundId, 2 * MAX_TICKET, start + DURATION + 2 days);

        address safe = _deployInvestorSafe150();
        bytes32 safeAgreementId = _submitAsSafe(roundId, safe);
        bytes32 ordinaryAgreementId = _submitAsInvestor(roundId);
        bytes32[] memory ids = new bytes32[](2);
        (ids[0], ids[1]) = safeAgreementId < ordinaryAgreementId
            ? (safeAgreementId, ordinaryAgreementId)
            : (ordinaryAgreementId, safeAgreementId);
        uint256[] memory amounts = new uint256[](2);
        amounts[0] = MAX_TICKET;
        amounts[1] = MAX_TICKET;
        vm.prank(officerSafe);
        roundManager.setCommitments(ids, amounts);
        assertEq(roundManager.getCommittedAmount(safeAgreementId), MAX_TICKET);
        assertEq(paymentToken.balanceOf(address(roundManager)), 2 * MAX_TICKET);
        assertTrue(registry.hasSigned(safeAgreementId, safe));
        assertFalse(registry.isFinalized(safeAgreementId));

        bytes32 digest = _eoiDigest(safe);
        bytes memory signature = SafeTestLib.sign(vm, safe, digest, _keys(0, 2));
        assertTrue(EIP712Lib.isValidSignatureNow(safe, digest, signature));
        SafeTestLib.exec(
            vm, safe, safe, abi.encodeCall(ISafe.removeOwner, (SafeTestLib.SENTINEL_OWNER, owners[0], 2)), _keys(1, 2)
        );
        assertFalse(EIP712Lib.isValidSignatureNow(safe, digest, signature));

        vm.prank(officerSafe);
        roundManager.markMinimumMet(roundId, ids);
        roundManager.settle(ids);
        _assertComplete(roundId, safeAgreementId, safe);
        _assertComplete(roundId, ordinaryAgreementId, investor);
        assertEq(roundManager.getCommittedAmount(safeAgreementId), 0);
        assertEq(paymentToken.balanceOf(address(roundManager)), 0);
    }

    function test_Safe150Investor_GetsFullRefundWhenCompanyRejects() public {
        (bytes32 roundId, address safe, bytes32 agreementId) = _submitBelowMinimum();

        vm.prank(officerSafe);
        roundManager.reject(agreementId);

        _assertRefund(roundId, safe, agreementId);
    }

    function test_Safe150Investor_RecallsForFullRefundAfterRoundEnds() public {
        (bytes32 roundId, address safe, bytes32 agreementId) = _submitBelowMinimum();

        vm.prank(safe);
        vm.expectRevert(RoundManager.EOINotExpired.selector);
        roundManager.recallEOI(agreementId);

        vm.warp(start + DURATION + 1);
        SafeTestLib.exec(
            vm, safe, address(roundManager), abi.encodeWithSignature("recallEOI(bytes32)", agreementId), _keys(0, 1)
        );

        _assertRefund(roundId, safe, agreementId);
    }

    function test_RevertIf_SafeInvestor_TooFewSigners() public {
        bytes32 roundId = _createRound(RoundType.FounderApproved);
        bytes memory signature = SafeTestLib.sign(vm, investorSafe, _eoiDigest(investorSafe), _keys(0));
        EOI memory eoi = _eoi();
        vm.prank(investorSafe);
        vm.expectRevert(CyberAgreementRegistry.SignatureVerificationFailed.selector);
        roundManager.submitEOI(roundId, eoi, new string[](1), new string[](2), signature, SALT, new address[](0), bytes32(0));
    }

    function test_SafeOfficer_ChangesSignersDuringRound() public {
        bytes32 roundId = _createRound(RoundType.FounderApproved);
        bytes32 agreementId = _submitAsInvestor(roundId);
        bytes memory oldSignature = roundManager.getRound(roundId).escrowedSignature;
        SafeTestLib.exec(
            vm,
            officerSafe,
            officerSafe,
            abi.encodeCall(ISafe.removeOwner, (SafeTestLib.SENTINEL_OWNER, owners[0], 2)),
            _keys(1, 2)
        );

        vm.prank(officerSafe);
        vm.expectRevert(CyberAgreementRegistry.SignatureVerificationFailed.selector);
        roundManager.allocate(agreementId, MAX_TICKET);

        _expectRenewalRefused(roundId, oldSignature);
        _expectRenewalRefused(roundId, _roundSignature(RoundType.FounderApproved, RAISE_CAP, _keys(1)));
        _expectRenewalRefused(roundId, _roundSignature(RoundType.FounderApproved, RAISE_CAP * 2, _keys(1, 2)));

        bytes memory renewed = _roundSignature(RoundType.FounderApproved, RAISE_CAP, _keys(1, 2));
        SafeTestLib.exec(
            vm,
            officerSafe,
            address(roundManager),
            abi.encodeCall(RoundManager.renewEscrowedSignature, (roundId, renewed)),
            _keys(1, 2)
        );
        vm.prank(officerSafe);
        roundManager.allocate(agreementId, MAX_TICKET);
        _assertComplete(roundId, agreementId, investor);
    }

    /// @dev A round needs an officer at creation. A renewal must not let a former officer sign again.
    function test_RevertIf_RenewForFormerOfficer() public {
        bytes32 roundId = _createRound(RoundType.FounderApproved);
        address newOwner = makeAddr("newOwner");
        uint256 ownerRole = BorgAuth(auth).OWNER_ROLE();
        vm.prank(officerSafe);
        BorgAuth(auth).updateRole(newOwner, ownerRole);
        vm.prank(newOwner);
        BorgAuth(auth).updateRole(officerSafe, 0);
        assertFalse(CyberCorp(corp).isCyberCORPOfficer(officerSafe));

        bytes memory signature = _roundSignature(RoundType.FounderApproved, RAISE_CAP, _keys(1, 2));
        vm.prank(newOwner);
        vm.expectRevert(abi.encodeWithSelector(RoundManager.NotCompanyOfficer.selector, officerSafe));
        roundManager.renewEscrowedSignature(roundId, signature);

        // The owner can make the Safe an officer again, so the round is not stuck.
        vm.startPrank(newOwner);
        BorgAuth(auth).updateRole(officerSafe, ownerRole);
        roundManager.renewEscrowedSignature(roundId, signature);
        vm.stopPrank();
        assertEq(roundManager.getRound(roundId).escrowedSignature, signature);
    }

    function test_RevertIf_SafeOwnerRenewsWithoutTheSafe() public {
        bytes32 roundId = _createRound(RoundType.FounderApproved);
        bytes memory signature = _roundSignature(RoundType.FounderApproved, RAISE_CAP, _keys(1, 2));
        uint256 ownerRole = BorgAuth(auth).OWNER_ROLE();
        vm.prank(owners[1]);
        vm.expectRevert(abi.encodeWithSelector(BorgAuth.BorgAuth_NotAuthorized.selector, ownerRole, owners[1]));
        roundManager.renewEscrowedSignature(roundId, signature);
    }

    /*//////////////////////////////////////////////////////////////
                                 helpers
    //////////////////////////////////////////////////////////////*/

    function _deployInvestorSafe150() private returns (address safe) {
        SafeTestLib.install150(vm);
        safe = SafeTestLib.deploy(SafeTestLib.SINGLETON_150, SafeTestLib.FALLBACK_HANDLER_150, owners, 2, 3);
        paymentToken.transfer(safe, MAX_TICKET);
        SafeTestLib.exec(
            vm, safe, address(paymentToken), abi.encodeCall(paymentToken.approve, (address(roundManager), MAX_TICKET)),
            _keys(0, 1)
        );
    }

    function _submitAsSafe(bytes32 roundId, address safe) private returns (bytes32) {
        bytes memory signature = SafeTestLib.sign(vm, safe, _eoiDigest(safe), _keys(0, 2));
        SafeTestLib.exec(
            vm,
            safe,
            address(roundManager),
            abi.encodeCall(
                RoundManager.submitEOI,
                (roundId, _eoi(), new string[](1), new string[](2), signature, SALT, new address[](0), bytes32(0))
            ),
            _keys(0, 1)
        );
        return _agreementId(safe);
    }

    function _submitBelowMinimum() private returns (bytes32 roundId, address safe, bytes32 agreementId) {
        roundId = _createRound(RoundType.FounderApproved);
        vm.prank(officerSafe);
        roundManager.setRoundMinimum(roundId, 2 * MAX_TICKET, start + DURATION + 2 days);
        safe = _deployInvestorSafe150();
        agreementId = _submitAsSafe(roundId, safe);
        bytes32[] memory ids = new bytes32[](1);
        ids[0] = agreementId;
        uint256[] memory amounts = new uint256[](1);
        amounts[0] = MAX_TICKET;
        vm.prank(officerSafe);
        roundManager.setCommitments(ids, amounts);
        assertEq(roundManager.getCommittedAmount(agreementId), MAX_TICKET);
        assertEq(paymentToken.balanceOf(safe), 0);
        assertEq(paymentToken.balanceOf(address(roundManager)), MAX_TICKET);
    }

    function _assertRefund(bytes32 roundId, address safe, bytes32 agreementId) private view {
        address[] memory voidRequests = registry.getVoidRequestedBy(agreementId);
        assertEq(voidRequests.length, 1);
        assertEq(voidRequests[0], safe);
        assertFalse(registry.isFinalized(agreementId));
        assertEq(uint256(roundManager.getEscrowDetails(agreementId).status), uint256(EscrowStatus.VOIDED));
        assertEq(roundManager.getCommittedAmount(agreementId), 0);
        assertEq(paymentToken.balanceOf(safe), MAX_TICKET);
        assertEq(paymentToken.balanceOf(address(roundManager)), 0);
        assertEq(LedgerEntryToken(roundManager.getRound(roundId).certPrinter[0]).balanceOf(safe), 0);
    }

    function _expectCreateRefused(bytes memory signature) private {
        (Round memory draft, CyberCertData[] memory certs) = _draft(RoundType.FounderApproved);
        draft.escrowedSignature = signature;
        vm.prank(officerSafe);
        vm.expectRevert(RoundManager.InvalidEscrowedSignature.selector);
        roundManager.createRound(draft, certs);
    }

    function _expectRenewalRefused(bytes32 roundId, bytes memory signature) private {
        vm.prank(officerSafe);
        vm.expectRevert(RoundManager.InvalidEscrowedSignature.selector);
        roundManager.renewEscrowedSignature(roundId, signature);
    }
}
