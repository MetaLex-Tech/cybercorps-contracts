// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {ICompanyModule} from "../interfaces/ICorporateGovernance.sol";
import {FactoryDeploymentLib, IDeploymentNamespace} from "../libs/FactoryDeploymentLib.sol";
import {Ownable} from "openzeppelin-contracts/access/Ownable.sol";
import {ERC1967Proxy} from "openzeppelin-contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {Create2} from "openzeppelin-contracts/utils/Create2.sol";

/// @dev Initialization is part of CREATE2. Only the company can occupy its deployment namespace.
abstract contract CompanyModuleFactory is Ownable, IDeploymentNamespace {
    address public getRefImplementation;

    event ReferenceChanged(address indexed previous, address indexed current);
    event ModuleDeployed(address indexed company, address indexed module, bytes32 indexed salt);

    error InvalidImplementation();

    constructor(address publisher, address implementation) Ownable(publisher) {
        setReference(implementation);
    }

    function setRefImplementation(address implementation) external onlyOwner {
        setReference(implementation);
    }

    function setReference(address implementation) private {
        if (implementation.code.length == 0) revert InvalidImplementation();
        emit ReferenceChanged(getRefImplementation, implementation);
        getRefImplementation = implementation;
    }

    function deploymentSalt(bytes32 salt, address deployer) public pure returns (bytes32) {
        return FactoryDeploymentLib.deploymentSalt(salt, deployer);
    }

    function _init(address company) private pure returns (bytes memory) {
        return abi.encodeCall(ICompanyModule.initialize, (company));
    }

    function predict(bytes32 salt, address company) external view returns (address) {
        bytes32 codeHash = keccak256(
            abi.encodePacked(type(ERC1967Proxy).creationCode, abi.encode(getRefImplementation, _init(company)))
        );
        return Create2.computeAddress(deploymentSalt(salt, company), codeHash);
    }

    function deploy(bytes32 salt) external returns (address module) {
        module =
            address(new ERC1967Proxy{salt: deploymentSalt(salt, msg.sender)}(getRefImplementation, _init(msg.sender)));
        emit ModuleDeployed(msg.sender, module, salt);
    }
}

contract CapitalizationManagerFactory is CompanyModuleFactory {
    constructor(address publisher, address implementation) CompanyModuleFactory(publisher, implementation) {}
}

contract GovernanceManagerFactory is CompanyModuleFactory {
    constructor(address publisher, address implementation) CompanyModuleFactory(publisher, implementation) {}
}
