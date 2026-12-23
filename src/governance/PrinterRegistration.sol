// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {CyberCertData, SecurityClass, SecuritySeries} from "../CyberCorpConstants.sol";
import "../interfaces/ICorporateGovernance.sol";
import {ILedgerEntryToken} from "../interfaces/ILedgerEntryToken.sol";
import {IssuanceManagerStorage as IM} from "../storage/IssuanceManagerStorage.sol";

import {Create2} from "openzeppelin-contracts/utils/Create2.sol";

interface IClassLimits {
    function classCaps(uint256 id) external view returns (uint8 status, uint256, uint256, uint256);
    function parentClass(uint256 series) external view returns (uint256);
}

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

    event CertificatesPreapproved(
        bytes32 indexed key,
        uint128 indexed classId,
        uint128 indexed seriesId,
        SecurityClass classType,
        SecuritySeries displaySeries,
        address extension,
        uint32 count,
        uint64 expires
    );
    event PreapprovalUsed(bytes32 indexed key, uint256 indexed classId, uint32 remaining);

    uint8 private constant CAPPED = 2; // CapitalizationManager.Status.Capped
    uint8 private constant PREAPPROVE = 13; // CorporateActions.Kind.PreapproveCertificates

    function _key(SecurityClass classType, SecuritySeries series, address extension) private pure returns (bytes32) {
        return keccak256(abi.encode(classType, series, extension));
    }

    function _capped(address cm, uint256 c) private view returns (bool) {
        (uint8 status,,,) = IClassLimits(cm).classCaps(c);
        return status == CAPPED;
    }

    function preapprove(IM.CertificateMandate calldata m, uint256 epoch) external {
        IM.IssuanceManagerData storage s = IM.issuanceManagerStorage();
        IGovernedCompany company = IGovernedCompany(s.CORP);
        address cm = s.capitalizationManager;
        if (
            msg.sender != company.governanceManager() || !company.governanceActive() || m.classId == 0
                || m.classId > s.securityClassCount || m.count > 32
        ) revert GovernanceRequired();
        // Revocation stays possible after the class has changed.
        if (
            m.count != 0
                && (
                    s.securityClasses[m.classId].classType != m.classType || m.expires <= block.timestamp
                        || !_capped(cm, m.classId) || (m.seriesId != 0 && IClassLimits(cm).parentClass(m.seriesId) != m.classId)
                )
        ) revert GovernanceRequired();
        bytes32 key = _key(m.classType, m.displaySeries, m.extension);
        s.allowances[key] = IM.CertificateAllowance(m.classId, m.seriesId, m.count, m.expires, epoch);
        emit CertificatesPreapproved(
            key, m.classId, m.seriesId, m.classType, m.displaySeries, m.extension, m.count, m.expires
        );
    }

    /// @dev Only the round manager, which requires an officer's signature over the exact new terms.
    function _useAllowance(IM.IssuanceManagerData storage s, CyberCertData memory p, address cm)
        private
        returns (uint256, uint256)
    {
        bytes32 key = _key(p.securityClass, p.securitySeries, p.extension);
        IM.CertificateAllowance storage a = s.allowances[key];
        if (
            a.remaining == 0 || a.expires < block.timestamp || msg.sender != IGovernedCompany(s.CORP).roundManager()
                || !_capped(cm, a.classId)
                || a.epoch
                    != IGovernanceCheckpoints(ICapitalizationHook(cm).governance()).authorizationEpoch(PREAPPROVE, a.classId, 0)
        ) revert GovernanceRequired();
        emit PreapprovalUsed(key, a.classId, --a.remaining);
        return (a.classId, a.seriesId);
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
                (c, series) = _useAllowance(s, p, cm);
            } else {
                delete s.approvals[key];
                c = permission.classId;
                series = permission.seriesId;
            }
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
