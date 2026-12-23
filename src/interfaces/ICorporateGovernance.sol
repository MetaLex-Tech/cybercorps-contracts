// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

/// @dev Separate from the v5 interfaces so older implementations and their callers remain usable.
interface IGovernedCompany {
    function issuanceManager() external view returns (address);
    function dealManager() external view returns (address);
    function roundManager() external view returns (address);
    function capitalizationManager() external view returns (address);
    function governanceManager() external view returns (address);
    function governingBody() external view returns (address);
    function formationHash() external view returns (bytes32);
    function formationPending() external view returns (bool);
    function governanceActive() external view returns (bool);
    function isGovernanceConfigurator(address caller) external view returns (bool);
    function isGovernanceOfficer(address caller) external view returns (bool);
    function nominateGoverningBody(address successor, uint64 deadline, uint256 epoch, uint256 proposalId) external;
}

interface ICapitalizationHook {
    function onLotUnitsChange(uint256 id, address owner, uint256 liveUnits, uint256 encumbered, address operator)
        external;
    function onVaultSync(address printer, uint256 assets) external;
    function onPrinterClassChanged(address printer, uint256 classId, uint256 seriesId) external;
    function registerPrinter(address printer, uint256 classId, uint256 seriesId) external;
    function reserve(address printer, bytes32 key, uint256 units) external;
    function release(address printer, bytes32 key) external;
    function releaseForSettlement(address printer, bytes32 key) external;
    function active() external view returns (bool);
    function requireUnlocked(address printer) external view;
    function governance() external view returns (address);
}

interface IGovernedPrinter {
    function capitalizationManager() external view returns (address);
    function setCapitalizationManager(address manager) external;
    function lotState(uint256 tokenId) external view returns (address owner, uint256 units, uint256 reserved);
}

interface IGovernedIssuance {
    function CORP() external view returns (address);
    function printersLength() external view returns (uint256);
    function printers(uint256 index) external view returns (address);
    function getPrinterClassId(address printer) external view returns (uint256);
    function getSecurityClassCount() external view returns (uint256);
    function attachPrinter(address printer, uint256 seriesId) external;
    function installCapitalization(address manager) external;
    function inventoryVersion() external view returns (uint256);
}

interface IGovernedEscrow {
    function bindGovernance(address manager, address issuance) external;
}

interface IGovernanceCheckpoints {
    function checkpoint(address printer, address from, uint256 oldUnits, address to, uint256 units) external;
    function setMembership(address printer, uint256 classId, uint256 seriesId) external;
    function governanceEpoch() external view returns (uint256);
    function bodyEpoch() external view returns (uint256);
    function authorizationEpoch(uint8 kind, uint256 a, uint256 b) external view returns (uint256);
    function rotateBody() external;
}

interface ICompanyModule {
    function initialize(address company) external;
    function setupHash() external view returns (bytes32);
    function activate() external;
}

interface IModuleFactory {
    function getRefImplementation() external view returns (address);
    function deploy(bytes32 salt) external returns (address);
}

interface IClassEpochs {
    function scopeOf(address printer) external view returns (uint256, uint256);
    function preparing(address printer) external view returns (bool);
    function currentSplitEpoch(address printer) external view returns (uint256);
    function requireUnlocked(address printer) external view;
}
