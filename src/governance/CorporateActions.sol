// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import "../CyberCorpConstants.sol";
import {IGovernedCompany} from "../interfaces/ICorporateGovernance.sol";
import {IssuanceManagerStorage} from "../storage/IssuanceManagerStorage.sol";
import "./Voting.sol";

interface IGovernedRegister {
    function authorizePrinter(
        address creator,
        CyberCertData calldata data,
        uint128 c,
        uint128 s,
        uint64 deadline,
        uint256 epoch
    ) external;
    function defineSecurityClass(SecurityClass classType, string calldata uri, address extension, bytes calldata data)
        external
        returns (uint256);
    function updateSecurityClass(
        uint256 id,
        SecurityClass classType,
        string calldata uri,
        address extension,
        bytes calldata data
    ) external;
    function assignPrinterScope(address printer, uint256 classId, uint256 seriesId) external;
    function preapproveCertificates(IssuanceManagerStorage.CertificateMandate calldata terms, uint256 epoch) external;
    function createPrinterForClass(
        string[] calldata ledger,
        string calldata name,
        string calldata ticker,
        string calldata uri,
        SecuritySeries displaySeries,
        address extension,
        bytes calldata data,
        uint256 classId,
        uint256 seriesId
    ) external returns (address);
    function upgradeCertPrinterBeaconImplementation(address implementation) external;
    function upgradeScripBeaconImplementation(address implementation) external;
}

interface ICompanyUpgrade {
    function upgradeToAndCall(address implementation, bytes calldata data) external payable;
}

/// @dev Typed dispatch only. An approved payload cannot call a user-selected contract or selector.
library CorporateActions {
    enum Kind {
        ClassCap,
        SeriesCap,
        DefineClass,
        DefineSeries,
        UpdateClass,
        Reassign,
        CreatePrinter,
        VotingRate,
        Conversion,
        Policy,
        ReplaceBody,
        Upgrade,
        Split,
        // Opt-in: officers may add certificate types to one capped class within a fixed allowance.
        PreapproveCertificates
    }
    enum Component {
        Company,
        Issuance,
        Deals,
        Rounds,
        Capitalization,
        Governance,
        PrinterBeacon,
        ScripBeacon
    }
    enum Mode {
        Immediate,
        Timelock,
        OfficerConfirmed
    }
    enum Proposers {
        Body,
        Officers,
        Holders,
        AnyAuthorized
    }

    struct Policy {
        bool body;
        bool withdrawal;
        bool proposerCancel;
        bool bodyCancel;
        Mode mode;
        Proposers proposers;
        uint64 delay;
        Voting.Requirement[] requirements;
    }

    /// @dev Kind.Policy carries a list. All changes pass or fail together under the current Policy rule.
    struct PolicyChange {
        Kind kind;
        uint128 scope;
        Policy policy;
    }

    struct Limit {
        uint128 id;
        CapitalizationManager.Status status;
        uint256 authorized;
    }

    struct ClassTerms {
        uint128 id;
        SecurityClass classType;
        string uri;
        address extension;
        bytes data;
    }

    error BadAction();

    function validate(Kind kind, Policy memory policy) external pure {
        if (
            (!policy.body && policy.requirements.length == 0) || policy.requirements.length > 8
                || (policy.proposers == Proposers.Holders && policy.requirements.length == 0)
                || (policy.mode == Mode.Timelock) != (policy.delay != 0)
        ) revert BadAction();
        if (
            kind == Kind.ReplaceBody
                && (
                    policy.body || policy.bodyCancel || policy.proposerCancel || policy.proposers != Proposers.Holders
                        || policy.mode != Mode.Immediate
                )
        ) revert BadAction();
        for (uint256 i; i < policy.requirements.length; ++i) {
            Voting.validate(policy.requirements[i]);
            for (uint256 j; j < i; ++j) {
                if (policy.requirements[i].group == policy.requirements[j].group) revert BadAction();
            }
        }
    }

    /// @notice Resolve the rule that applies to an action and the legal classes it touches.
    /// @return policyScope Class or series whose specific rule applies
    /// @return compound True when a split also amends the class cap
    /// @return a First affected class, zero if none
    /// @return b Second affected class, zero if none
    function scopes(IGovernedCompany company, Kind kind, bytes memory data)
        external
        view
        returns (uint128 policyScope, bool compound, uint128 a, uint128 b)
    {
        CapitalizationManager cm = CapitalizationManager(company.capitalizationManager());
        if (kind == Kind.Policy) {
            PolicyChange[] memory changes = abi.decode(data, (PolicyChange[]));
            for (uint256 i; i < changes.length; ++i) {
                if (changes[i].kind == Kind.ReplaceBody) return (0, true, 0, 0);
            }
            return (0, false, 0, 0);
        }
        if (kind == Kind.Split) {
            CapitalizationManager.SplitTerms memory terms = abi.decode(data, (CapitalizationManager.SplitTerms));
            return (terms.classId, terms.newStatus != CapitalizationManager.Status.Undeclared, terms.classId, 0);
        }
        if (kind == Kind.ClassCap || kind == Kind.SeriesCap) {
            uint128 id = abi.decode(data, (Limit)).id;
            if (id == 0) revert BadAction();
            return (id, false, _classOf(cm, Voting.Scope(kind == Kind.SeriesCap, id)), 0);
        }
        if (kind == Kind.DefineSeries) {
            (, a) = abi.decode(data, (Limit, uint128));
        } else if (kind == Kind.UpdateClass) {
            a = abi.decode(data, (ClassTerms)).id;
        } else if (kind == Kind.CreatePrinter) {
            (, a,,) = abi.decode(data, (CyberCertData, uint128, uint128, address));
        } else if (kind == Kind.VotingRate) {
            a = _classOf(cm, abi.decode(data, (Voting.Rate)).scope);
        } else if (kind == Kind.PreapproveCertificates) {
            a = abi.decode(data, (IssuanceManagerStorage.CertificateMandate)).classId;
        } else if (kind == Kind.Reassign) {
            address printer;
            (printer, a,) = abi.decode(data, (address, uint128, uint128));
            (uint256 current,) = cm.scopeOf(printer);
            b = uint128(current);
        } else if (kind == Kind.Conversion) {
            Voting.Scope memory source;
            (source, b,,) = abi.decode(data, (Voting.Scope, uint128, uint64, uint64));
            a = _classOf(cm, source);
        }
    }

    function _classOf(CapitalizationManager cm, Voting.Scope memory scope) private view returns (uint128) {
        uint128 c = scope.series ? uint128(cm.parentClass(scope.id)) : scope.id;
        if (c == 0) revert BadAction();
        return c;
    }

    /// @dev Neither constituent approval can be weakened by combining two policies.
    function combine(
        Policy memory policy,
        Policy memory extraPolicy,
        Voting.Requirement[] memory extra,
        uint256 total,
        bool unifyWithdrawal
    ) external pure returns (Policy memory) {
        uint256 primary = policy.requirements.length;
        if (total > 8) revert BadAction();
        if (primary != 0 && extraPolicy.requirements.length != 0 && policy.withdrawal != extraPolicy.withdrawal) {
            if (!unifyWithdrawal) revert BadAction();
            policy.withdrawal = true;
        } else if (primary == 0) {
            policy.withdrawal = extraPolicy.withdrawal;
        }
        policy.body = policy.body || extraPolicy.body;
        policy.proposerCancel = policy.proposerCancel && extraPolicy.proposerCancel;
        policy.bodyCancel = policy.bodyCancel && extraPolicy.bodyCancel;
        if (extraPolicy.delay > policy.delay) policy.delay = extraPolicy.delay;
        if (extraPolicy.mode > policy.mode) policy.mode = extraPolicy.mode;
        Voting.Requirement[] memory combined = new Voting.Requirement[](total);
        for (uint256 i; i < total; ++i) {
            combined[i] = i < primary ? policy.requirements[i] : extra[i - primary];
        }
        policy.requirements = combined;
        return policy;
    }

    function target(IGovernedCompany company, Kind kind, bytes memory data) public view returns (address) {
        if (kind == Kind.Upgrade) {
            (Component component,,) = abi.decode(data, (Component, address, bytes));
            if (component == Component.Company) return address(company);
            if (component == Component.Capitalization) return company.capitalizationManager();
            if (component == Component.Governance) return address(this);
            if (component == Component.Deals) return company.dealManager();
            if (component == Component.Rounds) return company.roundManager();
            return company.issuanceManager();
        }
        if (
            kind == Kind.ClassCap || kind == Kind.SeriesCap || kind == Kind.DefineSeries || kind == Kind.Conversion
                || kind == Kind.Split
        ) return company.capitalizationManager();
        if (
            kind == Kind.CreatePrinter || kind == Kind.DefineClass || kind == Kind.UpdateClass || kind == Kind.Reassign
                || kind == Kind.PreapproveCertificates
        ) {
            return company.issuanceManager();
        }
        if (kind == Kind.ReplaceBody) return address(company);
        return address(this);
    }

    function execute(
        IGovernedCompany company,
        Voting.Book storage book,
        Kind kind,
        bytes memory data,
        uint256 id,
        uint64 deadline,
        uint256 epoch
    ) external {
        CapitalizationManager cm = CapitalizationManager(company.capitalizationManager());
        IGovernedRegister im = IGovernedRegister(company.issuanceManager());
        if (kind == Kind.ClassCap || kind == Kind.SeriesCap) {
            Limit memory limit = abi.decode(data, (Limit));
            if (kind == Kind.ClassCap) cm.declareClassCap(limit.id, limit.status, limit.authorized, id);
            else cm.declareSeriesCap(limit.id, limit.status, limit.authorized, id);
        } else if (kind == Kind.Split) {
            cm.prepareSplit(abi.decode(data, (CapitalizationManager.SplitTerms)), id);
        } else if (kind == Kind.DefineSeries) {
            (Limit memory limit, uint128 parent) = abi.decode(data, (Limit, uint128));
            cm.defineSeries(limit.id, parent, limit.status, limit.authorized, id);
        } else if (kind == Kind.DefineClass) {
            (ClassTerms memory terms, Limit memory limit, uint64 num, uint64 den) =
                abi.decode(data, (ClassTerms, Limit, uint64, uint64));
            uint256 created = im.defineSecurityClass(terms.classType, terms.uri, terms.extension, terms.data);
            if (created != limit.id || created != terms.id) revert BadAction();
            cm.declareClassCap(created, limit.status, limit.authorized, id);
            Voting.setRate(book, Voting.Rate(Voting.Scope(false, terms.id), 0, 0, num, den), cm);
        } else if (kind == Kind.UpdateClass) {
            ClassTerms memory terms = abi.decode(data, (ClassTerms));
            im.updateSecurityClass(terms.id, terms.classType, terms.uri, terms.extension, terms.data);
        } else if (kind == Kind.Reassign) {
            (address printer, uint128 c, uint128 s) = abi.decode(data, (address, uint128, uint128));
            im.assignPrinterScope(printer, c, s);
        } else if (kind == Kind.CreatePrinter) {
            (CyberCertData memory p, uint128 c, uint128 s, address creator) =
                abi.decode(data, (CyberCertData, uint128, uint128, address));
            if (creator != address(0)) {
                im.authorizePrinter(creator, p, c, s, deadline, epoch);
            } else {
                im.createPrinterForClass(
                    p.defaultLegend, p.name, p.symbol, p.uri, p.securitySeries, p.extension, p.seriesData, c, s
                );
            }
        } else if (kind == Kind.PreapproveCertificates) {
            im.preapproveCertificates(abi.decode(data, (IssuanceManagerStorage.CertificateMandate)), epoch);
        } else if (kind == Kind.VotingRate) {
            Voting.setRate(book, abi.decode(data, (Voting.Rate)), cm);
        } else if (kind == Kind.Conversion) {
            (Voting.Scope memory source, uint128 dest, uint64 num, uint64 den) =
                abi.decode(data, (Voting.Scope, uint128, uint64, uint64));
            cm.setConversion(source.series, source.id, dest, num, den, id);
        } else if (kind == Kind.ReplaceBody) {
            company.nominateGoverningBody(abi.decode(data, (address)), deadline, epoch, id);
        } else if (kind == Kind.Upgrade) {
            (Component component, address implementation, bytes memory init) =
                abi.decode(data, (Component, address, bytes));
            address proxy = target(company, kind, data);
            if (proxy.code.length == 0 || implementation.code.length == 0) revert BadAction();
            if (component == Component.PrinterBeacon || component == Component.ScripBeacon) {
                if (init.length != 0) revert BadAction();
                if (component == Component.PrinterBeacon) im.upgradeCertPrinterBeaconImplementation(implementation);
                else im.upgradeScripBeaconImplementation(implementation);
            } else {
                ICompanyUpgrade(proxy).upgradeToAndCall(implementation, init);
            }
        } else {
            revert BadAction();
        }
    }
}
