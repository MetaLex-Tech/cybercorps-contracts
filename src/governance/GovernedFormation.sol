// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {CapitalizationManager} from "../CapitalizationManager.sol";
import {CompanyOfficer, CyberCertData} from "../CyberCorpConstants.sol";
import {GovernanceManager} from "../GovernanceManager.sol";

import {IGovernedCompany, IGovernedEscrow, IGovernedIssuance} from "../interfaces/ICorporateGovernance.sol";
import {IDealManager} from "../interfaces/IDealManager.sol";
import {CertificateDetails} from "../interfaces/ILedgerEntryToken.sol";
import {BorgAuth} from "../libs/auth.sol";

import {CompanyGovernance} from "./CompanyGovernance.sol";
import {CorporateActions as Actions, IGovernedRegister} from "./CorporateActions.sol";

import {Voting} from "./Voting.sol";
import {Create2} from "@openzeppelin/contracts/utils/Create2.sol";

interface IFormationCompany is IGovernedCompany {
    function configureFormation(bytes32 salt, bytes calldata configuration) external returns (bytes32, uint64);
    function installGovernance(address[2] calldata factories, address[2] calldata references, bytes32 salt) external;
    function proposeGovernance(address incoming, bytes32 evidence, uint64 deadline, bytes32 expected) external;
}

interface IFounderRegister {
    function createCertAndAssign(address printer, address recipient, CertificateDetails calldata details)
        external
        returns (uint256);
}

/// @notice Both formation factories share the same salt domain and typed configuration.
/// @dev The opaque parameter on the factory ABI is abi.encode(Config). No calls are supplied by the user.
library GovernedFormation {
    struct Company {
        bytes32 salt;
        string name;
        string companyType;
        string jurisdiction;
        string contact;
        string dispute;
        address payableAccount;
        CompanyOfficer officer;
    }

    struct Class {
        Actions.ClassTerms terms;
        CapitalizationManager.Status status;
        uint256 authorized;
    }

    struct Series {
        uint128 classId;
        Actions.Limit limit;
    }

    struct Printer {
        uint128 classId;
        uint128 seriesId;
        CyberCertData data;
    }

    struct Rule {
        Actions.Kind kind;
        uint128 scope;
        Actions.Policy policy;
    }

    struct Conversion {
        Voting.Scope source;
        uint128 target;
        uint64 numerator;
        uint64 denominator;
    }

    struct Founder {
        uint256 printerIndex;
        address recipient;
        CertificateDetails details;
    }

    /// @dev Bind the original printer order, exact certificates and agreement including its recipient.
    struct Offer {
        uint256[] printerIndices;
        address paymentToken;
        uint256 payment;
        bytes32 templateId;
        uint256 salt;
        string[] globals;
        address[] parties;
        CertificateDetails[] certificates;
        string[][] partyValues;
        address[] conditions;
        bytes32 secret;
        uint256 expiry;
    }

    struct Config {
        address[2] factories;
        address[2] references;
        address body;
        uint64 deadline;
        Class[] classes;
        Series[] series;
        Printer[] printers;
        Voting.Rate[] rates;
        Conversion[] conversions;
        Rule[] policies;
        Founder founder;
        // Optional keccak256(abi.encode(FormationRounds.Terms)) with no signatures or derived addresses.
        bytes32 roundTerms;
        bytes32 offerTerms; // Optional keccak256(abi.encode(Offer))
    }

    event FormationConfigured(bytes32 indexed commitment, bytes32 indexed acceptance, address indexed officer);
    event FounderIssued(address indexed printer, address indexed recipient, uint256 tokenId, uint256 units);

    error InvalidFormation();

    /// @dev Delegatecall preserves the legacy factory CREATE2 namespace and auth owner.
    function deployAuth(bytes32 deploymentSalt, address officer) external returns (address auth) {
        bytes32 authSalt = keccak256(abi.encodePacked("auth", deploymentSalt));
        auth = Create2.deploy(0, authSalt, abi.encodePacked(type(BorgAuth).creationCode, abi.encode(address(this))));
        BorgAuth(auth).updateRole(officer, 200);
    }

    function salt(bytes32 legacy, bytes32 commitment) internal pure returns (bytes32) {
        return keccak256(abi.encode("cyberCORPs.governed.v1", legacy, commitment));
    }

    /// @dev Delegatecalled from CyberCorp only in the transaction that initialized it.
    function configure(bytes32 deploymentSalt, bytes calldata encoded, address officer)
        external
        returns (bytes32, uint64)
    {
        Config memory config = abi.decode(encoded, (Config));
        CompanyGovernance.Layout storage s = CompanyGovernance.layout();
        s.formation = keccak256(encoded);
        s.foundingOfficer = officer;
        IFormationCompany issuer = IFormationCompany(address(this));
        issuer.installGovernance(config.factories, config.references, deploymentSalt);
        IGovernedRegister im = IGovernedRegister(issuer.issuanceManager());
        CapitalizationManager cm = CapitalizationManager(s.capitalization);
        GovernanceManager gm = GovernanceManager(s.governance);
        for (uint256 i; i < config.classes.length; ++i) {
            Class memory entry = config.classes[i];
            Actions.ClassTerms memory t = entry.terms;
            if (im.defineSecurityClass(t.classType, t.uri, t.extension, t.data) != t.id) revert InvalidFormation();
            cm.declareClassCap(t.id, entry.status, entry.authorized, 0);
        }
        for (uint256 i; i < config.series.length; ++i) {
            Series memory entry = config.series[i];
            cm.defineSeries(entry.limit.id, entry.classId, entry.limit.status, entry.limit.authorized, 0);
        }
        for (uint256 i; i < config.printers.length; ++i) {
            Printer memory entry = config.printers[i];
            CyberCertData memory p = entry.data;
            if (
                entry.classId == 0 || entry.classId > config.classes.length
                    || config.classes[entry.classId - 1].terms.classType != p.securityClass
            ) revert InvalidFormation();
            im.createPrinterForClass(
                p.defaultLegend,
                p.name,
                p.symbol,
                p.uri,
                p.securitySeries,
                p.extension,
                p.seriesData,
                entry.classId,
                entry.seriesId
            );
        }
        for (uint256 i; i < config.rates.length; ++i) {
            gm.setInitialRate(config.rates[i]);
        }
        for (uint256 i; i < config.conversions.length; ++i) {
            Conversion memory v = config.conversions[i];
            cm.setConversion(v.source.series, v.source.id, v.target, v.numerator, v.denominator, 0);
        }
        for (uint256 i; i < config.policies.length; ++i) {
            Rule memory rule = config.policies[i];
            if (rule.scope == 0) gm.setInitialPolicy(rule.kind, rule.policy);
            else gm.setInitialScopePolicy(rule.kind, rule.scope, rule.policy);
        }

        if (config.offerTerms != 0) {
            if (config.printers.length == 0) revert InvalidFormation();
            s.offerTerms = config.offerTerms;
            s.offerDeadline = config.deadline;
            s.openingPrinters = config.printers.length;
        }
        Founder memory f = config.founder;
        if (f.recipient != address(0)) {
            if (
                f.printerIndex >= config.printers.length || f.details.unitsRepresented == 0
                    || f.recipient == issuer.dealManager() || f.recipient == issuer.roundManager()
            ) revert InvalidFormation();
            Printer memory entry = config.printers[f.printerIndex];
            _limit(cm, false, entry.classId, f.details.unitsRepresented);
            if (entry.seriesId != 0) _limit(cm, true, entry.seriesId, f.details.unitsRepresented);
            s.founder = abi.encode(f);
        } else if (f.details.unitsRepresented != 0) {
            revert InvalidFormation();
        }

        address issuance = issuer.issuanceManager();
        IGovernedEscrow(issuer.dealManager()).bindGovernance(s.governance, issuance);
        IGovernedEscrow(issuer.roundManager()).bindGovernance(s.governance, issuance);
        bytes32 expected = CompanyGovernance.configuration(config.body, s.formation, config.deadline);
        issuer.proposeGovernance(config.body, s.formation, config.deadline, expected);
        emit FormationConfigured(s.formation, expected, officer);
        return (config.roundTerms, config.deadline);
    }

    /// @dev The live officer supplies the separate agreement signature. No authority to choose
    /// different terms, a later denomination, a new printer or a different recipient.
    function completeOffer(bytes calldata encoded, bytes calldata signature)
        external
        returns (bytes32, uint256[] memory)
    {
        CompanyGovernance.Layout storage s = CompanyGovernance.layout();
        IGovernedCompany issuer = IGovernedCompany(address(this));
        if (
            s.offerTerms == 0 || s.offerTerms != keccak256(encoded) || block.timestamp > s.offerDeadline
                || s.body == address(0) || msg.sender != s.foundingOfficer || !issuer.isGovernanceOfficer(msg.sender)
                || GovernanceManager(s.governance).governanceEpoch() != 1
        ) revert InvalidFormation();
        Offer memory offer = abi.decode(encoded, (Offer));
        if (
            offer.parties.length != 2 || offer.parties[0] != msg.sender || offer.parties[1] == address(0)
                || offer.printerIndices.length == 0 || offer.printerIndices.length != offer.certificates.length
                || offer.expiry <= block.timestamp
        ) revert InvalidFormation();

        IGovernedIssuance im = IGovernedIssuance(issuer.issuanceManager());
        address[] memory printers = new address[](offer.printerIndices.length);
        for (uint256 i; i < printers.length; ++i) {
            if (offer.printerIndices[i] >= s.openingPrinters || offer.certificates[i].unitsRepresented == 0) {
                revert InvalidFormation();
            }
            printers[i] = im.printers(offer.printerIndices[i]);
        }
        delete s.offerTerms;
        return IDealManager(issuer.dealManager()).proposeAndSignDeal(
            printers,
            offer.paymentToken,
            offer.payment,
            offer.templateId,
            offer.salt,
            offer.globals,
            offer.parties,
            offer.certificates,
            msg.sender,
            signature,
            offer.partyValues,
            offer.conditions,
            offer.secret,
            offer.expiry
        );
    }

    function _limit(CapitalizationManager cm, bool series, uint256 id, uint256 units) private view {
        (CapitalizationManager.Status status, uint256 amount,,) = series ? cm.seriesCaps(id) : cm.classCaps(id);
        if (status == CapitalizationManager.Status.Capped && amount < units) revert InvalidFormation();
    }

    /// @dev Invoked at initial acceptance. Clear authorization before the ERC721 receiver callback.
    function issueFounder() external {
        CompanyGovernance.Layout storage s = CompanyGovernance.layout();
        Founder memory f = abi.decode(s.founder, (Founder));
        delete s.founder;
        address im = IGovernedCompany(address(this)).issuanceManager();
        address printer = IGovernedIssuance(im).printers(f.printerIndex);
        uint256 id = IFounderRegister(im).createCertAndAssign(printer, f.recipient, f.details);
        emit FounderIssued(printer, f.recipient, id, f.details.unitsRepresented);
    }
}
