// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import {DeploySecondaryConditionsScript} from "../../script/deploy-secondary-conditions.s.sol";
import {DeploymentConstants} from "../../script/libs/DeploymentConstants.sol";
import {GnosisTransaction} from "../../script/libs/safe.sol";
import {HolderLimitTracker} from "../../src/HolderLimitTracker.sol";
import {HolderCapCondition} from "../../src/libs/conditions/secondary/HolderCapCondition.sol";
import {BorgAuthACL} from "../../src/libs/auth.sol";
import "forge-std/Test.sol";

/// @dev Runs only the HolderCapCondition and HolderLimitTracker part of `DeploySecondaryConditionsScript`.
contract HolderLimitTrackerHarness is DeploySecondaryConditionsScript {
    function runTrackerWithArgs(uint256 chainId, string memory proxySaltStr, uint256 deployerPrivateKey)
        public
        returns (GnosisTransaction[] memory)
    {
        DeploymentConstants.CoreDeployment memory core = DeploymentConstants.coreV2(chainId);
        DeploymentConstants.SecondaryConditionDeployment memory existing =
            DeploymentConstants.secondaryConditions(chainId);
        initDeployment("[config]", chainId, deployerPrivateKey, core.metalexSafe);
        Context memory ctx = Context({
            proxySaltStr: proxySaltStr, auth: core.auth, registry: core.cyberAgreementRegistry, badge: core.lexchexBadge
        });
        upgradeOrDeployProxyIfDiffImpl(
            ctx.auth,
            ctx.proxySaltStr,
            "HolderCapCondition",
            existing.holderCap,
            type(HolderCapCondition).creationCode,
            abi.encodeCall(HolderCapCondition.initialize, (ctx.auth))
        );
        _deployHolderLimitTracker(ctx, existing);
        return safeTxs;
    }
}

/// @notice The release deploys one HolderLimitTracker under the MetaLeX AUTH and names it on HolderCapCondition,
///         after the HolderCapCondition upgrade in the same Safe batch. A second run finds nothing to do.
/// @dev The fork is pinned, so the first run always finds the same changes. On Base the deployer holds no role, so
///      the upgrade and the setting go to the Safe. The tracker proxy needs no role: the deployer deploys it.
contract DeployHolderLimitTrackerForkTest is Test {
    uint256 internal constant PINNED_BLOCK = 63_719_804;
    string internal constant PROXY_SALT = "CyberCorpV5-SecondaryConditionsV1.0.0";
    uint256 internal deployerKey = 0xA11CE;
    address internal deployer = vm.addr(0xA11CE);
    DeploymentConstants.CoreDeployment internal core;
    address internal holderCap;

    function setUp() public {
        vm.createSelectFork("base", PINNED_BLOCK);
        vm.deal(deployer, 100 ether);
        core = DeploymentConstants.coreV2(block.chainid);
        holderCap = DeploymentConstants.secondaryConditions(block.chainid).holderCap;
    }

    function test_TrackerDeployedAndSetOnHolderCap_SecondRunDoesNothing() public {
        GnosisTransaction[] memory safeTxs =
            (new HolderLimitTrackerHarness()).runTrackerWithArgs(block.chainid, PROXY_SALT, deployerKey);
        assertEq(safeTxs.length, 2);
        assertEq(safeTxs[0].to, holderCap);
        assertEq(safeTxs[1].to, holderCap);
        assertEq(bytes4(safeTxs[1].data), HolderCapCondition.setHolderTracker.selector);
        address tracker = abi.decode(_args(safeTxs[1].data), (address));
        for (uint256 i = 0; i < safeTxs.length; i++) {
            vm.prank(core.metalexSafe);
            (bool success,) = safeTxs[i].to.call(safeTxs[i].data);
            assertTrue(success);
        }

        assertGt(tracker.code.length, 0);
        assertEq(address(BorgAuthACL(tracker).AUTH()), core.auth);
        assertEq(HolderCapCondition(holderCap).holderTracker(), tracker);
        vm.expectRevert();
        HolderLimitTracker(tracker).initialize(core.auth);

        uint256 nonce = vm.getNonce(deployer);
        safeTxs = (new HolderLimitTrackerHarness()).runTrackerWithArgs(block.chainid, PROXY_SALT, deployerKey);
        assertEq(safeTxs.length, 0);
        assertEq(vm.getNonce(deployer), nonce);
    }

    function _args(bytes memory data) internal pure returns (bytes memory args) {
        args = new bytes(data.length - 4);
        for (uint256 i = 0; i < args.length; i++) {
            args[i] = data[i + 4];
        }
    }
}
