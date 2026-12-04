// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import {EIP712Lib} from "../src/libs/EIP712Lib.sol";
import {MigratedAccount, MigratedAccountLib} from "./libs/MigratedAccount.sol";
import {Test} from "forge-std/Test.sol";

contract EIP712LibHarness {
    function isValidSignatureNow(address signer, bytes32 digest, bytes memory signature) external view returns (bool) {
        return EIP712Lib.isValidSignatureNow(signer, digest, signature);
    }

    function isEIP7702Designator(bytes memory code) external pure returns (bool) {
        return EIP712Lib.isEIP7702Designator(code);
    }
}

/// @notice Which signature each kind of signer account can give.
///
/// | Signer account                      | Own ECDSA key | New key (ERC-1271) | Test                                  |
/// |-------------------------------------|---------------|--------------------|---------------------------------------|
/// | No code                             | accepted      | rejected           | test_EOA_*                            |
/// | EIP-7851, ECDSA key off (0xef0101)  | rejected      | accepted           | test_MigratedAccount_*                |
/// | EIP-7702 delegation (0xef0100)      | accepted      | accepted           | test_EIP7702Account_*                 |
/// | Contract code, no ERC-1271          | rejected      | rejected           | test_ContractWithoutERC1271_Rejects   |
///
/// Foundry cannot etch 0xef0101 code. So test_MigratedAccount_* put the delegate's code at the account, and
/// test_EIP7851Designator_IsNotEIP7702 shows that 0xef0101 code takes the same path as other code.
contract EIP712LibTest is Test {
    EIP712LibHarness private harness;
    address private signer;
    uint256 private signerKey;
    address private newKey;
    uint256 private newKeyPriv;

    bytes32 private constant DIGEST = keccak256("digest");

    function setUp() public {
        harness = new EIP712LibHarness();
        (signer, signerKey) = makeAddrAndKey("signer");
        (newKey, newKeyPriv) = makeAddrAndKey("newKey");
    }

    function test_EOA_AcceptsOwnKey() public view {
        assertTrue(harness.isValidSignatureNow(signer, DIGEST, _sign(signerKey, DIGEST)));
    }

    function test_EOA_RejectsOtherKey() public view {
        assertFalse(harness.isValidSignatureNow(signer, DIGEST, _sign(newKeyPriv, DIGEST)));
    }

    function test_EOA_RejectsMalformedSignature() public view {
        assertFalse(harness.isValidSignatureNow(signer, DIGEST, hex"1234"));
    }

    function test_MigratedAccount_RejectsOldKey() public {
        MigratedAccountLib.migrate(vm, signer, newKey);
        assertFalse(harness.isValidSignatureNow(signer, DIGEST, _sign(signerKey, DIGEST)));
    }

    function test_MigratedAccount_AcceptsNewKey() public {
        MigratedAccountLib.migrate(vm, signer, newKey);
        assertTrue(harness.isValidSignatureNow(signer, DIGEST, _sign(newKeyPriv, DIGEST)));
    }

    function test_EIP7702Account_AcceptsOwnKey() public {
        MigratedAccountLib.delegate7702(vm, signer, address(new MigratedAccount()));
        assertTrue(harness.isValidSignatureNow(signer, DIGEST, _sign(signerKey, DIGEST)));
    }

    function test_EIP7702Account_AcceptsDelegateERC1271() public {
        MigratedAccountLib.delegate7702(vm, signer, address(new MigratedAccount()));
        // The delegate code runs on the account's own storage. Slot 0 is MigratedAccount.newKey.
        vm.store(signer, bytes32(0), bytes32(uint256(uint160(newKey))));
        assertTrue(harness.isValidSignatureNow(signer, DIGEST, _sign(newKeyPriv, DIGEST)));
    }

    function test_EIP7702Designator_IsEIP7702() public view {
        assertTrue(harness.isEIP7702Designator(abi.encodePacked(hex"ef0100", newKey)));
    }

    function test_EIP7851Designator_IsNotEIP7702() public view {
        assertFalse(harness.isEIP7702Designator(abi.encodePacked(hex"ef0101", newKey)));
    }

    function test_ContractWithoutERC1271_Rejects() public {
        vm.etch(signer, hex"00");
        assertFalse(harness.isValidSignatureNow(signer, DIGEST, _sign(signerKey, DIGEST)));
    }

    function _sign(uint256 key, bytes32 digest) private pure returns (bytes memory) {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(key, digest);
        return abi.encodePacked(r, s, v);
    }
}
