// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

/// @notice Finds a CREATE2 salt that gives a Uniswap v4 hook the address its permissions need. The PoolManager
///         reads a hook's permissions from the low 14 bits of its address.
library HookAddressMiner {
    uint160 internal constant ALL_HOOK_MASK = uint160((1 << 14) - 1);

    /// @dev One address in 16,384 matches, so a search this long fails with a probability below 1e-26.
    uint256 internal constant MAX_ATTEMPTS = 1_000_000;

    error SaltNotFound();

    function find(address deployer, uint160 flags, bytes32 initCodeHash)
        internal
        pure
        returns (bytes32 salt, address hook)
    {
        for (uint256 i = 0; i < MAX_ATTEMPTS; i++) {
            salt = bytes32(i);
            hook = computeAddress(deployer, salt, initCodeHash);
            if (uint160(hook) & ALL_HOOK_MASK == flags) return (salt, hook);
        }
        revert SaltNotFound();
    }

    function computeAddress(address deployer, bytes32 salt, bytes32 initCodeHash) internal pure returns (address hook) {
        assembly ("memory-safe") {
            // Reuses the memory above the free pointer, so that the search does not grow memory.
            let ptr := mload(0x40)
            mstore8(ptr, 0xff)
            mstore(add(ptr, 0x01), shl(96, deployer))
            mstore(add(ptr, 0x15), salt)
            mstore(add(ptr, 0x35), initCodeHash)
            hook := and(keccak256(ptr, 0x55), 0xffffffffffffffffffffffffffffffffffffffff)
        }
    }
}
