// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {CyberCertData} from "../CyberCorpConstants.sol";

/// @notice EIP-712 types that let a wallet show the terms of a governed round.
/// @dev The round economics are the original EscrowedSignatureData as a nested struct, so its hash and
/// the stored target commitment are enough to rebuild the officer's message later.
library RoundTargets {
    string internal constant CERTIFICATE =
        "CertificateTerms(string name,string symbol,string uri,uint8 securityClass,uint8 securitySeries,address extension,bytes seriesData,string[] defaultLegend)";
    string internal constant ROUND =
        "EscrowedSignatureData(bytes32 roundId,uint8 seriesType,uint256 raiseCap,uint256 minTicket,uint256 maxTicket,uint8 roundType,uint256 startTime,uint256 endTime,bytes32 templateId,address paymentToken,uint256 pricePerUnit,uint256 valuation,address companyAddress)";
    string internal constant TARGET =
        "IssuanceTarget(address certPrinter,uint256 classId,uint256 seriesId,uint256 splitEpoch)";
    string internal constant TARGETS =
        "RoundTargets(IssuanceTarget[] targets,CertificateTerms[] newCertificates,uint256 minimumRaise,uint256 minimumDeadline,address officer)";

    bytes32 internal constant CERTIFICATE_TYPEHASH = keccak256(bytes(CERTIFICATE));
    bytes32 internal constant TARGET_TYPEHASH = keccak256(bytes(TARGET));
    bytes32 internal constant TARGETS_TYPEHASH = keccak256(abi.encodePacked(TARGETS, CERTIFICATE, TARGET));
    // Referenced types follow in alphabetical order, as EIP-712 requires.
    bytes32 internal constant ESCROW_TYPEHASH = keccak256(
        abi.encodePacked(
            "EscrowedSignatureDataV2(EscrowedSignatureData round,RoundTargets issuance)",
            CERTIFICATE,
            ROUND,
            TARGET,
            TARGETS
        )
    );
    bytes32 internal constant SUPPLEMENTAL_TYPEHASH = keccak256(
        abi.encodePacked(
            "RoundSupplementalDataV2(address company,address roundManager,bytes32 formationHash,bytes32 termsHash,RoundTargets issuance,address officer,uint64 expires)",
            CERTIFICATE,
            TARGET,
            TARGETS
        )
    );

    function target(address printer, uint256 classId, uint256 seriesId, uint256 epoch)
        internal
        pure
        returns (bytes32)
    {
        return keccak256(abi.encode(TARGET_TYPEHASH, printer, classId, seriesId, epoch));
    }

    /// @param targets Ordered target() hashes. Order matters because round terms are indexed by printer.
    /// @param created Creation terms of new certificates, empty when the round uses existing printers
    function hash(
        bytes32[] memory targets,
        CyberCertData[] memory created,
        uint256 minimum,
        uint256 deadline,
        address officer
    ) internal pure returns (bytes32) {
        bytes32[] memory certificates = new bytes32[](created.length);
        for (uint256 i; i < created.length; ++i) {
            certificates[i] = _certificate(created[i]);
        }
        return keccak256(
            abi.encode(
                TARGETS_TYPEHASH,
                keccak256(abi.encodePacked(targets)),
                keccak256(abi.encodePacked(certificates)),
                minimum,
                deadline,
                officer
            )
        );
    }

    function _certificate(CyberCertData memory d) private pure returns (bytes32) {
        bytes32[] memory legend = new bytes32[](d.defaultLegend.length);
        for (uint256 i; i < legend.length; ++i) {
            legend[i] = keccak256(bytes(d.defaultLegend[i]));
        }
        return keccak256(
            abi.encode(
                CERTIFICATE_TYPEHASH,
                keccak256(bytes(d.name)),
                keccak256(bytes(d.symbol)),
                keccak256(bytes(d.uri)),
                d.securityClass,
                d.securitySeries,
                d.extension,
                keccak256(d.seriesData),
                keccak256(abi.encodePacked(legend))
            )
        );
    }
}
