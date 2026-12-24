// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {ECDSA} from "openzeppelin-contracts/utils/cryptography/ECDSA.sol";
import {DeploymentConstants} from "../script/libs/DeploymentConstants.sol";
import {CyberAgreementRegistry} from "../src/CyberAgreementRegistry.sol";
import {CyberCorp} from "../src/CyberCorp.sol";
import {CyberCorpFactory} from "../src/CyberCorpFactory.sol";
import {CyberCorpSingleFactory} from "../src/CyberCorpSingleFactory.sol";
import {DealManager} from "../src/DealManager.sol";
import {DealManagerFactory} from "../src/DealManagerFactory.sol";
import {IssuanceManager} from "../src/IssuanceManager.sol";
import {IssuanceManagerFactory} from "../src/IssuanceManagerFactory.sol";
import {RoundManager} from "../src/RoundManager.sol";
import {RoundManagerFactory} from "../src/RoundManagerFactory.sol";
import {LeXcheXMinter} from "../src/creds/lexchexMinter.sol";
import {ICyberAgreementRegistry} from "../src/interfaces/ICyberAgreementRegistry.sol";
import {CyberCertData} from "../src/interfaces/IRoundManager.sol";
import {Round, RoundType} from "../src/libs/RoundLib.sol";
import {BorgAuth} from "../src/libs/auth.sol";
import {CyberCorpHelper, MockPaymentToken} from "./RoundManagerTest.t.sol";
import {CyberAgreementUtils} from "./libs/CyberAgreementUtils.sol";
import {SafeRoundFixture} from "./libs/SafeRoundFixture.sol";
import {SafeTestLib} from "./libs/SafeTestLib.sol";

/// @notice A Safe officer on Base while the registry and the company upgrade at different times. Uses the live
/// registry, factories, companies and Safe contracts after the December 2026 release.
///
/// | Registry | RoundManager       | Create a Safe-signed round | Investor signs                       |
/// |----------|--------------------|----------------------------|--------------------------------------|
/// | live     | live 5.2           | refused                    | -                                    |
/// | live     | 5.3                | created                    | refused by the registry              |
/// | new      | live 5.2           | refused                    | -                                    |
/// | new      | 5.3                | created                    | complete                             |
/// | new      | live 4, then 5.3   | created after the upgrade  | complete                             |
///
/// So the registry must upgrade before any RoundManager. An ordinary officer wallet works in each row.
/// Requires `RPC_URL_BASE`.
contract SafeSignatureUpgradeForkTest is SafeRoundFixture {
    uint256 private constant FORK_BLOCK = 74_650_000;
    /// @dev A live v4 company, also used by Issue218MixedVersionEscrowForkTest.
    address private constant LIVE_V4_CORP = 0x3C60411a819597A10893C85FeC6262843e4dE990;

    DeploymentConstants.CoreDeployment private core;

    function setUp() public {
        string memory rpc = vm.envOr("RPC_URL_BASE", string(""));
        if (bytes(rpc).length == 0) {
            vm.skip(true);
            return;
        }
        vm.createSelectFork(rpc, FORK_BLOCK);
        start = vm.getBlockTimestamp();
        core = DeploymentConstants.coreV2(DeploymentConstants.BASE);
        registry = CyberAgreementRegistry(core.cyberAgreementRegistry);

        _createSafeOwners();
        // The live Safe factory, singleton and fallback handler on Base.
        officerSafe = SafeTestLib.deploy(owners, 2, 0x5afe);
        (investor, investorKey) = makeAddrAndKey("safe-upgrade-investor");
        paymentToken = new MockPaymentToken();
        paymentToken.transfer(investor, MAX_TICKET);

        vm.prank(core.metalexSafe);
        CyberCorpHelper.createTemplate(registry);
        address rm;
        (corp,,,, rm) = CyberCorpHelper.deployCorp(
            CyberCorpFactory(core.cyberCorpFactory), "Safe Upgrade Corp", officerSafe, officerSafe
        );
        roundManager = RoundManager(rm);
        assertEq(roundManager.DEPLOY_VERSION(), "5.2", "the company starts on the live release");
        vm.prank(investor);
        paymentToken.approve(rm, type(uint256).max);
    }

    function test_LiveRegistry_LiveRoundManager_RefusesTheSafe() public {
        _expectRoundRefused();
    }

    function test_NewRegistry_LiveRoundManager_RefusesTheSafe() public {
        _upgradeRegistry();
        _expectRoundRefused();
    }

    /// @dev The wrong order: the round exists, but no investor can sign until the registry upgrades.
    function test_LiveRegistry_NewRoundManager_StopsAtTheRegistry() public {
        _upgradeRoundManager();
        bytes32 roundId = _createRound(RoundType.FounderApproved);
        bytes32 agreementId = _submitAsInvestor(roundId);
        vm.prank(officerSafe);
        vm.expectRevert();
        roundManager.allocate(agreementId, MAX_TICKET);

        _upgradeRegistry();
        vm.prank(officerSafe);
        roundManager.allocate(agreementId, MAX_TICKET);
        _assertComplete(roundId, agreementId, investor);
    }

    function test_NewRegistry_NewRoundManager_Completes() public {
        _upgradeRegistry();
        _upgradeRoundManager();
        bytes32 roundId = _createRound(RoundType.FCFS);
        _assertComplete(roundId, _submitAsInvestor(roundId), investor);
    }

    function test_LiveV4Company_CompletesAfterItsUpgrade() public {
        corp = LIVE_V4_CORP;
        roundManager = RoundManager(CyberCorp(corp).roundManager());
        assertEq(roundManager.DEPLOY_VERSION(), "4");
        (address founder,,,) = CyberCorp(corp).companyOfficers(0);
        BorgAuth auth = CyberCorp(corp).AUTH();
        vm.startPrank(founder);
        auth.updateRole(officerSafe, 200);
        vm.stopPrank();
        vm.prank(investor);
        paymentToken.approve(address(roundManager), type(uint256).max);

        _upgradeRegistry();
        _upgradeWholeCompany();
        bytes32 roundId = _createRound(RoundType.FounderApproved);
        bytes32 agreementId = _submitAsInvestor(roundId);
        vm.prank(officerSafe);
        roundManager.allocate(agreementId, MAX_TICKET);
        _assertComplete(roundId, agreementId, investor);
    }

    /// @notice An ordinary officer wallet has the same result before and after the registry upgrade, with the
    /// company still on the live release.
    function test_OrdinaryOfficer_LiveCompany_WorksBeforeAndAfterTheRegistryUpgrade() public {
        (address officer, uint256 officerKey) = makeAddrAndKey("safe-upgrade-officer");
        address rm;
        (corp,,,, rm) = CyberCorpHelper.deployCorp(
            CyberCorpFactory(core.cyberCorpFactory), "Ordinary Officer Corp", officer, officer
        );
        roundManager = RoundManager(rm);
        officerSafe = officer; // the fixture's authority officer
        vm.prank(investor);
        paymentToken.approve(rm, type(uint256).max);

        uint256 snapshot = vm.snapshotState();
        _ordinaryRound(officerKey);
        vm.revertToState(snapshot);
        _upgradeRegistry();
        _ordinaryRound(officerKey);
        vm.revertToState(snapshot);
        _upgradeRegistry();
        _upgradeRoundManager();
        _ordinaryRound(officerKey);
    }

    /// @notice Apps find out if a registry accepts contract signatures with a read-only call that carries a
    /// malformed signature. The live build fails in OpenZeppelin's ECDSA. The new build gives its own error.
    function test_CapabilityRead_TellsTheBuildsApart() public {
        _expectProbe(abi.encodeWithSelector(ECDSA.ECDSAInvalidSignatureLength.selector, 1));
        _upgradeRegistry();
        _expectProbe(abi.encodeWithSelector(CyberAgreementRegistry.SignatureVerificationFailed.selector));
    }

    /// @notice The live LeXcheXMinter keeps its settings. The new mapping takes the first free slot of its gap.
    function test_LiveMinter_KeepsItsSettingsAfterTheUpgrade() public {
        LeXcheXMinter minter = LeXcheXMinter(core.lexchexMinter);
        bytes memory before = _minterSettings(minter);
        address next = address(new LeXcheXMinter());
        vm.prank(core.metalexSafe);
        minter.upgradeToAndCall(next, "");
        assertEq(_minterSettings(minter), before);
        assertFalse(minter.usedRenewalAuthorizations(keccak256("unused")));
    }

    /*//////////////////////////////////////////////////////////////
                                 helpers
    //////////////////////////////////////////////////////////////*/

    function _minterSettings(LeXcheXMinter minter) private view returns (bytes memory) {
        return abi.encode(
            minter.lexchex(), minter.dealRegistry(), minter.treasury(), minter.auth(), address(minter.AUTH()),
            minter.DOMAIN_SEPARATOR(), minter.AUTHORITY_TYPEHASH(), minter.name(), minter.version()
        );
    }

    function _expectProbe(bytes memory reason) private {
        ICyberAgreementRegistry.Template memory template;
        template.title = "probe";
        template.legalContractUri = "probe";
        address[] memory parties = new address[](1);
        parties[0] = address(0xdEaD);
        string[][] memory partyValues = new string[][](1);
        vm.expectRevert(reason);
        registry.createBoundContractAndSignFor(
            template, 0, new string[](0), parties, partyValues, type(uint256).max, hex"00"
        );
    }

    function _ordinaryRound(uint256 officerKey) private {
        (Round memory draft, CyberCertData[] memory certs) = _draft(RoundType.FounderApproved);
        (draft.escrowedSignature,) = CyberCorpHelper.computeEscrowSignature(
            address(roundManager), draft.seriesType, RAISE_CAP, MIN_TICKET, MAX_TICKET, RoundType.FounderApproved,
            start, start + DURATION, CyberCorpHelper.TEMPLATE_ID, address(paymentToken), PRICE_PER_UNIT, VALUATION,
            officerKey, corp
        );
        vm.prank(officerSafe);
        bytes32 roundId = roundManager.createRound(draft, certs);
        bytes32 agreementId = _submitAsInvestor(roundId);
        vm.prank(officerSafe);
        roundManager.allocate(agreementId, MAX_TICKET);
        _assertComplete(roundId, agreementId, investor);
    }

    function _expectRoundRefused() private {
        (Round memory draft, CyberCertData[] memory certs) = _draft(RoundType.FounderApproved);
        draft.escrowedSignature = _roundSignature(RoundType.FounderApproved, RAISE_CAP, _keys(0, 1));
        vm.prank(officerSafe);
        vm.expectRevert();
        roundManager.createRound(draft, certs);
    }

    function _upgradeRegistry() private {
        CyberAgreementUtils.upgradeRegistry(vm, address(registry), core.metalexSafe);
    }

    function _upgradeRoundManager() private {
        address next = address(new RoundManager());
        vm.prank(core.metalexSafe);
        RoundManagerFactory(core.roundManagerFactory).setRefImplementation(next);
        vm.prank(officerSafe);
        roundManager.upgradeToAndCall(next, "");
        assertEq(roundManager.DEPLOY_VERSION(), "5.3");
    }

    /// @dev The six calls of `UpgradeV5Script.corpUpgradeCalls`, with the new RoundManager and DealManager.
    function _upgradeWholeCompany() private {
        address corpNext = CyberCorpSingleFactory(core.cyberCorpSingleFactory).getRefImplementation();
        IssuanceManagerFactory issuanceFactory = IssuanceManagerFactory(core.issuanceManagerFactory);
        address dealNext = address(new DealManager());
        vm.prank(core.metalexSafe);
        DealManagerFactory(core.dealManagerFactory).setRefImplementation(dealNext);
        IssuanceManager issuance = IssuanceManager(CyberCorp(corp).issuanceManager());
        DealManager dealManager = DealManager(CyberCorp(corp).dealManager());

        vm.startPrank(officerSafe);
        CyberCorp(corp).upgradeToAndCall(corpNext, "");
        issuance.upgradeToAndCall(issuanceFactory.getRefImplementation(), "");
        dealManager.upgradeToAndCall(dealNext, "");
        vm.stopPrank();
        _upgradeRoundManager();
        vm.startPrank(officerSafe);
        issuance.upgradeCertPrinterBeaconImplementation(issuanceFactory.getCyberCertPrinterRefImplementation());
        issuance.upgradeScripBeaconImplementation(issuanceFactory.getCyberScripRefImplementation());
        vm.stopPrank();
        assertEq(dealManager.DEPLOY_VERSION(), "5.2");
    }
}
