// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {IGovernedCompany, IModuleFactory} from "../interfaces/ICorporateGovernance.sol";
import {UUPSUpgradeable} from "openzeppelin-contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";

/// @notice Company-specific UUPS implementation. The factory publishes references, never approvals.
abstract contract CompanyModule is UUPSUpgradeable {
    error Unauthorized();
    error InvalidConfiguration();
    error InvalidReference();
    error Inactive();

    IGovernedCompany public company;
    address public upgradeFactory;
    bool public active;
    bytes32 public setupHash;

    constructor() {
        _disableInitializers();
    }

    function initialize(address issuer) external initializer {
        if (issuer.code.length == 0) revert InvalidConfiguration();
        company = IGovernedCompany(issuer);
        upgradeFactory = msg.sender;
        setupHash = keccak256(abi.encode(block.chainid, address(this), issuer, msg.sender, _getImplementationAddress()));
        __UUPSUpgradeable_init();
        _initializeModule();
    }

    function _getImplementationAddress() private view returns (address) {
        return IModuleFactory(upgradeFactory).getRefImplementation();
    }

    modifier configuring() {
        if (active || !company.isGovernanceConfigurator(msg.sender)) revert Unauthorized();
        _commitSetup();
        _;
    }

    function _commitSetup() internal {
        setupHash = keccak256(abi.encode(setupHash, msg.sender, msg.data));
    }

    modifier onlyCompany() {
        if (msg.sender != address(company)) revert Unauthorized();
        _;
    }

    function activate() external onlyCompany {
        if (active) revert InvalidConfiguration();
        _activate();
        active = true;
    }

    function _initializeModule() internal virtual {}

    function _activate() internal virtual;

    function _authorizeUpgrade(address implementation) internal view override {
        if (!active || msg.sender != company.governanceManager()) revert Unauthorized();
        if (implementation != _getImplementationAddress()) revert InvalidReference();
    }
}
