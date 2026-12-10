// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";
import {ERC1967Proxy} from "openzeppelin-contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {BorgAuth} from "../src/libs/auth.sol";
import {CyberAgreementRegistry} from "../src/CyberAgreementRegistry.sol";
import {CyberAgreementUtils} from "./libs/CyberAgreementUtils.sol";
import {MigratedAccountLib} from "./libs/MigratedAccount.sol";
import "../src/interfaces/ICyberAgreementRegistry.sol";

contract CyberAgreementRegistryTest is Test {
    address deployer;
    uint256 deployerPrivateKey;
    address alice;
    uint256 alicePrivateKey;
    address bob;
    uint256 bobPrivateKey;
    address chad;
    uint256 chadPrivateKey;

    bytes32 coreSalt = keccak256("CyberAgreementRegistryTest");
    
    BorgAuth coreAuth;
    CyberAgreementRegistry registry;

    string testLegalContractUri = "ipfs://template";
    string[] testGlobalFields;
    string[] testPartyFields;
    string[] testGlobalValues;
    address[] testParties;
    string[][] testPartyValues;

    bytes32 testTemplateId = keccak256("test-template-id");

    function setUp() public {
        (deployer, deployerPrivateKey) = makeAddrAndKey("deployer");
        (alice, alicePrivateKey) = makeAddrAndKey("alice");
        (bob, bobPrivateKey) = makeAddrAndKey("bob");
        (chad, chadPrivateKey) = makeAddrAndKey("chad");

        vm.startPrank(deployer);

        coreAuth = new BorgAuth{salt: coreSalt}(deployer);

        registry = CyberAgreementRegistry(
            address(
                new ERC1967Proxy{salt: coreSalt}(
                    address(new CyberAgreementRegistry{salt: coreSalt}()),
                    abi.encodeWithSelector(
                        CyberAgreementRegistry.initialize.selector,
                        address(coreAuth)
                    )
                )
            )
        );

        testGlobalFields = new string[](1);
        testGlobalFields[0] = "Global Field";
        testPartyFields = new string[](2);
        testPartyFields[0] = "Officer Name";
        testPartyFields[1] = "Officer Title";

        testGlobalValues = new string[](1);
        testGlobalValues[0] = "global value 0";

        testParties = new address[](2);
        testParties[0] = alice;
        testParties[1] = bob;

        testPartyValues = new string[][](2);
        testPartyValues[0] = new string[](2);
        testPartyValues[0][0] = "Alice";
        testPartyValues[0][1] = "Test title";
        testPartyValues[1] = new string[](2);
        testPartyValues[1][0] = "Bob";
        testPartyValues[1][1] = "Test title 2";

        // Create a test template
        registry.createTemplate(
            testTemplateId,
            "Test",
            testLegalContractUri,
            testGlobalFields,
            testPartyFields
        );

        vm.stopPrank();
    }

    /// @notice Contract should automatically finalize if (1) all parties are signed, and (2) finalizer is undefined
    function test_signContractAndFinalize() public {
        bytes32 agreementId = _createAliceSignedAgreement(
            uint256(keccak256("test_signContractAndFinalize")), block.timestamp + 10
        );

        vm.startPrank(bob);
        registry.signContract(
            agreementId,
            testPartyValues[1],
            CyberAgreementUtils.signAgreementTypedData(
                vm,
                registry.DOMAIN_SEPARATOR(),
                registry.SIGNATUREDATA_TYPEHASH(),
                agreementId,
                testLegalContractUri,
                testGlobalFields,
                testPartyFields,
                testGlobalValues,
                testPartyValues[1],
                bobPrivateKey
            ),
            false,
            "" // secret
        );
        vm.stopPrank();
        assertTrue(registry.hasSigned(agreementId, bob), "bob should have signed now");

        assertTrue(registry.isFinalized(agreementId), "agreement should be finalized by now");
    }

    /// @notice Should fill unallocated slots if it's an open agreement
    function test_signContractFillUnallocated() public {
        uint256 salt = uint256(keccak256("test_signContractFillUnallocated"));

        // Alice to create an open agreement

        address[] memory parties = new address[](2);
        parties[0] = alice;
        string[][] memory partyValues = new string[][](1);
        partyValues[0] = testPartyValues[0]; // alice's test values

        bytes32 agreementId = _createLegacyContract(salt, parties, partyValues, "", block.timestamp + 10);

        // bob to fill the unallocated slot

        {
            bytes memory signature = CyberAgreementUtils.signAgreementTypedData(
                vm,
                registry.DOMAIN_SEPARATOR(),
                registry.SIGNATUREDATA_TYPEHASH(),
                agreementId,
                testLegalContractUri,
                testGlobalFields,
                testPartyFields,
                testGlobalValues,
                testPartyValues[1], // bob's test values
                bobPrivateKey
            );

                vm.prank(bob);
                registry.signContract(
                    agreementId,
                    testPartyValues[1], // bob's test values
                    signature,
                    true, // fillUnallocated
                    ""
                );

                assertTrue(registry.hasSigned(agreementId, bob), "bob should have signed now");
        }

        // since all unallocated slots are filled, chad should not be able to sign

        {
            bytes memory signature = CyberAgreementUtils.signAgreementTypedData(
                vm,
                registry.DOMAIN_SEPARATOR(),
                registry.SIGNATUREDATA_TYPEHASH(),
                agreementId,
                testLegalContractUri,
                testGlobalFields,
                testPartyFields,
                testGlobalValues,
                testPartyValues[1], // reuse bob's test values. It does not matter
                chadPrivateKey
            );

            vm.expectRevert(CyberAgreementRegistry.NotAParty.selector);
            vm.prank(chad);
            registry.signContract(
                agreementId,
                testPartyValues[1], // reuse bob's test values. It does not matter
                signature,
                true, // fillUnallocated
                ""
            );
        }
    }

    /// @notice Should not be able to fill unallocated slots if it's a closed agreement
    function test_RevertIf_signContractFillUnallocatedClosed() public {
        uint256 salt = uint256(keccak256("test_RevertIf_signContractFillUnallocatedClosed"));

        // Alice to create a closed agreement

        bytes32 agreementId = _createLegacyContract(salt, testParties, testPartyValues, "", block.timestamp + 10);

        // chad should not be able to fill the slot because he's not a party

        bytes memory signature = CyberAgreementUtils.signAgreementTypedData(
            vm,
            registry.DOMAIN_SEPARATOR(),
            registry.SIGNATUREDATA_TYPEHASH(),
            agreementId,
            testLegalContractUri,
            testGlobalFields,
            testPartyFields,
            testGlobalValues,
            testPartyValues[1], // reuse bob's test values. It does not matter
            bobPrivateKey
        );

        vm.expectRevert(CyberAgreementRegistry.NotAParty.selector);
        vm.prank(chad);
        registry.signContract(
            agreementId,
            testPartyValues[1], // bob's test values
            signature,
            false, // fillUnallocated
            ""
        );

        // using `fallUnallocated = true` should not work either
        vm.expectRevert(CyberAgreementRegistry.NotAParty.selector);
        vm.prank(chad);
        registry.signContract(
            agreementId,
            testPartyValues[1], // bob's test values
            signature,
            true, // fillUnallocated
            ""
        );
    }

    /// @notice Anyone can submit a party's signature with `signContractFor()` when the agreement has no finalizer
    function test_signContractForUndefinedFinalizer() public {
        uint256 salt = uint256(keccak256("test_signContractForUndefinedFinalizer"));

        bytes32 agreementId = _createLegacyContract(salt, testParties, testPartyValues, "", block.timestamp + 10);

        bytes memory signature = CyberAgreementUtils.signAgreementTypedData(
            vm,
            registry.DOMAIN_SEPARATOR(),
            registry.SIGNATUREDATA_TYPEHASH(),
            agreementId,
            testLegalContractUri,
            testGlobalFields,
            testPartyFields,
            testGlobalValues,
            testPartyValues[0],
            alicePrivateKey
        );

        vm.expectEmit(true, true, true, true);
        emit ICyberAgreementRegistry.AgreementSigned(agreementId, alice, block.timestamp);
        vm.prank(bob);
        registry.signContractFor(
            alice,
            agreementId,
            testPartyValues[0],
            signature,
            false,
            ""
        );
    }

    /// @notice Should not allow escrow-sign when finalizer is undefined
    function test_RevertIf_signContractWithEscrowUndefinedFinalizer() public {
        uint256 salt = uint256(keccak256("test_RevertIf_signContractWithEscrowUndefinedFinalizer"));

        bytes32 agreementId = _createLegacyContract(salt, testParties, testPartyValues, "", block.timestamp + 10);

        // Bob should not be able to fake alice's escrow signature
        ICyberAgreementRegistry.EscrowAttestation memory attestation;
        vm.expectRevert(CyberAgreementRegistry.FinalizerNotDefined.selector);
        vm.prank(bob);
        registry.signContractWithEscrow(
            alice,
            agreementId,
            testPartyValues[0],
            attestation,
            false,
            ""
        );
    }

    /// @notice The finalizer records a party with the signature that the party gave in the finalizer's domain
    function test_signContractWithEscrow() public {
        address finalizer = makeAddr("finalizer");
        bytes32 agreementId = _createEscrowAgreement("test_signContractWithEscrow", finalizer);

        ICyberAgreementRegistry.EscrowAttestation memory attestation =
            _escrowAttestation(alicePrivateKey, finalizer, keccak256("alice accepts the terms"));

        vm.expectEmit(true, true, false, true);
        emit ICyberAgreementRegistry.AgreementSigned(agreementId, alice, block.timestamp);
        vm.prank(finalizer);
        registry.signContractWithEscrow(alice, agreementId, testPartyValues[0], attestation, false, "");

        assertTrue(registry.hasSigned(agreementId, alice));
    }

    /// @notice A finalizer that the creator chose cannot record a party who never signed for it
    function test_RevertIf_signContractWithEscrowPartyDidNotSign() public {
        address bobFinalizer = makeAddr("bobFinalizer");
        bytes32 agreementId = _createEscrowAgreement("test_RevertIf_signContractWithEscrowPartyDidNotSign", bobFinalizer);

        // Bob signs the attestation himself and names alice as the signer
        ICyberAgreementRegistry.EscrowAttestation memory attestation =
            _escrowAttestation(bobPrivateKey, bobFinalizer, keccak256("alice accepts the terms"));

        vm.expectRevert(CyberAgreementRegistry.SignatureVerificationFailed.selector);
        vm.prank(bobFinalizer);
        registry.signContractWithEscrow(alice, agreementId, testPartyValues[0], attestation, false, "");

        assertFalse(registry.hasSigned(agreementId, alice));
    }

    /// @notice A signature that a party gave to one finalizer does not work for another finalizer
    function test_RevertIf_signContractWithEscrowOtherFinalizerDomain() public {
        address aliceFinalizer = makeAddr("aliceFinalizer");
        address bobFinalizer = makeAddr("bobFinalizer");
        bytes32 agreementId =
            _createEscrowAgreement("test_RevertIf_signContractWithEscrowOtherFinalizerDomain", bobFinalizer);

        ICyberAgreementRegistry.EscrowAttestation memory attestation =
            _escrowAttestation(alicePrivateKey, aliceFinalizer, keccak256("alice accepts the terms"));

        vm.expectRevert(CyberAgreementRegistry.SignatureVerificationFailed.selector);
        vm.prank(bobFinalizer);
        registry.signContractWithEscrow(alice, agreementId, testPartyValues[0], attestation, false, "");
    }

    /// @notice The finalizer cannot change the signed terms
    function test_RevertIf_signContractWithEscrowStructHashMismatch() public {
        address finalizer = makeAddr("finalizer");
        bytes32 agreementId = _createEscrowAgreement("test_RevertIf_signContractWithEscrowStructHashMismatch", finalizer);

        ICyberAgreementRegistry.EscrowAttestation memory attestation =
            _escrowAttestation(alicePrivateKey, finalizer, keccak256("alice accepts the terms"));
        attestation.structHash = keccak256("other terms");

        vm.expectRevert(CyberAgreementRegistry.SignatureVerificationFailed.selector);
        vm.prank(finalizer);
        registry.signContractWithEscrow(alice, agreementId, testPartyValues[0], attestation, false, "");
    }

    /// @notice An allowed partner factory records a party with the legacy call, with no signature
    function test_signContractWithEscrowLegacyAllowedFactory() public {
        address factory = makeAddr("partnerFactory");
        bytes32 agreementId = _createEscrowAgreement("test_signContractWithEscrowLegacyAllowedFactory", factory);
        vm.prank(deployer);
        registry.setLegacyEscrowFinalizer(factory, true);

        bytes memory storedSignature = hex"1234";
        vm.expectEmit(true, true, false, true);
        emit ICyberAgreementRegistry.AgreementSigned(agreementId, alice, block.timestamp);
        vm.prank(factory);
        registry.signContractWithEscrow(alice, agreementId, testPartyValues[0], storedSignature, false, "");

        assertTrue(registry.hasSigned(agreementId, alice));
    }

    /// @notice The allowlist names factories only, so a partner can change its officer with no registry change
    function test_signContractWithEscrowLegacyAnyOfficerOfAllowedFactory() public {
        address factory = makeAddr("partnerFactory");
        bytes32 agreementId =
            _createEscrowAgreement("test_signContractWithEscrowLegacyAnyOfficerOfAllowedFactory", factory);
        vm.prank(deployer);
        registry.setLegacyEscrowFinalizer(factory, true);

        bytes memory storedSignature;
        vm.prank(factory);
        registry.signContractWithEscrow(bob, agreementId, testPartyValues[1], storedSignature, false, "");

        assertTrue(registry.hasSigned(agreementId, bob));
    }

    /// @notice A finalizer that the owner did not allow cannot use the legacy call
    function test_RevertIf_signContractWithEscrowLegacyUnknownFinalizer() public {
        address bobFinalizer = makeAddr("bobFinalizer");
        bytes32 agreementId =
            _createEscrowAgreement("test_RevertIf_signContractWithEscrowLegacyUnknownFinalizer", bobFinalizer);

        bytes memory storedSignature;
        vm.expectRevert(ICyberAgreementRegistry.LegacyEscrowFinalizerNotAllowed.selector);
        vm.prank(bobFinalizer);
        registry.signContractWithEscrow(alice, agreementId, testPartyValues[0], storedSignature, false, "");

        assertFalse(registry.hasSigned(agreementId, alice));
    }

    /// @notice When the owner stops a factory, its legacy call stops
    function test_RevertIf_signContractWithEscrowLegacyFactoryStopped() public {
        address factory = makeAddr("partnerFactory");
        bytes32 agreementId = _createEscrowAgreement("test_RevertIf_signContractWithEscrowLegacyFactoryStopped", factory);
        vm.startPrank(deployer);
        registry.setLegacyEscrowFinalizer(factory, true);
        registry.setLegacyEscrowFinalizer(factory, false);
        vm.stopPrank();
        assertFalse(registry.isLegacyEscrowFinalizer(factory));

        bytes memory storedSignature;
        vm.expectRevert(ICyberAgreementRegistry.LegacyEscrowFinalizerNotAllowed.selector);
        vm.prank(factory);
        registry.signContractWithEscrow(alice, agreementId, testPartyValues[0], storedSignature, false, "");
    }

    /// @notice The legacy call still requires the agreement's own finalizer
    function test_RevertIf_signContractWithEscrowLegacyNotTheFinalizer() public {
        address factory = makeAddr("partnerFactory");
        bytes32 agreementId =
            _createEscrowAgreement("test_RevertIf_signContractWithEscrowLegacyNotTheFinalizer", makeAddr("other"));
        vm.prank(deployer);
        registry.setLegacyEscrowFinalizer(factory, true);

        bytes memory storedSignature;
        vm.expectRevert(CyberAgreementRegistry.NotFinalizer.selector);
        vm.prank(factory);
        registry.signContractWithEscrow(alice, agreementId, testPartyValues[0], storedSignature, false, "");
    }

    /// @notice Only the owner allows a factory
    function test_RevertIf_setLegacyEscrowFinalizerNotOwner() public {
        vm.expectRevert();
        vm.prank(bob);
        registry.setLegacyEscrowFinalizer(bob, true);
        assertFalse(registry.isLegacyEscrowFinalizer(bob));
    }

    function _createEscrowAgreement(string memory saltLabel, address finalizer) internal returns (bytes32) {
        vm.prank(finalizer);
        return registry.createContract(
            testTemplateId,
            uint256(keccak256(bytes(saltLabel))),
            testGlobalValues,
            testParties,
            testPartyValues,
            "",
            finalizer,
            block.timestamp + 10
        );
    }

    function _escrowAttestation(uint256 signerKey, address verifyingContract, bytes32 structHash)
        internal
        view
        returns (ICyberAgreementRegistry.EscrowAttestation memory attestation)
    {
        bytes32 domainSeparator = keccak256(abi.encode(
            keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"),
            keccak256("TestFinalizer"),
            keccak256("1"),
            block.chainid,
            verifyingContract
        ));
        (uint8 v, bytes32 r, bytes32 s) =
            vm.sign(signerKey, keccak256(abi.encodePacked("\x19\x01", domainSeparator, structHash)));
        attestation = ICyberAgreementRegistry.EscrowAttestation({
            domainName: "TestFinalizer",
            domainVersion: "1",
            structHash: structHash,
            signature: abi.encodePacked(r, s, v)
        });
    }

    function test_voidContractForSelf() public {
        bytes32 agreementId =
            _createAliceSignedAgreement(uint256(keccak256("test_voidContractForSelf")), block.timestamp + 10);

        vm.startPrank(alice);

        registry.voidContractFor(
            agreementId,
            alice,
            CyberAgreementUtils.signVoidAgreementTypedData(
                vm,
                registry.DOMAIN_SEPARATOR(),
                registry.VOIDSIGNATUREDATA_TYPEHASH(),
                agreementId,
                alice,
                alicePrivateKey
            )
        );
        assertTrue(registry.isVoided(agreementId), "agreement should've been voided now");
        vm.stopPrank();
    }

    function test_voidContractForOthers() public {
        bytes32 agreementId =
            _createAliceSignedAgreement(uint256(keccak256("test_voidContractForOthers")), block.timestamp + 10);

        vm.startPrank(bob);
        registry.voidContractFor(
            agreementId,
            alice,
            CyberAgreementUtils.signVoidAgreementTypedData(
                vm,
                registry.DOMAIN_SEPARATOR(),
                registry.VOIDSIGNATUREDATA_TYPEHASH(),
                agreementId,
                alice,
                alicePrivateKey
            )
        );
        assertTrue(registry.isVoided(agreementId), "agreement should've been voided now");
        vm.stopPrank();
    }

    /// @notice Regression: expiry == 0 means "no deadline", so a zero-expiry agreement must NOT be
    /// voidable by a single non-proposer party. Before the `expiry > 0` guard in `voidContractFor()`,
    /// `expiry < block.timestamp` was always true for expiry == 0 and the first void request from any
    /// party instantly voided the agreement.
    function test_voidContract_ZeroExpiry_NotVoidableBySingleParty() public {
        uint256 salt = uint256(keccak256("test_voidContract_ZeroExpiry_NotVoidableBySingleParty"));
        bytes32 agreementId = _createAliceSignedAgreement(salt, 0);

        _requestVoid(agreementId, bob, bobPrivateKey);
        assertFalse(registry.isVoided(agreementId), "zero-expiry agreement must not be voided by a single non-proposer request");
    }

    /// @notice A zero-expiry agreement is still voidable once ALL parties have requested it
    function test_voidContract_ZeroExpiry_VoidedWhenAllPartiesRequest() public {
        uint256 salt = uint256(keccak256("test_voidContract_ZeroExpiry_VoidedWhenAllPartiesRequest"));

        address[] memory parties = new address[](3);
        parties[0] = alice;
        parties[1] = bob;
        parties[2] = chad;

        bytes32 agreementId = _createLegacyContract(salt, parties, testPartyValues, "", 0);

        // Alice and bob sign so numSignatures > 1. With only the proposer signed, the proposer branch
        // voids on alice's request alone and this never exercises unanimity. Chad does not sign, so
        // the agreement does not finalize.
        _signAs(agreementId, testPartyValues[0], alice, alicePrivateKey, false);
        _signAs(agreementId, testPartyValues[1], bob, bobPrivateKey, false);

        _requestVoid(agreementId, alice, alicePrivateKey);
        _requestVoid(agreementId, bob, bobPrivateKey);
        assertFalse(registry.isVoided(agreementId), "two of three parties must not void");

        _requestVoid(agreementId, chad, chadPrivateKey);
        assertTrue(registry.isVoided(agreementId), "unanimous void requests must void the zero-expiry agreement");
    }

    /// @notice A zero-expiry agreement is still voidable by the proposer while they are the sole signer
    function test_voidContract_ZeroExpiry_ProposerOnlySignerCanVoid() public {
        uint256 salt = uint256(keccak256("test_voidContract_ZeroExpiry_ProposerOnlySignerCanVoid"));
        bytes32 agreementId = _createAliceSignedAgreement(salt, 0);

        _requestVoid(agreementId, alice, alicePrivateKey);
        assertTrue(registry.isVoided(agreementId), "proposer as sole signer must still be able to void");
    }

    /// @notice A genuinely expired agreement (nonzero expiry in the past) is voidable by a single party
    function test_voidContract_Expired_VoidableBySingleParty() public {
        uint256 salt = uint256(keccak256("test_voidContract_Expired_VoidableBySingleParty"));
        bytes32 agreementId = _createAliceSignedAgreement(salt, block.timestamp + 10);

        vm.warp(block.timestamp + 11);

        _requestVoid(agreementId, bob, bobPrivateKey);
        assertTrue(registry.isVoided(agreementId), "expired agreement must be voidable by a single party");
    }

    /// @notice Regression: unanimity must count allocated (nonzero) party slots. An open zero-expiry
    /// agreement [alice, bob, address(0)] would otherwise be permanently un-voidable: the zero slot can
    /// never submit a void request, so voidRequestedBy.length could never reach parties.length, the
    /// proposer branch fails once numSignatures > 1, and the expired branch never applies.
    function test_voidContract_ZeroExpiry_OpenSlot_UnanimousAllocatedPartiesVoid() public {
        uint256 salt = uint256(keccak256("test_voidContract_ZeroExpiry_OpenSlot_UnanimousAllocatedPartiesVoid"));

        address[] memory parties = new address[](3);
        parties[0] = alice;
        parties[1] = bob;
        // parties[2] left as address(0): open slot
        string[][] memory partyValues = new string[][](2);
        partyValues[0] = testPartyValues[0];
        partyValues[1] = testPartyValues[1];

        bytes32 agreementId = _createLegacyContract(salt, parties, partyValues, "", 0);

        _signAs(agreementId, testPartyValues[0], alice, alicePrivateKey, false);
        _signAs(agreementId, testPartyValues[1], bob, bobPrivateKey, false);

        _requestVoid(agreementId, alice, alicePrivateKey);
        assertFalse(registry.isVoided(agreementId), "one of two allocated parties must not void alone");

        _requestVoid(agreementId, bob, bobPrivateKey);
        assertTrue(registry.isVoided(agreementId), "all allocated parties requesting must void despite the open slot");
    }

    /// @notice Once an open slot is filled, the new party's void request is required too
    function test_voidContract_ZeroExpiry_FilledSlotRaisesUnanimityBar() public {
        uint256 salt = uint256(keccak256("test_voidContract_ZeroExpiry_FilledSlotRaisesUnanimityBar"));

        (address dave, uint256 davePrivateKey) = makeAddrAndKey("dave");

        address[] memory parties = new address[](4);
        parties[0] = alice;
        parties[1] = bob;
        // parties[2] left as address(0): open slot
        parties[3] = dave;
        string[][] memory partyValues = new string[][](2);
        partyValues[0] = testPartyValues[0];
        partyValues[1] = testPartyValues[1];

        string[] memory chadValues = new string[](2);
        chadValues[0] = "Chad";
        chadValues[1] = "Test title 3";

        bytes32 agreementId = _createLegacyContract(salt, parties, partyValues, "", 0);

        // Dave does not sign, so the agreement does not finalize.
        _signAs(agreementId, testPartyValues[0], alice, alicePrivateKey, false);
        _signAs(agreementId, testPartyValues[1], bob, bobPrivateKey, false);
        _signAs(agreementId, chadValues, chad, chadPrivateKey, true); // chad fills the open slot

        _requestVoid(agreementId, alice, alicePrivateKey);
        _requestVoid(agreementId, bob, bobPrivateKey);
        _requestVoid(agreementId, dave, davePrivateKey);
        assertFalse(registry.isVoided(agreementId), "three of four allocated parties must not void");

        _requestVoid(agreementId, chad, chadPrivateKey);
        assertTrue(registry.isVoided(agreementId), "all four allocated parties requesting must void");
    }

    /// @notice An agreement with a finalizer records a signature only when the finalizer submits it
    function test_RevertIf_signContractForFinalizerAgreementNotFromFinalizer() public {
        address finalizer = makeAddr("finalizer");
        vm.prank(finalizer);
        bytes32 agreementId = registry.createContract(
            testTemplateId,
            uint256(keccak256("test_RevertIf_signContractForFinalizerAgreementNotFromFinalizer")),
            testGlobalValues,
            testParties,
            testPartyValues,
            "",
            finalizer,
            block.timestamp + 7 days
        );
        bytes memory signature = CyberAgreementUtils.signAgreementTypedData(
            vm,
            registry.DOMAIN_SEPARATOR(),
            registry.SIGNATUREDATA_TYPEHASH(),
            agreementId,
            testLegalContractUri,
            testGlobalFields,
            testPartyFields,
            testGlobalValues,
            testPartyValues[0],
            alicePrivateKey
        );

        vm.prank(alice);
        vm.expectRevert(CyberAgreementRegistry.NotFinalizer.selector);
        registry.signContract(agreementId, testPartyValues[0], signature, false, "");

        vm.prank(alice);
        vm.expectRevert(CyberAgreementRegistry.NotFinalizer.selector);
        registry.signContractFor(alice, agreementId, testPartyValues[0], signature, false, "");

        vm.prank(bob);
        vm.expectRevert(CyberAgreementRegistry.NotFinalizer.selector);
        registry.signContractFor(alice, agreementId, testPartyValues[0], signature, false, "");

        vm.prank(finalizer);
        registry.signContractFor(alice, agreementId, testPartyValues[0], signature, false, "");
        assertTrue(registry.hasSigned(agreementId, alice), "the finalizer submits the party's signature");
    }

    /// @notice Signs `agreementId` as `signer` with matching party values
    function _signAs(
        bytes32 agreementId,
        string[] memory partyValues,
        address signer,
        uint256 signerPrivateKey,
        bool fillUnallocated
    ) private {
        bytes memory signature = CyberAgreementUtils.signAgreementTypedData(
            vm,
            registry.DOMAIN_SEPARATOR(),
            registry.SIGNATUREDATA_TYPEHASH(),
            agreementId,
            testLegalContractUri,
            testGlobalFields,
            testPartyFields,
            testGlobalValues,
            partyValues,
            signerPrivateKey
        );
        vm.prank(signer);
        registry.signContract(agreementId, partyValues, signature, fillUnallocated, "");
    }

    /// @notice A party that turned off its ECDSA key (EIP-7851) signs through ERC-1271 with its new key
    function test_migratedPartySignsWithNewKey() public {
        (address newKey, uint256 newKeyPriv) = makeAddrAndKey("aliceNewKey");
        bytes32 agreementId = _createLegacyContract(1, testParties, testPartyValues, "", block.timestamp + 10);
        MigratedAccountLib.migrate(vm, alice, newKey);

        bytes memory signature = _signFor(agreementId, testPartyValues[0], alice, newKeyPriv);
        vm.prank(alice);
        registry.signContract(agreementId, testPartyValues[0], signature, false, "");

        assertTrue(registry.hasSigned(agreementId, alice), "alice should have signed");
    }

    /// @notice A party that turned off its ECDSA key (EIP-7851) cannot sign with that key
    function test_RevertIf_migratedPartySignsWithOldKey() public {
        (address newKey, ) = makeAddrAndKey("aliceNewKey");
        bytes32 agreementId = _createLegacyContract(1, testParties, testPartyValues, "", block.timestamp + 10);
        MigratedAccountLib.migrate(vm, alice, newKey);

        bytes memory signature = _signFor(agreementId, testPartyValues[0], alice, alicePrivateKey);
        vm.prank(alice);
        vm.expectRevert(CyberAgreementRegistry.SignatureVerificationFailed.selector);
        registry.signContract(agreementId, testPartyValues[0], signature, false, "");
    }

    /// @notice A party with an EIP-7702 delegation still signs with its own ECDSA key
    function test_eip7702PartySignsWithOwnKey() public {
        bytes32 agreementId = _createLegacyContract(1, testParties, testPartyValues, "", block.timestamp + 10);
        MigratedAccountLib.delegate7702(vm, alice, address(0xdead));

        _signAs(agreementId, testPartyValues[0], alice, alicePrivateKey, false);

        assertTrue(registry.hasSigned(agreementId, alice), "alice should have signed");
    }

    /// @notice A migrated party's delegate can sign for it with the delegate's ECDSA key
    function test_migratedPartyDelegateSigns() public {
        (address newKey, ) = makeAddrAndKey("aliceNewKey");
        bytes32 agreementId = _createLegacyContract(1, testParties, testPartyValues, "", block.timestamp + 10);
        vm.prank(alice);
        registry.setDelegation(chad, 0);
        MigratedAccountLib.migrate(vm, alice, newKey);

        bytes memory signature = _signFor(agreementId, testPartyValues[0], alice, chadPrivateKey);
        vm.prank(alice);
        registry.signContract(agreementId, testPartyValues[0], signature, false, "");

        assertTrue(registry.hasSigned(agreementId, alice), "alice should have signed through chad");
    }

    /// @notice A migrated party voids with its new key
    function test_migratedPartyVoidsWithNewKey() public {
        (address newKey, uint256 newKeyPriv) = makeAddrAndKey("aliceNewKey");
        bytes32 agreementId = _createLegacyContract(1, testParties, testPartyValues, "", block.timestamp + 10);
        _signAs(agreementId, testPartyValues[0], alice, alicePrivateKey, false);
        MigratedAccountLib.migrate(vm, alice, newKey);

        vm.warp(block.timestamp + 11);
        _requestVoid(agreementId, alice, newKeyPriv);

        assertTrue(registry.isVoided(agreementId), "expired agreement should be voided");
    }

    function _signFor(bytes32 agreementId, string[] memory partyValues, address party, uint256 keyPriv)
        private
        view
        returns (bytes memory)
    {
        return CyberAgreementUtils.signAgreementTypedData(
            vm,
            registry.DOMAIN_SEPARATOR(),
            registry.SIGNATUREDATA_TYPEHASH(),
            agreementId,
            testLegalContractUri,
            testGlobalFields,
            testPartyFields,
            testGlobalValues,
            partyValues,
            party,
            keyPriv
        );
    }

    /// @notice Creates a legacy two-party (alice, bob) agreement signed only by alice (the proposer)
    function _createAliceSignedAgreement(uint256 salt, uint256 expiry) private returns (bytes32 agreementId) {
        agreementId = _createLegacyContract(salt, testParties, testPartyValues, "", expiry);
        _signAs(agreementId, testPartyValues[0], alice, alicePrivateKey, false);
        assertTrue(registry.hasSigned(agreementId, alice), "alice should have signed now");
    }

    /// @notice Creates an agreement with no finalizer, like the legacy agreements on chain.
    /// Only the zero address passes the finalizer check when there is no finalizer.
    function _createLegacyContract(
        uint256 salt,
        address[] memory parties,
        string[][] memory partyValues,
        bytes32 secretHash,
        uint256 expiry
    ) private returns (bytes32) {
        vm.prank(address(0));
        return registry.createContract(
            testTemplateId, salt, testGlobalValues, parties, partyValues, secretHash, address(0), expiry
        );
    }

    /// @notice Submits a signed void request for `party`
    function _requestVoid(bytes32 agreementId, address party, uint256 partyPrivateKey) private {
        registry.voidContractFor(
            agreementId,
            party,
            CyberAgreementUtils.signVoidAgreementTypedData(
                vm,
                registry.DOMAIN_SEPARATOR(),
                registry.VOIDSIGNATUREDATA_TYPEHASH(),
                agreementId,
                party,
                partyPrivateKey
            )
        );
    }

    /// @notice A signer should be able to delegate to a third-party for signing (ex. multisig delegates to EOA)
    function test_setDelegation() public {
        uint256 salt = uint256(keccak256("test_setDelegation"));

        bytes32 agreementId = _createLegacyContract(salt, testParties, testPartyValues, "", block.timestamp + 10);

        vm.startPrank(alice);

        // alice to delegate to bob
        vm.expectEmit(true, true, true, true);
        emit CyberAgreementRegistry.DelegationSet(alice, bob, block.timestamp + 10);
        registry.setDelegation(bob, block.timestamp + 10);
        assertTrue(registry.isValidDelegate(alice, bob), "alice should've delegated to bob");
        (address delegate, uint256 expiry) = registry.getDelegation(alice);
        assertEq(delegate, bob, "unexpected delegate");
        assertEq(expiry, block.timestamp + 10, "unexpected delegation expiry");

        vm.stopPrank();

        // bob to sign for alice
        vm.startPrank(bob);
        registry.signContractFor(
            alice,
            agreementId,
            testPartyValues[0],
            CyberAgreementUtils.signAgreementTypedData(
                vm,
                registry.DOMAIN_SEPARATOR(),
                registry.SIGNATUREDATA_TYPEHASH(),
                agreementId,
                testLegalContractUri,
                testGlobalFields,
                testPartyFields,
                testGlobalValues,
                testPartyValues[0],
                alice, // bob signs for alice
                bobPrivateKey
            ),
            false,
            ""
        );
        vm.stopPrank();
        assertTrue(registry.hasSigned(agreementId, alice), "alice should have signed now");
    }

    /// @notice Should be able to revoke a delegation
    function test_revokeDelegate() public {
        uint256 salt = uint256(keccak256("test_revokeDelegate"));

        bytes32 agreementId = _createLegacyContract(salt, testParties, testPartyValues, "", block.timestamp + 10);

        vm.startPrank(alice);

        // alice to delegate to bob but revoke immediately
        registry.setDelegation(bob, block.timestamp + 10);

        vm.expectEmit(true, true, true, true);
        emit CyberAgreementRegistry.DelegationRevoked(alice, bob);
        registry.revokeDelegation();

        assertFalse(registry.isValidDelegate(alice, bob), "alice should not have delegated to bob");
        (address delegate, uint256 expiry) = registry.getDelegation(alice);
        assertEq(delegate, address(0), "unexpected delegate");
        assertEq(expiry, 0, "unexpected delegation expiry");

        vm.stopPrank();

        // bob should not be able to sign for alice
        bytes memory signature = CyberAgreementUtils.signAgreementTypedData(
            vm,
            registry.DOMAIN_SEPARATOR(),
            registry.SIGNATUREDATA_TYPEHASH(),
            agreementId,
            testLegalContractUri,
            testGlobalFields,
            testPartyFields,
            testGlobalValues,
            testPartyValues[0],
            bobPrivateKey
        );
        vm.expectRevert(CyberAgreementRegistry.SignatureVerificationFailed.selector);
        vm.startPrank(bob);
        registry.signContractFor(
            alice,
            agreementId,
            testPartyValues[0],
            signature,
            false,
            ""
        );
        vm.stopPrank();
    }

    /// @notice A delegate must not be counted as an independent party for signature quorum.
    /// Showcases the exploit where a party (alice) and her own delegate (bob) reach the
    /// full-signature threshold of an [alice, chad] agreement without chad ever signing.
    /// The delegate's own address is not a listed party, so signing under it must revert
    /// `NotAParty`. Regression guard: `isParty()` must not treat a delegate address as a party.
    function test_delegateCannotCountAsIndependentPartyForQuorum() public {
        uint256 salt = uint256(keccak256("test_delegateCannotCountAsIndependentPartyForQuorum"));

        // Agreement between alice (party) and chad (counterparty)
        address[] memory parties = new address[](2);
        parties[0] = alice;
        parties[1] = chad;

        bytes32 agreementId = _createLegacyContract(salt, parties, testPartyValues, "", block.timestamp + 100);

        // alice delegates to bob
        vm.prank(alice);
        registry.setDelegation(bob, block.timestamp + 100);

        // alice signs as herself
        vm.prank(alice);
        registry.signContractFor(
            alice,
            agreementId,
            testPartyValues[0],
            CyberAgreementUtils.signAgreementTypedData(
                vm,
                registry.DOMAIN_SEPARATOR(),
                registry.SIGNATUREDATA_TYPEHASH(),
                agreementId,
                testLegalContractUri,
                testGlobalFields,
                testPartyFields,
                testGlobalValues,
                testPartyValues[0],
                alicePrivateKey
            ),
            false,
            ""
        );

        assertTrue(registry.hasSigned(agreementId, alice), "alice should have signed");
        assertFalse(registry.hasSigned(agreementId, chad), "chad has not signed");
        assertFalse(registry.allPartiesSigned(agreementId), "quorum must not be reached yet");

        // EXPLOIT: bob (alice's delegate) signs using his OWN address as the signer,
        // padding numSignatures to reach quorum without chad's consent.
        bytes memory bobExploitSig = CyberAgreementUtils.signAgreementTypedData(
            vm,
            registry.DOMAIN_SEPARATOR(),
            registry.SIGNATUREDATA_TYPEHASH(),
            agreementId,
            testLegalContractUri,
            testGlobalFields,
            testPartyFields,
            testGlobalValues,
            testPartyValues[1],
            bobPrivateKey
        );

        vm.prank(bob);
        vm.expectRevert(CyberAgreementRegistry.NotAParty.selector);
        registry.signContractFor(
            bob,
            agreementId,
            testPartyValues[1],
            bobExploitSig,
            false,
            ""
        );

        // The counterparty's consent must still be outstanding
        assertFalse(registry.allPartiesSigned(agreementId), "quorum must not be reachable without chad");
        assertFalse(registry.isFinalized(agreementId), "agreement must not finalize without chad");
    }

    // ===== AUDIT: only the finalizer creates an agreement with `createContract` =====

    /// @notice MTLX1-30: another account cannot take the id of an agreement that a finalizer creates
    function test_AUDIT_MTLX1_30_createContractRevertsIfNotFinalizer() public {
        address finalizer = makeAddr("finalizer");
        uint256 salt = uint256(keccak256("test_AUDIT_MTLX1_30_createContractRevertsIfNotFinalizer"));

        vm.prank(chad);
        vm.expectRevert(CyberAgreementRegistry.NotFinalizer.selector);
        registry.createContract(
            testTemplateId, salt, testGlobalValues, testParties, testPartyValues, "", finalizer, block.timestamp + 10
        );

        // The finalizer still gets the id that it expects
        bytes32 expectedId =
            keccak256(abi.encode(testTemplateId, salt, testGlobalValues, testParties, bytes32(0), finalizer));
        vm.prank(finalizer);
        bytes32 agreementId = registry.createContract(
            testTemplateId, salt, testGlobalValues, testParties, testPartyValues, "", finalizer, block.timestamp + 10
        );
        assertEq(agreementId, expectedId, "the finalizer gets the expected id");
    }

    /// @notice MTLX1-39: `createContract` does not make an agreement with no finalizer, because that id
    /// does not include the creator or the expiry. Such an agreement must use the bound path.
    function test_AUDIT_MTLX1_39_createContractRevertsWithNoFinalizer() public {
        vm.prank(alice);
        vm.expectRevert(CyberAgreementRegistry.NotFinalizer.selector);
        registry.createContract(
            testTemplateId, 1, testGlobalValues, testParties, testPartyValues, "", address(0), block.timestamp + 10
        );
    }

    /// @notice A delegate signature made for one party must not count as consent from another party
    /// that shares the same delegate. The relayer picks the party values of an open agreement, so it
    /// can copy one party's values into the other slot to make the signed payload match. A template
    /// with no party fields makes the payloads match with no help from the relayer.
    function test_RevertIf_delegateSignatureReplayedForAnotherParty() public {
        uint256 salt = uint256(keccak256("test_RevertIf_delegateSignatureReplayedForAnotherParty"));

        address[] memory parties = new address[](2);
        parties[0] = alice;
        parties[1] = chad;

        bytes32 agreementId = _createLegacyContract(salt, parties, new string[][](0), "", block.timestamp + 100);

        // Alice and Chad both use Bob as their signing wallet.
        vm.prank(alice);
        registry.setDelegation(bob, 0);
        vm.prank(chad);
        registry.setDelegation(bob, 0);

        // Bob signs one time, for Alice.
        bytes memory bobSignature = CyberAgreementUtils.signAgreementTypedData(
            vm,
            registry.DOMAIN_SEPARATOR(),
            registry.SIGNATUREDATA_TYPEHASH(),
            agreementId,
            testLegalContractUri,
            testGlobalFields,
            testPartyFields,
            testGlobalValues,
            testPartyValues[0],
            alice, // bob signs for alice only
            bobPrivateKey
        );

        vm.prank(deployer); // relayer
        registry.signContractFor(alice, agreementId, testPartyValues[0], bobSignature, false, "");
        assertTrue(registry.hasSigned(agreementId, alice), "alice should have signed");

        // The same signature must not sign for Chad.
        vm.prank(deployer);
        vm.expectRevert(CyberAgreementRegistry.SignatureVerificationFailed.selector);
        registry.signContractFor(chad, agreementId, testPartyValues[0], bobSignature, false, "");

        assertFalse(registry.hasSigned(agreementId, chad), "chad must not be signed");
        assertFalse(registry.isFinalized(agreementId), "agreement must not finalize without chad");
    }
}
