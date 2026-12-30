/*    .o.
     .888.
    .8"888.
   .8' `888.
  .88ooo8888.
 .8'     `888.
o88o     o8888o



ooo        ooooo               .             ooooo                  ooooooo  ooooo
`88.       .888'             .o8             `888'                   `8888    d8'
 888b     d'888   .ooooo.  .o888oo  .oooo.    888          .ooooo.     Y888..8P
 8 Y88. .P  888  d88' `88b   888   `P  )88b   888         d88' `88b     `8888'
 8  `888'   888  888ooo888   888    .oP"888   888         888ooo888    .8PY888.
 8    Y     888  888    .o   888 . d8(  888   888       o 888    .o   d8'  `888b
o8o        o888o `Y8bod8P'   "888" `Y888""8o o888ooooood8 `Y8bod8P' o888o  o88888o



  .oooooo.                .o8                            .oooooo.
 d8P'  `Y8b              "888                           d8P'  `Y8b
888          oooo    ooo  888oooo.   .ooooo.  oooo d8b 888           .ooooo.  oooo d8b oo.ooooo.
888           `88.  .8'   d88' `88b d88' `88b `888""8P 888          d88' `88b `888""8P  888' `88b
888            `88..8'    888   888 888ooo888  888     888          888   888  888      888   888
`88b    ooo     `888'     888   888 888    .o  888     `88b    ooo  888   888  888      888   888 .o.
 `Y8bood8P'      .8'      `Y8bod8P' `Y8bod8P' d888b     `Y8bood8P'  `Y8bod8P' d888b     888bod8P' Y8P
             .o..P'                                                                     888
             `Y8P'                                                                     o888o
_______________________________________________________________________________________________________

All software, documentation and other files and information in this repository (collectively, the "Software")
are copyright MetaLeX Labs, Inc., a Delaware corporation.

All rights reserved.

The Software is proprietary and shall not, in part or in whole, be used, copied, modified, merged, published,
distributed, transmitted, sublicensed, sold, or otherwise used in any form or by any means, electronic or
mechanical, including photocopying, recording, or by any information storage and retrieval system,
except with the express prior written permission of the copyright holder.*/
pragma solidity 0.8.28;

import {BorgAuth} from "../src/libs/auth.sol";
import {CyberAgreementRegistry} from "../src/CyberAgreementRegistry.sol";
import {CyberAgreementUtils} from "./libs/CyberAgreementUtils.sol";
import {LeXcheXUtils} from "./libs/LeXcheXUtils.sol";
import {SafeTestLib} from "./libs/SafeTestLib.sol";
import {MigratedAccount, MigratedAccountLib} from "./libs/MigratedAccount.sol";
import {ERC1967ProxyLib} from "./libs/ERC1967ProxyLib.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {Initializable} from "@openzeppelin/contracts/proxy/utils/Initializable.sol";
import {LeXcheXMinter} from "../src/creds/lexchexMinter.sol";
import {LeXcheX} from "../src/creds/lexchex.sol";
import {Test, console} from "forge-std/Test.sol";
import "../src/interfaces/ICyberAgreementRegistry.sol";

contract PaymentToken is ERC20 {
    uint8 _decimals;

    constructor(uint256 initialSupply, uint8 __decimals) ERC20("Payment Token", "TestUSDC") {
        _decimals = __decimals;
        _mint(msg.sender, initialSupply);
    }

    function decimals() public view override returns (uint8) {
        return _decimals;
    }
}

/// @notice Authority signature checks in `requestMint` and `requestRenewal`. The caller names the
/// `authority`. The minter checks that it is an admin, then checks the signature for that address.
///
/// | Authority account                 | Signature              | Result                  | Test                                                    |
/// |-----------------------------------|------------------------|-------------------------|---------------------------------------------------------|
/// | Admin EOA                         | its own key            | accepted                | testRequestMint, testRequestRenewal                     |
/// | Not an admin                      | its own key            | BorgAuth_NotAuthorized  | test_RevertIf_Request*InvalidAuthoritySignature         |
/// | Admin EOA                         | another key            | InvalidSignature        | test_RevertIf_Request*AuthorityKeyMismatch              |
/// | Admin EOA                         | malformed bytes        | InvalidSignature        | test_RevertIf_RequestMintMalformedAuthoritySignature    |
/// | Admin with code, ECDSA key off    | new key (ERC-1271)     | accepted                | test_Request*_ERC1271Authority                          |
/// | Admin with code, ECDSA key off    | old key                | InvalidSignature        | test_RevertIf_RequestMint_ERC1271AuthorityOldKey        |
/// | Safe, 2 of 3 owners sign          | Safe signature         | accepted once an admin  | test_RequestMint_SafeAuthority                          |
/// | Admin with EIP-7702 delegation    | its own key            | accepted                | test_RequestMint_EIP7702Authority                       |
///
/// Renewal authorizations (MTLX1-17). An admin signs `RenewalAuthorityData`, which names the token and a
/// deadline. The admin path `requestRenewalFor` takes no signature and keeps its old behaviour.
///
/// | Case                                          | Result                    | Test                                                 |
/// |-----------------------------------------------|---------------------------|------------------------------------------------------|
/// | Mint authorization used to renew              | InvalidSignature          | test_AUDIT_MTLX1_17_mintAuthorizationCannotRenew     |
/// | Old renewal replayed after a later renewal    | RenewalAuthorizationUsed  | test_AUDIT_MTLX1_17_oldAuthorizationCannotRollBackExpiry |
/// | Same renewal used twice                       | RenewalAuthorizationUsed  | test_RevertIf_RenewalAuthorizationReused             |
/// | Renewal signed for another token              | InvalidSignature          | test_RevertIf_RenewalAuthorizationForAnotherToken    |
/// | Used after its deadline                       | RenewalDeadlinePassed     | test_RevertIf_RenewalPastDeadline                    |
/// | Used at its deadline                          | accepted, marked used     | test_RenewalAtDeadline                               |
/// | New expiry not later than the current one     | ExpiryNotLater            | test_RevertIf_RenewalExpiryNotLater                  |
/// | Admin path sets an earlier expiry             | accepted                  | test_RequestRenewalFor_CanSetEarlierExpiry           |
contract LexChexMinterTest is Test {
    using ERC1967ProxyLib for address;

    uint256 authorityPrivateKey = 1;
    address authority = vm.addr(authorityPrivateKey);
    uint256 user1PrivateKey = 2;
    address user1 = vm.addr(user1PrivateKey);
    uint256 user2PrivateKey = 3;
    address user2 = vm.addr(user2PrivateKey);

    address owner = address(1);
    address agent = address(2);
    address treasury = address(3);

    ERC20 paymentToken = new PaymentToken(0, 6);
    ERC20 paymentToken2 = new PaymentToken(0, 18);

    BorgAuth coreAuth;
    CyberAgreementRegistry registry;
    LeXcheX public lexchex;
    LeXcheXMinter public lexchexMinter;

    uint256 requestSalt = uint256(keccak256("LexChexMinterTestRequestSalt"));
    bytes32 templateId = bytes32(uint256(1));
    string legalContractUri;
    string[] globalFields = new string[](1);
    string[] partyFields = new string[](1);
    string[] globalValues = new string[](1);
    address[] parties = new address[](1);
    string[][] partyValues = new string[][](1);
    bytes32 agreementId;
    bytes agreementSignature;
    string[] portfolio = new string[](2);
    LeXcheXMinter.MintRequest request;
    bytes authoritySignature;

    function setUp() public {
        bytes32 salt = bytes32(keccak256("LexChexMinterTest"));

        vm.startPrank(owner);

        coreAuth = new BorgAuth(owner);

        registry = CyberAgreementRegistry(address(new ERC1967Proxy{salt: salt}(
            address(new CyberAgreementRegistry{salt: salt}()),
            abi.encodeWithSelector(CyberAgreementRegistry.initialize.selector, address(coreAuth))
        )));

        lexchex = LeXcheX(address(new ERC1967Proxy{salt: salt}(
            address(new LeXcheX{salt: salt}()),
            abi.encodeWithSelector(LeXcheX.initialize.selector, address(coreAuth))
        )));

        lexchexMinter = LeXcheXMinter(address(new ERC1967Proxy{salt: salt}(
            address(new LeXcheXMinter{salt: salt}()),
            abi.encodeWithSelector(
                LeXcheXMinter.initialize.selector,
                address(coreAuth),
                address(lexchex),
                address(registry),
                treasury
            )
        )));

        // Grant LeXcheXMinter admin access to LeXcheX
        coreAuth.updateRole(address(lexchexMinter), coreAuth.ADMIN_ROLE());
        // Grant permissions to signing authority
        coreAuth.updateRole(authority, coreAuth.ADMIN_ROLE());

        vm.stopPrank();

        //
        // Prepare a valid agreement
        //

        // Prepare funds for agent
        deal(address(paymentToken), agent, 20e6, true);
        vm.prank(agent);
        paymentToken.approve(address(lexchexMinter), 20e6);

        // TODO Use more realistic values
        legalContractUri = "ipfs.io/ipfs/[cid]";
        globalFields[0] = "Global Field 1";
        partyFields[0] = "Party Field 1";

        vm.prank(owner);
        registry.createTemplate(
            templateId,
            "Test Template",
            legalContractUri,
            globalFields,
            partyFields
        );

        globalValues[0] = "Global Value 1";

        parties[0] = address(user1);

        partyValues[0] = new string[](1);
        partyValues[0][0] = "Party Value 1";

        agreementId = keccak256(
            abi.encode(
                templateId,
                requestSalt,
                globalValues,
                parties,
                bytes32(0), // secretHash
                address(lexchexMinter) // finalizer
            )
        );

        agreementSignature = CyberAgreementUtils.signAgreementTypedData(
            vm,
            registry.DOMAIN_SEPARATOR(),
            registry.SIGNATUREDATA_TYPEHASH(),
            agreementId,
            legalContractUri,
            globalFields,
            partyFields,
            globalValues,
            partyValues[0],
            user1PrivateKey
        );

        portfolio[0] = "0x123...";
        portfolio[1] = "bc1q...";
    }

    function testMetadata() public view {
        assertEq(lexchexMinter.auth(), address(coreAuth), "Unexpected auth");
        assertEq(lexchexMinter.lexchex(), address(lexchex), "Unexpected lexchex");
        assertEq(lexchexMinter.dealRegistry(), address(registry), "Unexpected dealRegistry");
        assertEq(lexchexMinter.treasury(), address(treasury), "Unexpected treasury");
        assertEq(lexchexMinter.version(), "1", "Unexpected version");
        assertEq(lexchexMinter.DOMAIN_SEPARATOR(), keccak256(
            abi.encode(
                keccak256(
                    "EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"
                ),
                keccak256(bytes("LeXcheXMinter")),
                keccak256(bytes("1")),
                block.chainid,
                address(lexchexMinter)
            )
        ), "Unexpected DOMAIN_SEPARATOR");
        assertEq(lexchexMinter.AUTHORITY_TYPEHASH(), keccak256(
            "AuthorityData(uint256 uuid,address owner,string investorName,string investorType,string investorJurisdiction,string investorContact,uint256 mintPrice,uint256 expiry,address paymentToken)"
        ), "Unexpected AUTHORITY_TYPEHASH");
        assertEq(lexchexMinter.RENEWAL_AUTHORITY_TYPEHASH(), keccak256(
            "RenewalAuthorityData(uint256 tokenId,uint256 uuid,address owner,string investorName,string investorType,string investorJurisdiction,string investorContact,uint256 mintPrice,uint256 expiry,address paymentToken,uint256 deadline)"
        ), "Unexpected RENEWAL_AUTHORITY_TYPEHASH");
    }

    function test_RevertIf_initializeImplementation() public {
        LeXcheXMinter impl = new LeXcheXMinter();
        vm.expectRevert(abi.encodeWithSelector(Initializable.InvalidInitialization.selector));
        impl.initialize(
            address(coreAuth),
            address(lexchex),
            address(registry),
            treasury
        );
    }

    function testRequestMint() public {
        uint256 agentPaymentBalanceBefore = paymentToken.balanceOf(agent);
        uint256 treasuryPaymentBalanceBefore = paymentToken.balanceOf(treasury);

        request = LeXcheXMinter.MintRequest({
            uuid: 1,
            owner: user1,
            investorName: "Test Entity",
            investorType: "LLC",
            investorJurisdiction: "Delaware",
            investorContact: "test@test.com",
            mintPrice: 10e6,
            expiry: block.timestamp + 1 days,
            paymentToken: address(paymentToken)
        });

        authoritySignature = LeXcheXUtils.signAuthorizationTypedData(
            vm,
            lexchexMinter.DOMAIN_SEPARATOR(),
            lexchexMinter.AUTHORITY_TYPEHASH(),
            LeXcheXMinter.AuthorityData({
                uuid: request.uuid,
                owner: request.owner,
                investorName: request.investorName,
                investorType: request.investorType,
                investorJurisdiction: request.investorJurisdiction,
                investorContact: request.investorContact,
                mintPrice: request.mintPrice,
                expiry: request.expiry,
                paymentToken: request.paymentToken
            }),
            authorityPrivateKey
        );

        // Request should succeed

        // Agreement should be fully signed
        vm.expectEmit(true, true, true, true);
        emit ICyberAgreementRegistry.ContractFullySigned(agreementId, block.timestamp);
        vm.expectEmit(true, true, true, true);
        emit LeXcheXMinter.MintRequested(user1, 10e6, agreementId);
        vm.expectEmit(true, true, true, true);
        emit LeXcheXMinter.MintCompleted(user1, 0, agreementId);
        vm.prank(agent);
        (bytes32 retAgreementId, uint256 retTokenId) = lexchexMinter.requestMint(
            request,
            templateId,
            requestSalt,
            globalValues,
            parties,
            partyValues,
            agreementSignature,
            authority,
            authoritySignature
        );

        assertEq(retAgreementId, agreementId, "Unexpected agreement ID");
        assertEq(retTokenId, 0, "Unexpected token ID");
        assertEq(lexchex.balanceOf(user1), 1, "user1 should get one token");
        assertEq(lexchex.ownerOf(0), user1, "token should be owned by user 1");
        assertEq(lexchex.accreditations(0).agreementId, agreementId, "agreement ID should be set");
        assertEq(agentPaymentBalanceBefore - paymentToken.balanceOf(agent), 10e6, "payment amount is not correct");
        assertEq(paymentToken.balanceOf(treasury) - treasuryPaymentBalanceBefore, 10e6, "treasury received amount is not correct");
    }

    function testRequestMintFree() public {
        uint256 agentPaymentBalanceBefore = paymentToken.balanceOf(agent);
        uint256 treasuryPaymentBalanceBefore = paymentToken.balanceOf(treasury);

        request = LeXcheXMinter.MintRequest({
            uuid: 1,
            owner: user1,
            investorName: "Test Entity",
            investorType: "LLC",
            investorJurisdiction: "Delaware",
            investorContact: "test@test.com",
            mintPrice: 0, // free
            expiry: block.timestamp + 1 days,
            paymentToken: address(paymentToken)
        });

        authoritySignature = LeXcheXUtils.signAuthorizationTypedData(
            vm,
            lexchexMinter.DOMAIN_SEPARATOR(),
            lexchexMinter.AUTHORITY_TYPEHASH(),
            LeXcheXMinter.AuthorityData({
                uuid: request.uuid,
                owner: request.owner,
                investorName: request.investorName,
                investorType: request.investorType,
                investorJurisdiction: request.investorJurisdiction,
                investorContact: request.investorContact,
                mintPrice: request.mintPrice,
                expiry: request.expiry,
                paymentToken: request.paymentToken
            }),
            authorityPrivateKey
        );

        // Request should succeed

        // Agreement should be fully signed
        vm.expectEmit(true, true, true, true);
        emit ICyberAgreementRegistry.ContractFullySigned(agreementId, block.timestamp);
        vm.expectEmit(true, true, true, true);
        emit LeXcheXMinter.MintRequested(user1, 0, agreementId);
        vm.expectEmit(true, true, true, true);
        emit LeXcheXMinter.MintCompleted(user1, 0, agreementId);
        vm.prank(agent);
        lexchexMinter.requestMint(
            request,
            templateId,
            requestSalt,
            globalValues,
            parties,
            partyValues,
            agreementSignature,
            authority,
            authoritySignature
        );

        assertEq(lexchex.balanceOf(user1), 1, "user1 should get one token");
        assertEq(lexchex.ownerOf(0), user1, "token should be owned by user 1");
        assertEq(lexchex.accreditations(0).agreementId, agreementId, "agreement ID should be set");
        assertEq(paymentToken.balanceOf(agent), agentPaymentBalanceBefore, "payment should be free");
        assertEq(paymentToken.balanceOf(treasury), treasuryPaymentBalanceBefore, "treasury should not receive payment");
    }

    function test_RevertIf_RequestMintInvalidAuthoritySignature() public {
        request = LeXcheXMinter.MintRequest({
            uuid: 1,
            owner: user1,
            investorName: "Test Entity",
            investorType: "LLC",
            investorJurisdiction: "Delaware",
            investorContact: "test@test.com",
            mintPrice: 10e6,
            expiry: block.timestamp + 1 days,
            paymentToken: address(paymentToken)
        });

        // Create an invalid authority signature
        authoritySignature = LeXcheXUtils.signAuthorizationTypedData(
            vm,
            lexchexMinter.DOMAIN_SEPARATOR(),
            lexchexMinter.AUTHORITY_TYPEHASH(),
            LeXcheXMinter.AuthorityData({
                uuid: request.uuid,
                owner: request.owner,
                investorName: request.investorName,
                investorType: request.investorType,
                investorJurisdiction: request.investorJurisdiction,
                investorContact: request.investorContact,
                mintPrice: request.mintPrice,
                expiry: request.expiry,
                paymentToken: request.paymentToken
            }),
            user1PrivateKey // Intentionally wrong private key
        );

        // Request should fail
        vm.expectRevert(abi.encodeWithSelector(BorgAuth.BorgAuth_NotAuthorized.selector, coreAuth.ADMIN_ROLE(), user1));
        vm.prank(agent);
        lexchexMinter.requestMint(
            request,
            templateId,
            requestSalt,
            globalValues,
            parties,
            partyValues,
            agreementSignature,
            user1, // the signer, who is not an admin
            authoritySignature
        );
    }

    function test_RevertIf_RequestMintInvalidAgreementSignature() public {
        request = LeXcheXMinter.MintRequest({
            uuid: 1,
            owner: user1,
            investorName: "Test Entity",
            investorType: "LLC",
            investorJurisdiction: "Delaware",
            investorContact: "test@test.com",
            mintPrice: 10e6,
            expiry: block.timestamp + 1 days,
            paymentToken: address(paymentToken)
        });

        authoritySignature = LeXcheXUtils.signAuthorizationTypedData(
            vm,
            lexchexMinter.DOMAIN_SEPARATOR(),
            lexchexMinter.AUTHORITY_TYPEHASH(),
            LeXcheXMinter.AuthorityData({
                uuid: request.uuid,
                owner: request.owner,
                investorName: request.investorName,
                investorType: request.investorType,
                investorJurisdiction: request.investorJurisdiction,
                investorContact: request.investorContact,
                mintPrice: request.mintPrice,
                expiry: request.expiry,
                paymentToken: request.paymentToken
            }),
            authorityPrivateKey
        );

        // Create an invalid agreement signature
        agreementSignature = CyberAgreementUtils.signAgreementTypedData(
            vm,
            registry.DOMAIN_SEPARATOR(),
            registry.SIGNATUREDATA_TYPEHASH(),
            agreementId,
            legalContractUri,
            globalFields,
            partyFields,
            globalValues,
            partyValues[0],
            user2PrivateKey // Intentionally wrong private key
        );

        // Request should fail
        vm.expectRevert(abi.encodeWithSelector(CyberAgreementRegistry.SignatureVerificationFailed.selector));
        vm.prank(agent);
        lexchexMinter.requestMint(
            request,
            templateId,
            requestSalt,
            globalValues,
            parties,
            partyValues,
            agreementSignature,
            authority,
            authoritySignature
        );
    }

    function testRequestRenewal() public {
        // Mint a token first
        testRequestMint();

        uint256 agentPaymentBalanceBefore = paymentToken.balanceOf(agent);
        uint256 treasuryPaymentBalanceBefore = paymentToken.balanceOf(treasury);

        request = LeXcheXMinter.MintRequest({
            uuid: 2,
            owner: user1,
            investorName: "Test Entity",
            investorType: "LLC",
            investorJurisdiction: "Delaware",
            investorContact: "test@test.com",
            mintPrice: 0,
            expiry: block.timestamp + 2 days, // later than the minted expiry
            paymentToken: address(paymentToken)
        });
        authoritySignature = LeXcheXUtils.signRenewalAuthorizationTypedData(
            vm,
            lexchexMinter.DOMAIN_SEPARATOR(),
            lexchexMinter.RENEWAL_AUTHORITY_TYPEHASH(),
            LeXcheXMinter.AuthorityData({
                uuid: request.uuid,
                owner: request.owner,
                investorName: request.investorName,
                investorType: request.investorType,
                investorJurisdiction: request.investorJurisdiction,
                investorContact: request.investorContact,
                mintPrice: request.mintPrice,
                expiry: request.expiry,
                paymentToken: request.paymentToken
            }),
            authorityPrivateKey,
            0,
            block.timestamp + 1 hours
        );
        // Request should succeed
        vm.expectEmit(true, true, true, true);
        emit LeXcheXMinter.RenewalRequested(user1, 0, agreementId);
        vm.expectEmit(true, true, true, true);
        emit LeXcheXMinter.RenewalCompleted(user1, 0, agreementId);
        vm.prank(agent);
        lexchexMinter.requestRenewal(
            request,
            0,
            block.timestamp + 1 hours,
            authority,
            authoritySignature
        );

        assertEq(lexchex.balanceOf(user1), 1, "user1 should still have one token");
        assertEq(lexchex.ownerOf(0), user1, "token should be owned by user 1");
        assertEq(lexchex.accreditations(0).agreementId, agreementId, "agreement ID should be the same");
        assertEq(agentPaymentBalanceBefore - paymentToken.balanceOf(agent), 0, "payment amount is not correct");
        assertEq(paymentToken.balanceOf(treasury) - treasuryPaymentBalanceBefore, 0, "treasury received amount is not correct");
    }

    function testRequestRenewalExpiredToken() public {
        // Mint a token first
        testRequestMint();

        // Wait until it expires
        vm.warp(lexchex.accreditations(0).expiryDate + 1);
        assertFalse(lexchex.isValid(0));

        uint256 agentPaymentBalanceBefore = paymentToken.balanceOf(agent);
        uint256 treasuryPaymentBalanceBefore = paymentToken.balanceOf(treasury);

        request = LeXcheXMinter.MintRequest({
            uuid: 2,
            owner: user1,
            investorName: "Test Entity",
            investorType: "LLC",
            investorJurisdiction: "Delaware",
            investorContact: "test@test.com",
            mintPrice: 10e6,
            expiry: block.timestamp + 1 days,
            paymentToken: address(paymentToken)
        });
        authoritySignature = LeXcheXUtils.signRenewalAuthorizationTypedData(
            vm,
            lexchexMinter.DOMAIN_SEPARATOR(),
            lexchexMinter.RENEWAL_AUTHORITY_TYPEHASH(),
            LeXcheXMinter.AuthorityData({
                uuid: request.uuid,
                owner: request.owner,
                investorName: request.investorName,
                investorType: request.investorType,
                investorJurisdiction: request.investorJurisdiction,
                investorContact: request.investorContact,
                mintPrice: request.mintPrice,
                expiry: request.expiry,
                paymentToken: request.paymentToken
            }),
            authorityPrivateKey,
            0,
            block.timestamp + 1 hours
        );

        // Request should succeed
        vm.expectEmit(true, true, true, true);
        emit LeXcheXMinter.RenewalRequested(user1, 10e6, agreementId);
        vm.expectEmit(true, true, true, true);
        emit LeXcheXMinter.RenewalCompleted(user1, 0, agreementId);
        vm.prank(agent);
        lexchexMinter.requestRenewal(
            request,
            0,
            block.timestamp + 1 hours,
            authority,
            authoritySignature
        );

        assertEq(lexchex.balanceOf(user1), 1, "user1 should still have one token");
        assertEq(lexchex.ownerOf(0), user1, "token should be owned by user 1");
        assertEq(lexchex.accreditations(0).agreementId, agreementId, "agreement ID should be the same");
        assertEq(lexchex.accreditations(0).expiryDate, block.timestamp + 1 days, "should have a new expiry");
        assertEq(agentPaymentBalanceBefore - paymentToken.balanceOf(agent), 10e6, "payment amount is not correct");
        assertEq(paymentToken.balanceOf(treasury) - treasuryPaymentBalanceBefore, 10e6, "treasury received amount is not correct");
    }

    function testPOC_RequestRenewal_SignatureSubjectMismatchReverts() public {
        // Mint tokenId=0 for user1 first.
        testRequestMint();

        uint256 originalExpiry = lexchex.accreditations(0).expiryDate;

        // Authority signs renewal for user2, not the token owner (user1).
        request = LeXcheXMinter.MintRequest({
            uuid: 999,
            owner: user2,
            investorName: "Different Subject",
            investorType: "DAO",
            investorJurisdiction: "Cayman",
            investorContact: "user2@test.com",
            mintPrice: 0,
            expiry: block.timestamp + 30 days,
            paymentToken: address(paymentToken)
        });

        authoritySignature = LeXcheXUtils.signRenewalAuthorizationTypedData(
            vm,
            lexchexMinter.DOMAIN_SEPARATOR(),
            lexchexMinter.RENEWAL_AUTHORITY_TYPEHASH(),
            LeXcheXMinter.AuthorityData({
                uuid: request.uuid,
                owner: request.owner,
                investorName: request.investorName,
                investorType: request.investorType,
                investorJurisdiction: request.investorJurisdiction,
                investorContact: request.investorContact,
                mintPrice: request.mintPrice,
                expiry: request.expiry,
                paymentToken: request.paymentToken
            }),
            authorityPrivateKey,
            0,
            block.timestamp + 1 hours
        );

        // Renewal must now fail because request.owner does not own tokenId=0.
        vm.expectRevert(abi.encodeWithSelector(LeXcheXMinter.RequestOwnerMismatch.selector));
        vm.prank(agent);
        lexchexMinter.requestRenewal(request, 0, block.timestamp + 1 hours, authority, authoritySignature);

        assertEq(lexchex.ownerOf(0), user1, "token owner is still user1");
        assertEq(lexchex.accreditations(0).expiryDate, originalExpiry, "expiry should remain unchanged");
    }

    function test_RevertIf_RequestRenewalInvalidAuthoritySignature() public {
        // Mint a token first
        testRequestMint();

        request = LeXcheXMinter.MintRequest({
            uuid: 2,
            owner: user1,
            investorName: "Test Entity",
            investorType: "LLC",
            investorJurisdiction: "Delaware",
            investorContact: "test@test.com",
            mintPrice: 10e6,
            expiry: block.timestamp + 1 days,
            paymentToken: address(paymentToken)
        });

        // Create an invalid authority signature
        authoritySignature = LeXcheXUtils.signRenewalAuthorizationTypedData(
            vm,
            lexchexMinter.DOMAIN_SEPARATOR(),
            lexchexMinter.RENEWAL_AUTHORITY_TYPEHASH(),
            LeXcheXMinter.AuthorityData({
                uuid: request.uuid,
                owner: request.owner,
                investorName: request.investorName,
                investorType: request.investorType,
                investorJurisdiction: request.investorJurisdiction,
                investorContact: request.investorContact,
                mintPrice: request.mintPrice,
                expiry: request.expiry,
                paymentToken: request.paymentToken
            }),
            user1PrivateKey, // Intentionally wrong private key
            0,
            block.timestamp + 1 hours
        );

        // Request should fail
        vm.expectRevert(abi.encodeWithSelector(BorgAuth.BorgAuth_NotAuthorized.selector, coreAuth.ADMIN_ROLE(), user1));
        vm.prank(agent);
        lexchexMinter.requestRenewal(
            request,
            0,
            block.timestamp + 1 hours,
            user1, // the signer, who is not an admin
            authoritySignature
        );
    }

    function test_RevertIf_RequestRenewalAccreditationNotExist() public {
        // Note we did not mint the token first

        request = LeXcheXMinter.MintRequest({
            uuid: 2,
            owner: user1,
            investorName: "Test Entity",
            investorType: "LLC",
            investorJurisdiction: "Delaware",
            investorContact: "test@test.com",
            mintPrice: 10e6,
            expiry: block.timestamp + 1 days,
            paymentToken: address(paymentToken)
        });
        authoritySignature = LeXcheXUtils.signRenewalAuthorizationTypedData(
            vm,
            lexchexMinter.DOMAIN_SEPARATOR(),
            lexchexMinter.RENEWAL_AUTHORITY_TYPEHASH(),
            LeXcheXMinter.AuthorityData({
                uuid: request.uuid,
                owner: request.owner,
                investorName: request.investorName,
                investorType: request.investorType,
                investorJurisdiction: request.investorJurisdiction,
                investorContact: request.investorContact,
                mintPrice: request.mintPrice,
                expiry: request.expiry,
                paymentToken: request.paymentToken
            }),
            authorityPrivateKey,
            0,
            block.timestamp + 1 hours
        );

        // Request should fail due to token not exist
        vm.expectRevert(abi.encodeWithSelector(LeXcheXMinter.AccreditationDoesNotExist.selector));
        vm.prank(agent);
        lexchexMinter.requestRenewal(
            request,
            0,
            block.timestamp + 1 hours,
            authority,
            authoritySignature
        );
    }

    function test_RevertIf_RequestRenewalAccreditationVoided() public {
        // Mint a token first, then void it
        testRequestMint();
        vm.prank(owner);
        lexchex.void(0, "test");

        request = LeXcheXMinter.MintRequest({
            uuid: 2,
            owner: user1,
            investorName: "Test Entity",
            investorType: "LLC",
            investorJurisdiction: "Delaware",
            investorContact: "test@test.com",
            mintPrice: 10e6,
            expiry: block.timestamp + 1 days,
            paymentToken: address(paymentToken)
        });
        authoritySignature = LeXcheXUtils.signRenewalAuthorizationTypedData(
            vm,
            lexchexMinter.DOMAIN_SEPARATOR(),
            lexchexMinter.RENEWAL_AUTHORITY_TYPEHASH(),
            LeXcheXMinter.AuthorityData({
                uuid: request.uuid,
                owner: request.owner,
                investorName: request.investorName,
                investorType: request.investorType,
                investorJurisdiction: request.investorJurisdiction,
                investorContact: request.investorContact,
                mintPrice: request.mintPrice,
                expiry: request.expiry,
                paymentToken: request.paymentToken
            }),
            authorityPrivateKey,
            0,
            block.timestamp + 1 hours
        );

        // Request should fail due to voided token
        vm.expectRevert(abi.encodeWithSelector(LeXcheXMinter.AccreditationVoided.selector));
        vm.prank(agent);
        lexchexMinter.requestRenewal(
            request,
            0,
            block.timestamp + 1 hours,
            authority,
            authoritySignature
        );
    }

    function test_RevertIf_RequestMintAuthorityKeyMismatch() public {
        LeXcheXMinter.MintRequest memory r = _baseRequest();
        bytes memory sig = _signAuthority(r, user1PrivateKey);

        vm.expectRevert(LeXcheXMinter.InvalidSignature.selector);
        _requestMint(r, authority, sig);
    }

    function test_RevertIf_RequestMintMalformedAuthoritySignature() public {
        vm.expectRevert(LeXcheXMinter.InvalidSignature.selector);
        _requestMint(_baseRequest(), authority, hex"1234");
    }

    function test_RequestMint_ERC1271Authority() public {
        (address newKey, uint256 newKeyPriv) = makeAddrAndKey("authorityNewKey");
        MigratedAccountLib.migrate(vm, authority, newKey);
        LeXcheXMinter.MintRequest memory r = _baseRequest();

        uint256 tokenId = _requestMint(r, authority, _signAuthority(r, newKeyPriv));
        assertEq(lexchex.ownerOf(tokenId), user1, "token should be owned by user 1");
    }

    function test_RevertIf_RequestMint_ERC1271AuthorityOldKey() public {
        (address newKey,) = makeAddrAndKey("authorityNewKey");
        LeXcheXMinter.MintRequest memory r = _baseRequest();
        bytes memory oldKeySig = _signAuthority(r, authorityPrivateKey);
        MigratedAccountLib.migrate(vm, authority, newKey);

        vm.expectRevert(LeXcheXMinter.InvalidSignature.selector);
        _requestMint(r, authority, oldKeySig);
    }

    function test_RequestMint_SafeAuthority() public {
        SafeTestLib.install(vm);
        address[] memory owners = new address[](3);
        uint256[] memory allKeys = new uint256[](3);
        for (uint256 i = 0; i < 3; i++) {
            (owners[i], allKeys[i]) = makeAddrAndKey(string.concat("safeOwner", vm.toString(i)));
        }
        address safe = SafeTestLib.deploy(owners, 2, 1);
        uint256 adminRole = coreAuth.ADMIN_ROLE();
        LeXcheXMinter.MintRequest memory r = _baseRequest();
        bytes32 digest = LeXcheXUtils.authorizationDigest(
            lexchexMinter.DOMAIN_SEPARATOR(), lexchexMinter.AUTHORITY_TYPEHASH(), _authorityData(r)
        );
        uint256[] memory signers = new uint256[](2);
        (signers[0], signers[1]) = (allKeys[0], allKeys[1]);
        bytes memory sig = SafeTestLib.sign(vm, safe, digest, signers);

        // The Safe is not an admin yet.
        vm.expectRevert(abi.encodeWithSelector(BorgAuth.BorgAuth_NotAuthorized.selector, adminRole, safe));
        _requestMint(r, safe, sig);
        vm.prank(owner);
        coreAuth.updateRole(safe, adminRole);

        signers = new uint256[](1);
        signers[0] = allKeys[0];
        bytes memory tooFew = SafeTestLib.sign(vm, safe, digest, signers);
        vm.expectRevert(LeXcheXMinter.InvalidSignature.selector);
        _requestMint(r, safe, tooFew);

        assertEq(lexchex.ownerOf(_requestMint(r, safe, sig)), user1, "token should be owned by user 1");
    }

    function test_RequestMint_EIP7702Authority() public {
        MigratedAccountLib.delegate7702(vm, authority, address(new MigratedAccount()));
        LeXcheXMinter.MintRequest memory r = _baseRequest();

        uint256 tokenId = _requestMint(r, authority, _signAuthority(r, authorityPrivateKey));
        assertEq(lexchex.ownerOf(tokenId), user1, "token should be owned by user 1");
    }

    function test_RevertIf_RequestRenewalAuthorityKeyMismatch() public {
        testRequestMint();
        LeXcheXMinter.MintRequest memory r = _renewalRequest();
        bytes memory sig = _signRenewal(r, 0, _deadline(), user1PrivateKey);

        vm.expectRevert(LeXcheXMinter.InvalidSignature.selector);
        _requestRenewal(r, 0, _deadline(), sig);
    }

    function test_RequestRenewal_ERC1271Authority() public {
        testRequestMint();
        (address newKey, uint256 newKeyPriv) = makeAddrAndKey("authorityNewKey");
        MigratedAccountLib.migrate(vm, authority, newKey);
        LeXcheXMinter.MintRequest memory r = _renewalRequest();

        _requestRenewal(r, 0, _deadline(), _signRenewal(r, 0, _deadline(), newKeyPriv));
        assertEq(lexchex.accreditations(0).expiryDate, r.expiry, "should have the new expiry");
    }

    function test_AUDIT_MTLX1_17_mintAuthorizationCannotRenew() public {
        LeXcheXMinter.MintRequest memory r = _baseRequest();
        bytes memory mintSig = _signAuthority(r, authorityPrivateKey);
        _requestMint(r, authority, mintSig);

        // Same fields as the mint, later expiry: the mint signature still does not cover a renewal
        r.expiry = block.timestamp + 30 days;
        vm.expectRevert(LeXcheXMinter.InvalidSignature.selector);
        _requestRenewal(r, 0, _deadline(), mintSig);
    }

    function test_AUDIT_MTLX1_17_oldAuthorizationCannotRollBackExpiry() public {
        testRequestMint();
        LeXcheXMinter.MintRequest memory first = _renewalRequest();
        bytes memory firstSig = _signRenewal(first, 0, _deadline(), authorityPrivateKey);
        _requestRenewal(first, 0, _deadline(), firstSig);

        LeXcheXMinter.MintRequest memory second = _renewalRequest();
        second.expiry = block.timestamp + 60 days;
        _requestRenewal(second, 0, _deadline(), _signRenewal(second, 0, _deadline(), authorityPrivateKey));

        vm.expectRevert(LeXcheXMinter.RenewalAuthorizationUsed.selector);
        _requestRenewal(first, 0, _deadline(), firstSig);
        assertEq(lexchex.accreditations(0).expiryDate, second.expiry, "expiry should stay at the later renewal");
    }

    function test_RevertIf_RenewalAuthorizationReused() public {
        testRequestMint();
        uint256 mintedExpiry = lexchex.accreditations(0).expiryDate;
        LeXcheXMinter.MintRequest memory r = _renewalRequest();
        bytes memory sig = _signRenewal(r, 0, _deadline(), authorityPrivateKey);
        _requestRenewal(r, 0, _deadline(), sig);

        // The admin path sets the expiry back, so only the single-use check can stop the replay
        LeXcheXMinter.MintRequest memory back = _renewalRequest();
        back.expiry = mintedExpiry;
        vm.prank(authority);
        lexchexMinter.requestRenewalFor(back, 0);

        vm.expectRevert(LeXcheXMinter.RenewalAuthorizationUsed.selector);
        _requestRenewal(r, 0, _deadline(), sig);
    }

    function test_RevertIf_RenewalAuthorizationForAnotherToken() public {
        testRequestMint();
        // user1 also holds token 1, so the owner check alone does not tell the two tokens apart
        vm.prank(authority);
        uint256 secondToken = lexchexMinter.adminMintFor(_baseRequest());
        assertEq(lexchex.ownerOf(secondToken), user1, "user1 should hold the second token");
        LeXcheXMinter.MintRequest memory r = _renewalRequest();
        bytes memory sigForToken0 = _signRenewal(r, 0, _deadline(), authorityPrivateKey);

        vm.expectRevert(LeXcheXMinter.InvalidSignature.selector);
        _requestRenewal(r, secondToken, _deadline(), sigForToken0);
    }

    function test_RevertIf_RenewalPastDeadline() public {
        testRequestMint();
        LeXcheXMinter.MintRequest memory r = _renewalRequest();
        uint256 deadline = _deadline();
        bytes memory sig = _signRenewal(r, 0, deadline, authorityPrivateKey);
        vm.warp(deadline + 1);

        vm.expectRevert(LeXcheXMinter.RenewalDeadlinePassed.selector);
        _requestRenewal(r, 0, deadline, sig);
    }

    function test_RenewalAtDeadline() public {
        testRequestMint();
        LeXcheXMinter.MintRequest memory r = _renewalRequest();
        uint256 deadline = _deadline();
        bytes memory sig = _signRenewal(r, 0, deadline, authorityPrivateKey);
        vm.warp(deadline);

        _requestRenewal(r, 0, deadline, sig);
        assertEq(lexchex.accreditations(0).expiryDate, r.expiry, "should have the new expiry");
        assertTrue(lexchexMinter.usedRenewalAuthorizations(_renewalDigest(r, 0, deadline)), "should be used");
    }

    function test_RevertIf_RenewalExpiryNotLater() public {
        testRequestMint();
        LeXcheXMinter.MintRequest memory r = _renewalRequest();
        r.expiry = lexchex.accreditations(0).expiryDate;
        bytes memory sig = _signRenewal(r, 0, _deadline(), authorityPrivateKey);

        vm.expectRevert(LeXcheXMinter.ExpiryNotLater.selector);
        _requestRenewal(r, 0, _deadline(), sig);
    }

    function test_RequestRenewalFor_CanSetEarlierExpiry() public {
        testRequestMint();
        LeXcheXMinter.MintRequest memory r = _renewalRequest();
        r.expiry = block.timestamp + 1 hours;

        vm.prank(authority);
        lexchexMinter.requestRenewalFor(r, 0);
        assertEq(lexchex.accreditations(0).expiryDate, r.expiry, "admin path should set the earlier expiry");
    }

    function testSetLexchex() public {
        // Non-owner should not be allowed
        vm.expectRevert(abi.encodeWithSelector(BorgAuth.BorgAuth_NotAuthorized.selector, coreAuth.OWNER_ROLE(), authority));
        vm.prank(authority);
        lexchexMinter.setLexchex(address(0x1));

        // Owner should be allowed
        vm.prank(owner);
        lexchexMinter.setLexchex(address(0x1));
        assertEq(lexchexMinter.lexchex(), address(0x1), "lexchex should've been updated");
    }

    function testSetDealRegistry() public {
        // Non-owner should not be allowed
        vm.expectRevert(abi.encodeWithSelector(BorgAuth.BorgAuth_NotAuthorized.selector, coreAuth.OWNER_ROLE(), authority));
        vm.prank(authority);
        lexchexMinter.setDealRegistry(address(0x1));

        // Owner should be allowed
        vm.prank(owner);
        lexchexMinter.setDealRegistry(address(0x1));
        assertEq(lexchexMinter.dealRegistry(), address(0x1), "dealRegistry should've been updated");
    }

    function testAnotherPaymentToken() public {
        // Prepare funds for agent
        deal(address(paymentToken2), agent, 10e18, true);
        vm.prank(agent);
        paymentToken2.approve(address(lexchexMinter), 10e18);

        // Request mint
        uint256 agentPaymentBalanceBefore = paymentToken2.balanceOf(agent);
        uint256 treasuryPaymentBalanceBefore = paymentToken2.balanceOf(treasury);

        request = LeXcheXMinter.MintRequest({
            uuid: 1,
            owner: user1,
            investorName: "Test Entity",
            investorType: "LLC",
            investorJurisdiction: "Delaware",
            investorContact: "test@test.com",
            mintPrice: 10e18,
            expiry: block.timestamp + 1 days,
            paymentToken: address(paymentToken2)
        });
        authoritySignature = LeXcheXUtils.signAuthorizationTypedData(
            vm,
            lexchexMinter.DOMAIN_SEPARATOR(),
            lexchexMinter.AUTHORITY_TYPEHASH(),
            LeXcheXMinter.AuthorityData({
                uuid: request.uuid,
                owner: request.owner,
                investorName: request.investorName,
                investorType: request.investorType,
                investorJurisdiction: request.investorJurisdiction,
                investorContact: request.investorContact,
                mintPrice: request.mintPrice,
                expiry: request.expiry,
                paymentToken: address(paymentToken2)
            }),
            authorityPrivateKey
        );
        vm.prank(agent);
        lexchexMinter.requestMint(
            request,
            templateId,
            requestSalt,
            globalValues,
            parties,
            partyValues,
            agreementSignature,
            authority,
            authoritySignature
        );
        assertEq(agentPaymentBalanceBefore - paymentToken2.balanceOf(agent), 10e18, "payment amount is not correct");
        assertEq(paymentToken2.balanceOf(treasury) - treasuryPaymentBalanceBefore, 10e18, "treasury received amount is not correct");
    }

    function testSetTreasury() public {
        // Non-owner should not be allowed
        vm.expectRevert(abi.encodeWithSelector(BorgAuth.BorgAuth_NotAuthorized.selector, coreAuth.OWNER_ROLE(), authority));
        vm.prank(authority);
        lexchexMinter.setTreasury(address(0x1));

        // Owner should be allowed
        vm.prank(owner);
        lexchexMinter.setTreasury(address(0x1));
        assertEq(lexchexMinter.treasury(), address(0x1), "treasury should've been updated");
    }

    function testUpgradeLeXcheX() public {
        // Deploy new implementation
        address newImplementation = address(new LeXcheXMinter());

        // Upgrade to new implementation without initialization data

        // Non-owner should not be able to upgrade it
        vm.expectRevert(abi.encodeWithSelector(BorgAuth.BorgAuth_NotAuthorized.selector, coreAuth.OWNER_ROLE(), authority));
        vm.prank(authority);
        lexchexMinter.upgradeToAndCall(newImplementation, "");

        // Owner should be able to upgrade it
        vm.prank(owner);
        lexchexMinter.upgradeToAndCall(newImplementation, "");
        assertEq(address(lexchexMinter).getErc1967Implementation(), newImplementation);

        // Verify requestMint() should still work
        testRequestMint();
    }

    function _baseRequest() private view returns (LeXcheXMinter.MintRequest memory) {
        return LeXcheXMinter.MintRequest({
            uuid: 1,
            owner: user1,
            investorName: "Test Entity",
            investorType: "LLC",
            investorJurisdiction: "Delaware",
            investorContact: "test@test.com",
            mintPrice: 10e6,
            expiry: block.timestamp + 1 days,
            paymentToken: address(paymentToken)
        });
    }

    /// @dev A renewal of token 0 to a later expiry than `testRequestMint` gives it.
    function _renewalRequest() private view returns (LeXcheXMinter.MintRequest memory r) {
        r = _baseRequest();
        r.uuid = 2;
        r.mintPrice = 0;
        r.expiry = block.timestamp + 30 days;
    }

    function _signAuthority(LeXcheXMinter.MintRequest memory r, uint256 key) private view returns (bytes memory) {
        return LeXcheXUtils.signAuthorizationTypedData(
            vm,
            lexchexMinter.DOMAIN_SEPARATOR(),
            lexchexMinter.AUTHORITY_TYPEHASH(),
            LeXcheXMinter.AuthorityData({
                uuid: r.uuid,
                owner: r.owner,
                investorName: r.investorName,
                investorType: r.investorType,
                investorJurisdiction: r.investorJurisdiction,
                investorContact: r.investorContact,
                mintPrice: r.mintPrice,
                expiry: r.expiry,
                paymentToken: r.paymentToken
            }),
            key
        );
    }

    function _requestMint(LeXcheXMinter.MintRequest memory r, address auth_, bytes memory sig)
        private
        returns (uint256 tokenId)
    {
        vm.prank(agent);
        (, tokenId) = lexchexMinter.requestMint(
            r, templateId, requestSalt, globalValues, parties, partyValues, agreementSignature, auth_, sig
        );
    }

    function _deadline() private view returns (uint256) {
        return block.timestamp + 1 hours;
    }

    function _signRenewal(LeXcheXMinter.MintRequest memory r, uint256 tokenId, uint256 deadline, uint256 key)
        private
        view
        returns (bytes memory)
    {
        return LeXcheXUtils.signRenewalAuthorizationTypedData(
            vm,
            lexchexMinter.DOMAIN_SEPARATOR(),
            lexchexMinter.RENEWAL_AUTHORITY_TYPEHASH(),
            _authorityData(r),
            key,
            tokenId,
            deadline
        );
    }

    function _renewalDigest(LeXcheXMinter.MintRequest memory r, uint256 tokenId, uint256 deadline)
        private
        view
        returns (bytes32)
    {
        bytes32 structHash = keccak256(
            abi.encode(
                lexchexMinter.RENEWAL_AUTHORITY_TYPEHASH(),
                tokenId,
                r.uuid,
                r.owner,
                keccak256(bytes(r.investorName)),
                keccak256(bytes(r.investorType)),
                keccak256(bytes(r.investorJurisdiction)),
                keccak256(bytes(r.investorContact)),
                r.mintPrice,
                r.expiry,
                r.paymentToken,
                deadline
            )
        );
        return keccak256(abi.encodePacked("\x19\x01", lexchexMinter.DOMAIN_SEPARATOR(), structHash));
    }

    function _authorityData(LeXcheXMinter.MintRequest memory r)
        private
        pure
        returns (LeXcheXMinter.AuthorityData memory)
    {
        return LeXcheXMinter.AuthorityData({
            uuid: r.uuid,
            owner: r.owner,
            investorName: r.investorName,
            investorType: r.investorType,
            investorJurisdiction: r.investorJurisdiction,
            investorContact: r.investorContact,
            mintPrice: r.mintPrice,
            expiry: r.expiry,
            paymentToken: r.paymentToken
        });
    }

    function _requestRenewal(LeXcheXMinter.MintRequest memory r, uint256 tokenId, uint256 deadline, bytes memory sig)
        private
    {
        vm.prank(agent);
        lexchexMinter.requestRenewal(r, tokenId, deadline, authority, sig);
    }
}
