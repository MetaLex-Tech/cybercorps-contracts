// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import {Vm} from "forge-std/Vm.sol";
import {CyberAgreementRegistry} from "../../src/CyberAgreementRegistry.sol";

interface ISafe {
    function setup(
        address[] calldata owners,
        uint256 threshold,
        address to,
        bytes calldata data,
        address fallbackHandler,
        address paymentToken,
        uint256 payment,
        address payable paymentReceiver
    ) external;
    function execTransaction(
        address to,
        uint256 value,
        bytes calldata data,
        uint8 operation,
        uint256 safeTxGas,
        uint256 baseGas,
        uint256 gasPrice,
        address gasToken,
        address payable refundReceiver,
        bytes memory signatures
    ) external payable returns (bool);
    function getTransactionHash(
        address to,
        uint256 value,
        bytes calldata data,
        uint8 operation,
        uint256 safeTxGas,
        uint256 baseGas,
        uint256 gasPrice,
        address gasToken,
        address refundReceiver,
        uint256 nonce
    ) external view returns (bytes32);
    function domainSeparator() external view returns (bytes32);
    function nonce() external view returns (uint256);
    function removeOwner(address prevOwner, address owner, uint256 threshold) external;
    function swapOwner(address prevOwner, address oldOwner, address newOwner) external;
    function changeThreshold(uint256 threshold) external;
    function setFallbackHandler(address handler) external;
}

interface ISafeProxyFactory {
    function createProxyWithNonce(address singleton, bytes memory initializer, uint256 saltNonce)
        external
        returns (address proxy);
}

/// @notice Deploys and drives real Safes in tests. `install` puts the runtime code of the canonical Safe
/// contracts at their canonical addresses, so unit tests need no fork. The code comes from
/// test/res/safe-canonical-runtime.json. On a fork of a chain that has them, `install` is not needed.
library SafeTestLib {
    address internal constant SINGLETON_150 = 0xFf51A5898e281Db6DfC7855790607438dF2ca44b;
    address internal constant FALLBACK_HANDLER_150 = 0x3EfCBb83A4A7AfcB4F68D501E2c2203a38be77f4;
    address internal constant SINGLETON_141 = 0x41675C099F32341bf84BFc5382aF534df5C7461a;
    address internal constant FALLBACK_HANDLER_141 = 0xfd0732Dc9E303f09fCEf3a7388Ad10A83459Ec99;
    address internal constant SINGLETON_130 = 0xd9Db270c1B5E3Bd161E8c8503c55cEABeE709552;
    address internal constant FALLBACK_HANDLER_130 = 0xf48f2B2d2a534e402487b3ee7C18c33Aec0Fe5e4;
    address internal constant PROXY_FACTORY = 0x4e1DCf7AD4e460CfD30791CCC4F9c8a4f820ec67;
    address internal constant SIGN_MESSAGE_LIB = 0xd53cd0aB83D845Ac265BE939c57F53AD838012c9;
    address internal constant SENTINEL_OWNER = address(1);

    bytes32 internal constant SAFE_MSG_TYPEHASH = keccak256("SafeMessage(bytes message)");

    function install(Vm vm) internal {
        string memory json = vm.readFile("test/res/safe-canonical-runtime.json");
        vm.etch(SINGLETON_141, vm.parseJsonBytes(json, ".contracts.singleton141.code"));
        vm.etch(FALLBACK_HANDLER_141, vm.parseJsonBytes(json, ".contracts.fallbackHandler141.code"));
        vm.etch(SINGLETON_130, vm.parseJsonBytes(json, ".contracts.singleton130.code"));
        vm.etch(FALLBACK_HANDLER_130, vm.parseJsonBytes(json, ".contracts.fallbackHandler130.code"));
        vm.etch(PROXY_FACTORY, vm.parseJsonBytes(json, ".contracts.proxyFactory141.code"));
        vm.etch(SIGN_MESSAGE_LIB, vm.parseJsonBytes(json, ".contracts.signMessageLib141.code"));
    }

    function install150(Vm vm) internal {
        string memory json = vm.readFile("test/res/safe-canonical-runtime.json");
        vm.etch(SINGLETON_150, vm.parseJsonBytes(json, ".contracts.singleton150.code"));
        vm.etch(FALLBACK_HANDLER_150, vm.parseJsonBytes(json, ".contracts.fallbackHandler150.code"));
    }

    function deploy(address[] memory owners, uint256 threshold, uint256 saltNonce) internal returns (address) {
        return deploy(SINGLETON_141, FALLBACK_HANDLER_141, owners, threshold, saltNonce);
    }

    function deploy(
        address singleton,
        address fallbackHandler,
        address[] memory owners,
        uint256 threshold,
        uint256 saltNonce
    ) internal returns (address) {
        return ISafeProxyFactory(PROXY_FACTORY).createProxyWithNonce(
            singleton,
            abi.encodeCall(
                ISafe.setup,
                (owners, threshold, address(0), "", fallbackHandler, address(0), 0, payable(address(0)))
            ),
            saltNonce
        );
    }

    /// @notice The hash that each Safe owner signs so that the Safe's ERC-1271 check accepts `digest`.
    function messageHash(address safe, bytes32 digest) internal view returns (bytes32) {
        return keccak256(
            abi.encodePacked(
                "\x19\x01",
                ISafe(safe).domainSeparator(),
                keccak256(abi.encode(SAFE_MSG_TYPEHASH, keccak256(abi.encode(digest))))
            )
        );
    }

    /// @notice The Safe's signature over `digest`, made by the owners that hold `keys`.
    function sign(Vm vm, address safe, bytes32 digest, uint256[] memory keys) internal view returns (bytes memory) {
        return signHash(vm, messageHash(safe, digest), keys);
    }

    /// @notice Joins one ECDSA signature for each key, in the ascending signer order that a Safe requires.
    function signHash(Vm vm, bytes32 hash, uint256[] memory keys) internal pure returns (bytes memory signatures) {
        uint256[] memory sorted = new uint256[](keys.length);
        for (uint256 i = 0; i < keys.length; i++) {
            uint256 j = i;
            for (; j > 0 && vm.addr(sorted[j - 1]) > vm.addr(keys[i]); j--) {
                sorted[j] = sorted[j - 1];
            }
            sorted[j] = keys[i];
        }
        for (uint256 i = 0; i < sorted.length; i++) {
            (uint8 v, bytes32 r, bytes32 s) = vm.sign(sorted[i], hash);
            signatures = abi.encodePacked(signatures, r, s, v);
        }
    }

    /// @notice Sends a call from the Safe. Reverts when the inner call reverts.
    function exec(Vm vm, address safe, address to, bytes memory data, uint256[] memory keys) internal {
        exec(vm, safe, to, data, 0, keys);
    }

    function exec(Vm vm, address safe, address to, bytes memory data, uint8 operation, uint256[] memory keys)
        internal
    {
        bytes32 hash = ISafe(safe).getTransactionHash(
            to, 0, data, operation, 0, 0, 0, address(0), address(0), ISafe(safe).nonce()
        );
        ISafe(safe).execTransaction(
            to, 0, data, operation, 0, 0, 0, address(0), payable(address(0)), signHash(vm, hash, keys)
        );
    }
}

/// @notice The digest that `signer` signs to consent to an agreement in the registry.
library AgreementDigestLib {
    function digest(
        CyberAgreementRegistry registry,
        bytes32 agreementId,
        address signer,
        string memory contractUri,
        string[] memory globalFields,
        string[] memory partyFields,
        string[] memory globalValues,
        string[] memory partyValues
    ) internal view returns (bytes32) {
        bytes32 structHash = keccak256(
            abi.encode(
                registry.SIGNATUREDATA_TYPEHASH(),
                agreementId,
                signer,
                keccak256(bytes(contractUri)),
                hashStrings(globalFields),
                hashStrings(partyFields),
                hashStrings(globalValues),
                hashStrings(partyValues)
            )
        );
        return keccak256(abi.encodePacked("\x19\x01", registry.DOMAIN_SEPARATOR(), structHash));
    }

    function hashStrings(string[] memory values) internal pure returns (bytes32) {
        bytes32[] memory hashes = new bytes32[](values.length);
        for (uint256 i = 0; i < values.length; i++) {
            hashes[i] = keccak256(bytes(values[i]));
        }
        return keccak256(abi.encodePacked(hashes));
    }
}
