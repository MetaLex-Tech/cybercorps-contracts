// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import {Vm} from "forge-std/Vm.sol";
import {IERC1271} from "openzeppelin-contracts/interfaces/IERC1271.sol";
import {ECDSA} from "openzeppelin-contracts/utils/cryptography/ECDSA.sol";

/// @notice Stands in for an EOA that turned off its ECDSA key under EIP-7851. Such an account has the code
/// 0xef0101 followed by its delegate's address, and calls to it run the delegate's code. Foundry cannot etch
/// that code, so the tests put this contract's code at the account's address. Its ERC-1271 check accepts only
/// `newKey`. A real delegate checks a post-quantum signature instead.
contract MigratedAccount is IERC1271 {
    address public newKey;

    function setNewKey(address key) external {
        newKey = key;
    }

    function isValidSignature(bytes32 hash, bytes memory signature) external view returns (bytes4) {
        (address recovered, ECDSA.RecoverError err,) = ECDSA.tryRecover(hash, signature);
        if (err == ECDSA.RecoverError.NoError && recovered == newKey) return IERC1271.isValidSignature.selector;
        return 0xffffffff;
    }
}

library MigratedAccountLib {
    /// @notice Turns off the ECDSA key of `account`, as EIP-7851 does. After this, only `newKey` signs for
    /// `account`.
    function migrate(Vm vm, address account, address newKey) internal {
        vm.etch(account, address(new MigratedAccount()).code);
        MigratedAccount(account).setNewKey(newKey);
    }

    /// @notice Puts an EIP-7702 delegation to `delegate` at `account`.
    function delegate7702(Vm vm, address account, address delegate) internal {
        vm.etch(account, abi.encodePacked(hex"ef0100", delegate));
    }
}
