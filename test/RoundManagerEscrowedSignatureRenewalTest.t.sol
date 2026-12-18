// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import {CyberAgreementRegistry} from "../src/CyberAgreementRegistry.sol";
import {SecuritySeries} from "../src/CyberCorpConstants.sol";
import {CyberCorpFactory} from "../src/CyberCorpFactory.sol";
import {RoundManager} from "../src/RoundManager.sol";
import {RoundManagerFactory} from "../src/RoundManagerFactory.sol";
import {RoundType} from "../src/libs/RoundLib.sol";
import {BorgAuth} from "../src/libs/auth.sol";
import {Escrow, EscrowStatus} from "../src/storage/LexScrowStorage.sol";
import {EOI} from "../src/storage/RoundManagerStorage.sol";
import {CyberCorpHelper, MockPaymentToken} from "./RoundManagerTest.t.sol";
import {MigratedAccountLib} from "./libs/MigratedAccount.sol";
import {Test} from "forge-std/Test.sol";
import {IERC1271} from "openzeppelin-contracts/interfaces/IERC1271.sol";

/// @notice Accepts an empty signature for any hash, as a Safe does for a hash that its owners approved on chain.
contract EmptySignatureAccount is IERC1271 {
    function isValidSignature(bytes32, bytes memory signature) external pure returns (bytes4) {
        return signature.length == 0 ? IERC1271.isValidSignature.selector : bytes4(0xffffffff);
    }
}

/// @notice The officer signs a round once at creation. The round checks that signature again at each
/// FCFS `submitEOI` and at each `allocate`. These tests cover an officer who turns off the ECDSA key under
/// EIP-7851 during the round, with EIP-8151 in effect, and the owner's renewal of the officer's signature.
///
/// | Case                                     | Before renewal          | Renewal                    | Test                                         |
/// |------------------------------------------|-------------------------|----------------------------|----------------------------------------------|
/// | Founder-approved, officer migrates       | allocate reverts        | new key signs, accepted    | test_MigratedOfficer_AllocatesAfterRenewal   |
/// | FCFS, officer migrates                   | submitEOI reverts       | new key signs, accepted    | test_MigratedOfficer_FCFSSubmitsAfterRenewal |
/// | End time changed, then officer migrates  |                         | signs the original end time| test_RenewalKeepsSignedEndTime               |
/// | Officer has an EIP-7702 delegation       | allocate succeeds       | not needed                 | test_EIP7702Officer_AllocatesWithoutRenewal  |
/// | Old ECDSA key after migration            |                         | InvalidEscrowedSignature   | test_RevertIf_RenewWithOldKey                |
/// | New key, different round terms           |                         | InvalidEscrowedSignature   | test_RevertIf_RenewWithChangedTerms          |
/// | Officer code accepts an empty signature  |                         | InvalidEscrowedSignature   | test_RevertIf_RenewWithEmptySignature        |
/// | Caller is not the owner                  |                         | BorgAuth_NotAuthorized     | test_RevertIf_RenewByNonOwner                |
/// | Round does not exist                     |                         | InvalidRound               | test_RevertIf_RenewUnknownRound              |
contract RoundManagerEscrowedSignatureRenewalTest is Test {
    MockPaymentToken private paymentToken;
    CyberAgreementRegistry private registry;
    CyberCorpFactory private corpFactory;

    address private corp;
    address private auth;
    address private roundManager;

    address private owner;
    address private corpOwner;
    uint256 private corpOwnerPrivKey;
    address private newKey;
    uint256 private newKeyPrivKey;
    address private investor;
    uint256 private investorPrivKey;

    uint256 private constant MIN_TICKET = 1000 * 10 ** 6;
    uint256 private constant MAX_TICKET = 100000 * 10 ** 6;
    uint256 private constant RAISE_CAP = 1000000 * 10 ** 6;
    uint256 private constant PRICE_PER_UNIT = 10 * 10 ** 18;
    uint256 private constant VALUATION = 10000000 * 10 ** 18;
    uint256 private constant ROUND_DURATION = 30 days;
    uint256 private constant SALT = 1;

    function setUp() public {
        (owner,) = makeAddrAndKey("owner");
        (corpOwner, corpOwnerPrivKey) = makeAddrAndKey("corpOwner");
        (newKey, newKeyPrivKey) = makeAddrAndKey("corpOwnerNewKey");
        (investor, investorPrivKey) = makeAddrAndKey("investor");

        paymentToken = new MockPaymentToken();

        address rmFactory;
        (registry, corpFactory,,,, rmFactory,,) = CyberCorpHelper.deployRegistryAndFactories(owner);

        vm.startPrank(owner);
        CyberCorpHelper.createTemplate(registry);
        RoundManagerFactory(rmFactory).setPlatformPayable(owner);
        RoundManagerFactory(rmFactory).setDefaultFeeRatio(25);
        vm.stopPrank();

        (corp, auth,,, roundManager) = CyberCorpHelper.deployCorp(corpFactory, "Test Corp", corpOwner, corpOwner);

        paymentToken.transfer(investor, 1000000 * 10 ** 6);
        vm.prank(investor);
        paymentToken.approve(roundManager, type(uint256).max);
    }

    function test_MigratedOfficer_AllocatesAfterRenewal() public {
        bytes32 roundId = _createRound(RoundType.FounderApproved);
        bytes32 agreementId = _submitEOI(roundId);
        MigratedAccountLib.migrate(vm, corpOwner, newKey);

        vm.prank(corpOwner);
        vm.expectRevert(CyberAgreementRegistry.SignatureVerificationFailed.selector);
        RoundManager(roundManager).allocate(agreementId, MAX_TICKET);

        bytes memory renewed = _roundSignature(RoundType.FounderApproved, newKeyPrivKey, RAISE_CAP);
        vm.prank(corpOwner);
        RoundManager(roundManager).renewEscrowedSignature(roundId, renewed);

        vm.prank(corpOwner);
        RoundManager(roundManager).allocate(agreementId, MAX_TICKET);
        _assertAllocated(agreementId);
    }

    function test_MigratedOfficer_FCFSSubmitsAfterRenewal() public {
        bytes32 roundId = _createRound(RoundType.FCFS);
        MigratedAccountLib.migrate(vm, corpOwner, newKey);

        (EOI memory eoi, bytes memory sig) = _prepareEOI();
        vm.prank(investor);
        vm.expectRevert(CyberAgreementRegistry.SignatureVerificationFailed.selector);
        RoundManager(roundManager)
            .submitEOI(roundId, eoi, new string[](1), new string[](2), sig, SALT, new address[](0), bytes32(0));

        bytes memory renewed = _roundSignature(RoundType.FCFS, newKeyPrivKey, RAISE_CAP);
        vm.prank(corpOwner);
        RoundManager(roundManager).renewEscrowedSignature(roundId, renewed);

        bytes32 agreementId = _submitEOI(roundId);
        assertTrue(registry.hasSigned(agreementId, corpOwner), "officer should have signed");
    }

    function test_RenewalKeepsSignedEndTime() public {
        bytes32 roundId = _createRound(RoundType.FounderApproved);
        bytes32 agreementId = _submitEOI(roundId);
        bytes memory renewed = _roundSignature(RoundType.FounderApproved, newKeyPrivKey, RAISE_CAP);

        vm.prank(corpOwner);
        RoundManager(roundManager).setRoundEndTime(roundId, block.timestamp + ROUND_DURATION + 10 days);
        MigratedAccountLib.migrate(vm, corpOwner, newKey);

        vm.prank(corpOwner);
        RoundManager(roundManager).renewEscrowedSignature(roundId, renewed);

        vm.prank(corpOwner);
        RoundManager(roundManager).allocate(agreementId, MAX_TICKET);
        _assertAllocated(agreementId);
    }

    function test_EIP7702Officer_AllocatesWithoutRenewal() public {
        bytes32 roundId = _createRound(RoundType.FounderApproved);
        bytes32 agreementId = _submitEOI(roundId);
        MigratedAccountLib.delegate7702(vm, corpOwner, address(0xdead));

        vm.prank(corpOwner);
        RoundManager(roundManager).allocate(agreementId, MAX_TICKET);
        _assertAllocated(agreementId);
    }

    function test_RevertIf_RenewWithOldKey() public {
        bytes32 roundId = _createRound(RoundType.FounderApproved);
        bytes memory oldKeySig = _roundSignature(RoundType.FounderApproved, corpOwnerPrivKey, RAISE_CAP);
        MigratedAccountLib.migrate(vm, corpOwner, newKey);

        vm.prank(corpOwner);
        vm.expectRevert(RoundManager.InvalidEscrowedSignature.selector);
        RoundManager(roundManager).renewEscrowedSignature(roundId, oldKeySig);
    }

    function test_RevertIf_RenewWithChangedTerms() public {
        bytes32 roundId = _createRound(RoundType.FounderApproved);
        bytes memory otherTerms = _roundSignature(RoundType.FounderApproved, newKeyPrivKey, RAISE_CAP * 2);
        MigratedAccountLib.migrate(vm, corpOwner, newKey);

        vm.prank(corpOwner);
        vm.expectRevert(RoundManager.InvalidEscrowedSignature.selector);
        RoundManager(roundManager).renewEscrowedSignature(roundId, otherTerms);
    }

    function test_RevertIf_RenewWithEmptySignature() public {
        bytes32 roundId = _createRound(RoundType.FounderApproved);
        vm.etch(corpOwner, address(new EmptySignatureAccount()).code);

        vm.prank(corpOwner);
        vm.expectRevert(RoundManager.InvalidEscrowedSignature.selector);
        RoundManager(roundManager).renewEscrowedSignature(roundId, "");
    }

    function test_RevertIf_RenewByNonOwner() public {
        bytes32 roundId = _createRound(RoundType.FounderApproved);
        bytes memory renewed = _roundSignature(RoundType.FounderApproved, corpOwnerPrivKey, RAISE_CAP);
        uint256 ownerRole = BorgAuth(auth).OWNER_ROLE();

        vm.prank(investor);
        vm.expectRevert(abi.encodeWithSelector(BorgAuth.BorgAuth_NotAuthorized.selector, ownerRole, investor));
        RoundManager(roundManager).renewEscrowedSignature(roundId, renewed);
    }

    function test_RevertIf_RenewUnknownRound() public {
        bytes memory renewed = _roundSignature(RoundType.FounderApproved, corpOwnerPrivKey, RAISE_CAP);

        vm.prank(corpOwner);
        vm.expectRevert(RoundManager.InvalidRound.selector);
        RoundManager(roundManager).renewEscrowedSignature(keccak256("unknown"), renewed);
    }

    /*//////////////////////////////////////////////////////////////
                                 helpers
    //////////////////////////////////////////////////////////////*/

    function _createRound(RoundType roundType) private returns (bytes32) {
        vm.prank(corpOwner);
        return CyberCorpHelper.createRound(
            RoundManager(roundManager),
            address(paymentToken),
            CyberCorpHelper.TEMPLATE_ID,
            RAISE_CAP,
            MIN_TICKET,
            MAX_TICKET,
            PRICE_PER_UNIT,
            VALUATION,
            roundType,
            corpOwnerPrivKey,
            corp,
            false,
            false
        );
    }

    /// @dev Signs the same round terms that `_createRound` signs. Call it in the block of `_createRound`.
    function _roundSignature(RoundType roundType, uint256 keyPriv, uint256 raiseCap)
        private
        view
        returns (bytes memory sig)
    {
        (sig,) = CyberCorpHelper.computeEscrowSignature(
            roundManager,
            SecuritySeries.SeriesSeed,
            raiseCap,
            MIN_TICKET,
            MAX_TICKET,
            roundType,
            block.timestamp,
            block.timestamp + ROUND_DURATION,
            CyberCorpHelper.TEMPLATE_ID,
            address(paymentToken),
            PRICE_PER_UNIT,
            VALUATION,
            keyPriv,
            corp
        );
    }

    function _prepareEOI() private view returns (EOI memory eoi, bytes memory sig) {
        eoi = EOI({
            name: "Test Investor",
            investorType: "Individual",
            jurisdiction: "US",
            contact: "test@example.com",
            minAmount: MIN_TICKET,
            maxAmount: MAX_TICKET,
            expiry: 0,
            naturalPerson: false,
            lexchexDetails: CyberCorpHelper.emptyLex()
        });

        sig = CyberCorpHelper.computeEOISignature(
            registry,
            CyberCorpHelper.TEMPLATE_ID,
            SALT,
            new string[](1),
            new string[](2),
            corpOwner,
            investorPrivKey,
            roundManager,
            eoi.expiry,
            bytes32(0)
        );
    }

    function _submitEOI(bytes32 roundId) private returns (bytes32 agreementId) {
        (EOI memory eoi, bytes memory sig) = _prepareEOI();
        vm.prank(investor);
        (agreementId,) = RoundManager(roundManager)
            .submitEOI(roundId, eoi, new string[](1), new string[](2), sig, SALT, new address[](0), bytes32(0));
    }

    function _assertAllocated(bytes32 agreementId) private view {
        Escrow memory escrow = RoundManager(roundManager).getEscrowDetails(agreementId);
        assertEq(uint256(escrow.status), uint256(EscrowStatus.FINALIZED), "escrow should be finalized");
        assertTrue(registry.isFinalized(agreementId), "agreement should be finalized");
    }
}
