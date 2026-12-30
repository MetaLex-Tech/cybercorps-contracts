// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {CyberAgreementRegistry} from "../src/CyberAgreementRegistry.sol";
import {ICyberAgreementRegistry} from "../src/interfaces/ICyberAgreementRegistry.sol";
import {SignerCondition} from "../src/interfaces/ISignerConditions.sol";
import {BorgAuth} from "../src/libs/auth.sol";
import {AgreementDigestLib, ISafe, SafeTestLib} from "./libs/SafeTestLib.sol";

interface ISignMessageLib {
    function signMessage(bytes calldata data) external;
}

/// @notice Agreement signing in the registry by a real 2-of-3 Safe.
///
/// | Case                                             | Result                       |
/// |--------------------------------------------------|------------------------------|
/// | Two of three owners sign                         | accepted (Safe 1.3.0, 1.4.1) |
/// | One owner signs                                  | refused                      |
/// | Owners sign another agreement                    | refused                      |
/// | A signer is removed, or the threshold is raised  | refused                      |
/// | Signature of another Safe with the same owners   | refused                      |
/// | Signature for another registry or chain          | refused                      |
/// | Message approved onchain, empty signature        | accepted                     |
/// | Safe with no fallback handler                    | refused                      |
/// | Safe not deployed, plain or ERC-6492 signature   | refused                      |
/// | Safe's delegate wallet signs                     | accepted, as before          |
/// | Void request by the Safe                         | accepted at the threshold    |
contract SafeSignatureRegistryTest is Test {
    uint256 private constant FOUNDRY_CHAIN_ID = 31337;

    CyberAgreementRegistry private registry;
    address private safe;
    address private bob;
    uint256 private bobKey;
    address[] private owners;
    uint256[] private keys;
    uint256 private expiry;

    ICyberAgreementRegistry.Template private template;
    string[] private globalValues;
    string[][] private partyValues;

    function setUp() public {
        vm.warp(1_700_000_000);
        SafeTestLib.install(vm);
        for (uint256 i = 0; i < 3; i++) {
            (address owner, uint256 key) = makeAddrAndKey(string.concat("safeOwner", vm.toString(i)));
            owners.push(owner);
            keys.push(key);
        }
        (bob, bobKey) = makeAddrAndKey("bob");
        safe = SafeTestLib.deploy(owners, 2, 1);
        registry = _newRegistry();

        template.title = "Test agreement";
        template.legalContractUri = "ipfs://template";
        template.globalFields.push("Global Field");
        template.partyFields.push("Name");
        globalValues.push("global value 0");
        partyValues.push(["Safe Co"]);
        partyValues.push(["Bob"]);
        expiry = block.timestamp + 1 days;
    }

    function test_Safe_SignsAgreement() public {
        _assertSafeSigns(safe);
    }

    function test_Safe130_SignsAgreement() public {
        _assertSafeSigns(
            SafeTestLib.deploy(SafeTestLib.SINGLETON_130, SafeTestLib.FALLBACK_HANDLER_130, owners, 2, 2)
        );
    }

    function test_Safe_CreatesAndSignsAgreementInOneCall() public {
        address[] memory parties = _parties(safe);
        (, bytes32 id) = registry.boundIdsOf(
            safe, template, 7, globalValues, parties, partyValues, expiry, new SignerCondition[][](0)
        );
        bytes memory signature = SafeTestLib.sign(vm, safe, _digest(registry, id, safe, 0), _keys(0, 1));

        // The signature names the Safe, so any account can send it.
        vm.prank(makeAddr("relayer"));
        registry.createBoundContractAndSignFor(
            template, 7, globalValues, parties, partyValues, expiry, signature
        );
        assertTrue(registry.hasSigned(id, safe));
    }

    function test_RevertIf_Safe_TooFewSigners() public {
        bytes32 id = _create(safe);
        _expectRefused(id, safe, SafeTestLib.sign(vm, safe, _digest(registry, id, safe, 0), _keys(0)));
    }

    function test_RevertIf_Safe_SameSignerTwice() public {
        bytes32 id = _create(safe);
        _expectRefused(id, safe, SafeTestLib.sign(vm, safe, _digest(registry, id, safe, 0), _keys(0, 0)));
    }

    function test_RevertIf_Safe_OwnersSignTheBareDigest() public {
        bytes32 id = _create(safe);
        // An owner must sign the Safe's message hash. A signature over the registry digest is that owner's own.
        _expectRefused(id, safe, SafeTestLib.signHash(vm, _digest(registry, id, safe, 0), _keys(0, 1)));
    }

    function test_RevertIf_Safe_SignsAnotherAgreement() public {
        bytes32 id = _create(safe);
        bytes32 otherId = keccak256("another agreement");
        _expectRefused(id, safe, SafeTestLib.sign(vm, safe, _digest(registry, otherId, safe, 0), _keys(0, 1)));
    }

    function test_RevertIf_Safe_SignerRemovedBeforeUse() public {
        bytes32 id = _create(safe);
        bytes memory signature = SafeTestLib.sign(vm, safe, _digest(registry, id, safe, 0), _keys(0, 1));
        SafeTestLib.exec(vm, safe, safe, abi.encodeCall(ISafe.removeOwner, (_previousOwner(0), owners[0], 2)), _keys(1, 2));
        _expectRefused(id, safe, signature);

        // The owners who remain sign again.
        registry.signContractFor(
            safe,
            id,
            partyValues[0],
            SafeTestLib.sign(vm, safe, _digest(registry, id, safe, 0), _keys(1, 2)),
            false,
            ""
        );
        assertTrue(registry.hasSigned(id, safe));
    }

    function test_RevertIf_Safe_ThresholdRaisedBeforeUse() public {
        bytes32 id = _create(safe);
        bytes memory signature = SafeTestLib.sign(vm, safe, _digest(registry, id, safe, 0), _keys(0, 1));
        SafeTestLib.exec(vm, safe, safe, abi.encodeCall(ISafe.changeThreshold, (3)), _keys(0, 1));
        _expectRefused(id, safe, signature);
    }

    function test_Safe_RecordedSignatureStaysAfterOwnerChange() public {
        bytes32 id = _create(safe);
        _signAsSafe(id, safe);
        SafeTestLib.exec(vm, safe, safe, abi.encodeCall(ISafe.changeThreshold, (3)), _keys(0, 1));
        assertTrue(registry.hasSigned(id, safe));
        _signAsBob(id);
        assertTrue(registry.isFinalized(id));
    }

    function test_RevertIf_SignatureOfAnotherSafeWithTheSameOwners() public {
        address twin = SafeTestLib.deploy(owners, 2, 99);
        bytes32 id = _create(safe);
        _expectRefused(id, safe, SafeTestLib.sign(vm, twin, _digest(registry, id, safe, 0), _keys(0, 1)));
    }

    function test_RevertIf_SignatureForAnotherRegistry() public {
        CyberAgreementRegistry other = _newRegistry();
        bytes32 id = _create(safe);
        _expectRefused(id, safe, SafeTestLib.sign(vm, safe, _digest(other, id, safe, 0), _keys(0, 1)));
    }

    function test_RevertIf_SignatureForAnotherChain() public {
        bytes32 id = _create(safe);
        // The Safe has the same address on two chains. The registry digest is the same in both signatures
        // here, so only the chain in the Safe's own message hash can refuse the signature.
        vm.chainId(FOUNDRY_CHAIN_ID + 1);
        bytes memory signature = SafeTestLib.sign(vm, safe, _digest(registry, id, safe, 0), _keys(0, 1));
        // A literal, because the optimizer can read block.chainid again instead of a saved copy.
        vm.chainId(FOUNDRY_CHAIN_ID);
        _expectRefused(id, safe, signature);
    }

    function test_Safe_MessageApprovedOnchain() public {
        bytes32 id = _create(safe);
        _expectRefused(id, safe, "");
        SafeTestLib.exec(
            vm,
            safe,
            SafeTestLib.SIGN_MESSAGE_LIB,
            abi.encodeCall(ISignMessageLib.signMessage, (abi.encode(_digest(registry, id, safe, 0)))),
            1,
            _keys(0, 1)
        );
        registry.signContractFor(safe, id, partyValues[0], "", false, "");
        assertTrue(registry.hasSigned(id, safe));
    }

    function test_RevertIf_Safe_HasNoFallbackHandler() public {
        address bare = SafeTestLib.deploy(SafeTestLib.SINGLETON_141, address(0), owners, 2, 3);
        bytes32 id = _create(bare);
        _expectRefused(id, bare, SafeTestLib.sign(vm, bare, _digest(registry, id, bare, 0), _keys(0, 1)));
    }

    /// @dev ERC-6492 lets a wallet sign before it is deployed. The registry does not support it: the Safe must
    /// have code when the signature is used.
    function test_RevertIf_Safe_IsNotDeployed() public {
        uint256 snapshot = vm.snapshotState();
        address future = SafeTestLib.deploy(owners, 2, 4);
        bytes32 id = _create(future);
        bytes memory signature = SafeTestLib.sign(vm, future, _digest(registry, id, future, 0), _keys(0, 1));
        vm.revertToState(snapshot);

        assertEq(future.code.length, 0);
        assertEq(_create(future), id);
        _expectRefused(id, future, signature);
        bytes memory wrapped = abi.encodePacked(
            abi.encode(SafeTestLib.PROXY_FACTORY, bytes("deploy"), signature),
            bytes32(0x6492649264926492649264926492649264926492649264926492649264926492)
        );
        _expectRefused(id, future, wrapped);

        SafeTestLib.deploy(owners, 2, 4);
        registry.signContractFor(future, id, partyValues[0], signature, false, "");
        assertTrue(registry.hasSigned(id, future));
    }

    function test_Safe_DelegateWalletStillSigns() public {
        (address delegate, uint256 delegateKey) = makeAddrAndKey("delegate");
        bytes32 id = _create(safe);
        bytes memory signature = _ecdsa(delegateKey, _digest(registry, id, safe, 0));
        _expectRefused(id, safe, signature);

        SafeTestLib.exec(
            vm,
            safe,
            address(registry),
            abi.encodeCall(CyberAgreementRegistry.setDelegation, (delegate, block.timestamp + 1 hours)),
            _keys(0, 1)
        );
        uint256 snapshot = vm.snapshotState();
        registry.signContractFor(safe, id, partyValues[0], signature, false, "");
        assertTrue(registry.hasSigned(id, safe));

        vm.revertToState(snapshot);
        vm.warp(block.timestamp + 1 hours);
        _expectRefused(id, safe, signature);
    }

    function test_Safe_IsDelegateOfAnOrdinaryWallet() public {
        (address alice,) = makeAddrAndKey("alice");
        vm.prank(alice);
        registry.setDelegation(safe, 0);
        bytes32 id = _create(alice);
        _expectRefused(id, alice, SafeTestLib.sign(vm, safe, _digest(registry, id, alice, 0), _keys(0)));
        registry.signContractFor(
            alice,
            id,
            partyValues[0],
            SafeTestLib.sign(vm, safe, _digest(registry, id, alice, 0), _keys(0, 1)),
            false,
            ""
        );
        assertTrue(registry.hasSigned(id, alice));
    }

    function test_Safe_VoidsAgreement() public {
        bytes32 id = _create(safe);
        _signAsSafe(id, safe);
        bytes32 digest = keccak256(
            abi.encodePacked(
                "\x19\x01",
                registry.DOMAIN_SEPARATOR(),
                keccak256(abi.encode(registry.VOIDSIGNATUREDATA_TYPEHASH(), id, safe))
            )
        );
        bytes memory oneSigner = SafeTestLib.sign(vm, safe, digest, _keys(0));
        vm.expectRevert(CyberAgreementRegistry.SignatureVerificationFailed.selector);
        registry.voidContractFor(id, safe, oneSigner);

        registry.voidContractFor(id, safe, SafeTestLib.sign(vm, safe, digest, _keys(0, 2)));
        assertTrue(registry.isVoided(id));
    }

    /*//////////////////////////////////////////////////////////////
                                 helpers
    //////////////////////////////////////////////////////////////*/

    function _assertSafeSigns(address account) private {
        bytes32 id = _create(account);
        _signAsSafe(id, account);
        assertTrue(registry.hasSigned(id, account));
        assertFalse(registry.isFinalized(id));
        _signAsBob(id);
        assertTrue(registry.isFinalized(id));
    }

    function _signAsSafe(bytes32 id, address account) private {
        registry.signContractFor(
            account,
            id,
            partyValues[0],
            SafeTestLib.sign(vm, account, _digest(registry, id, account, 0), _keys(0, 2)),
            false,
            ""
        );
    }

    function _signAsBob(bytes32 id) private {
        registry.signContractFor(bob, id, partyValues[1], _ecdsa(bobKey, _digest(registry, id, bob, 1)), false, "");
    }

    function _expectRefused(bytes32 id, address signer, bytes memory signature) private {
        vm.expectRevert(CyberAgreementRegistry.SignatureVerificationFailed.selector);
        registry.signContractFor(signer, id, partyValues[0], signature, false, "");
    }

    function _create(address first) private returns (bytes32 id) {
        vm.prank(first);
        (, id) = registry.createBoundContract(template, 1, globalValues, _parties(first), partyValues, expiry);
    }

    function _parties(address first) private view returns (address[] memory parties) {
        parties = new address[](2);
        parties[0] = first;
        parties[1] = bob;
    }

    function _previousOwner(uint256 index) private view returns (address) {
        return index == 0 ? SafeTestLib.SENTINEL_OWNER : owners[index - 1];
    }

    function _newRegistry() private returns (CyberAgreementRegistry) {
        BorgAuth auth = new BorgAuth(address(this));
        return CyberAgreementRegistry(
            address(
                new ERC1967Proxy(
                    address(new CyberAgreementRegistry()),
                    abi.encodeCall(CyberAgreementRegistry.initialize, (address(auth)))
                )
            )
        );
    }

    function _digest(CyberAgreementRegistry target, bytes32 id, address signer, uint256 party)
        private
        view
        returns (bytes32)
    {
        return AgreementDigestLib.digest(
            target,
            id,
            signer,
            template.legalContractUri,
            template.globalFields,
            template.partyFields,
            globalValues,
            partyValues[party]
        );
    }

    function _ecdsa(uint256 key, bytes32 digest) private pure returns (bytes memory) {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(key, digest);
        return abi.encodePacked(r, s, v);
    }

    function _keys(uint256 a) private view returns (uint256[] memory out) {
        out = new uint256[](1);
        out[0] = keys[a];
    }

    function _keys(uint256 a, uint256 b) private view returns (uint256[] memory out) {
        out = new uint256[](2);
        out[0] = keys[a];
        out[1] = keys[b];
    }
}
