// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {ICapitalizationHook, IClassEpochs, IGovernedCompany} from "../interfaces/ICorporateGovernance.sol";
import "../storage/RoundManagerStorage.sol";
import {RoundTargets} from "./RoundTargets.sol";
import {Math} from "openzeppelin-contracts/utils/math/Math.sol";

/// @dev Delegate-called by RoundManager. Pin amounts per agreement before a minimum becomes binding.
library RoundGovernance {
    error InvalidCert();
    error InvalidEscrowedSignature();
    error InvalidAmount();
    error RoundAlreadyExists();
    error NotCompanyOfficer(address signer);
    error InvalidCommitments();

    event RoundCreated(bytes32 indexed roundId, address indexed corp, Round round, bool publicRound);
    event TargetsBound(bytes32 indexed roundId, bytes32 commitment, uint8 version);

    function createNew(Round memory draft, CyberCertData[] memory data, uint256 minimum, uint256 deadline)
        external
        returns (bytes32)
    {
        _validate(draft, data.length);
        RoundManagerStorage.createRound(LexScrowStorage.getCorp(), draft, data);
        return _authorize(draft, data, minimum, deadline);
    }

    function createExisting(Round memory draft, address[] memory printers, uint256 minimum, uint256 deadline)
        external
        returns (bytes32)
    {
        _validate(draft, printers.length);
        RoundManagerStorage.createRoundWithPrinters(draft, printers);
        return _authorize(draft, new CyberCertData[](0), minimum, deadline);
    }

    function _validate(Round memory roundDraft, uint256 certCount) private view {
        // Validate lengths of per-cert details
        if (roundDraft.legalDetails.length != certCount) revert InvalidCert();
        if (roundDraft.extensionData.length != certCount) revert InvalidCert();
        if (roundDraft.escrowedSignature.length == 0) revert InvalidEscrowedSignature();
        if (roundDraft.pricePerUnit == 0) revert InvalidAmount();

        address corp = LexScrowStorage.getCorp();

        roundDraft.id = keccak256(
            abi.encodePacked(
                roundDraft.seriesType,
                roundDraft.raiseCap,
                roundDraft.minTicket,
                roundDraft.maxTicket,
                uint8(roundDraft.roundType),
                roundDraft.startTime,
                roundDraft.endTime,
                roundDraft.templateId,
                roundDraft.paymentToken,
                roundDraft.pricePerUnit,
                roundDraft.valuation,
                corp
            )
        );

        if (RoundManagerStorage.getRound(roundDraft.id).id != bytes32(0)) revert RoundAlreadyExists();
    }

    // Recompute the ordered identities from the actual registered printers, including CREATE2 results.
    // A changed deployment index or mapping therefore rolls back the whole creation.
    function _authorize(Round memory roundDraft, CyberCertData[] memory created, uint256 minimum, uint256 deadline)
        private
        returns (bytes32)
    {
        address corp = LexScrowStorage.getCorp();
        bytes32 base = RoundManagerStorage._hashEscrowedSignatureData(
            RoundManagerStorage.EscrowedSignatureData({
                roundId: roundDraft.id,
                seriesType: uint8(roundDraft.seriesType),
                raiseCap: roundDraft.raiseCap,
                minTicket: roundDraft.minTicket,
                maxTicket: roundDraft.maxTicket,
                roundType: uint8(roundDraft.roundType),
                startTime: roundDraft.startTime,
                endTime: roundDraft.endTime,
                templateId: roundDraft.templateId,
                paymentToken: roundDraft.paymentToken,
                pricePerUnit: roundDraft.pricePerUnit,
                valuation: roundDraft.valuation,
                companyAddress: corp
            })
        );
        RoundManagerStorage.RoundManagerData storage ds = RoundManagerStorage.roundManagerStorage();
        bool legacy = true;
        bytes32 targets;
        if (ds.governance != address(0)) {
            if (!IGovernedCompany(corp).governanceActive()) revert RoundManagerStorage.StaleRound();
            // Only pre-existing v5 companies can have outstanding authorizations from the old domain.
            legacy = IGovernedCompany(corp).formationHash() == 0;
            IClassEpochs cm = IClassEpochs(IGovernedCompany(corp).capitalizationManager());
            bytes32[] memory ordered = new bytes32[](roundDraft.certPrinter.length);
            for (uint256 i; i < ordered.length; ++i) {
                address printer = roundDraft.certPrinter[i];
                (uint256 c, uint256 s) = cm.scopeOf(printer);
                if (cm.preparing(printer)) revert RoundManagerStorage.StaleRound();
                uint256 epoch = cm.currentSplitEpoch(printer);
                if (epoch != 0) legacy = false;
                ds.splitEpoch[roundDraft.id][printer] = epoch;
                ordered[i] = RoundTargets.target(printer, c, s, epoch);
            }
            targets = RoundTargets.hash(ordered, created, minimum, deadline, roundDraft.authorityOfficer);
        }
        if (
            targets != 0
                && EIP712Lib.verifySignature(
                    "RoundManager",
                    "1",
                    address(this),
                    roundDraft.authorityOfficer,
                    RoundManagerStorage.withTargets(base, targets),
                    roundDraft.escrowedSignature
                )
        ) {
            ds.targetCommitment[roundDraft.id] = targets;
            emit TargetsBound(roundDraft.id, targets, 2);
        } else if (
            !legacy
                || !EIP712Lib.verifySignature(
                    "RoundManager", "1", address(this), roundDraft.authorityOfficer, base, roundDraft.escrowedSignature
                )
        ) {
            revert InvalidEscrowedSignature();
        }
        // Check officer status after signature verification so stolen/wrong-domain signatures
        // still fail on the signature boundary (Hexens MTLX1-41).
        // A new certificate type is a governed power. Outside roles alone cannot authorize one.
        if (
            !ICyberCorp(corp).isCyberCORPOfficer(roundDraft.authorityOfficer)
                || (
                    targets != 0 && created.length != 0
                        && !IGovernedCompany(corp).isGovernanceOfficer(roundDraft.authorityOfficer)
                )
        ) {
            revert NotCompanyOfficer(roundDraft.authorityOfficer);
        }
        RoundManagerStorage.setRound(roundDraft.id, roundDraft);
        emit RoundCreated(roundDraft.id, corp, roundDraft, roundDraft.publicRound);
        return roundDraft.id;
    }

    function reserve(bytes32 roundId, bytes32[] calldata ids, bool opening) external {
        RoundManagerStorage.RoundManagerData storage ds = RoundManagerStorage.roundManagerStorage();
        if (!opening && ds.governance == address(0)) {
            ds.unseeded[roundId] = true;
            ++ds.unseededRounds;
            return;
        }
        address cm = IGovernedCompany(LexScrowStorage.getCorp()).capitalizationManager();
        if (opening) {
            if (msg.sender != cm || ds.governance != address(0)) revert InvalidCommitments();
            if (roundId == bytes32(0) && ids.length == 0) {
                if (ds.unseededRounds != 0) revert InvalidCommitments();
                ds.reconciled = true;
                return;
            }
        }
        if (!ds.minRaiseMet[roundId] || ds.committedTotal[roundId] == 0) revert InvalidCommitments();
        Round storage round = ds.rounds[roundId];
        uint8 decimals = IERC20Metadata(round.paymentToken).decimals();
        uint256 listed;
        for (uint256 i; i < ids.length; ++i) {
            bytes32 id = ids[i];
            uint256 amount = ds.committedAmount[id];
            if (ds.agreementToRound[id] != roundId || amount == 0 || ds.reservationBook[id] != address(0)) {
                revert InvalidCommitments();
            }
            listed += amount;
            uint256 normalized = amount;
            if (decimals < 18) normalized *= 10 ** (18 - decimals);
            else if (decimals > 18) normalized /= 10 ** (decimals - 18);
            uint256 units = Math.mulDiv(normalized, 1e18, round.pricePerUnit);
            if (units == 0) revert InvalidAmount();
            ds.committedUnits[id] = units;
            ds.paymentDecimals[id] = decimals;
            ds.reservationBook[id] = cm;
            for (uint256 j; j < round.certPrinter.length; ++j) {
                ICapitalizationHook(cm).reserve(round.certPrinter[j], id, units);
            }
        }
        if (listed != ds.committedTotal[roundId]) revert InvalidCommitments();
        if (opening) {
            RoundManagerStorage.clearUnseeded(ds, roundId);
            ds.reconciled = true;
        }
    }
}
