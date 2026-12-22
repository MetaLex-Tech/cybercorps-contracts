// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {CyberCertData} from "../CyberCorpConstants.sol";
import "../interfaces/ICorporateGovernance.sol";
import {ILedgerEntryToken} from "../interfaces/ILedgerEntryToken.sol";
import {IssuanceManagerStorage as IM} from "../storage/IssuanceManagerStorage.sol";

import {Create2} from "openzeppelin-contracts/utils/Create2.sol";

/// @dev Explicit, one-use routes for the legacy printer creation ABI. An enum is never a legal series ID.
library PrinterRegistration {
    error GovernanceRequired();

    event PrinterAuthorized(
        bytes32 indexed key, address indexed creator, uint128 classId, uint128 seriesId, uint64 deadline
    );

    function authorize(
        address creator,
        CyberCertData memory p,
        uint128 c,
        uint128 series,
        uint64 deadline,
        uint256 epoch
    ) external {
        IM.IssuanceManagerData storage s = IM.issuanceManagerStorage();
        IGovernedCompany company = IGovernedCompany(s.CORP);
        if (
            creator == address(0) || (creator != company.roundManager() && creator != company.dealManager()) || c == 0
                || c > s.securityClassCount || s.securityClasses[c].classType != p.securityClass
                || msg.sender != company.governanceManager() || !company.governanceActive()
        ) revert GovernanceRequired();
        bytes32 key = keccak256(abi.encode(creator, p));
        s.approvals[key] = IM.PrinterApproval(c, series, deadline, epoch);
        emit PrinterAuthorized(key, creator, c, series, deadline);
    }

    function create(CyberCertData memory p, uint256 c, uint256 series) external returns (address printer) {
        IM.IssuanceManagerData storage s = IM.issuanceManagerStorage();
        address cm = s.capitalizationManager;
        if (cm != address(0) && c == 0 && IGovernedCompany(s.CORP).formationPending()) revert GovernanceRequired();
        if (c == 0 && cm != address(0) && ICapitalizationHook(cm).active()) {
            bytes32 key = keccak256(abi.encode(msg.sender, p));
            IM.PrinterApproval memory permission = s.approvals[key];
            if (
                permission.classId == 0 || permission.deadline < block.timestamp
                    || permission.epoch != IGovernanceCheckpoints(ICapitalizationHook(cm).governance()).governanceEpoch()
            ) {
                revert GovernanceRequired();
            }
            delete s.approvals[key];
            c = permission.classId;
            series = permission.seriesId;
        }
        if (c == 0) c = IM._getOrCreateClassId(p.securityClass);
        bytes32 salt = keccak256(abi.encodePacked(s.printers.length, address(this)));
        printer = Create2.deploy(0, salt, IM._getBytecodeCertPrinter());
        IM.addPrinter(printer);
        ILedgerEntryToken(printer).initialize(
            p.defaultLegend,
            p.name,
            p.symbol,
            p.uri,
            address(this),
            p.securityClass,
            p.securitySeries,
            p.extension,
            p.seriesData
        );
        s.printerClassIds[printer] = c;
        emit IM.PrinterClassAssigned(printer, c);
        emit IM.CertPrinterCreated(
            printer, s.CORP, p.defaultLegend, p.name, p.symbol, p.securityClass, p.securitySeries, p.uri
        );
        if (cm != address(0)) {
            ++s.inventoryVersion;
            IGovernedPrinter(printer).setCapitalizationManager(cm);
            ICapitalizationHook(cm).registerPrinter(printer, c, series);
        }
    }
}
