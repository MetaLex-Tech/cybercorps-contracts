// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {IClassEpochs, IGovernedCompany, IGovernedIssuance} from "../interfaces/ICorporateGovernance.sol";
import {IGovernanceCheckpoints} from "../interfaces/ICorporateGovernance.sol";

import {CyberCertData} from "../CyberCorpConstants.sol";
import {EIP712Lib} from "../libs/EIP712Lib.sol";
import {Round} from "../libs/RoundLib.sol";
import {RoundTargets} from "./RoundTargets.sol";

interface IBoundRound {
    function signedTargets(bytes32 roundId) external view returns (bytes32);
}

interface IFormationRoundExecutor {
    function executeFormationRound(
        bytes32 termsHash,
        Round calldata draft,
        address[] calldata printers,
        uint256 minimum,
        uint256 deadline
    ) external returns (bytes32);
}

/// @dev Linked into the two deployment factories. Keep the issuer and every privileged target
/// from deployment. A relayer cannot supply an arbitrary manager for the factory to call.
library FormationRounds {
    struct Terms {
        Round draft;
        uint256[] printerIndices;
        uint256 minimum;
        uint256 deadline;
    }

    struct Authorization {
        bytes32 configuration;
        bytes32 terms;
        address officer;
        address manager;
        uint64 expires;
        uint256 printerCount;
    }

    /// @custom:storage-location erc7201:cybercorp.factory.rounds
    struct Layout {
        mapping(address => Authorization) pending;
    }

    error InvalidRoundAuthorization();

    event RoundDeferred(address indexed company, bytes32 termsHash, uint64 expires);
    event FormationRoundCreated(address indexed company, bytes32 indexed roundId, bytes32 targetsHash);

    function _layout() private pure returns (Layout storage s) {
        bytes32 slot =
            keccak256(abi.encode(uint256(keccak256("cybercorp.factory.rounds")) - 1)) & ~bytes32(uint256(0xff));
        assembly ("memory-safe") {
            s.slot := slot
        }
    }

    function record(
        address company,
        bytes32 configuration,
        bytes32 terms,
        address officer,
        address manager,
        uint64 expires
    ) external {
        if (terms == 0) return;
        uint256 count = IGovernedIssuance(IGovernedCompany(company).issuanceManager()).printersLength();
        if (count == 0) revert InvalidRoundAuthorization();
        _layout().pending[company] = Authorization(configuration, terms, officer, manager, expires, count);
        emit RoundDeferred(company, terms, expires);
    }

    function complete(
        string memory domain,
        address issuer,
        bytes calldata encoded,
        bytes calldata officerSig,
        bytes calldata metadataSig
    ) external returns (bytes32 id) {
        Authorization memory auth = _layout().pending[issuer];
        IGovernedCompany company = IGovernedCompany(issuer);
        if (
            auth.terms == 0 || keccak256(encoded) != auth.terms || block.timestamp > auth.expires
                || !company.governanceActive() || !company.isGovernanceOfficer(auth.officer)
                || auth.manager != company.roundManager()
                || IGovernanceCheckpoints(company.governanceManager()).governanceEpoch() != 1
        ) {
            revert InvalidRoundAuthorization();
        }
        Terms memory t = abi.decode(encoded, (Terms));
        if (
            t.draft.authorityOfficer != auth.officer || t.draft.escrowedSignature.length != 0
                || t.draft.certPrinter.length != 0 || t.draft.id != 0 || t.printerIndices.length == 0
                || (t.minimum == 0 && t.deadline != 0)
        ) revert InvalidRoundAuthorization();

        IGovernedIssuance im = IGovernedIssuance(company.issuanceManager());
        IClassEpochs cm = IClassEpochs(company.capitalizationManager());
        address[] memory printers = new address[](t.printerIndices.length);
        bytes32[] memory ordered = new bytes32[](printers.length);
        for (uint256 i; i < printers.length; ++i) {
            if (t.printerIndices[i] >= auth.printerCount) revert InvalidRoundAuthorization();
            address printer = im.printers(t.printerIndices[i]);
            (uint256 c, uint256 s) = cm.scopeOf(printer);
            // The original formation authorization always referred to the initial denomination.
            if (cm.currentSplitEpoch(printer) != 0) revert InvalidRoundAuthorization();
            printers[i] = printer;
            ordered[i] = RoundTargets.target(printer, c, s, 0);
        }
        bytes32 targets = RoundTargets.hash(ordered, new CyberCertData[](0), t.minimum, t.deadline, auth.officer);
        bytes32 message = keccak256(
            abi.encode(
                RoundTargets.SUPPLEMENTAL_TYPEHASH,
                issuer,
                auth.manager,
                auth.configuration,
                auth.terms,
                targets,
                auth.officer,
                auth.expires
            )
        );
        if (!EIP712Lib.verifySignature(domain, "1", address(this), auth.officer, message, metadataSig)) {
            revert InvalidRoundAuthorization();
        }

        delete _layout().pending[issuer];
        t.draft.escrowedSignature = officerSig;
        id = IFormationRoundExecutor(issuer).executeFormationRound(
            auth.terms, t.draft, printers, t.minimum, t.deadline
        );
        if (IBoundRound(auth.manager).signedTargets(id) != targets) revert InvalidRoundAuthorization();
        emit FormationRoundCreated(issuer, id, targets);
    }
}
