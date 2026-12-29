// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import {console2} from "forge-std/console2.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";

import {MetalexIssuerFeeHook} from "../../src/hooks/uniswap/MetalexIssuerFeeHook.sol";
import {BorgAuth} from "../../src/libs/auth.sol";
import {DeployScripPoolFeeHookScript} from "../deploy-scrip-pool-fee-hook.s.sol";
import {HookAddressMiner} from "../libs/HookAddressMiner.sol";

/// @title  Data for script/browser/deploy-scrip-pool-fee-hook.html
/// @notice Prints, as JSON, the init code, salts and addresses that DeployScripPoolFeeHookScript uses on each of its
///         chains. It sends nothing. Run it through script/browser/generate-scrip-pool-fee-hook-page.py, which sets
///         the compiler settings and writes the JSON into the page.
contract ScripPoolFeeHookPageDataScript is DeployScripPoolFeeHookScript {
    /// @dev Receives the MetaLeX half of the fees and owns the BorgAuth on Sepolia and Base Sepolia, where the
    ///      treasury Safe does not exist. It is the value for SCRIP_POOL_TEST_RECIPIENT.
    address public constant TEST_RECIPIENT = 0x3B12Bfc36931155A8Dc26c6636D0C888E9a3F55C;

    /// @notice The chains of the page, in its order: test networks first.
    function chainIds() public pure returns (uint256[7] memory) {
        return [uint256(84532), 11155111, 8453, 42161, 1, 4663, 10];
    }

    function data() external returns (string memory json) {
        string memory chains;
        uint256 authGas;
        uint256 hookGas;
        for (uint256 i = 0; i < 7; i++) {
            uint256 id = chainIds()[i];
            uint256 snapshot = vm.snapshotState();
            string memory chain;
            (chain, authGas, hookGas) = _chain(id);
            chains = string.concat(chains, i == 0 ? "" : ",", chain);
            vm.revertToState(snapshot);
        }
        json = string.concat(
            '{"factory":"',
            vm.toString(CREATE2_FACTORY),
            '","hookFlags":',
            vm.toString(uint256(HOOK_FLAGS)),
            ',"hookFlagMask":',
            vm.toString(uint256(Hooks.ALL_HOOK_MASK)),
            ',"gas":{"borgAuth":',
            vm.toString(authGas),
            ',"hook":',
            vm.toString(hookGas),
            '},"selectors":',
            _selectors()
        );
        json = string.concat(
            json,
            ',"borgAuthSalt":"',
            vm.toString(AUTH_SALT),
            '","borgAuthCreationCode":"',
            vm.toString(type(BorgAuth).creationCode),
            '","hookCreationCode":"',
            vm.toString(type(MetalexIssuerFeeHook).creationCode),
            '","chains":[',
            chains,
            "]}"
        );
        console2.log(json);
    }

    function _chain(uint256 id) internal returns (string memory json, uint256 authGas, uint256 hookGas) {
        (address poolManager, bool testnet) = chainConfig(id);
        address recipient = testnet ? TEST_RECIPIENT : TREASURY_SAFE;

        bytes memory authInitCode = abi.encodePacked(type(BorgAuth).creationCode, abi.encode(recipient));
        address auth = HookAddressMiner.computeAddress(CREATE2_FACTORY, AUTH_SALT, keccak256(authInitCode));
        bytes memory hookInitCode =
            abi.encodePacked(type(MetalexIssuerFeeHook).creationCode, abi.encode(poolManager, auth, recipient));
        (bytes32 hookSalt, address hook) = HookAddressMiner.find(CREATE2_FACTORY, HOOK_FLAGS, keccak256(hookInitCode));

        vm.etch(poolManager, hex"00"); // the hook's constructor refuses a PoolManager without code
        authGas = _transactionGas(auth, abi.encodePacked(AUTH_SALT, authInitCode));
        hookGas = _transactionGas(hook, abi.encodePacked(hookSalt, hookInitCode));

        // The deployment script itself must find these contracts and accept them. It then sends nothing.
        vm.chainId(id);
        require(
            address(new DeployScripPoolFeeHookScript().runWithRecipient(recipient)) == hook,
            "The deployment script gives another address"
        );

        json = string.concat(
            '{"id":',
            vm.toString(id),
            ',"testnet":',
            testnet ? "true" : "false",
            ',"poolManager":"',
            vm.toString(poolManager),
            '","recipient":"',
            vm.toString(recipient)
        );
        json = string.concat(
            json,
            '","borgAuth":"',
            vm.toString(auth),
            '","hookSalt":"',
            vm.toString(hookSalt),
            '","hook":"',
            vm.toString(hook),
            '"}'
        );
    }

    /// @dev The gas of a transaction that sends `payload` to the CREATE2 factory: the call, the 21,000 base and
    ///      16 for each nonzero and 4 for each zero byte of the payload.
    function _transactionGas(address expected, bytes memory payload) internal returns (uint256 total) {
        total = gasleft();
        (bool success,) = CREATE2_FACTORY.call(payload);
        total = total - gasleft() + 21_000;
        require(success && expected.code.length > 0, "CREATE2 deployment failed");
        for (uint256 i = 0; i < payload.length; i++) {
            total += payload[i] == 0 ? 4 : 16;
        }
    }

    /// @dev The getters that DeployScripPoolFeeHookScript._check reads.
    function _selectors() internal pure returns (string memory json) {
        string[6] memory getters = [
            "poolManager()",
            "AUTH()",
            "metalexRecipient()",
            "metalexFeeSwitchedOff()",
            "userRoles(address)",
            "OWNER_ROLE()"
        ];
        json = "{";
        for (uint256 i = 0; i < getters.length; i++) {
            string memory selector = vm.toString(abi.encodePacked(bytes4(keccak256(bytes(getters[i])))));
            json = string.concat(json, i == 0 ? '"' : ',"', getters[i], '":"', selector, '"');
        }
        json = string.concat(json, "}");
    }
}
