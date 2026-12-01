// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import {DeploymentConstants} from "../../script/libs/DeploymentConstants.sol";
import {GnosisTransaction} from "../../script/libs/safe.sol";
import {ICyberAgreementRegistry} from "../../src/interfaces/ICyberAgreementRegistry.sol";
import {UpgradeCoreRegistryHarness} from "./UpgradeCoreRegistryForkTest.t.sol";
import "forge-std/Test.sol";

/// @notice After the registry upgrade, MetaDAO's and Umia's deployed factories keep working with no change and no new
///         signature from the partners. Each test replays a real formation from the chain.
/// @dev Each fixture in `test/res` is a transaction that succeeded on chain. The test forks one block before it, at
///      the same block number and time, so the call creates the same agreement ids that the user signed.
///      The factories keep their deployed code: only MetaLeX's Safe batch runs.
contract LegacyEscrowPartnerFactoriesForkTest is Test {
    string internal constant METADAO_FORMATION = "test/res/metadao-deploy-metadao-contract-for-base.json";
    string internal constant UMIA_FORMATION = "test/res/parentco-deploy-corp-contract-for-ethereum.json";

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

    /// @dev The formation creates two agreements: the formation pack, which the user and the partner's officer
    ///      sign, and the board consent, which the officer signs alone. The registry marks each one fully signed.
    function _replayAndExpectTwoSignedAgreements(Fixture memory f) internal {
        address registry = DeploymentConstants.coreV2(block.chainid).cyberAgreementRegistry;
        vm.recordLogs();
        vm.prank(f.from);
        (bool success, bytes memory result) = f.to.call(f.input);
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
