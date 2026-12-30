// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {IFormationCompany} from "../src/governance/GovernedFormation.sol";
import {IGovernedCompany, IModuleFactory} from "../src/interfaces/ICorporateGovernance.sol";

import {IIssuanceManagerFactory} from "../src/interfaces/IIssuanceManagerFactory.sol";
import {ILedgerEntryToken} from "../src/interfaces/ILedgerEntryToken.sol";
import {Script} from "forge-std/Script.sol";

interface IUpgradeCall {
    function upgradeToAndCall(address implementation, bytes calldata data) external payable;
    function upgradeCertPrinterBeaconImplementation(address implementation) external;
    function upgradeScripBeaconImplementation(address implementation) external;
}

interface IVersionedComponent {
    function DEPLOY_VERSION() external view returns (string memory);
}

interface IExistingIssuer is IGovernedCompany {
    function upgradeFactory() external view returns (address);
}

interface IExistingIssuance {
    function CORP() external view returns (address);
    function getUpgradeFactory() external view returns (address);
    function printers(uint256 index) external view returns (address);
    function cyberCertPrinterBeacon() external view returns (address);
    function cyberScripBeacon() external view returns (address);
    function getPrinterClassId(address printer) external view returns (uint256);
}

interface IBoundScrip {
    function issuanceManager() external view returns (address);
}

interface ICompanyBeacon {
    function implementation() external view returns (address);
    function owner() external view returns (address);
}

/// @notice Read-only check for a separately reviewed v5 inventory on a pinned fork.
/// @dev Never infers the supported builds from a version string or the latest factory alone.
/// A hash of linked runtime code covers link addresses. Pin each library's code separately too.
contract GovernancePreflight is Script {
    bytes32 constant IMPLEMENTATION = bytes32(uint256(keccak256("eip1967.proxy.implementation")) - 1);
    bytes32 constant BEACON = bytes32(uint256(keccak256("eip1967.proxy.beacon")) - 1);
    bytes32 constant IM = keccak256("cybercorp.issuancemanager.storage.v1");
    bytes32 constant DM = keccak256("cybercorp.deal.manager.storage.v1");
    bytes32 constant RM = keccak256("cybercorp.round.manager.storage.v1");
    bytes32 constant ESCROW = keccak256("cybercorp.lexscrow.storage.v1");

    struct Code {
        address account;
        bytes32 runtimeHash;
    }

    struct Build {
        address proxy;
        address factory;
        Code installed;
        Code published;
        string version;
    }

    struct Inventory {
        uint256 chainId;
        uint256 height;
        bytes32 parentHash;
        Build issuer;
        Build issuance;
        Build deals;
        Build rounds;
        Build printerBeacon;
        Build scripBeacon;
        Code[] libraries;
        address[] printers;
        address[] scrip;
        uint256[] classIds;
        bytes32 reconciliation;
    }

    error WrongSnapshot();
    error UnsupportedBuild(address component);
    error IncorrectBinding(address component);
    error IncompleteInventory();

    function _addressAt(address account, bytes32 slot) private view returns (address) {
        return address(uint160(uint256(vm.load(account, slot))));
    }

    function _offset(bytes32 base, uint256 index) private pure returns (bytes32) {
        return bytes32(uint256(base) + index);
    }

    function _verifyCode(Code memory expected, address actual) private view {
        if (actual.code.length == 0 || actual != expected.account || actual.codehash != expected.runtimeHash) {
            revert UnsupportedBuild(actual);
        }
    }

    function _build(Build memory b, address actual, address factory, address installed, address published)
        private
        view
    {
        if (b.proxy != actual || b.factory != factory || factory.code.length == 0) revert IncorrectBinding(actual);
        _verifyCode(b.installed, installed);
        _verifyCode(b.published, published);
        bytes32 version = keccak256(bytes(IVersionedComponent(installed).DEPLOY_VERSION()));
        if (
            version != keccak256(bytes(b.version))
                || (
                    version != keccak256("5") && version != keccak256("5.1") && version != keccak256("5.2")
                        && version != keccak256("5.3")
                )
        ) {
            revert UnsupportedBuild(installed);
        }
    }

    function _proxy(Build memory b, address actual, address factory) private view {
        _build(b, actual, factory, _addressAt(actual, IMPLEMENTATION), IModuleFactory(factory).getRefImplementation());
    }

    function _escrow(Build memory b, address actual, bytes32 slot, address company, address issuance) private view {
        if (_addressAt(actual, slot) != issuance || _addressAt(actual, ESCROW) != company) {
            revert IncorrectBinding(actual);
        }
        _proxy(b, actual, _addressAt(actual, _offset(slot, 1)));
    }

    /// @dev Both beacons must be controlled by this company's issuance proxy. Shared legacy beacons fail.
    function _beacons(Inventory memory m, IExistingIssuance im, address factory) private view {
        ICompanyBeacon printerBeacon = ICompanyBeacon(im.cyberCertPrinterBeacon());
        ICompanyBeacon scrip = ICompanyBeacon(im.cyberScripBeacon());
        if (printerBeacon.owner() != address(im) || scrip.owner() != address(im)) revert IncorrectBinding(address(im));
        _build(
            m.printerBeacon,
            address(printerBeacon),
            factory,
            printerBeacon.implementation(),
            IIssuanceManagerFactory(factory).getCyberCertPrinterRefImplementation()
        );
        _build(
            m.scripBeacon,
            address(scrip),
            factory,
            scrip.implementation(),
            IIssuanceManagerFactory(factory).getCyberScripRefImplementation()
        );
    }

    function run(Inventory memory m) external view returns (bytes32 evidence) {
        if (
            block.chainid != m.chainId || block.number != m.height || m.height == 0 || m.parentHash == 0
                || blockhash(m.height - 1) != m.parentHash
        ) revert WrongSnapshot();
        IExistingIssuer issuer = IExistingIssuer(m.issuer.proxy);
        IExistingIssuance im = IExistingIssuance(issuer.issuanceManager());
        if (im.CORP() != address(issuer)) revert IncorrectBinding(address(im));
        _proxy(m.issuer, address(issuer), issuer.upgradeFactory());
        _proxy(m.issuance, address(im), im.getUpgradeFactory());
        _escrow(m.deals, issuer.dealManager(), DM, address(issuer), address(im));
        if (issuer.roundManager() != address(0)) {
            _escrow(m.rounds, issuer.roundManager(), RM, address(issuer), address(im));
        } else if (m.rounds.proxy != address(0)) {
            revert IncorrectBinding(m.rounds.proxy);
        }
        _beacons(m, im, im.getUpgradeFactory());

        // v5 IM has no length accessor. Its printer array and scrip mapping are at offsets 4 and 6.
        uint256 length = uint256(vm.load(address(im), _offset(IM, 4)));
        if (
            m.reconciliation == 0 || m.libraries.length == 0 || m.printers.length != length
                || m.classIds.length != length || m.scrip.length != length
        ) revert IncompleteInventory();
        for (uint256 i; i < m.libraries.length; ++i) {
            _verifyCode(m.libraries[i], m.libraries[i].account);
        }
        for (uint256 i; i < length; ++i) {
            address printer = im.printers(i);
            if (
                printer != m.printers[i] || ILedgerEntryToken(printer).issuanceManager() != address(im)
                    || _addressAt(printer, BEACON) != m.printerBeacon.proxy || m.classIds[i] == 0
                    || im.getPrinterClassId(printer) != m.classIds[i]
            ) revert IncorrectBinding(printer);
            address scrip = _addressAt(address(im), keccak256(abi.encode(printer, _offset(IM, 6))));
            if (
                scrip != m.scrip[i]
                    || (
                        scrip != address(0)
                            && (
                                _addressAt(scrip, BEACON) != m.scripBeacon.proxy
                                    || IBoundScrip(scrip).issuanceManager() != address(im)
                            )
                    )
            ) {
                revert IncorrectBinding(scrip);
            }
        }
        return keccak256(abi.encode(m));
    }

    struct Modules {
        address[2] factories;
        Code[2] references;
        bytes32 salt;
    }

    /// @notice Unsigned Safe MultiSend inner transactions, each a zero-value CALL.
    /// @dev Validate exactly the pinned inventory first. Re-run on a new snapshot before retrying
    /// a partially completed upgrade. Configuration and acceptance are separate company decisions.
    function installationBatch(Inventory memory m, Modules memory modules, bool printerFirst)
        external
        view
        returns (bytes32 evidence, bytes memory transactions)
    {
        evidence = this.run(m);
        address[2] memory refs;
        if (modules.salt == 0 || modules.factories[0] == modules.factories[1]) revert IncompleteInventory();
        for (uint256 i; i < 2; ++i) {
            refs[i] = IModuleFactory(modules.factories[i]).getRefImplementation();
            _verifyCode(modules.references[i], refs[i]);
        }
        address im = m.issuance.proxy;
        bytes memory printer =
            _beaconCall(im, m.printerBeacon, IUpgradeCall.upgradeCertPrinterBeaconImplementation.selector);
        bytes memory issuance = _upgradeCall(m.issuance);
        transactions = bytes.concat(
            _upgradeCall(m.issuer),
            printerFirst ? printer : issuance,
            printerFirst ? issuance : printer,
            _beaconCall(im, m.scripBeacon, IUpgradeCall.upgradeScripBeaconImplementation.selector),
            _upgradeCall(m.deals),
            _upgradeCall(m.rounds),
            _call(
                m.issuer.proxy,
                abi.encodeCall(IFormationCompany.installGovernance, (modules.factories, refs, modules.salt))
            )
        );
    }

    function _upgradeCall(Build memory b) private pure returns (bytes memory) {
        if (b.proxy == address(0) || b.installed.account == b.published.account) return "";
        return _call(b.proxy, abi.encodeCall(IUpgradeCall.upgradeToAndCall, (b.published.account, "")));
    }

    function _beaconCall(address im, Build memory b, bytes4 selector) private pure returns (bytes memory) {
        if (b.installed.account == b.published.account) return "";
        return _call(im, abi.encodeWithSelector(selector, b.published.account));
    }

    function _call(address target, bytes memory data) private pure returns (bytes memory) {
        return abi.encodePacked(uint8(0), target, uint256(0), uint256(data.length), data);
    }
}
