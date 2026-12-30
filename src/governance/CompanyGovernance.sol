// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import "../interfaces/ICorporateGovernance.sol";
import {FactoryDeploymentLib} from "../libs/FactoryDeploymentLib.sol";

/// @dev No change to the linear storage layout of existing CyberCorp proxies.
library CompanyGovernance {
    /// @custom:storage-location erc7201:cybercorp.governance
    struct Layout {
        address capitalization;
        address governance;
        address body;
        address incoming;
        address proposer;
        bytes32 configuration;
        bytes32 evidence;
        uint64 deadline;
        uint256 epoch;
        uint256 nonce;
        bytes32 formation;
        address foundingOfficer;
        bytes founders;
        bytes32 offerTerms;
        uint64 offerDeadline;
        uint256 openingPrinters;
        uint256 nominationId;
        address formationFactory;
        bytes32 roundTerms;
    }

    error InvalidSetup();
    error InvalidAcceptance();
    error Unauthorized();

    event ManagersInstalled(address indexed capitalization, address indexed governance);
    event AppointmentProposed(address indexed incoming, bytes32 configuration, bytes32 evidence, uint64 deadline);
    event GoverningBodyChanged(address indexed previous, address indexed current, bytes32 configuration);

    function layout() internal pure returns (Layout storage s) {
        bytes32 slot = keccak256(abi.encode(uint256(keccak256("cybercorp.governance")) - 1)) & ~bytes32(uint256(0xff));
        assembly ("memory-safe") {
            s.slot := slot
        }
    }

    function install(address[2] calldata factories, address[2] calldata references, bytes32 salt) external {
        Layout storage s = layout();
        IGovernedCompany corp = IGovernedCompany(address(this));
        IGovernedIssuance im = IGovernedIssuance(corp.issuanceManager());
        if (s.governance != address(0) || im.CORP() != address(this) || factories[0] == factories[1]) {
            revert InvalidSetup();
        }
        FactoryDeploymentLib.requireNamespaces(factories, salt);
        for (uint256 i; i < 2; ++i) {
            if (IModuleFactory(factories[i]).getRefImplementation() != references[i]) revert InvalidSetup();
        }
        s.capitalization = IModuleFactory(factories[0]).deploy(salt);
        s.governance = IModuleFactory(factories[1]).deploy(salt);
        im.installCapitalization(s.capitalization);
        emit ManagersInstalled(s.capitalization, s.governance);
    }

    function configuration(address incoming, bytes32 evidence, uint64 deadline) internal view returns (bytes32) {
        Layout storage s = layout();
        IGovernedCompany corp = IGovernedCompany(address(this));
        return keccak256(
            abi.encode(
                block.chainid,
                address(this),
                s.capitalization,
                s.governance,
                corp.issuanceManager(),
                corp.dealManager(),
                corp.roundManager(),
                IGovernedIssuance(corp.issuanceManager()).inventoryVersion(),
                ICompanyModule(s.capitalization).setupHash(),
                ICompanyModule(s.governance).setupHash(),
                incoming,
                evidence,
                deadline,
                s.nonce
            )
        );
    }

    function propose(address incoming, bytes32 evidence, uint64 deadline, bytes32 expected) external {
        Layout storage s = layout();
        if (
            s.body != address(0) || incoming == address(0) || evidence == 0 || deadline <= block.timestamp
                || expected != configuration(incoming, evidence, deadline)
        ) revert InvalidSetup();
        s.proposer = msg.sender;
        s.incoming = incoming;
        s.configuration = expected;
        s.evidence = evidence;
        s.deadline = deadline;
        emit AppointmentProposed(incoming, expected, evidence, deadline);
    }

    function nominate(address incoming, uint64 deadline, uint256 epoch, uint256 proposalId) external {
        Layout storage s = layout();
        if (
            msg.sender != s.governance || s.body == address(0) || incoming == address(0) || incoming == s.body
                || deadline <= block.timestamp || proposalId == 0
                || (
                    s.incoming != address(0) && s.deadline >= block.timestamp && s.epoch == epoch
                        && proposalId <= s.nominationId
                )
        ) revert InvalidSetup();
        s.incoming = incoming;
        s.epoch = epoch;
        s.deadline = deadline;
        s.nominationId = proposalId;
        s.configuration =
            keccak256(abi.encode(block.chainid, address(this), s.body, incoming, deadline, epoch, ++s.nonce));
        emit AppointmentProposed(incoming, s.configuration, 0, deadline);
    }

    /// @param acceptor The caller, or a body whose approval formation has already verified
    function accept(address acceptor, bytes32 expected) external {
        Layout storage s = layout();
        IGovernedCompany corp = IGovernedCompany(address(this));
        if (acceptor != s.incoming || block.timestamp > s.deadline || expected != s.configuration) {
            revert InvalidAcceptance();
        }
        if (s.body == address(0)) {
            bool authorized = s.proposer == address(this) || s.formation == 0
                ? corp.isGovernanceConfigurator(s.proposer)
                : corp.isGovernanceOfficer(s.proposer);
            if (!authorized || expected != configuration(acceptor, s.evidence, s.deadline)) {
                revert InvalidAcceptance();
            }
            address issuance = corp.issuanceManager();
            if (IGovernedIssuance(issuance).CORP() != address(this)) revert InvalidSetup();
            if (s.formation == 0 && corp.dealManager() != address(0)) {
                IGovernedEscrow(corp.dealManager()).bindGovernance(s.governance, issuance);
            }
            if (s.formation == 0 && corp.roundManager() != address(0)) {
                IGovernedEscrow(corp.roundManager()).bindGovernance(s.governance, issuance);
            }
            ICompanyModule(s.capitalization).activate();
            ICompanyModule(s.governance).activate();
        } else {
            if (IGovernanceCheckpoints(s.governance).bodyEpoch() != s.epoch) revert InvalidAcceptance();
            IGovernanceCheckpoints(s.governance).rotateBody();
        }
        emit GoverningBodyChanged(s.body, acceptor, expected);
        s.body = acceptor;
        delete s.incoming;
        delete s.deadline;
        delete s.proposer;
        delete s.configuration;
        delete s.nominationId;
    }
}
