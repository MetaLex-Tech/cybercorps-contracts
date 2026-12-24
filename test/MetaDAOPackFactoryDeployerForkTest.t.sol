// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import {MetaDAOPackFactoryDeployer} from "../script/MetaDAOPackFactoryDeployer.sol";
import {DeployMetaDAOPackFactoryScript} from "../script/deploy-metadao-pack-factory.s.sol";
import {MetaDAOPack, MetaDAOPackTemplates} from "../script/libs/MetaDAOPackTemplates.sol";
import {CyberAgreementRegistry} from "../src/CyberAgreementRegistry.sol";
import {MetaDAOFactory} from "../src/MetaDAOFactory.sol";
import {BorgAuth} from "../src/libs/auth.sol";
import {Test} from "forge-std/Test.sol";

/// @notice Fork acceptance for the pack factory deployer on Base Sepolia and Base:
///   the proxy, wiring, officer, roles and templates, and each refusal. The packs
///   here are fictional.
abstract contract MetaDAOPackFactoryDeployerForkTest is Test {
    address internal constant STANDARD_FACTORY = 0x734aE2b36f663D0F4233Ce4a02c13b5EB8ec959D;
    address internal constant IMPLEMENTATION = 0xD7F065826ba6dd793E8aE46B4c2F9334Fa80adbb;
    address internal constant REGISTRY = 0xa9E808B8eCBB60Bb19abF026B5b863215BC4c134;
    address internal constant BASE_CORP_PAYABLE = 0x59026c9A3871505c8E5fb0B021e274a0B28547F6;
    bytes32 internal constant IMPLEMENTATION_SLOT = 0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc;

    MetaDAOFactory internal standard = MetaDAOFactory(STANDARD_FACTORY);
    address internal wallet = makeAddr("wallet");

    function _forkUrl() internal view virtual returns (string memory);
    function _issuanceManagerFactory() internal view virtual returns (address);
    function _roundManagerFactory() internal view virtual returns (address);

    function setUp() public {
        vm.createSelectFork(_forkUrl());
        vm.deal(wallet, 1 ether);
    }

    function _pack() internal pure returns (MetaDAOPack memory pack) {
        pack.segCoTitle = "Fictional pack for a fork test - SegCo combined";
        pack.segCoUri = "ipfs://bafybeifictionalsegcofictionalsegcofictionalsegcofictionals";
        pack.boardConsentTitle = "Fictional pack for a fork test - Board consent";
        pack.boardConsentUri = "ipfs://bafybeifictionalboardfictionalboardfictionalboardfictional";
        pack.globalFields = new string[](15);
        for (uint256 i = 0; i < 15; i++) {
            pack.globalFields[i] = string.concat("field", vm.toString(i));
        }
    }

    function _assertDeployment(MetaDAOPackFactoryDeployer d, MetaDAOPack memory pack, address deployedBy)
        internal
        view
    {
        MetaDAOFactory f = MetaDAOFactory(d.factory());
        assertEq(address(uint160(uint256(vm.load(d.factory(), IMPLEMENTATION_SLOT)))), IMPLEMENTATION, "implementation");
        assertEq(address(f.AUTH()), d.auth(), "auth");
        assertTrue(d.auth() != address(standard.AUTH()), "fresh auth");
        assertEq(f.registryAddress(), REGISTRY, "registry");
        assertEq(f.issuanceManagerFactory(), _issuanceManagerFactory(), "issuance manager factory");
        assertEq(f.roundManagerFactory(), _roundManagerFactory(), "round manager factory");
        assertEq(f.cyberCorpSingleFactory(), standard.cyberCorpSingleFactory(), "single factory");
        assertEq(f.dealManagerFactory(), standard.dealManagerFactory(), "deal manager factory");
        assertEq(f.uriBuilder(), standard.uriBuilder(), "uri builder");
        assertEq(f.stable(), standard.stable(), "stable");
        _assertOfficerAndRoles(d, f, deployedBy);
        _assertTemplate(pack.segCoTitle, pack.segCoUri, pack.globalFields);
        _assertTemplate(pack.boardConsentTitle, pack.boardConsentUri, pack.globalFields);
        assertFalse(CyberAgreementRegistry(REGISTRY).isLegacyEscrowFinalizer(d.factory()), "not allowlisted yet");
    }

    function _assertOfficerAndRoles(MetaDAOPackFactoryDeployer d, MetaDAOFactory f, address deployedBy) private view {
        (address eoa, string memory name, string memory contact, string memory title) = f.metaDAOOfficer();
        (address sEoa, string memory sName, string memory sContact, string memory sTitle) = standard.metaDAOOfficer();
        assertEq(abi.encode(eoa, name, contact, title), abi.encode(sEoa, sName, sContact, sTitle), "officer record");
        assertEq(f.metaDAOSignatureHash().length, 0, "no escrow bytes yet");
        BorgAuth a = BorgAuth(d.auth());
        uint256 owner = a.OWNER_ROLE();
        assertEq(a.userRoles(eoa), owner, "officer owns");
        assertEq(a.userRoles(deployedBy), owner, "deploying wallet owns until revoked");
        assertEq(a.userRoles(BASE_CORP_PAYABLE), block.chainid == 8453 ? owner : 0, "corp payable owns on Base only");
        assertEq(a.userRoles(address(d)), 0, "deployer contract dropped its role");
        assertEq(d.deployedBy(), deployedBy, "deployedBy");
    }

    function _assertTemplate(string memory title, string memory uri, string[] memory globalFields) private view {
        (string memory rUri, string memory rTitle, string[] memory rGlobal, string[] memory rParty) =
            CyberAgreementRegistry(REGISTRY).getTemplateDetails(keccak256(bytes(title)));
        assertEq(rUri, uri, "uri");
        assertEq(rTitle, title, "title");
        assertEq(rGlobal, globalFields, "global fields, in order");
        assertEq(rParty.length, 2, "party fields");
        assertEq(rParty[0], "name");
        assertEq(rParty[1], "contactDetails");
    }

    function _deploy(MetaDAOPack memory pack) internal returns (MetaDAOPackFactoryDeployer) {
        vm.prank(wallet);
        return new MetaDAOPackFactoryDeployer(pack);
    }

    function test_deploysThePackFactory() public {
        MetaDAOPack memory pack = _pack();
        _assertDeployment(_deploy(pack), pack, wallet);
    }

    function test_scriptDecodesTheArgumentAndDeploysTheSame() public {
        MetaDAOPack memory pack = _pack();
        vm.deal(DEFAULT_SENDER, 1 ether);
        MetaDAOPackFactoryDeployer d = new DeployMetaDAOPackFactoryScript().run(abi.encode(pack));
        _assertDeployment(d, pack, DEFAULT_SENDER);
    }

    function test_threePacksGetThreeProxiesAndThreeAuths() public {
        MetaDAOPackFactoryDeployer[3] memory d;
        for (uint256 i = 0; i < 3; i++) {
            MetaDAOPack memory pack = _pack();
            pack.segCoTitle = string.concat(pack.segCoTitle, vm.toString(i));
            pack.boardConsentTitle = string.concat(pack.boardConsentTitle, vm.toString(i));
            d[i] = _deploy(pack);
            _assertDeployment(d[i], pack, wallet);
        }
        assertTrue(d[0].factory() != d[1].factory() && d[1].factory() != d[2].factory());
        assertTrue(d[0].auth() != d[1].auth() && d[1].auth() != d[2].auth());
    }

    function test_reusesAnIdenticalRegistration() public {
        MetaDAOPack memory pack = _pack();
        _deploy(pack);
        _assertDeployment(_deploy(pack), pack, wallet);
    }

    function test_refusesATakenTitle() public {
        MetaDAOPack memory pack = _pack();
        bytes32 id = keccak256(bytes(pack.boardConsentTitle));
        CyberAgreementRegistry(REGISTRY)
            .createTemplate(
                id,
                pack.boardConsentTitle,
                "ipfs://another-document",
                pack.globalFields,
                MetaDAOPackTemplates.partyFields()
            );
        vm.expectRevert(abi.encodeWithSelector(MetaDAOPackTemplates.TemplateSchemaMismatch.selector, id));
        _deploy(pack);
        // The whole deployment reverted, so the first template is not registered.
        (string memory uri,) = CyberAgreementRegistry(REGISTRY).templates(keccak256(bytes(pack.segCoTitle)));
        assertEq(bytes(uri).length, 0);
    }

    function test_refusesARegistrationWithReorderedFields() public {
        MetaDAOPack memory pack = _pack();
        _deploy(pack);
        (pack.globalFields[0], pack.globalFields[1]) = (pack.globalFields[1], pack.globalFields[0]);
        vm.expectRevert(
            abi.encodeWithSelector(
                MetaDAOPackTemplates.TemplateSchemaMismatch.selector, keccak256(bytes(pack.segCoTitle))
            )
        );
        _deploy(pack);
    }

    function test_refusesAnIncompletePack() public {
        MetaDAOPack memory pack = _pack();
        pack.boardConsentTitle = "";
        _expectInvalid(pack, "blank title");
        pack = _pack();
        pack.boardConsentTitle = pack.segCoTitle;
        _expectInvalid(pack, "same title twice");
        pack = _pack();
        pack.segCoUri = "";
        _expectInvalid(pack, "URI is not ipfs://<cid>");
        pack.segCoUri = "https://example.com/bafybeifictionalsegcofictionalsegcofictional";
        _expectInvalid(pack, "URI is not ipfs://<cid>");
        pack.segCoUri = pack.boardConsentUri;
        _expectInvalid(pack, "same URI twice");
        pack = _pack();
        pack.globalFields[3] = pack.globalFields[14];
        _expectInvalid(pack, "same global field twice");
        pack.globalFields[3] = "";
        _expectInvalid(pack, "blank global field");
        pack.globalFields = new string[](0);
        _expectInvalid(pack, "no global fields");
    }

    function _expectInvalid(MetaDAOPack memory pack, string memory reason) private {
        vm.expectRevert(abi.encodeWithSelector(MetaDAOPackTemplates.InvalidPack.selector, reason));
        _deploy(pack);
    }

    function test_refusesAnotherChain() public {
        MetaDAOPack memory pack = _pack();
        vm.chainId(1);
        vm.expectRevert("deploy on Base or Base Sepolia");
        _deploy(pack);
    }

    function test_refusesAChangedImplementation() public {
        MetaDAOPack memory pack = _pack();
        vm.etch(IMPLEMENTATION, hex"00");
        vm.expectRevert("implementation code hash drift");
        _deploy(pack);
    }
}

contract MetaDAOPackFactoryDeployerBaseSepoliaForkTest is MetaDAOPackFactoryDeployerForkTest {
    function _forkUrl() internal view override returns (string memory) {
        return vm.envOr("BASE_SEPOLIA_FORK_URL", string("base_sepolia"));
    }

    function _issuanceManagerFactory() internal pure override returns (address) {
        return 0xbbD386D237f3b407E6511A52488850b1Da0cCad2;
    }

    function _roundManagerFactory() internal pure override returns (address) {
        return 0x9E2A3a07711Ce4b5A2F4D62a5c8f8B5307Af9C34;
    }
}

contract MetaDAOPackFactoryDeployerBaseForkTest is MetaDAOPackFactoryDeployerForkTest {
    function _forkUrl() internal view override returns (string memory) {
        return vm.envOr("BASE_FORK_URL", string("base"));
    }

    function _issuanceManagerFactory() internal view override returns (address) {
        return standard.issuanceManagerFactory();
    }

    function _roundManagerFactory() internal view override returns (address) {
        return standard.roundManagerFactory();
    }
}
