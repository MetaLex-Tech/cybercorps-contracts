// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {CapitalizationManager} from "../CapitalizationManager.sol";
import {CompanyOfficer, CyberCertData} from "../CyberCorpConstants.sol";
import {GovernanceManager} from "../GovernanceManager.sol";

import {IGovernedCompany, IGovernedEscrow, IGovernedIssuance} from "../interfaces/ICorporateGovernance.sol";
import {IDealManager} from "../interfaces/IDealManager.sol";
import {IRoundManager} from "../interfaces/IRoundManager.sol";
import {CertificateDetails} from "../interfaces/ILedgerEntryToken.sol";
import {EIP712Lib} from "../libs/EIP712Lib.sol";
import {Round} from "../libs/RoundLib.sol";
import {BorgAuth} from "../libs/auth.sol";

import {CompanyGovernance} from "./CompanyGovernance.sol";
import {CorporateActions as Actions, IGovernedRegister} from "./CorporateActions.sol";

import {Voting} from "./Voting.sol";
import {Create2} from "@openzeppelin/contracts/utils/Create2.sol";
import {SignatureChecker} from "openzeppelin-contracts/utils/cryptography/SignatureChecker.sol";

interface IFormationCompany is IGovernedCompany {
    function configureFormation(bytes32 salt, bytes calldata configuration, bytes calldata acceptance)
        external
        returns (bytes32, uint64);
    function cyberCORPName() external view returns (string memory);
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
        Founder[] founders; // At most MAX_FOUNDERS, issued together when governance starts
        // Optional keccak256(abi.encode(FormationRounds.Terms)) with no signatures or derived addresses.
        bytes32 roundTerms;
        bytes32 offerTerms; // Optional keccak256(abi.encode(Offer))
    }

    event FormationConfigured(bytes32 indexed commitment, bytes32 indexed acceptance, address indexed officer);
    event FounderIssued(address indexed printer, address indexed recipient, uint256 tokenId, uint256 units);

    error InvalidFormation();

    uint256 internal constant MAX_FOUNDERS = 8;

    /// @dev Signed in the domain of the deploying factory. The company address already commits to the
    /// factory, company details, configuration and company implementation. It can form only once.
    bytes32 internal constant ACCEPTANCE_TYPEHASH = keccak256(
        "GoverningBodyAcceptance(address company,string companyName,address officer,address governingBody,bytes32 configurationHash,uint64 deadline)"
    );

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
    function configure(bytes32 deploymentSalt, bytes calldata encoded, address officer, bytes calldata acceptance)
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
        if (config.roundTerms != 0) {
            if (config.printers.length == 0) revert InvalidFormation();
            s.formationFactory = msg.sender;
            s.roundTerms = config.roundTerms;
        }
        if (config.founders.length != 0) {
            _checkFounders(config, cm, issuer);
            s.founders = abi.encode(config.founders);
        }

        address issuance = issuer.issuanceManager();
        IGovernedEscrow(issuer.dealManager()).bindGovernance(s.governance, issuance);
        IGovernedEscrow(issuer.roundManager()).bindGovernance(s.governance, issuance);
        bytes32 expected = CompanyGovernance.configuration(config.body, s.formation, config.deadline);
        issuer.proposeGovernance(config.body, s.formation, config.deadline, expected);
        emit FormationConfigured(s.formation, expected, officer);
        // The factory requires the officer to be its caller, so that call is also the body's approval.
        if (config.body == officer || acceptance.length != 0) {
            if (config.body != officer) _verifyAcceptance(issuer, config, s.formation, officer, acceptance);
            CompanyGovernance.accept(config.body, expected);
            if (s.founders.length != 0) _issueFounders();
        }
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

    /// @dev One-shot execution of the deferred formation round after body acceptance. Allows the
    /// factory to renounce its BorgAuth OWNER_ROLE at deployment while keeping RoundManager's
    /// onlyOwner boundary intact (CyberCorp itself holds OWNER_ROLE on its BorgAuth).
    function executeRound(
        bytes32 termsHash,
        Round calldata draft,
        address[] calldata printers,
        uint256 minimum,
        uint256 deadline
    ) external returns (bytes32) {
        CompanyGovernance.Layout storage s = CompanyGovernance.layout();
        if (
            s.roundTerms == 0 || s.roundTerms != termsHash || msg.sender != s.formationFactory
                || s.body == address(0) || GovernanceManager(s.governance).governanceEpoch() != 1
        ) revert InvalidFormation();
        delete s.roundTerms;
        delete s.formationFactory;
        IRoundManager rm = IRoundManager(IGovernedCompany(address(this)).roundManager());
        return minimum == 0
            ? rm.createRoundWithPrinters(draft, printers)
            : rm.createRoundWithPrintersAndMinimum(draft, printers, minimum, deadline);
    }

    function _verifyAcceptance(
        IFormationCompany issuer,
        Config memory config,
        bytes32 formation,
        address officer,
        bytes calldata acceptance
    ) private view {
        bytes32 message = keccak256(
            abi.encode(
                ACCEPTANCE_TYPEHASH,
                address(this),
                keccak256(bytes(issuer.cyberCORPName())),
                officer,
                config.body,
                formation,
                config.deadline
            )
        );
        // The caller is the factory. ERC-1271 bodies must already be deployed.
        bytes32 digest = EIP712Lib.hashTypedData("cyberCORPs Formation", "1", msg.sender, message);
        if (!SignatureChecker.isValidSignatureNow(config.body, digest, acceptance)) {
            revert CompanyGovernance.InvalidAcceptance();
        }
    }

    /// @dev Check combined amounts now, so an impossible formation never reaches the governing body.
    function _checkFounders(Config memory config, CapitalizationManager cm, IFormationCompany issuer) private view {
        Founder[] memory list = config.founders;
        if (list.length > MAX_FOUNDERS) revert InvalidFormation();
        for (uint256 i; i < list.length; ++i) {
            address recipient = list[i].recipient;
            if (
                list[i].printerIndex >= config.printers.length || list[i].details.unitsRepresented == 0
                    || recipient == address(0) || recipient == issuer.dealManager() || recipient == issuer.roundManager()
            ) revert InvalidFormation();
            Printer memory entry = config.printers[list[i].printerIndex];
            uint256 inClass;
            uint256 inSeries;
            for (uint256 j; j <= i; ++j) {
                Printer memory other = config.printers[list[j].printerIndex];
                if (other.classId == entry.classId) inClass += list[j].details.unitsRepresented;
                if (other.seriesId == entry.seriesId) inSeries += list[j].details.unitsRepresented;
            }
            _limit(cm, false, entry.classId, inClass);
            if (entry.seriesId != 0) _limit(cm, true, entry.seriesId, inSeries);
        }
    }

    function _limit(CapitalizationManager cm, bool series, uint256 id, uint256 units) private view {
        (CapitalizationManager.Status status, uint256 amount,,) = series ? cm.seriesCaps(id) : cm.classCaps(id);
        if (status == CapitalizationManager.Status.Capped && amount < units) revert InvalidFormation();
    }

    /// @dev Invoked at initial acceptance. Clear authorization before any ERC721 receiver callback.
    /// If one recipient cannot receive its certificate, none are issued and governance does not start.
    function issueFounders() external {
        _issueFounders();
    }

    function _issueFounders() private {
        CompanyGovernance.Layout storage s = CompanyGovernance.layout();
        Founder[] memory list = abi.decode(s.founders, (Founder[]));
        delete s.founders;
        address im = IGovernedCompany(address(this)).issuanceManager();
        for (uint256 i; i < list.length; ++i) {
            Founder memory f = list[i];
            address printer = IGovernedIssuance(im).printers(f.printerIndex);
            uint256 id = IFounderRegister(im).createCertAndAssign(printer, f.recipient, f.details);
            emit FounderIssued(printer, f.recipient, id, f.details.unitsRepresented);
        }
    }
}
