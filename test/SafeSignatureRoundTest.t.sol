// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {CyberAgreementRegistry} from "../src/CyberAgreementRegistry.sol";
import {CyberCorp} from "../src/CyberCorp.sol";
import {CyberCorpFactory} from "../src/CyberCorpFactory.sol";
import {RoundManager} from "../src/RoundManager.sol";
import {RoundManagerFactory} from "../src/RoundManagerFactory.sol";
import {CyberCertData} from "../src/interfaces/IRoundManager.sol";
import {Round, RoundType} from "../src/libs/RoundLib.sol";
import {BorgAuth} from "../src/libs/auth.sol";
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
        bytes memory signature = SafeTestLib.sign(vm, investorSafe, _eoiDigest(investorSafe), _keys(0, 2));
        bytes32 agreementId = _agreementId(investorSafe);
        SafeTestLib.exec(
            vm,
            investorSafe,
            address(roundManager),
            abi.encodeCall(
                RoundManager.submitEOI,
                (roundId, _eoi(), new string[](1), new string[](2), signature, SALT, new address[](0), bytes32(0))
            ),
            _keys(0, 1)
        );
        vm.prank(officerSafe);
        roundManager.allocate(agreementId, MAX_TICKET);
        _assertComplete(roundId, agreementId, investorSafe);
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
