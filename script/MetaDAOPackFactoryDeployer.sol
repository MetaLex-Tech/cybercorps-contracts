// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import {CompanyOfficer} from "../src/CyberCorpConstants.sol";
import {MetaDAOFactory} from "../src/MetaDAOFactory.sol";
import {BorgAuth} from "../src/libs/auth.sol";
import {MetaDAOPack, MetaDAOPackTemplates} from "./libs/MetaDAOPackTemplates.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";

/// @title One-transaction deployer for the MetaDAOFactory proxy of one founder pack
/// @notice `CreditFacilityFactoryDeployer` for any pack: the caller gives the two
///   templates. Deploying this contract from a wallet, in one transaction:
///   1. registers the two templates (an identical registration is reused; anything
///      else at the same id reverts the deployment);
///   2. deploys a fresh BorgAuth and an ERC1967 proxy over the EXISTING
///      MetaDAOFactory implementation;
///   3. copies the officer record and the component factories from the standard
///      factory (Base Sepolia takes the version-5 IssuanceManager and RoundManager
///      factories, as the core CyberCorpFactory does there);
///   4. gives OWNER_ROLE to the officer, to the deploying wallet and, on Base, to
///      the corp payable, then drops its own role.
///   The deploying wallet keeps OWNER_ROLE so that it can store the officer's
///   escrowed signature bytes. Revoke it afterwards with `auth.updateRole(wallet, 0)`
///   from another owner. This contract changes nothing on the standard factory, the
///   registry's settings or any implementation. The registry accepts an escrowed
///   signature from the new proxy only after its owner allowlists the proxy.
contract MetaDAOPackFactoryDeployer {
    address internal constant STANDARD_FACTORY = 0x734aE2b36f663D0F4233Ce4a02c13b5EB8ec959D;
    address internal constant IMPLEMENTATION = 0xD7F065826ba6dd793E8aE46B4c2F9334Fa80adbb;
    bytes32 internal constant IMPLEMENTATION_CODE_HASH =
        0x1ddb5db8ff71397e1aef7db13fb00ea0a1dfa76be83975a100071c3bf9f8c5d8;
    address internal constant BASE_SEPOLIA_ISSUANCE_MANAGER_FACTORY_V5 = 0xbbD386D237f3b407E6511A52488850b1Da0cCad2;
    address internal constant BASE_SEPOLIA_ROUND_MANAGER_FACTORY_V5 = 0x9E2A3a07711Ce4b5A2F4D62a5c8f8B5307Af9C34;
    address internal constant BASE_CORP_PAYABLE = 0x59026c9A3871505c8E5fb0B021e274a0B28547F6;

    address public immutable factory;
    address public immutable auth;
    address public immutable deployedBy;

    event MetaDAOPackFactoryDeployed(
        address indexed factory,
        address indexed auth,
        address indexed deployedBy,
        bytes32 segCoTemplateId,
        bytes32 boardConsentTemplateId
    );

    constructor(MetaDAOPack memory pack) {
        require(block.chainid == 8453 || block.chainid == 84532, "deploy on Base or Base Sepolia");
        require(IMPLEMENTATION.codehash == IMPLEMENTATION_CODE_HASH, "implementation code hash drift");

        MetaDAOFactory standard = MetaDAOFactory(STANDARD_FACTORY);
        (address officerEoa, string memory officerName, string memory officerContact, string memory officerTitle) =
            standard.metaDAOOfficer();
        require(officerEoa != address(0), "standard factory has no officer");

        MetaDAOPackTemplates.ensureBoth(standard.registryAddress(), pack);

        BorgAuth newAuth = new BorgAuth(address(this));
        MetaDAOFactory newFactory = _deployProxy(standard, address(newAuth));
        newFactory.setMetaDAOOfficer(
            CompanyOfficer({eoa: officerEoa, name: officerName, contact: officerContact, title: officerTitle})
        );

        uint256 ownerRole = newAuth.OWNER_ROLE();
        newAuth.updateRole(officerEoa, ownerRole);
        if (block.chainid == 8453) newAuth.updateRole(BASE_CORP_PAYABLE, ownerRole);
        newAuth.updateRole(msg.sender, ownerRole);
        newAuth.updateRole(address(this), 0);

        factory = address(newFactory);
        auth = address(newAuth);
        deployedBy = msg.sender;
        emit MetaDAOPackFactoryDeployed(
            address(newFactory),
            address(newAuth),
            msg.sender,
            MetaDAOPackTemplates.id(pack.segCoTitle),
            MetaDAOPackTemplates.id(pack.boardConsentTitle)
        );
    }

    function _deployProxy(MetaDAOFactory standard, address newAuth) private returns (MetaDAOFactory) {
        bool sepolia = block.chainid == 84532;
        bytes memory init = abi.encodeCall(
            MetaDAOFactory.initialize,
            (
                newAuth,
                standard.registryAddress(),
                sepolia ? BASE_SEPOLIA_ISSUANCE_MANAGER_FACTORY_V5 : standard.issuanceManagerFactory(),
                standard.cyberCorpSingleFactory(),
                standard.dealManagerFactory(),
                sepolia ? BASE_SEPOLIA_ROUND_MANAGER_FACTORY_V5 : standard.roundManagerFactory(),
                standard.uriBuilder(),
                standard.stable()
            )
        );
        return MetaDAOFactory(address(new ERC1967Proxy(IMPLEMENTATION, init)));
    }
}
