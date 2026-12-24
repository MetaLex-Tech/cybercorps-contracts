// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import {EIP712Lib} from "../src/libs/EIP712Lib.sol";
import {MigratedAccount, MigratedAccountLib} from "./libs/MigratedAccount.sol";
import {Test} from "forge-std/Test.sol";

/// @notice A contract signer that answers an ERC-1271 call in a wrong or hostile way.
contract HostileSigner {
    enum Mode { Revert, WrongValue, ReturnsOne, FourBytes, DirtyPadding, UseAllGas, WriteState, ExtraData }

    Mode private immutable mode;
    uint256 public calls;

    constructor(Mode mode_) {
        mode = mode_;
    }

    function isValidSignature(bytes32, bytes calldata) external returns (bytes4) {
        bytes32 magic = bytes32(bytes4(0x1626ba7e));
        if (mode == Mode.Revert) revert("no");
        if (mode == Mode.WrongValue) return 0xffffffff;
        if (mode == Mode.UseAllGas) while (true) {}
        if (mode == Mode.WriteState) calls++;
        uint256 size = 32;
        if (mode == Mode.ReturnsOne) magic = bytes32(uint256(1));
        if (mode == Mode.FourBytes) size = 4;
        if (mode == Mode.DirtyPadding) magic |= bytes32(uint256(1));
        if (mode == Mode.ExtraData) size = 10_000;
        assembly {
            mstore(0, magic)
            return(0, size)
        }
    }
}

/// @notice Has only the `isValidSignature(bytes,bytes)` check of Safe versions before 1.3.0.
contract LegacyBytesSigner {
    function isValidSignature(bytes calldata, bytes calldata) external pure returns (bytes4) {
        return 0x20c13b0b;
    }
}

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

    /*//////////////////////////////////////////////////////////////
        Contract signers that do not answer as ERC-1271 says
    //////////////////////////////////////////////////////////////*/

    function test_ContractThatReverts_Rejects() public {
        _expectRejected(HostileSigner.Mode.Revert);
    }

    function test_ContractThatReturnsAnotherValue_Rejects() public {
        _expectRejected(HostileSigner.Mode.WrongValue);
    }

    function test_ContractThatReturnsTrue_Rejects() public {
        _expectRejected(HostileSigner.Mode.ReturnsOne);
    }

    function test_ContractThatReturnsFourBytes_Rejects() public {
        _expectRejected(HostileSigner.Mode.FourBytes);
    }

    /// @dev ERC-1271 returns bytes4, so the rest of the word must be zero.
    function test_ContractThatReturnsDirtyPadding_Rejects() public {
        _expectRejected(HostileSigner.Mode.DirtyPadding);
    }

    function test_ContractThatUsesAllGas_Rejects() public {
        _expectRejected(HostileSigner.Mode.UseAllGas);
    }

    function test_ContractThatWritesState_Rejects() public {
        _expectRejected(HostileSigner.Mode.WriteState);
    }

    function test_ContractThatReturnsExtraData_ReadsTheFirstWord() public {
        HostileSigner account = new HostileSigner(HostileSigner.Mode.ExtraData);
        assertTrue(harness.isValidSignatureNow(address(account), DIGEST, ""));
    }

    function test_LegacySafeSelectorOnly_Rejects() public {
        address account = address(new LegacyBytesSigner());
        assertFalse(harness.isValidSignatureNow(account, DIGEST, _sign(signerKey, DIGEST)));
    }

    function _expectRejected(HostileSigner.Mode mode) private {
        HostileSigner account = new HostileSigner(mode);
        // The call gives the signer 63/64 of the gas. The rest must be enough to return false.
        assertFalse(harness.isValidSignatureNow{gas: 5_000_000}(address(account), DIGEST, _sign(signerKey, DIGEST)));
        assertEq(account.calls(), 0, "the check must not change state");
    }

    function _sign(uint256 key, bytes32 digest) private pure returns (bytes memory) {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(key, digest);
        return abi.encodePacked(r, s, v);
    }
}
