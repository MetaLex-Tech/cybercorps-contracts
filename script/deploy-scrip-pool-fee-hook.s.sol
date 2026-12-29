// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import {Script} from "forge-std/Script.sol";
import {console2} from "forge-std/console2.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";

import {MetalexIssuerFeeHook} from "../src/hooks/uniswap/MetalexIssuerFeeHook.sol";
import {BorgAuth} from "../src/libs/auth.sol";
import {HookAddressMiner} from "./libs/HookAddressMiner.sol";

/// @title  Deploy the scrip pool fee hook
/// @notice Deploys, on one chain, a BorgAuth of its own and the MetalexIssuerFeeHook that uses it.
///
///         The hook is not upgradeable, and its address is part of the identity of every pool that uses it. Its
///         PoolManager, BorgAuth and MetaLeX recipient cannot change after deployment. The only power that the
///         BorgAuth gives is to switch MetaLeX's half of the fee off for good.
///
///         - Ethereum, Base, Arbitrum, Optimism and Robinhood Chain: the MetaLeX Labs treasury Safe receives the
///           MetaLeX half of the fees and owns the BorgAuth. The script stops if the Safe has no code there.
///         - Sepolia and Base Sepolia: the Safe does not exist there. Set SCRIP_POOL_TEST_RECIPIENT to the
///           address that receives the fees and owns the BorgAuth.
///
///         Both addresses come from CREATE2 and depend only on the arguments, so a second run finds the first
///         deployment and sends nothing.
///
///         Run without --broadcast to simulate:
///         forge script script/deploy-scrip-pool-fee-hook.s.sol --rpc-url base
contract DeployScripPoolFeeHookScript is Script {
    /// @dev The MetaLeX Labs, Inc. treasury Safe, at the same address on each production chain.
    address public constant TREASURY_SAFE = 0x68Ab3F79622cBe74C9683aA54D7E1BBdCAE8003C;

    uint160 public constant HOOK_FLAGS =
        Hooks.BEFORE_INITIALIZE_FLAG | Hooks.AFTER_SWAP_FLAG | Hooks.AFTER_SWAP_RETURNS_DELTA_FLAG;

    bytes32 internal constant AUTH_SALT = keccak256("MetaLexCyberCorp.ScripPoolFeeHook.Auth.V1");

    error UnsupportedChain(uint256 chainId);

    /// @notice The Uniswap v4 PoolManager of a chain, and whether the chain is a testnet.
    function chainConfig(uint256 chainId) public pure returns (address poolManager, bool testnet) {
        if (chainId == 1) return (0x000000000004444c5dc75cB358380D2e3dE08A90, false);
        if (chainId == 8453) return (0x498581fF718922c3f8e6A244956aF099B2652b2b, false);
        if (chainId == 42161) return (0x360E68faCcca8cA495c1B759Fd9EEe466db9FB32, false);
        if (chainId == 10) return (0x9a13F98Cb987694C9F086b1F5eB990EeA8264Ec3, false);
        if (chainId == 4663) return (0x8366a39CC670B4001A1121B8F6A443A643e40951, false);
        if (chainId == 11155111) return (0xE03A1074c86CFeDd5C142C4F04F1a1536e203543, true);
        if (chainId == 84532) return (0x05E73354cFDd6745C338b50BcFDfA3Aa6fA03408, true);
        revert UnsupportedChain(chainId);
    }

    function run() external returns (MetalexIssuerFeeHook hook) {
        (, bool testnet) = chainConfig(block.chainid);
        if (testnet) return runWithRecipient(vm.envAddress("SCRIP_POOL_TEST_RECIPIENT"));
        require(TREASURY_SAFE.code.length > 0, "Treasury Safe has no code on this chain");
        return runWithRecipient(TREASURY_SAFE);
    }

    /// @param recipient Receives the MetaLeX half of the fees and owns the hook's BorgAuth.
    function runWithRecipient(address recipient) public returns (MetalexIssuerFeeHook hook) {
        require(recipient != address(0), "Recipient is the zero address");
        (address poolManager,) = chainConfig(block.chainid);

        bytes memory authInitCode = abi.encodePacked(type(BorgAuth).creationCode, abi.encode(recipient));
        address auth = HookAddressMiner.computeAddress(CREATE2_FACTORY, AUTH_SALT, keccak256(authInitCode));
        bytes memory hookInitCode =
            abi.encodePacked(type(MetalexIssuerFeeHook).creationCode, abi.encode(poolManager, auth, recipient));
        (bytes32 hookSalt, address hookAddress) =
            HookAddressMiner.find(CREATE2_FACTORY, HOOK_FLAGS, keccak256(hookInitCode));

        vm.startBroadcast();
        _deploy(auth, AUTH_SALT, authInitCode);
        _deploy(hookAddress, hookSalt, hookInitCode);
        vm.stopBroadcast();

        hook = MetalexIssuerFeeHook(hookAddress);
        _check(hook, poolManager, auth, recipient);

        console2.log("chainId:", block.chainid);
        console2.log("PoolManager:", poolManager);
        console2.log("BorgAuth:", auth);
        console2.log("MetaLeX recipient and BorgAuth owner:", recipient);
        console2.log("MetalexIssuerFeeHook:", hookAddress);
    }

    /// @dev Calls the CREATE2 factory directly. `new` with a salt uses it on some chains only.
    function _deploy(address expected, bytes32 salt, bytes memory initCode) internal {
        if (expected.code.length > 0) return;
        (bool success,) = CREATE2_FACTORY.call(abi.encodePacked(salt, initCode));
        require(success && expected.code.length > 0, "CREATE2 deployment failed");
    }

    function _check(MetalexIssuerFeeHook hook, address poolManager, address auth, address recipient) internal view {
        require(address(hook).code.length > 0, "Hook has no code");
        require(uint160(address(hook)) & Hooks.ALL_HOOK_MASK == HOOK_FLAGS, "Wrong permission flags");
        require(address(hook.poolManager()) == poolManager, "Wrong PoolManager");
        require(address(hook.AUTH()) == auth, "Wrong BorgAuth");
        require(hook.metalexRecipient() == recipient, "Wrong MetaLeX recipient");
        require(!hook.metalexFeeSwitchedOff(), "MetaLeX's fee is switched off");
        require(BorgAuth(auth).userRoles(recipient) == BorgAuth(auth).OWNER_ROLE(), "Wrong BorgAuth owner");
    }
}
