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

import "./libs/auth.sol";
import "./interfaces/ICorporateGovernance.sol";
import {PrinterRegistration} from "./governance/PrinterRegistration.sol";
import {SplitLedger} from "./governance/SplitLedger.sol";
import "openzeppelin-contracts/proxy/beacon/UpgradeableBeacon.sol";
import "openzeppelin-contracts-upgradeable/proxy/utils/Initializable.sol";
import "openzeppelin-contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import "./interfaces/ITransferRestrictionHook.sol";

import "./interfaces/ICertificateConverter.sol";
import "./interfaces/IIssuanceManagerFactory.sol";
import "./storage/IssuanceManagerStorage.sol";
import "./interfaces/IIssuanceManager.sol";

/// @title IssuanceManager
/// @notice Manages the issuance and lifecycle of digital certificates representing securities and more
/// @dev Implements UUPS upgradeable pattern and BorgAuth access control
contract IssuanceManager is Initializable, BorgAuthACL, UUPSUpgradeable, IIssuanceManager {
    string public constant DEPLOY_VERSION = "5"; // For version-tracking on all deployment and future upgrades

    // IssuanceManager errors
    error CompanyDetailsNotSet();
    error SignatureRequired();
    error TokenProxyNotFound();
    error NotSAFEToken();
    error NotUpgradeFactory();
    error ScripifiedCertNotAllowed();
    error ConditionCheckFailed();
    error NotRefImplementation();
    error InvalidScripRatio();
    error ScripOutstanding();
    error ScripToCertMinimumNotMet();
    error ScripifyNotWhitelisted();
    error RecertificationApprovalRequired();
    error InvalidInvestor();
    error InvalidInvestorName();

    event UriBuilderUpdated(address indexed uriBuilder, address indexed oldUriBuilder);
    event ScripifyWhitelistEnabledSet(address indexed certAddress, bool enabled);
    event ScripifyWhitelistUpdated(
        address indexed certAddress,
        uint256 indexed id,
        bool isWhitelisted
    );
    event CyberScripDeployed(
        address indexed certPrinterAddress,
        address indexed cyberScripAddress,
        uint256 scripRatioNumerator,
        uint256 scripRatioDenominator,
        bool enableForceTransfer,
        bool enableForceBurn,
        bool enableFreeze
    );
    event RecertificationApprovalSet(
        address indexed certAddress,
        address indexed investor,
        string investorName
    );
    event RecertificationApprovalCleared(
        address indexed certAddress,
        address indexed investor
    );

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    /// @notice Initializes the IssuanceManager contract
    /// @param _auth Address of the BorgAuth contract
    /// @param _CORP Address of the CyberCorp contract
    /// @param _uriBuilder Address of the json URI builder contract for certificate metadata
    /// @param _upgradeFactory Address of the factory (for upgrading purposes)
    function initialize(
        address _auth,
        address _CORP,
        address _uriBuilder,
        address _upgradeFactory
    ) external initializer {
        __BorgAuthACL_init(_auth);

        // Create beacons for LedgerEntryToken and CyberScrip
        // Unlike IssuanceManager which is individually upgradeable, LedgerEntryToken and CyberScrip deployments are
        // beacon proxies because they are managed by the same company owner and are expected to
        // share the same implementation or upgraded to a new version all at the same time.
        // Maintenance-wise, since IssuanceManager itself is upgradeable, we don't need to worry about beacon ownership transfers
        // Delegated to IssuanceManagerStorage to keep this contract under the EIP-170 size limit.
        IssuanceManagerStorage.executeInitialize(
            _upgradeFactory,
            _CORP,
            _uriBuilder
        );
    }

    modifier onlyUpgradeFactory() {
        // Allow explicitly configured upgrade factory OR contract owner
        if (msg.sender != IssuanceManagerStorage.getUpgradeFactory()) {
            // Check owner via BorgAuth
            try AUTH.onlyRole(AUTH.OWNER_ROLE(), msg.sender) {
                _;
                return;
            } catch {
                revert NotUpgradeFactory();
            }
        }
        _;
    }

    /// @dev Restricts execution to contract itself or AUTH.OWNER_ROLE callers. Body in a shared private helper
    /// (not inlined per call site) to keep this contract under the EIP-170 size limit.
    function _requireOwnerOrSelf() private view {
        if (msg.sender != address(this)) {
            AUTH.onlyRole(AUTH.OWNER_ROLE(), msg.sender);
        }
    }

    modifier onlyOwnerOrSelf() {
        _requireOwnerOrSelf();
        _;
    }

    error GovernanceRequired();
    error InvalidBinding();

    modifier onlyCorporateAuthority() {
        _requireCorporateAuthority();
        _;
    }

    function _requireCorporateAuthority() private view {
        address cm = IssuanceManagerStorage.issuanceManagerStorage().capitalizationManager;
        if (cm != address(0) && IGovernedCompany(IssuanceManagerStorage.issuanceManagerStorage().CORP).formationPending()) {
            if (msg.sender != IssuanceManagerStorage.issuanceManagerStorage().CORP) revert GovernanceRequired();
        } else if (cm != address(0) && ICapitalizationHook(cm).active()) {
            if (msg.sender != ICapitalizationHook(cm).governance()) revert GovernanceRequired();
        } else {
            AUTH.onlyRole(AUTH.OWNER_ROLE(), msg.sender);
        }
    }

    function printersLength() external view returns (uint256) {
        return IssuanceManagerStorage.getPrinters().length;
    }

    function inventoryVersion() external view returns (uint256) {
        return IssuanceManagerStorage.issuanceManagerStorage().inventoryVersion;
    }

    function installCapitalization(address manager) external {
        IssuanceManagerStorage.IssuanceManagerData storage s = IssuanceManagerStorage.issuanceManagerStorage();
        if (msg.sender != s.CORP || manager == address(0) || s.capitalizationManager != address(0)
            || IGovernedCompany(s.CORP).capitalizationManager() != manager) revert InvalidBinding();
        s.capitalizationManager = manager;
    }

    function attachPrinter(address printer, uint256 seriesId) external {
        IssuanceManagerStorage.IssuanceManagerData storage s = IssuanceManagerStorage.issuanceManagerStorage();
        if (msg.sender != s.capitalizationManager || ILedgerEntryToken(printer).issuanceManager() != address(this)) {
            revert InvalidBinding();
        }
        _attach(s, printer, seriesId);
    }

    function _attach(IssuanceManagerStorage.IssuanceManagerData storage s, address printer, uint256 seriesId) private {
        IGovernedPrinter(printer).setCapitalizationManager(s.capitalizationManager);
        ICapitalizationHook(s.capitalizationManager).registerPrinter(printer, s.printerClassIds[printer], seriesId);
    }

    /// @notice Explicit legal identity for companies with multiple classes of the same type.
    function createPrinterForClass(
        string[] memory ledger, string memory name, string memory ticker, string memory uri,
        SecuritySeries displaySeries, address extension, bytes memory seriesData, uint256 classId, uint256 seriesId
    ) external onlyCorporateAuthority returns (address printer) {
        IssuanceManagerStorage.IssuanceManagerData storage s = IssuanceManagerStorage.issuanceManagerStorage();
        if (s.capitalizationManager == address(0) || classId == 0 || classId > s.securityClassCount) {
            revert InvalidBinding();
        }
        printer = PrinterRegistration.create(
            CyberCertData(name,ticker,uri,s.securityClasses[classId].classType,displaySeries,extension,seriesData,ledger),
            classId,seriesId
        );
    }

    /// @notice Creates a new certificate printer with extension-formatted series-scope data.
    /// @dev Only callable by owner. `_seriesData` is decoded by the same `_extension` contract that
    /// handles per-cert extensionData; pass an empty byte string when the extension has no series section.
    function createCertPrinter(
        string[] memory _ledger,
        string memory _name,
        string memory _ticker,
        string memory _certificateUri,
        SecurityClass _securityType,
        SecuritySeries _securitySeries,
        address _extension,
        bytes memory _seriesData
    ) public onlyOwner returns (address) {
        return PrinterRegistration.create(
            CyberCertData(_name,_ticker,_certificateUri,_securityType,_securitySeries,_extension,_seriesData,_ledger),
            0,0
        );
    }

    function authorizePrinter(address creator, CyberCertData calldata data, uint128 classId, uint128 seriesId,
        uint64 deadline, uint256 epoch) external {
        PrinterRegistration.authorize(creator,data,classId,seriesId,deadline,epoch);
    }

    /// @notice Let signed rounds add certificate types to one capped class, within a fixed allowance.
    function preapproveCertificates(IssuanceManagerStorage.CertificateMandate calldata terms, uint256 epoch) external {
        PrinterRegistration.preapprove(terms,epoch);
    }

    /// @notice Registers a new class-level LET designation (see SecurityClassInfo)
    /// @dev Uses the company policy after activation. Class IDs are sequential starting at 1.
    /// @param _classType Type tag for the class
    /// @param _documentURI URI of the class-level governing document
    /// @param _dataExtension Optional ICertificateExtension-style decoder/renderer for _classData
    /// @param _classData extensionData-style opaque payload for the class
    /// @return classId ID of the new class
    function defineSecurityClass(
        SecurityClass _classType,
        string memory _documentURI,
        address _dataExtension,
        bytes memory _classData
    ) external onlyCorporateAuthority returns (uint256 classId) {
        ++IssuanceManagerStorage.issuanceManagerStorage().inventoryVersion;
        return
            IssuanceManagerStorage.executeDefineSecurityClass(
                _classType,
                _documentURI,
                _dataExtension,
                _classData
            );
    }

    /// @notice Replaces an existing class designation under current company authority.
    function updateSecurityClass(
        uint256 _classId,
        SecurityClass _classType,
        string memory _documentURI,
        address _dataExtension,
        bytes memory _classData
    ) external onlyCorporateAuthority {
        ++IssuanceManagerStorage.issuanceManagerStorage().inventoryVersion;
        IssuanceManagerStorage.executeUpdateSecurityClass(
            _classId,
            _classType,
            _documentURI,
            _dataExtension,
            _classData
        );
    }

    /// @notice Assigns a certificate printer (the series scope) to a class; 0 clears the assignment
    /// @dev Class zero is valid only for unattached printers before activation.
    function setPrinterClass(address printer, uint256 classId) external onlyCorporateAuthority {
        _assignScope(printer, classId, 0);
    }

    function assignPrinterScope(address printer, uint256 classId, uint256 seriesId) external onlyCorporateAuthority {
        _assignScope(printer, classId, seriesId);
    }

    function _assignScope(address printer, uint256 classId, uint256 seriesId) private {
        IssuanceManagerStorage.IssuanceManagerData storage s = IssuanceManagerStorage.issuanceManagerStorage();
        IssuanceManagerStorage.executeSetPrinterClass(printer, classId);
        ++s.inventoryVersion;
        if (s.capitalizationManager != address(0) && IGovernedPrinter(printer).capitalizationManager() != address(0)) {
            ICapitalizationHook(s.capitalizationManager).onPrinterClassChanged(printer, classId, seriesId);
        } else if (seriesId != 0) revert InvalidBinding();
    }

    /// @notice Gets a class designation by ID
    function getSecurityClass(
        uint256 _classId
    ) external view returns (SecurityClassInfo memory) {
        return IssuanceManagerStorage.getSecurityClass(_classId);
    }

    /// @notice Number of classes defined; valid classIds are 1..count
    function getSecurityClassCount() external view returns (uint256) {
        return IssuanceManagerStorage.getSecurityClassCount();
    }

    /// @notice The classId a printer is assigned to (0 = unclassified)
    function getPrinterClassId(address _printer) external view returns (uint256) {
        return IssuanceManagerStorage.getPrinterClassId(_printer);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Issuance entry points. All four mint a lot and register a holder; they differ in what else they
    // write. Pick by what the lot needs to carry, not by how many arguments you have.
    //
    //   createCert                   no endorsement, no name, no signature. The holder is whoever you
    //                                mint to, including this contract's own callers minting into escrow.
    //   createCertAndAssign          adds an issuance endorsement naming the investor. No name on the
    //                                register, stamped now.
    //   createCertAndAssignWithName  adds the holder's legal name and lets the caller set the endorsement
    //                                date, so a reissue keeps the original one.
    //   createCertSignAndAssign      binds the endorsement to a registry + agreement id. Always stamped now.
    //
    // `assignCert` is not in this family: it mints nothing and moves the register on an existing lot.
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Creates a certificate and registers `to` as the holder of record, with a blank name.
    /// @dev This is the bare mint. It writes no endorsement and no name.
    /// The name does not mean unissued. `recordMint` registers `to`.
    /// The two managers mint into escrow with `to = address(this)`, so the manager holds the register.
    /// @dev Only callable by owner
    /// @param certAddress Address of the certificate printer contract
    /// @param to Recipient of the certificate, and its holder of record
    /// @param _details Certificate details
    /// @return uint256 ID of the new certificate
    function createCert(
        address certAddress,
        address to,
        CertificateDetails memory _details
    ) public onlyOwner returns (uint256) {
        return IssuanceManagerStorage.executeCreateCert(certAddress, to, _details);
    }

    /// @notice Re-registers an existing certificate to a new holder of record.
    /// @dev This mints nothing. It moves the register on a lot that already has a holder.
    /// It has no payment step and writes no endorsement. Use it to correct the register.
    /// Do not use it to settle a trade. The DealManager does that.
    /// @dev Only callable by owner
    /// @param certAddress Address of the certificate printer contract
    /// @param from Current holder of record — the register, not the possessor
    /// @param tokenId ID of the certificate
    /// @param investor Incoming holder of record
    /// @param _details Updated certificate details
    /// @param investorName Incoming holder's legal name for the register
    function assignCert(
        address certAddress,
        address from,
        uint256 tokenId,
        address investor,
        CertificateDetails memory _details,
        string memory investorName
    ) public onlyOwner {
        IssuanceManagerStorage.executeAssignCert(
            certAddress,
            from,
            tokenId,
            investor,
            _details,
            investorName
        );
    }

    /// @notice Issues a certificate to an investor, with an issuance endorsement.
    /// @dev This is the short form of `createCertAndAssignWithName`. It sends no name and no signature.
    /// The investor gets both possession and the register.
    /// @dev Only callable by owner or self. Requires company details to be set.
    /// @param certAddress Address of the certificate printer contract
    /// @param investor Recipient of the certificate, and its holder of record
    /// @param _details Certificate details
    /// @return tokenId ID of the new certificate
    function createCertAndAssign(
        address certAddress,
        address investor,
        CertificateDetails memory _details
    ) public onlyOwnerOrSelf returns (uint256 tokenId) {
        return
            createCertAndAssignWithName(
                certAddress,
                investor,
                _details,
                "",
                bytes(""),
                block.timestamp
            );
    }

    /// @notice Issues a certificate to a named investor, and sets the endorsement date.
    /// @dev This adds two things to `createCertAndAssign`: the holder's name, and a settable date.
    /// A reissue uses the date to keep the original issuance date.
    /// The endorsement points at no agreement. Use `createCertSignAndAssign` if it must.
    /// @dev Only callable by owner or self. `executeConvertScripToCert` calls back in through it.
    /// @param certAddress Address of the certificate printer contract
    /// @param investor Recipient of the certificate, and its holder of record
    /// @param _details Certificate details
    /// @param investorName Holder's legal name for the register and the endorsement
    /// @param endorsementSignature Officer signature; also added as an issuer signature when non-empty
    /// @param timestamp Endorsement date, so a reissue can keep the original one
    /// @return tokenId ID of the new certificate
    function createCertAndAssignWithName(
        address certAddress,
        address investor,
        CertificateDetails memory _details,
        string memory investorName,
        bytes memory endorsementSignature,
        uint256 timestamp
    ) public onlyOwnerOrSelf returns (uint256 tokenId) {
        return
            IssuanceManagerStorage.executeCreateCertAndAssign(
                certAddress,
                investor,
                _details,
                investorName,
                endorsementSignature,
                timestamp
            );
    }

    /// @notice Issues a certificate, and points its endorsement at an agreement.
    /// @dev This differs from `createCertAndAssignWithName` in two ways.
    /// It records `registry` and `agreementId`. It always stamps the endorsement now.
    /// @dev Only callable by owner/self, requires company details to be set
    /// @param certAddress Address of the certificate printer contract
    /// @param investor Recipient of the certificate, and its holder of record
    /// @param _details Certificate details
    /// @param endorsementSignature Signature hash to store in endorsement and cert signatures
    /// @param registry Source registry the endorsement points at
    /// @param agreementId Agreement the endorsement points at
    /// @param investorName Holder's legal name for the register and the endorsement
    /// @return tokenId ID of the new certificate
    function createCertSignAndAssign(
        address certAddress,
        address investor,
        CertificateDetails memory _details,
        bytes memory endorsementSignature,
        address registry,
        bytes32 agreementId,
        string memory investorName
    ) public onlyOwnerOrSelf returns (uint256 tokenId) {
        return
            IssuanceManagerStorage.executeCreateCertSignAndAssign(
                certAddress,
                investor,
                _details,
                endorsementSignature,
                registry,
                agreementId,
                investorName
            );
    }

    /// @notice Effectuates the secondary-trade ownership change at finalization (spec §7.4A / §7.5)
    /// @dev Gated on OWNER_ROLE, which the SPV's DealManager holds. dealMetadata is the abi-encoded tuple
    /// produced by DealManager.finalizeSecondaryTradeAgreement; see IssuanceManagerStorage.executeSecondaryTransfer.
    function secondaryTransfer(bytes calldata dealMetadata) external onlyOwner {
        IssuanceManagerStorage.executeSecondaryTransfer(dealMetadata);
    }

   /* /// @notice Updates the details of an existing certificate
    /// @dev Only callable by admin
    /// @param certAddress Address of the certificate printer contract
    /// @param tokenId ID of the certificate
    /// @param _details Updated certificate details
    function updateCertificateDetails(
        address certAddress,
        uint256 tokenId,
        CertificateDetails memory _details
    ) external onlyAdmin {
        ILedgerEntryToken certificate = ILedgerEntryToken(certAddress);
        certificate.updateCertificateDetails(tokenId, _details);
    }*/

    /// @notice Upgrades the implementation of the certificate printer
    /// @dev Only callable by company owner, only upgradeable to the current reference implementation
    /// @param _newImplementation Address of the new implementation
    function upgradeCertPrinterBeaconImplementation(
        address _newImplementation
    ) external onlyCorporateAuthority {
        if (
            IIssuanceManagerFactory(IssuanceManagerStorage.getUpgradeFactory())
                .getCyberCertPrinterRefImplementation() != _newImplementation
        ) {
            revert NotRefImplementation();
        }
        IssuanceManagerStorage.upgradeCertPrinterBeaconImplementation(
            _newImplementation
        );
        emit CertPrinterBeaconImplementationUpgraded(_newImplementation);
    }

    /// @notice Gets the current implementation address of the certificate printer
    /// @return address Current implementation address
    function getCertPrinterBeaconImplementation()
        external
        view
        returns (address)
    {
        return
            IssuanceManagerStorage.getCyberCertPrinterBeacon().implementation();
    }

    /// @notice Upgrades the implementation of the scrip
    /// @dev Only callable by company owner, only upgradeable to the current reference implementation
    /// @param _newImplementation Address of the new implementation
    function upgradeScripBeaconImplementation(
        address _newImplementation
    ) external onlyCorporateAuthority {
        if (
            IIssuanceManagerFactory(IssuanceManagerStorage.getUpgradeFactory())
                .getCyberScripRefImplementation() != _newImplementation
        ) {
            revert NotRefImplementation();
        }
        IssuanceManagerStorage.updateScripBeaconImplementation(
            _newImplementation
        );
        emit ScripBeaconImplementationUpgraded(_newImplementation);
    }

    function getScripBeaconImplementation() external view returns (address) {
        return IssuanceManagerStorage.getCyberScripBeacon().implementation();
    }

    /// @notice Gets the company name from the CyberCorp contract
    /// @return string The company name
    function companyName() external view returns (string memory) {
        return ICyberCorp(IssuanceManagerStorage.getCORP()).cyberCORPName();
    }

    /// @notice Gets the company jurisdiction from the CyberCorp contract
    /// @return string The company jurisdiction
    function companyJurisdiction() external view returns (string memory) {
        return
            ICyberCorp(IssuanceManagerStorage.getCORP())
                .cyberCORPJurisdiction();
    }

    /// @notice Gets the CyberCorp contract address
    /// @return address The CyberCorp contract address
    function CORP() external view returns (address) {
        return IssuanceManagerStorage.getCORP();
    }

    /// @notice Gets the URI builder contract address
    /// @return address The URI builder contract address
    function uriBuilder() external view returns (address) {
        return IssuanceManagerStorage.getUriBuilder();
    }

    /// @notice Gets the certificate printer beacon contract
    /// @return UpgradeableBeacon The beacon contract
    function cyberCertPrinterBeacon()
        external
        view
        returns (UpgradeableBeacon)
    {
        return IssuanceManagerStorage.getCyberCertPrinterBeacon();
    }

    /// @notice Gets the scrip beacon contract
    /// @return UpgradeableBeacon The beacon contract
    function cyberScripBeacon() external view returns (UpgradeableBeacon) {
        return IssuanceManagerStorage.getCyberScripBeacon();
    }

    /// @notice Gets a certificate printer address by index
    /// @param index Index in the printers array
    /// @return address The certificate printer contract address
    function printers(uint256 index) external view returns (address) {
        return IssuanceManagerStorage.getPrinters()[index];
    }

    /// @notice Whether `printer` is a certificate printer this IssuanceManager created and still tracks
    /// @dev Authoritative membership check against the registry; a self-reporting printer cannot forge it
    function isPrinter(address printer) external view returns (bool) {
        return IssuanceManagerStorage.isPrinter(printer);
    }

    /// @notice Sets the URI builder contract address
    /// @dev Only callable by owner
    /// @param _uriBuilder New URI builder contract address
    function setUriBuilder(address _uriBuilder) external onlyOwner {
        address oldUriBuilder = IssuanceManagerStorage.getUriBuilder();
        IssuanceManagerStorage.setUriBuilder(_uriBuilder);
        emit UriBuilderUpdated(_uriBuilder, oldUriBuilder);
    }

    function splitVault(address printer, uint256 id, uint64 n, uint64 d, uint8 step) external returns (uint256) {
        return SplitLedger.vault(printer, id, n, d, step);
    }

    function setScripRatio(
        address certAddress,
        uint256 numerator,
        uint256 denominator
    ) external onlyOwner {
        IssuanceManagerStorage.executeSetScripRatio(
            certAddress,
            numerator,
            denominator
        );
    }

    function getScripRatio(
        address certAddress
    ) external view returns (uint256 numerator, uint256 denominator) {
        IssuanceManagerStorage.ScripRatio storage ratio = IssuanceManagerStorage
            .getScripRatio(certAddress);
        numerator = ratio.numerator;
        denominator = ratio.denominator;
        if (numerator == 0 || denominator == 0) {
            return (1, 1);
        }
    }

    /// @notice Sets the minimum scrip amount required to convert back into certs
    /// @dev Only callable by owner; set to 0 to disable the minimum
    /// @param certAddress Address of the certificate printer contract
    /// @param minimum Minimum amount required for scrip-to-cert conversion
    function setScripToCertMinimum(
        address certAddress,
        uint256 minimum
    ) external onlyOwner {
        IssuanceManagerStorage.executeSetScripToCertMinimum(
            certAddress,
            minimum
        );
    }

    function setScripifyWhitelistEnabled(
        address certAddress,
        bool enabled
    ) external onlyOwner {
        IssuanceManagerStorage.executeSetScripifyWhitelistEnabled(
            certAddress,
            enabled
        );
    }

    function addScripifyWhitelistIds(
        address certAddress,
        uint256[] memory ids
    ) external onlyOwner {
        IssuanceManagerStorage.executeSetScripifyWhitelistIds(
            certAddress,
            ids,
            true
        );
    }

    function removeScripifyWhitelistIds(
        address certAddress,
        uint256[] memory ids
    ) external onlyOwner {
        IssuanceManagerStorage.executeSetScripifyWhitelistIds(
            certAddress,
            ids,
            false
        );
    }

    //deploy matching erc20 contract for a cert
    function deployCyberScrip(
        address certAddress,
        ITransferRestrictionHook[] memory typeRestrictionHooks,
        ICondition[] memory certToScripConditions,
        ICondition[] memory scripToCertConditions,
        uint256 scripToCertMinimum,
        uint256 scripRatioNumerator,
        uint256 scripRatioDenominator,
        uint256[] memory scripifyWhitelistIds,
        bool scripifyWhitelistEnabled,
        bool enableForceTransfer,
        bool enableForceBurn,
        bool enableFreeze
    ) onlyOwner external returns (address) {
        return
            IssuanceManagerStorage.executeDeployCyberScrip(
                certAddress,
                address(AUTH),
                typeRestrictionHooks,
                certToScripConditions,
                scripToCertConditions,
                scripToCertMinimum,
                scripRatioNumerator,
                scripRatioDenominator,
                scripifyWhitelistIds,
                scripifyWhitelistEnabled,
                enableForceTransfer,
                enableForceBurn,
                enableFreeze
            );
    }

    function forceScripBurn(
        address certAddress,
        address account,
        uint256 amount
    ) external onlyAdmin {
        IssuanceManagerStorage.executeForceScripBurn(
            certAddress,
            account,
            amount
        );
    }

    /// @notice Convert a certificate into scrip tokens, partially or fully
    /// @param certAddress Address of the certificate printer contract
    /// @param id ID of the certificate to convert
    /// @param amount Number of units to convert into scrip
    function scripifyCert(
        address certAddress,
        uint256 id,
        uint256 amount,
        address target
    ) external {
        IssuanceManagerStorage.executeScripifyCert(
            certAddress,
            id,
            amount,
            target,
            msg.sender
        );
    }

    function getUpgradeFactory() public view returns (address) {
        return IssuanceManagerStorage.getUpgradeFactory();
    }

    function getScripToCertMinimum(address certAddress) external view returns (uint256) {
        return IssuanceManagerStorage.getScripToCertMinimum(certAddress);
    }

    function setRecertificationApproval(
        address certAddress,
        address investor,
        string calldata investorName,
        CertificateDetails calldata details,
        bytes calldata officerSignature
    ) external onlyAdmin {
        IssuanceManagerStorage.executeSetRecertificationApproval(
            certAddress,
            investor,
            investorName,
            details,
            officerSignature
        );
    }

    function clearRecertificationApproval(
        address certAddress,
        address investor
    ) external onlyAdmin {
        IssuanceManagerStorage.executeClearRecertificationApproval(
            certAddress,
            investor
        );
    }

    function getRecertificationApproval(
        address certAddress,
        address investor
    )
        external
        view
        returns (
            bool approved,
            string memory investorName,
            CertificateDetails memory details,
            bytes memory officerSignature,
            uint256 endorsementTimestamp
        )
    {
        return
            IssuanceManagerStorage.getRecertificationApprovalData(
                certAddress,
                investor
            );
    }

    function getScripifyWhitelistEnabled(
        address certAddress
    ) external view returns (bool) {
        return IssuanceManagerStorage.getScripifyWhitelistEnabled(certAddress);
    }

    function getCertScripifiedStatus(
        address certAddress,
        uint256 id
    )
        external
        view
        returns (bool isScripified, uint256 scripifiedUnits, uint256 maxUnitsRepresented)
    {
        return IssuanceManagerStorage.getCertScripifiedStatus(certAddress, id);
    }

    /// @notice `totalTrackedScrip` is CyberScrip `totalSupply`. Second value is vault price per
    ///         nominal share (ray), or 0 if empty. Initialized proportional pools report 1e27.
    function getScripPoolTotals(
        address certAddress
    )
        external
        view
        returns (uint256 totalTrackedScrip, uint256 pricePerShareRay)
    {
        return IssuanceManagerStorage.getScripPoolTotals(certAddress);
    }

    /// @notice Underlying units (wad) and normalized nominal shares, equal after index initialization.
    /// @dev Individually floored certificate positions may sum to less than the total due to pool dust.
    function getCertScripUnitVault(address certAddress)
        external
        view
        returns (uint256 totalAssetsWad, uint256 totalNominalShares)
    {
        return IssuanceManagerStorage.getCertScripUnitVault(certAddress);
    }

    function getScripPoolAmountById(
        address certAddress,
        uint256 id
    ) external view returns (uint256) {
        return IssuanceManagerStorage.getScripPoolAmountById(certAddress, id);
    }

    /// @notice Effective rebasing shares; excludes sub-wei attribution dust held by the pool.
    function getScripPoolSharesById(
        address certAddress,
        uint256 id
    ) external view returns (uint256) {
        return IssuanceManagerStorage.getScripPoolSharesById(certAddress, id);
    }

    function isScripifyWhitelisted(
        address certAddress,
        uint256 id
    ) external view returns (bool) {
        return IssuanceManagerStorage.isScripifyWhitelisted(certAddress, id);
    }

    /// @notice Voids lots that hold no units and no vault claim, so the printer's holder tally stops
    /// counting them. Admin only: another party can drive a lot's vault claim to zero, so an open call
    /// lets them void a holder's lot while that holder still holds redeemable scrip.
    /// @param certAddress Address of the certificate printer contract
    /// @param tokenIds IDs of the lots to void
    function voidEmptyCerts(address certAddress, uint256[] calldata tokenIds) external onlyAdmin {
        IssuanceManagerStorage.executeVoidEmptyCerts(certAddress, tokenIds);
    }

    function convertScripToCert(address certAddress, uint256 amount) external {
        IssuanceManagerStorage.executeConvertScripToCert(
            certAddress,
            amount,
            msg.sender,
            this.convertScripToCert.selector
        );
    }

    /// @notice UUPS upgrade authorization
    /// @dev MetaLeX releases new versions through the factory's reference implementation,
    /// and the CyberCorp owner can decide if or when he wants to perform the upgrade
    function _authorizeUpgrade(
        address newImplementation
    ) internal view override onlyCorporateAuthority {
        if (
            IIssuanceManagerFactory(IssuanceManagerStorage.getUpgradeFactory())
                .getRefImplementation() != newImplementation
        ) {
            revert NotRefImplementation();
        }
    }

}
