// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import {CreditFacilityTemplates} from "../../script/libs/CreditFacilityTemplates.sol";
import {DeploymentConstants} from "../../script/libs/DeploymentConstants.sol";
import {GnosisTransaction} from "../../script/libs/safe.sol";
import {CyberAgreementRegistry} from "../../src/CyberAgreementRegistry.sol";
import {CompanyOfficer} from "../../src/CyberCorpConstants.sol";
import {MetaDAOFactory} from "../../src/MetaDAOFactory.sol";
import {ICyberAgreementRegistry} from "../../src/interfaces/ICyberAgreementRegistry.sol";
import {CyberAgreementUtils} from "../libs/CyberAgreementUtils.sol";
import {UpgradeCoreRegistryHarness} from "./UpgradeCoreRegistryForkTest.t.sol";
import "forge-std/Test.sol";

/// @notice After the registry upgrade, MetaDAO's and Umia's deployed factories keep working with no change and no new
///         signature from the partners. The tests cover each mainnet partner factory: MetaDAO's standard and
///         credit-facility factories on Base, and Umia's factory on Ethereum.
/// @dev Each fixture in `test/res` is a transaction that succeeded on chain. The test forks one block before it, at
///      the same block number and time, so the call creates the same agreement ids that the user signed.
///      The credit-facility factory has no formation on chain yet, so its test forms a company at a pinned block
///      with the factory's real stored officer signature and real templates. Only the founder is a test key.
///      The factories keep their deployed code: only MetaLeX's Safe batch runs.
contract LegacyEscrowPartnerFactoriesForkTest is Test {
    string internal constant METADAO_FORMATION = "test/res/metadao-deploy-metadao-contract-for-base.json";
    string internal constant UMIA_FORMATION = "test/res/parentco-deploy-corp-contract-for-ethereum.json";

    /// @dev A Base block after the credit-facility factory stored its officer signature.
    uint256 internal constant CREDIT_FACILITY_BLOCK = 64_790_000;

    uint256 internal deployerKey = 0xA11CE;

    struct Fixture {
        string chain;
        uint256 blockNumber;
        uint256 timestamp;
        address from;
        address to;
        bytes input;
    }

    function test_MetaDAOFormationWorksAfterRegistryUpgrade() public {
        Fixture memory f = _forkBefore(METADAO_FORMATION);
        _upgradeRegistry();
        _replayAndExpectTwoSignedAgreements(f);
    }

    function test_UmiaFormationWorksAfterRegistryUpgrade() public {
        Fixture memory f = _forkBefore(UMIA_FORMATION);
        _upgradeRegistry();
        _replayAndExpectTwoSignedAgreements(f);
    }

    function test_MetaDAOCreditFacilityFormationWorksAfterRegistryUpgrade() public {
        vm.createSelectFork("base", CREDIT_FACILITY_BLOCK);
        _upgradeRegistry();
        (address factory, bytes memory call) = _creditFacilityFormation();
        _callAndExpectTwoSignedAgreements(factory, call);
    }

    function test_MetaDAOCreditFacilityFormationRevertsWhenNotAllowed() public {
        vm.createSelectFork("base", CREDIT_FACILITY_BLOCK);
        _upgradeRegistry();
        _disallowFactories();
        (address factory, bytes memory call) = _creditFacilityFormation();

        vm.expectRevert(ICyberAgreementRegistry.LegacyEscrowFinalizerNotAllowed.selector);
        (bool success,) = factory.call(call);
        success;
    }

    /// @dev Every deployed MetaDAO factory on Base runs the legacy code, so the release batch must allow each one.
    ///      The addresses are listed here, not read from DeploymentConstants, so that a missing entry fails the test.
    function test_ReleaseAllowsEveryMetaDAOFactoryOnBase() public {
        _forkBefore(METADAO_FORMATION);
        _upgradeRegistry();
        address registry = DeploymentConstants.coreV2(block.chainid).cyberAgreementRegistry;
        // The standard factory, and the credit-facility one that `CreditFacilityFactoryDeployer` deployed (the
        // webapp's `metaDAOconstants.ts`).
        assertTrue(
            ICyberAgreementRegistry(registry).isLegacyEscrowFinalizer(0x734aE2b36f663D0F4233Ce4a02c13b5EB8ec959D)
        );
        assertTrue(
            ICyberAgreementRegistry(registry).isLegacyEscrowFinalizer(0x3e512edEe95594CBdFA5D49B589668c854e0c623)
        );
    }

    function test_ReleaseAllowsUmiaFactoryOnEthereum() public {
        _forkBefore(UMIA_FORMATION);
        _upgradeRegistry();
        address registry = DeploymentConstants.coreV2(block.chainid).cyberAgreementRegistry;
        assertTrue(
            ICyberAgreementRegistry(registry).isLegacyEscrowFinalizer(0x5c6D411600774c8fE1Aa805d78F03202d7FCD47F)
        );
    }

    /// @dev When the owner does not allow the factory, its legacy call reverts. So the allowlist keeps the factory working.
    function test_MetaDAOFormationRevertsWhenNotAllowed() public {
        Fixture memory f = _forkBefore(METADAO_FORMATION);
        _upgradeRegistry();
        _disallowFactories();

        vm.prank(f.from);
        vm.expectRevert(ICyberAgreementRegistry.LegacyEscrowFinalizerNotAllowed.selector);
        (bool success,) = f.to.call(f.input);
        success;
    }

    function test_UmiaFormationRevertsWhenNotAllowed() public {
        Fixture memory f = _forkBefore(UMIA_FORMATION);
        _upgradeRegistry();
        _disallowFactories();

        vm.prank(f.from);
        vm.expectRevert(ICyberAgreementRegistry.LegacyEscrowFinalizerNotAllowed.selector);
        (bool success,) = f.to.call(f.input);
        success;
    }

    function _forkBefore(string memory path) internal returns (Fixture memory f) {
        string memory json = vm.readFile(path);
        f = Fixture({
            chain: vm.parseJsonString(json, ".chain"),
            blockNumber: vm.parseJsonUint(json, ".blockNumber"),
            timestamp: vm.parseJsonUint(json, ".timestamp"),
            from: vm.parseJsonAddress(json, ".from"),
            to: vm.parseJsonAddress(json, ".to"),
            input: vm.parseJsonBytes(json, ".input")
        });
        vm.createSelectFork(f.chain, f.blockNumber - 1);
        vm.roll(f.blockNumber);
        vm.warp(f.timestamp);
        vm.deal(vm.addr(deployerKey), 100 ether);
    }

    /// @dev The test deployer holds no role on mainnet, so the upgrade and the pairs go to the MetaLeX Safe batch.
    function _upgradeRegistry() internal {
        DeploymentConstants.CoreDeployment memory core = DeploymentConstants.coreV2(block.chainid);
        GnosisTransaction[] memory safeTxs =
            (new UpgradeCoreRegistryHarness()).runRegistryWithArgs(block.chainid, deployerKey);
        for (uint256 i = 0; i < safeTxs.length; i++) {
            vm.prank(core.metalexSafe);
            (bool success,) = safeTxs[i].to.call(safeTxs[i].data);
            assertTrue(success);
        }
    }

    function _disallowFactories() internal {
        DeploymentConstants.CoreDeployment memory core = DeploymentConstants.coreV2(block.chainid);
        address[] memory finalizers = DeploymentConstants.legacyEscrowFinalizers(block.chainid);
        for (uint256 i = 0; i < finalizers.length; i++) {
            vm.prank(core.metalexSafe);
            ICyberAgreementRegistry(core.cyberAgreementRegistry).setLegacyEscrowFinalizer(finalizers[i], false);
        }
    }

    /// @dev A founder's call to the credit-facility factory, signed by a test key over the registered template.
    ///      The factory gives the officer's stored signature with the legacy call.
    function _creditFacilityFormation() internal returns (address factory, bytes memory call) {
        factory = DeploymentConstants.metadao(block.chainid).creditFacilityFactory;
        CyberAgreementRegistry registry =
            CyberAgreementRegistry(DeploymentConstants.coreV2(block.chainid).cyberAgreementRegistry);
        (address founder, uint256 founderKey) = makeAddrAndKey("creditFacilityFounder");
        (address officer,,,) = MetaDAOFactory(factory).metaDAOOfficer();
        uint256 salt = uint256(keccak256("credit-facility-fork-test"));

        (string memory uri,, string[] memory globalFields, string[] memory partyFields) =
            registry.getTemplateDetails(CreditFacilityTemplates.segCoId());
        string[] memory globalValues = new string[](globalFields.length);
        for (uint256 i = 0; i < globalValues.length; i++) {
            globalValues[i] = "Test value";
        }
        globalValues[2] = "Test OpCo LLC";
        globalValues[3] = "limited liability company";
        globalValues[4] = "Cayman Islands";
        globalValues[5] = "opco@example.test";
        string[] memory partyValues = new string[](partyFields.length);
        partyValues[0] = "Test Founder";
        partyValues[1] = "founder@example.test";

        address[] memory parties = new address[](2);
        parties[0] = officer;
        parties[1] = founder;
        bytes32 agreementId =
            keccak256(abi.encode(CreditFacilityTemplates.segCoId(), salt, globalValues, parties, bytes32(0), factory));
        bytes memory founderSignature = CyberAgreementUtils.signAgreementTypedData(
            vm,
            registry.DOMAIN_SEPARATOR(),
            registry.SIGNATUREDATA_TYPEHASH(),
            agreementId,
            uri,
            globalFields,
            partyFields,
            globalValues,
            partyValues,
            founderKey
        );

        call = abi.encodeCall(
            MetaDAOFactory.deployMetaDAOContractFor,
            (
                salt,
                globalValues[2],
                globalValues[3],
                globalValues[4],
                globalValues[5],
                "binding arbitration",
                founder,
                CompanyOfficer({eoa: founder, name: partyValues[0], contact: partyValues[1], title: "Founder"}),
                CreditFacilityTemplates.segCoId(),
                CreditFacilityTemplates.boardConsentId(),
                globalValues,
                partyValues,
                founderSignature,
                founder
            )
        );
    }

    function _replayAndExpectTwoSignedAgreements(Fixture memory f) internal {
        vm.prank(f.from);
        _callAndExpectTwoSignedAgreements(f.to, f.input);
    }

    /// @dev The formation creates two agreements: the formation pack, which the user and the partner's officer
    ///      sign, and the board consent, which the officer signs alone. The registry marks each one fully signed.
    function _callAndExpectTwoSignedAgreements(address factory, bytes memory call) internal {
        address registry = DeploymentConstants.coreV2(block.chainid).cyberAgreementRegistry;
        vm.recordLogs();
        (bool success, bytes memory result) = factory.call(call);
        assertTrue(success, string(result));

        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 fullySigned;
        for (uint256 i = 0; i < logs.length; i++) {
            if (
                logs[i].emitter == registry && logs[i].topics[0] == ICyberAgreementRegistry.ContractFullySigned.selector
            ) {
                fullySigned++;
            }
        }
        assertEq(fullySigned, 2);
    }
}
