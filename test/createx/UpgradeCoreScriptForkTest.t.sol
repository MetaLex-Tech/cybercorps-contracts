// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import {DeploymentConstants} from "../../script/libs/DeploymentConstants.sol";
import {GnosisTransaction} from "../../script/libs/safe.sol";
import {UpgradeCoreScript} from "../../script/upgrade-core.s.sol";
import {CyberAgreementRegistry} from "../../src/CyberAgreementRegistry.sol";
import {DealManager} from "../../src/DealManager.sol";
import {DealManagerFactory} from "../../src/DealManagerFactory.sol";
import {RoundManager} from "../../src/RoundManager.sol";
import {RoundManagerFactory} from "../../src/RoundManagerFactory.sol";
import {ZKPassportConditionLib, ZKPassportConfig} from "../../src/libs/ZKPassportConditionLib.sol";
import "forge-std/Test.sol";
import {Address} from "openzeppelin-contracts/utils/Address.sol";

/// @notice A second run of `UpgradeCoreScript` after the Safe signed the first batch finds nothing to deploy.
/// @dev The fork is pinned, so the first run always finds the same changes.
contract UpgradeCoreScriptForkTest is Test {
    error ProxyUpgradeMissing(address proxy);

    bytes32 private constant IMPLEMENTATION_SLOT = 0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc;
    bytes4 private constant UPGRADE_SELECTOR = bytes4(keccak256("upgradeToAndCall(address,bytes)"));
    uint256 internal deployerKey = 0xA11CE;
    address internal deployer = vm.addr(0xA11CE);
    address internal safe;

    function _fork(string memory rpc, uint256 forkBlock) private {
        vm.createSelectFork(rpc, forkBlock);
        vm.deal(deployer, 100 ether);
        safe = DeploymentConstants.coreV2(block.chainid).metalexSafe;
    }

    function test_SecondRunAfterSafeBatchDeploysNothing() public {
        _fork("ethereum", 26_045_574);
        // Run 1: the deployer holds no role on mainnet, so every upgrade and setter goes to the Safe.
        // The certificate builders are not here. `DeployBuildersScriptForkTest` covers their one call.
        GnosisTransaction[] memory safeTxs = (new UpgradeCoreScript()).runWithArgs(block.chainid, deployerKey);
        assertEq(safeTxs.length, 16);
        _applyBatch(safeTxs);

        _assertRegistryConfig(DeploymentConstants.coreV2(block.chainid));

        // The batch allows Umia's deployed factory to use the registry's legacy escrow call.
        assertTrue(
            CyberAgreementRegistry(DeploymentConstants.coreV2(block.chainid).cyberAgreementRegistry)
                .isLegacyEscrowFinalizer(DeploymentConstants.umia(block.chainid).parentCoFactory)
        );

        // Run 2: every implementation and parameter is unchanged, so the deployer sends nothing
        // and the Safe has nothing to sign.
        uint256 nonce = vm.getNonce(deployer);
        safeTxs = (new UpgradeCoreScript()).runWithArgs(block.chainid, deployerKey);
        assertEq(vm.getNonce(deployer), nonce);
        assertEq(safeTxs.length, 0);
    }

    function test_SignatureUpgradeBatch_Ethereum() public {
        _checkSignatureUpgradeBatch("ethereum", 26_736_208);
    }

    function test_SignatureUpgradeBatch_Base() public {
        _checkSignatureUpgradeBatch("base", 76_798_878);
    }

    function test_SignatureUpgradeBatch_Arbitrum() public {
        _checkSignatureUpgradeBatch("arbitrum", 537_753_650);
    }

    function test_SignatureUpgradeBatch_Robinhood() public {
        _checkSignatureUpgradeBatch("robinhood", 149_085_088);
    }

    function _checkSignatureUpgradeBatch(string memory rpc, uint256 forkBlock) private {
        _fork(rpc, forkBlock);
        DeploymentConstants.CoreDeployment memory core = DeploymentConstants.coreV2(block.chainid);
        RoundManagerFactory roundFactory = RoundManagerFactory(core.roundManagerFactory);
        DealManagerFactory dealFactory = DealManagerFactory(core.dealManagerFactory);
        assertEq(RoundManager(roundFactory.getRefImplementation()).DEPLOY_VERSION(), "5.2");
        assertEq(DealManager(dealFactory.getRefImplementation()).DEPLOY_VERSION(), "5.1");

        GnosisTransaction[] memory batch = (new UpgradeCoreScript()).runWithArgs(block.chainid, deployerKey);
        _applyBatch(batch);

        _assertProxyUpgrade(batch, core.cyberAgreementRegistry);
        _assertRegistryConfig(core);
        _assertProxyUpgrade(batch, core.lexchexMinter);
        _assertProxyUpgrade(batch, core.cyberCorpFactory);
        if (block.chainid == DeploymentConstants.BASE) {
            _assertProxyUpgrade(batch, DeploymentConstants.pump(block.chainid).pumpCorpFactory);
        }
        assertEq(RoundManager(roundFactory.getRefImplementation()).DEPLOY_VERSION(), "5.3");
        assertEq(DealManager(dealFactory.getRefImplementation()).DEPLOY_VERSION(), "5.2");
    }

    function _assertRegistryConfig(DeploymentConstants.CoreDeployment memory core) private view {
        ZKPassportConfig memory config = abi.decode(
            CyberAgreementRegistry(core.cyberAgreementRegistry).getSignerConditionConfig(ZKPassportConditionLib.KIND),
            (ZKPassportConfig)
        );
        bool enabled = core.zkpassportVerifier != address(0);
        assertEq(config.verifier, core.zkpassportVerifier);
        assertEq(config.domain, enabled ? "app.metalex.tech" : "");
        assertEq(config.scope, enabled ? DeploymentConstants.ZKPASSPORT_SCOPE : "");
        assertFalse(config.devMode);
    }

    function _applyBatch(GnosisTransaction[] memory batch) private {
        for (uint256 i = 0; i < batch.length; i++) {
            vm.prank(safe);
            Address.functionCall(batch[i].to, batch[i].data);
        }
    }

    function _assertProxyUpgrade(GnosisTransaction[] memory batch, address proxy) private view {
        address implementation = address(uint160(uint256(vm.load(proxy, IMPLEMENTATION_SLOT))));
        assertGt(implementation.code.length, 0);
        bytes32 appliedCall = keccak256(abi.encodeWithSelector(UPGRADE_SELECTOR, implementation, bytes("")));
        for (uint256 i = 0; i < batch.length; i++) {
            if (batch[i].to == proxy && keccak256(batch[i].data) == appliedCall) return;
        }
        revert ProxyUpgradeMissing(proxy);
    }
}
