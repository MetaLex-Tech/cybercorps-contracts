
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

import {RoundTargets} from "../governance/RoundTargets.sol";
import "openzeppelin-contracts/token/ERC20/extensions/IERC20Metadata.sol";
import "../interfaces/IIssuanceManager.sol";
import "../interfaces/ICondition.sol";
import "../interfaces/ILedgerEntryToken.sol";
import "../interfaces/ICyberAgreementRegistry.sol";
import "../interfaces/ILexChex.sol";
import "../interfaces/IRoundManagerFactory.sol";
import "../libs/EIP712Lib.sol";
import "../libs/RoundLib.sol";
import "../storage/LexScrowStorage.sol";
import "../storage/LedgerEntryTokenStorage.sol";
import "../CyberCorpConstants.sol";
import {ICapitalizationHook,IGovernedCompany,IClassEpochs} from "../interfaces/ICorporateGovernance.sol";
import {Math} from "openzeppelin-contracts/utils/math/Math.sol";

interface ILexChexMinter {
    function requestMintFor(
        MintRequest calldata request,
        bytes32 templateId,
        uint256 salt,
        string[] memory globalValues,
        address[] memory parties,
        string[][] memory partyValues,
        bytes memory agreementSignature
    ) external returns (bytes32 agreementId, uint256 tokenId);
}

/// @notice Certificate data structure for creating new certificates
struct EOI {
    string name;
    string investorType;
    string jurisdiction;
    string contact;
    uint256 minAmount;
    uint256 maxAmount;
    uint256 expiry;
    bool naturalPerson;
    LexChexDetails lexchexDetails;
}

struct MintRequest {
    uint256 uuid;
    address owner;
    string investorName;
    string investorType;
    string investorJurisdiction;
    string investorContact;
    uint256 mintPrice;
    uint256 expiry;
    address paymentToken;
}

struct LexChexDetails {
    MintRequest request;
    bytes32 templateId;
    uint256 salt;
    string[] globalValues;
    address[] parties;
    string[][] partyValues;
    bytes agreementSignature;
}

/// @title RoundManagerStorage
/// @notice Storage library for the RoundManager contract that handles persistent data storage
/// @dev Uses the unstructured storage pattern to manage round-related data
library RoundManagerStorage {
    // Storage slot for our struct
    bytes32 constant STORAGE_POSITION = keccak256("cybercorp.round.manager.storage.v1");

    error InvalidCertPrinter();
    error DuplicateCertPrinter();

    // Minimum raise (DEPLOY_VERSION 5.1). RoundManager declares the same errors and events.
    error InvalidRound();
    error RoundNotOpen();
    error InvalidAllocation();
    error AlreadyAllocated();
    error InvalidMinimum();
    error MinimumNotMet();
    error MinimumAlreadyMet();
    error MinimumAlreadySet();
    error SignedEndTimeAlreadySet();
    error SignedEndTimeMismatch();
    error InvalidEscrowedSignature();
    error NotCompanyOfficer(address signer);
    error EndTimeReductionRestricted();
    error EndTimeAfterMinimumDeadline();
    error ArrayLengthMismatch();
    error AgreementNotInRound(bytes32 agreementId);
    error NotCommitted(bytes32 agreementId);
    error CommitmentLocked(bytes32 agreementId);
    error SettleWindowTooShort(bytes32 agreementId);
    error CommitmentListInvalid();

    event RoundMinimumSet(bytes32 indexed roundId, uint256 minRaise, uint256 deadline);
    event EscrowedSignatureRenewed(bytes32 indexed roundId);
    event RoundEndTimeUpdated(bytes32 indexed roundId, uint256 oldEndTime, uint256 newEndTime);
    event RoundClosed(bytes32 indexed roundId, uint256 closedAt);
    event AllocationCommitted(bytes32 indexed agreementId, bytes32 indexed roundId, uint256 amount, uint256 committedTotal);
    event AllocationUncommitted(bytes32 indexed agreementId, bytes32 indexed roundId, uint256 amount, uint256 committedTotal);

    /// @notice Time a committed escrow must stay open when committed and when the minimum is met,
    /// so the commitment can still settle before the registry refuses to finalize it.
    uint256 internal constant SETTLE_WINDOW = 2 days;

    // EIP-712 escrowed-signature domain (authority officer authorizes round parameters off-chain).
    string constant EIP712_NAME = "RoundManager";
    string constant EIP712_VERSION = "1";
    bytes32 constant ESCROWEDSIGNATUREDATA_TYPEHASH = keccak256(
        "EscrowedSignatureData(bytes32 roundId,uint8 seriesType,uint256 raiseCap,uint256 minTicket,uint256 maxTicket,uint8 roundType,uint256 startTime,uint256 endTime,bytes32 templateId,address paymentToken,uint256 pricePerUnit,uint256 valuation,address companyAddress)"
    );

    struct EscrowedSignatureData {
        bytes32 roundId;
        uint8 seriesType;
        uint256 raiseCap;
        uint256 minTicket;
        uint256 maxTicket;
        uint8 roundType;
        uint256 startTime;
        uint256 endTime;
        bytes32 templateId;
        address paymentToken;
        uint256 pricePerUnit;
        uint256 valuation;
        address companyAddress;
    }

    /// @notice Main storage layout struct that holds all round manager data
    /// @dev Uses unstructured storage pattern to avoid storage collisions
    struct RoundManagerData {
        /// @notice Reference to the issuance manager contract
        IIssuanceManager issuanceManager;
        address upgradeFactory;
        address lexChex;
        address lexChexCondition;
        address lexChexMinter;
        
        /// @notice Mapping from round IDs to their data
        mapping(bytes32 => Round) rounds;
        
        /// @notice Mapping from agreement IDs to their round ID
        mapping(bytes32 => bytes32) agreementToRound;
        
        /// @notice Mapping from round IDs to list of agreement IDs
        mapping(bytes32 => bytes32[]) roundToAgreements;
        
        /// @notice Mapping from agreement IDs to EOI data
        mapping(bytes32 => EOI) agreementToEOI;

        // Appended in DEPLOY_VERSION 5.1. New fields go after this point only.

        /// @notice Minimum amount a round must raise before any allocation is kept (0 = no minimum)
        mapping(bytes32 => uint256) minRaise;

        /// @notice Latest end time a round with an unmet minimum can be extended to
        mapping(bytes32 => uint256) minRaiseDeadline;

        /// @notice True once a round's minimum has been marked met
        mapping(bytes32 => bool) minRaiseMet;

        /// @notice Amount the owner committed to allocate to an agreement before the minimum was met
        mapping(bytes32 => uint256) committedAmount;

        /// @notice Sum of open commitments in a round
        mapping(bytes32 => uint256) committedTotal;

        /// @notice The end time that the officer signed, kept when the owner first changes the end time
        /// (0 = not changed since this field was added, so the current end time is the signed one)
        mapping(bytes32 => uint256) signedEndTime;
        address governance;
        mapping(bytes32 => uint256) committedUnits;
        mapping(bytes32 => uint8) paymentDecimals;
        mapping(bytes32 => address) reservationBook;
        mapping(bytes32 => bytes32) targetCommitment;
        mapping(bytes32 => mapping(address => uint256)) splitEpoch;
        // Minimums becoming binding during inactive installation must be included in reconciliation.
        mapping(bytes32 => bool) unseeded;
        uint256 unseededRounds;
        // Explicit opening reconciliation confirmation for v5 upgrades (which have no onchain round list).
        bool reconciled;
    }

    /// @notice Retrieves the storage reference for the RoundManagerData struct
    /// @dev Uses assembly to compute the storage position
    /// @return ds Reference to the RoundManagerData struct in storage
    function roundManagerStorage() internal pure returns (RoundManagerData storage ds) {
        bytes32 position = STORAGE_POSITION;
        assembly {
            ds.slot := position
        }
    }

    function createRound(
        address corp,
        Round memory roundDraft,
        CyberCertData[] memory certData
    )
    internal returns (Round memory) {

        string memory companyName = ICyberCorp(corp)
            .cyberCORPName();
        IIssuanceManager issuanceManager = getIssuanceManager();

        address[] memory certPrinterAddresses = new address[](certData.length);
        for (uint256 i = 0; i < certData.length; i++) {
            ILedgerEntryToken certPrinter = ILedgerEntryToken(
                issuanceManager.createCertPrinter(
                    certData[i].defaultLegend,
                    string.concat(companyName, " ", certData[i].name),
                    certData[i].symbol,
                    certData[i].uri,
                    certData[i].securityClass,
                    certData[i].securitySeries,
                    certData[i].extension,
                    certData[i].seriesData
                )
            );
            certPrinterAddresses[i] = address(certPrinter);
        }

        roundDraft.certPrinter = certPrinterAddresses;
        roundDraft.raised = 0;
        roundDraft.primarySecurityClass = certData.length > 0
            ? certData[0].securityClass
            : SecurityClass.SAFE;
        roundDraft.primarySecuritySeries = certData.length > 0
            ? certData[0].securitySeries
            : SecuritySeries.NA;


        return roundDraft;
    }

    /// @notice Creates a round that issues from existing certificate printers
    /// @dev Each printer must be a registered printer of this issuance manager, or allocation cannot mint.
    /// Each printer must occur one time only, because allocation mints the full units on each printer.
    function createRoundWithPrinters(
        Round memory roundDraft,
        address[] memory certPrinters
    )
    internal returns (Round memory) {
        IIssuanceManager issuanceManager = getIssuanceManager();
        for (uint256 i = 0; i < certPrinters.length; i++) {
            address printer = certPrinters[i];
            if (
                !issuanceManager.isPrinter(printer) ||
                ILedgerEntryToken(printer).issuanceManager() != address(issuanceManager)
            ) revert InvalidCertPrinter();
            for (uint256 j = 0; j < i; j++) {
                if (certPrinters[j] == printer) revert DuplicateCertPrinter();
            }
        }

        roundDraft.certPrinter = certPrinters;
        roundDraft.raised = 0;
        roundDraft.primarySecurityClass = certPrinters.length > 0
            ? ILedgerEntryToken(certPrinters[0]).securityType()
            : SecurityClass.SAFE;
        roundDraft.primarySecuritySeries = certPrinters.length > 0
            ? ILedgerEntryToken(certPrinters[0]).securitySeries()
            : SecuritySeries.NA;


        return roundDraft;
    }

    /// @notice Submits an Expression of Interest for a round
    /// @param roundId The round ID
    /// @param eoi The EOI details
    /// @param globalValues Global values for the agreement
    /// @param partyValues Party values for the agreement (single party: investor)
    /// @param signature Investor's signature for the agreement
    /// @param salt Salt for agreement ID
    /// @param conditions Condition contracts
    /// @param secretHash Secret hash if required
    /// @return agreementId The created agreement ID
    function submitEOI(
        LexScrowStorage.LexScrowData storage ls,
        bytes32 roundId,
        EOI memory eoi,
        string[] memory globalValues,
        string[] memory partyValues,
        bytes memory signature,
        uint256 salt,
        address[] memory conditions,
        bytes32 secretHash
    )
    external // Use external library to save space
    returns (bytes32 agreementId, uint256 tokenId) {
        Round storage round = getRound(roundId);
        _checkDenomination(round,false);
        address counterParty = msg.sender;

        address[] memory parties = new address[](2);
        parties[1] = counterParty;
        parties[0] = round.authorityOfficer;

        string[][] memory partyValuesArray = new string[][](2);
        partyValuesArray[0] = round.roundPartyValues;
        partyValuesArray[1] = partyValues;

        uint256 expiry = _escrowExpiry(round, roundId, eoi.expiry);

        agreementId = ICyberAgreementRegistry(ls.DEAL_REGISTRY)
            .createContract(
                round.templateId,
                salt,
                globalValues,
                parties,
                partyValuesArray,
                secretHash,
                address(this),
                expiry
            );

        Token[] memory corpAssets = new Token[](0);
        Token[] memory buyerAssets = new Token[](1);
        buyerAssets[0] = Token(
            TokenType.ERC20,
            round.paymentToken,
            0,
            eoi.maxAmount,
            true // Will be used as fee token
        );

        // Create the escrow via the shared LexScrowStorage library (no longer duplicated here)
        LexScrowStorage.createEscrow(agreementId, counterParty, corpAssets, buyerAssets, expiry);

        if (round.roundType == RoundType.FCFS) {
            ICyberAgreementRegistry(ls.DEAL_REGISTRY)
                .signContractWithEscrow(
                    round.authorityOfficer,
                    agreementId,
                    round.roundPartyValues,
                    _escrowAttestation(round),
                    false,
                    ""
                );
        }

        ICyberAgreementRegistry(ls.DEAL_REGISTRY)
            .signContractFor(
                counterParty,
                agreementId,
                partyValues,
                signature,
                false,
                ""
            );

        // Update the escrow (set counterparty + endorsements) via the shared LexScrowStorage library
        LexScrowStorage.updateEscrow(agreementId, counterParty, eoi.name);

        setAgreementToRound(agreementId, roundId);
        getRoundToAgreements(roundId).push(agreementId);
        setAgreementToEOI(agreementId, eoi);

        //add round conditions
        for (uint256 i = 0; i < round.roundConditions.length; i++) {
            ls.conditionsByEscrow[agreementId].push(ICondition(round.roundConditions[i]));
        }

        // Add EOI conditions
        for (uint256 i = 0; i < conditions.length; i++) {
            ls.conditionsByEscrow[agreementId].push(ICondition(conditions[i]));
        }

        //add lexchex if public round
        //Commenting this out as we are letting our front end handle this
        /*if (round.publicRound && getLexChexCondition() != address(0)) {
            ls.conditionsByEscrow[agreementId].push(ICondition(getLexChexCondition()));
        }*/
    }

    /// @notice Allocates an amount to an EOI and finalizes the deal
    /// @param agreementId The agreement ID
    /// @param allocatedAmount The amount to allocate
    function allocate(
        LexScrowStorage.LexScrowData storage ls,
        bytes32 agreementId,
        uint256 allocatedAmount
    )
    external // Use external library to save space
    returns (uint256 tokenId, uint256[] memory certIds, uint256 usedAmount, uint256 refund) {
        tokenId = 0;
        bytes32 roundId = getAgreementToRound(agreementId);
        Round storage round = getRound(roundId);
        EOI storage eoi = getAgreementToEOI(agreementId);
        Escrow storage escrow = ls.escrows[agreementId];

        _checkDenomination(round, roundManagerStorage().reservationBook[agreementId] != address(0));
        // Effect: sign the agreement with the escrow signer
        if (
            !ICyberAgreementRegistry(ls.DEAL_REGISTRY)
                .hasSigned(agreementId, round.authorityOfficer)
        ) {
            ICyberAgreementRegistry(ls.DEAL_REGISTRY)
                .signContractWithEscrow(
                    round.authorityOfficer,
                    agreementId,
                    round.roundPartyValues,
                    _escrowAttestation(round),
                    false,
                    ""
                );
        }

        // Calculate units with 1e18 pricePerUnit; convert token amounts <-> 1e18 as needed
        // Since the entire process:
        // 1. convert from payment decimals
        // 2. round-down based on fractional units
        // 3. convert to decimals
        // is always rounding down, it is guaranteed that `usedAmount <= allocatedAmount` and the dust will be refunded

        RoundManagerData storage ds = roundManagerStorage();
        address book = ds.reservationBook[agreementId];
        uint8 paymentDecimals = ds.paymentDecimals[agreementId];
        uint256 units = ds.committedUnits[agreementId];
        if (book == address(0)) {
            paymentDecimals = IERC20Metadata(round.paymentToken).decimals();
            uint256 normalized = allocatedAmount;
            if (paymentDecimals < 18) normalized *= 10 ** (18 - paymentDecimals);
            else if (paymentDecimals > 18) normalized /= 10 ** (paymentDecimals - 18);
            units = Math.mulDiv(normalized, 1e18, round.pricePerUnit);
        }
        uint256 usedAmount1e18 = Math.mulDiv(units, round.pricePerUnit, 1e18);

        // Convert used amount back to token units for escrow/refunds/raised
        uint256 usedAmountToken = usedAmount1e18;
        if (paymentDecimals < 18) {
            usedAmountToken = usedAmount1e18 / (10 ** (18 - paymentDecimals));
        } else if (paymentDecimals > 18) {
            usedAmountToken = usedAmount1e18 * (10 ** (paymentDecimals - 18));
        }
        usedAmount = usedAmountToken;

        // Since the conversion from `usedAmount1e18` to `usedAmountToken` is always rounding down,
        // it is guaranteed that `real(usedAmountToken) <= real(investmentUSD)`
        // and the investor would never pay more than documented in the certificates
        uint256 investmentUSD = usedAmount1e18; // 18-decimal USD precision

        // Create certificate
        string memory officerName = round.officerName;
        string memory officerTitle = round.officerTitle;

        IIssuanceManager issuanceManager = getIssuanceManager();

        // Create one certificate per printer, using per-index legalDetails/extensionData
        certIds = new uint256[](round.certPrinter.length);
        for (uint256 i = 0; i < round.certPrinter.length; i++) {
            string memory certLegalDetails = "";
            bytes memory certExtensionData = "";
            if (round.legalDetails.length > i) {
                certLegalDetails = round.legalDetails[i];
            }
            if (round.extensionData.length > i) {
                certExtensionData = round.extensionData[i];
            }

            CertificateDetails memory details = CertificateDetails({
                signingOfficerName: officerName,
                signingOfficerTitle: officerTitle,
                investmentAmountUSD: investmentUSD,
                issuerUSDValuationAtTimeOfInvestment: round.valuation,
                unitsRepresented: units,
                legalDetails: certLegalDetails,
                extensionData: certExtensionData
            });

            // Release just this printer, immediately before the mint. Any later refusal rolls both back.
            if (book != address(0)) ICapitalizationHook(book).releaseForSettlement(round.certPrinter[i], agreementId);
            certIds[i] = issuanceManager.createCert(
                round.certPrinter[i],
                address(this),
                details
            );

            //add officer signature from round escrowed signature
            ILedgerEntryToken(round.certPrinter[i]).addIssuerSignature(
                certIds[i],
                round.escrowedSignature
            );
        }

        if (book != address(0)) delete ds.reservationBook[agreementId];
        if (_isStockSecurityClass(round.primarySecurityClass)) {
            bytes memory secondEscrowedSignature = "";
            address corp = LexScrowStorage.getCorp();
            try ICyberCorp(corp).getEscrowedOfficerSignatureCount() returns (uint256 count) {
                if (count > 1) {
                    try ICyberCorp(corp).getEscrowedOfficerSignature(1) returns (bytes memory sig) {
                        secondEscrowedSignature = sig;
                    } catch {}
                }
            } catch {}

            if (secondEscrowedSignature.length > 0) {
                for (uint256 i = 0; i < round.certPrinter.length; i++) {
                    ILedgerEntryToken(round.certPrinter[i]).addIssuerSignature(
                        certIds[i],
                        secondEscrowedSignature
                    );
                }
            }
        }

        escrow.signature = round.escrowedSignature;

        // Add endorsement
        Endorsement memory endorsement = Endorsement({
            endorser: address(this),
            timestamp: block.timestamp,
            signatureHash: escrow.signature,
            registry: ls.DEAL_REGISTRY,
            agreementId: agreementId,
            endorsee: escrow.counterParty,
            endorseeName: eoi.name
        });

        // Effect: loop through certPrinter and add endorsement to each
        for (uint256 i = 0; i < round.certPrinter.length; i++) {
            ILedgerEntryToken(round.certPrinter[i]).addEndorsement(
                certIds[i],
                endorsement
            );
        }

        // Effect: Add to escrow
        // loop through certPrinter and add to escrow
        for (uint256 i = 0; i < round.certPrinter.length; i++) {
            escrow.corpAssets.push(
                Token(TokenType.ERC721, round.certPrinter[i], certIds[i], 1, false)
            );
        }

        // Effect: Calculate refund amount (includes any dust from unit rounding) and update escrowed amount
        refund = escrow.buyerAssets[0].amount - usedAmountToken;
        escrow.buyerAssets[0].amount = usedAmountToken;

        //if the round is public and the eoi submitter does not have a valid lexchex, mint it
        if (_mintsLexChex(round, eoi, escrow.counterParty, usedAmount1e18)) {
            (, tokenId) = ILexChexMinter(getLexChexMinter()).requestMintFor(eoi.lexchexDetails.request, eoi.lexchexDetails.templateId, eoi.lexchexDetails.salt, eoi.lexchexDetails.globalValues, eoi.lexchexDetails.parties, eoi.lexchexDetails.partyValues, eoi.lexchexDetails.agreementSignature);
        }
    }

    /// @dev Escrow and agreement expiry of a new EOI. With timed offers it is the investor's
    /// expiry. Otherwise it is the round end, except on a round with a minimum: there it is at
    /// least the minimum deadline plus `SETTLE_WINDOW`, so an end time extended up to the deadline
    /// also extends the time to commit, meet and settle EOIs submitted earlier. (After the minimum
    /// is met the end time may pass the deadline; a later EOI then expires at the end time.)
    /// Before the minimum is met, `recallEOI` still refunds as soon as the current end time passes.
    function _escrowExpiry(Round storage round, bytes32 roundId, uint256 eoiExpiry) private view returns (uint256) {
        if (round.allowTimedOffers) return eoiExpiry;
        uint256 deadline = roundManagerStorage().minRaiseDeadline[roundId];
        if (deadline == 0) return round.endTime;
        uint256 minimumExpiry = deadline + SETTLE_WINDOW;
        return round.endTime > minimumExpiry ? round.endTime : minimumExpiry;
    }

    /// @dev Whether `allocate` mints a LeXcheX credential for this investor: no valid
    /// credential, a whitelisted payment token, and at least $200k for a natural person or
    /// $1M for an entity (18-decimal USD). Shared by `allocate` and the commitment check.
    function _mintsLexChex(
        Round storage round,
        EOI storage eoi,
        address counterParty,
        uint256 usedAmount1e18
    ) private view returns (bool) {
        // Governed formations do not grant the shared lexchexAuth role (Pashov AI #1), so
        // auto-minting is disabled and any LeXcheX condition is enforced up front.
        if (
            roundManagerStorage().governance != address(0)
                && IGovernedCompany(LexScrowStorage.getCorp()).formationHash() != 0
        ) return false;
        if (ILexChex(getLexChex()).hasValidLexCheX(counterParty)) return false;
        if (!IRoundManagerFactory(getUpgradeFactory()).isWhitelistedToken(round.paymentToken)) return false;
        return eoi.naturalPerson ? usedAmount1e18 >= 200000 * 1e18 : usedAmount1e18 >= 1000000 * 1e18;
    }

    /// @dev The amount `allocate` uses for `amount`, in 18-decimal USD, rounded down to whole
    /// fractional units exactly as `allocate` does.
    function _usedAmount1e18(Round storage round, uint256 amount) private view returns (uint256) {
        uint8 paymentDecimals = IERC20Metadata(round.paymentToken).decimals();
        uint256 amount1e18 = amount;
        if (paymentDecimals < 18) amount1e18 = amount * (10 ** (18 - paymentDecimals));
        else if (paymentDecimals > 18) amount1e18 = amount / (10 ** (paymentDecimals - 18));
        uint256 units = (amount1e18 * 1e18) / round.pricePerUnit;
        return (units * round.pricePerUnit) / 1e18;
    }

    /// @dev The commitment-time condition check. Settlement runs every condition after
    /// `allocate` mints any LeXcheX credential. A commitment that settlement would credential
    /// cannot pass the LeXcheX condition yet, so only that condition is skipped here, and
    /// only for such an investor; every other condition must pass now.
    function _commitConditionsPass(
        LexScrowStorage.LexScrowData storage ls,
        Round storage round,
        EOI storage eoi,
        address counterParty,
        bytes32 agreementId,
        uint256 amount
    ) private view returns (bool) {
        address skipped = _mintsLexChex(round, eoi, counterParty, _usedAmount1e18(round, amount))
            ? getLexChexCondition()
            : address(0);
        ICondition[] storage conditions = ls.conditionsByEscrow[agreementId];
        bytes memory agreementIdBytes = abi.encodePacked(agreementId);
        for (uint256 i = 0; i < conditions.length; i++) {
            if (skipped != address(0) && address(conditions[i]) == skipped) continue;
            if (!conditions[i].checkCondition(address(this), msg.sig, agreementIdBytes)) return false;
        }
        return true;
    }

    /// @notice Retrieves a specific round's data
    /// @param roundId The unique identifier of the round
    /// @return Round The round data struct
    function getRound(bytes32 roundId) internal view returns (Round storage) {
        return roundManagerStorage().rounds[roundId];
    }

    /// @notice Sets a round's data
    /// @param roundId The unique identifier of the round
    /// @param round The round data to store
    function setRound(bytes32 roundId, Round memory round) internal {
        roundManagerStorage().rounds[roundId] = round;
    }

    /// @notice Retrieves the round ID for an agreement
    /// @param agreementId The agreement identifier
    /// @return bytes32 The round ID
    function getAgreementToRound(bytes32 agreementId) internal view returns (bytes32) {
        return roundManagerStorage().agreementToRound[agreementId];
    }

    /// @notice Validates and stores a round's minimum raise and extension deadline, one time only
    /// @dev FCFS rounds allocate inside `submitEOI`, so they cannot hold payments until a minimum.
    function setMinimum(bytes32 roundId, uint256 minRaise, uint256 deadline, bool signed) external {
        RoundManagerData storage ds = roundManagerStorage();
        Round storage round = ds.rounds[roundId];
        if (round.id == bytes32(0)) revert InvalidRound();
        if (ds.minRaise[roundId] != 0) revert MinimumAlreadySet();
        if (!signed && ds.targetCommitment[roundId] != 0) revert InvalidMinimum();
        if (round.roundType != RoundType.FounderApproved) revert InvalidMinimum();
        if (minRaise == 0 || minRaise > round.raiseCap) revert InvalidMinimum();
        if (deadline < round.endTime) revert InvalidMinimum();
        ds.minRaise[roundId] = minRaise;
        ds.minRaiseDeadline[roundId] = deadline;
        emit RoundMinimumSet(roundId, minRaise, deadline);
    }

    /// @notice Keeps the signed end time before the owner changes it. The registry needs it to check the
    /// officer's round signature.
    function recordSignedEndTime(bytes32 roundId) internal {
        RoundManagerData storage ds = roundManagerStorage();
        if (ds.signedEndTime[roundId] == 0) ds.signedEndTime[roundId] = getRound(roundId).endTime;
    }

    /// @notice Sets the signed end time of a round whose end time changed before `signedEndTime` existed.
    /// The officer's round signature must verify with `endTime`, so only the signed value can be set.
    /// @dev Called via delegatecall from RoundManager. external to keep this off RoundManager's bytecode.
    function restoreSignedEndTime(bytes32 roundId, uint256 endTime) external {
        RoundManagerData storage ds = roundManagerStorage();
        if (ds.signedEndTime[roundId] != 0) revert SignedEndTimeAlreadySet();
        Round storage round = getRound(roundId);
        if (round.id == bytes32(0)) revert InvalidRound();
        if (!EIP712Lib.verifySignature(
            EIP712_NAME, EIP712_VERSION, address(this), round.authorityOfficer,
            _escrowedStructHash(round, endTime), round.escrowedSignature
        )) revert SignedEndTimeMismatch();
        ds.signedEndTime[roundId] = endTime;
    }

    /// @notice Sets a new end time for a round. It keeps the end time that the officer signed.
    /// @dev Called via delegatecall from RoundManager. external to keep this off RoundManager's bytecode.
    function setRoundEndTime(bytes32 roundId, uint256 newEndTime) external {
        Round storage round = getRound(roundId);
        if (round.id == bytes32(0)) revert InvalidRound();
        if (round.restrictEndTimeReduction && newEndTime < round.endTime) revert EndTimeReductionRestricted();
        if (isMinimumPending(roundId)) {
            (, uint256 deadline, ) = getRoundMinimum(roundId);
            if (newEndTime > deadline) revert EndTimeAfterMinimumDeadline();
        }
        uint256 oldEndTime = round.endTime;
        recordSignedEndTime(roundId);
        round.endTime = newEndTime;
        emit RoundEndTimeUpdated(roundId, oldEndTime, newEndTime);
    }

    /// @notice Closes a round now. It keeps the end time that the officer signed.
    /// @dev Called via delegatecall from RoundManager. external to keep this off RoundManager's bytecode.
    function closeRoundNow(bytes32 roundId) external {
        Round storage round = getRound(roundId);
        if (round.id == bytes32(0)) revert InvalidRound();
        if (round.restrictEndTimeReduction) revert EndTimeReductionRestricted();
        uint256 oldEndTime = round.endTime;
        recordSignedEndTime(roundId);
        round.endTime = block.timestamp;
        emit RoundEndTimeUpdated(roundId, oldEndTime, block.timestamp);
        emit RoundClosed(roundId, block.timestamp);
    }

    /// @notice Replaces the officer's round signature with a new signature over the same round terms.
    /// The officer signs again when the old signature stops working, for example after the officer's
    /// account moves to contract code or a multisig officer changes its signers.
    /// As at round creation, the signature must not be empty and the signer must be a current officer. Each
    /// later cert carries the signature as the issuer's signature.
    /// @dev Called via delegatecall from RoundManager. external to keep this off RoundManager's bytecode.
    function renewEscrowedSignature(bytes32 roundId, bytes calldata signature) external {
        Round storage round = getRound(roundId);
        if (round.id == bytes32(0)) revert InvalidRound();
        if (signature.length == 0) revert InvalidEscrowedSignature();
        if (!EIP712Lib.verifySignature(
            EIP712_NAME, EIP712_VERSION, address(this), round.authorityOfficer,
            _escrowedStructHash(round, _signedEndTime(round)), signature
        )) revert InvalidEscrowedSignature();
        if (!ICyberCorp(LexScrowStorage.getCorp()).isCyberCORPOfficer(round.authorityOfficer)) {
            revert NotCompanyOfficer(round.authorityOfficer);
        }
        round.escrowedSignature = signature;
        emit EscrowedSignatureRenewed(roundId);
    }

    function _signedEndTime(Round storage round) private view returns (uint256) {
        uint256 signed = roundManagerStorage().signedEndTime[round.id];
        return signed != 0 ? signed : round.endTime;
    }

    /// @notice Returns a round's minimum raise, extension deadline and whether it was met
    function getRoundMinimum(bytes32 roundId) internal view returns (uint256 minRaise, uint256 deadline, bool met) {
        RoundManagerData storage ds = roundManagerStorage();
        return (ds.minRaise[roundId], ds.minRaiseDeadline[roundId], ds.minRaiseMet[roundId]);
    }

    /// @notice True while a round has a minimum that `markMinimumMet` has not marked met yet
    function isMinimumPending(bytes32 roundId) internal view returns (bool) {
        RoundManagerData storage ds = roundManagerStorage();
        return ds.minRaise[roundId] != 0 && !ds.minRaiseMet[roundId];
    }

    /// @notice Committed amount of an agreement (0 = not committed)
    function getCommittedAmount(bytes32 agreementId) internal view returns (uint256) {
        return roundManagerStorage().committedAmount[agreementId];
    }

    /// @notice Sum of open commitments in a round
    function getCommittedTotal(bytes32 roundId) internal view returns (uint256) {
        return roundManagerStorage().committedTotal[roundId];
    }

    /// @notice Sets commitments on a round whose minimum is unmet. Moves no funds.
    /// @dev A positive amount commits or replaces a commitment, checked as `allocate` would check
    /// it: escrow paid and unallocated, at least the ticket and EOI minimum, within the cap, its
    /// conditions met, and the escrow open for at least `SETTLE_WINDOW`. An amount above the
    /// escrowed payment is reduced to it. An amount of 0 removes the commitment.
    function setCommitments(
        LexScrowStorage.LexScrowData storage ls,
        bytes32[] calldata agreementIds,
        uint256[] calldata amounts
    ) external {
        uint256 count = agreementIds.length;
        if (count == 0 || count != amounts.length) revert ArrayLengthMismatch();
        RoundManagerData storage ds = roundManagerStorage();

        bytes32 roundId = ds.agreementToRound[agreementIds[0]];
        Round storage round = ds.rounds[roundId];
        if (round.id == bytes32(0)) revert InvalidRound();
        _checkDenomination(round,false);
        if (ds.minRaise[roundId] == 0) revert InvalidMinimum();
        if (ds.minRaiseMet[roundId]) revert MinimumAlreadyMet();
        if (block.timestamp > round.endTime) revert RoundNotOpen();

        uint256 total = ds.committedTotal[roundId];
        for (uint256 i = 0; i < count; i++) {
            bytes32 agreementId = agreementIds[i];
            if (ds.agreementToRound[agreementId] != roundId) revert AgreementNotInRound(agreementId);
            uint256 previous = ds.committedAmount[agreementId];
            total -= previous;

            uint256 amount = amounts[i];
            if (amount == 0) {
                if (previous == 0) revert NotCommitted(agreementId);
                ds.committedAmount[agreementId] = 0;
                emit AllocationUncommitted(agreementId, roundId, previous, total);
                continue;
            }

            Escrow storage escrow = ls.escrows[agreementId];
            if (escrow.status != EscrowStatus.PAID) revert LexScrowStorage.DealNotPaid();
            if (escrow.corpAssets.length > 0) revert AlreadyAllocated();
            if (escrow.expiry < block.timestamp + SETTLE_WINDOW) revert SettleWindowTooShort(agreementId);

            if (amount > escrow.buyerAssets[0].amount) amount = escrow.buyerAssets[0].amount;
            EOI storage eoi = ds.agreementToEOI[agreementId];
            uint256 minRequired = round.minTicket > eoi.minAmount ? round.minTicket : eoi.minAmount;
            if (amount < minRequired) revert InvalidAllocation();
            total += amount;
            if (round.raised + total > round.raiseCap) revert InvalidAllocation();
            if (!_commitConditionsPass(ls, round, eoi, escrow.counterParty, agreementId, amount)) {
                revert ILexScrowStorage.AgreementConditionsNotMet();
            }

            ds.committedAmount[agreementId] = amount;
            emit AllocationCommitted(agreementId, roundId, amount, total);
        }
        ds.committedTotal[roundId] = total;
    }

    /// @notice Marks a round's minimum met
    /// @dev `committedIds` must list every committed agreement of the round in strictly ascending
    /// order: their amounts must add up to the committed total, so the list is complete, and each
    /// escrow must stay open for at least `SETTLE_WINDOW`, so each commitment can still settle.
    function markMinimumMet(
        LexScrowStorage.LexScrowData storage ls,
        bytes32 roundId,
        bytes32[] calldata committedIds
    ) external returns (uint256 total) {
        RoundManagerData storage ds = roundManagerStorage();
        Round storage round = ds.rounds[roundId];
        if (round.id == bytes32(0)) revert InvalidRound();
        _checkDenomination(round,false);
        uint256 minRaise = ds.minRaise[roundId];
        if (minRaise == 0) revert InvalidMinimum();
        if (ds.minRaiseMet[roundId]) revert MinimumAlreadyMet();
        if (block.timestamp > round.endTime) revert RoundNotOpen();

        total = ds.committedTotal[roundId];
        if (total < minRaise) revert MinimumNotMet();

        uint256 listed;
        bytes32 previous;
        for (uint256 i = 0; i < committedIds.length; i++) {
            bytes32 agreementId = committedIds[i];
            if (i > 0 && agreementId <= previous) revert CommitmentListInvalid();
            previous = agreementId;
            if (ds.agreementToRound[agreementId] != roundId) revert AgreementNotInRound(agreementId);
            uint256 amount = ds.committedAmount[agreementId];
            if (amount == 0) revert NotCommitted(agreementId);
            if (ls.escrows[agreementId].expiry < block.timestamp + SETTLE_WINDOW) {
                revert SettleWindowTooShort(agreementId);
            }
            listed += amount;
        }
        if (listed != total) revert CommitmentListInvalid();

        ds.minRaiseMet[roundId] = true;
    }

    /// @notice Clears a commitment when its payment is refunded
    /// @dev Before the minimum is met any refund clears it. After, neither the owner (`reject`)
    /// nor the investor (`recallEOI`) can refund a committed agreement until its escrow has
    /// expired, when it can no longer settle. Either can then refund it, which frees the round
    /// capacity the commitment held.
    function releaseCommitment(bytes32 agreementId, uint256 escrowExpiry) external {
        RoundManagerData storage ds = roundManagerStorage();
        uint256 amount = ds.committedAmount[agreementId];
        if (amount == 0) return;
        bytes32 roundId = ds.agreementToRound[agreementId];
        if (ds.minRaiseMet[roundId] && block.timestamp <= escrowExpiry) {
            revert CommitmentLocked(agreementId);
        }
        address book = ds.reservationBook[agreementId];
        if (book != address(0)) {
            delete ds.reservationBook[agreementId];
            address[] storage targets = ds.rounds[roundId].certPrinter;
            for (uint256 i; i < targets.length; ++i) ICapitalizationHook(book).release(targets[i], agreementId);
        }
        ds.committedAmount[agreementId] = 0;
        ds.committedTotal[roundId] -= amount;
        if (ds.committedTotal[roundId] == 0) clearUnseeded(ds,roundId);
        emit AllocationUncommitted(agreementId, roundId, amount, ds.committedTotal[roundId]);
    }

    function clearUnseeded(RoundManagerData storage ds,bytes32 roundId) internal {
        if (ds.unseeded[roundId]) {
            delete ds.unseeded[roundId];
            --ds.unseededRounds;
        }
    }

    /// @notice Takes a commitment for settlement after the minimum is met
    function takeCommitment(bytes32 agreementId) internal returns (uint256 amount) {
        RoundManagerData storage ds = roundManagerStorage();
        bytes32 roundId = ds.agreementToRound[agreementId];
        if (!ds.minRaiseMet[roundId]) revert MinimumNotMet();
        amount = ds.committedAmount[agreementId];
        if (amount == 0) revert NotCommitted(agreementId);
        ds.committedAmount[agreementId] = 0;
        ds.committedTotal[roundId] -= amount;
        if (ds.committedTotal[roundId] == 0) clearUnseeded(ds,roundId);
    }

    /// @notice Sets the round ID for an agreement
    /// @param agreementId The agreement identifier
    /// @param roundId The round ID to associate
    function setAgreementToRound(bytes32 agreementId, bytes32 roundId) internal {
        roundManagerStorage().agreementToRound[agreementId] = roundId;
    }

    /// @notice Retrieves the list of agreements for a round
    /// @param roundId The round identifier
    /// @return bytes32[] Array of agreement IDs
    function getRoundToAgreements(bytes32 roundId) internal view returns (bytes32[] storage) {
        return roundManagerStorage().roundToAgreements[roundId];
    }

    /// @notice Retrieves EOI data for an agreement
    /// @param agreementId The agreement identifier
    /// @return EOI The EOI struct
    function getAgreementToEOI(bytes32 agreementId) internal view returns (EOI storage) {
        return roundManagerStorage().agreementToEOI[agreementId];
    }

    /// @notice Sets EOI data for an agreement
    /// @param agreementId The agreement identifier
    /// @param eoi The EOI data to store
    function setAgreementToEOI(bytes32 agreementId, EOI memory eoi) internal {
        roundManagerStorage().agreementToEOI[agreementId] = eoi;
    }

    /// @notice Retrieves the current issuance manager
    /// @return IIssuanceManager The current issuance manager contract
    function getIssuanceManager() internal view returns (IIssuanceManager) {
        return roundManagerStorage().issuanceManager;
    }

    /// @notice Updates the issuance manager reference
    /// @param _issuanceManager Address of the new issuance manager contract
    function setIssuanceManager(address _issuanceManager) internal {
        roundManagerStorage().issuanceManager = IIssuanceManager(_issuanceManager);
    }

    function setUpgradeFactory(address _upgradeFactory) internal {
        roundManagerStorage().upgradeFactory = _upgradeFactory;
    }

    function getUpgradeFactory() internal view returns (address) {
        return roundManagerStorage().upgradeFactory;
    }

    function setLexChex(address _lexChex) internal {
        roundManagerStorage().lexChex = _lexChex;
    }

    function getLexChex() internal view returns (address) {
        return roundManagerStorage().lexChex;
    }

    function setLexChexCondition(address _lexChexCondition) internal {
        roundManagerStorage().lexChexCondition = _lexChexCondition;
    }

    function getLexChexCondition() internal view returns (address) {
        return roundManagerStorage().lexChexCondition;
    }

    function setLexChexMinter(address _lexChexMinter) internal {
        roundManagerStorage().lexChexMinter = _lexChexMinter;
    }

    function getLexChexMinter() internal view returns (address) {
        return roundManagerStorage().lexChexMinter;
    }

    /// @notice Verifies an authority officer's EIP-712 signature over escrowed round parameters.
    /// @dev Called via delegatecall from RoundManager, so address(this) is the RoundManager proxy — the
    /// correct EIP-712 verifyingContract. external to keep this off RoundManager's bytecode.
    /// @param signer Expected signer (authority officer EOA)
    /// @param data Escrowed round parameters used to build the typed data
    /// @param signature Signature bytes produced over the typed data
    /// @return isValid True if the recovered signer matches `signer`
    function verifyEscrowedSignature(
        address signer,
        EscrowedSignatureData memory data,
        bytes memory signature
    ) external view returns (bool) {
        return EIP712Lib.verifySignature(
            EIP712_NAME, EIP712_VERSION, address(this), signer, _hashEscrowedSignatureData(data), signature
        );
    }

    /// @notice The officer's round signature, in the form the registry checks when it records the officer.
    function _escrowAttestation(Round storage round)
        private
        view
        returns (ICyberAgreementRegistry.EscrowAttestation memory)
    {
        return ICyberAgreementRegistry.EscrowAttestation({
            domainName: EIP712_NAME,
            domainVersion: EIP712_VERSION,
            structHash: _escrowedStructHash(round, _signedEndTime(round)),
            signature: round.escrowedSignature
        });
    }

    function _escrowedStructHash(Round storage round, uint256 endTime) private view returns (bytes32) {
        bytes32 base = _hashEscrowedSignatureData(
            EscrowedSignatureData({
                roundId: round.id,
                seriesType: uint8(round.seriesType),
                raiseCap: round.raiseCap,
                minTicket: round.minTicket,
                maxTicket: round.maxTicket,
                roundType: uint8(round.roundType),
                startTime: round.startTime,
                endTime: endTime,
                templateId: round.templateId,
                paymentToken: round.paymentToken,
                pricePerUnit: round.pricePerUnit,
                valuation: round.valuation,
                companyAddress: LexScrowStorage.getCorp()
            })
        );
        bytes32 commitment = roundManagerStorage().targetCommitment[round.id];
        return commitment == 0 ? base : withTargets(base,commitment);
    }

    function withTargets(bytes32 base, bytes32 targets) internal pure returns (bytes32) {
        return keccak256(abi.encode(RoundTargets.ESCROW_TYPEHASH,base,targets));
    }

    error StaleRound();
    function _checkDenomination(Round storage round, bool settling) private view {
        RoundManagerData storage ds = roundManagerStorage();
        if (ds.governance == address(0)) return;
        IClassEpochs cm = IClassEpochs(IGovernedCompany(LexScrowStorage.getCorp()).capitalizationManager());
        for (uint256 i; i < round.certPrinter.length; ++i) {
            address printer = round.certPrinter[i];
            cm.requireUnlocked(printer);
            if ((!settling && cm.preparing(printer)) || ds.splitEpoch[round.id][printer] != cm.currentSplitEpoch(printer))
                revert StaleRound();
        }
    }

    function _hashEscrowedSignatureData(EscrowedSignatureData memory data) internal pure returns (bytes32) {
        return keccak256(
            abi.encode(
                ESCROWEDSIGNATUREDATA_TYPEHASH,
                data.roundId,
                data.seriesType,
                data.raiseCap,
                data.minTicket,
                data.maxTicket,
                data.roundType,
                data.startTime,
                data.endTime,
                data.templateId,
                data.paymentToken,
                data.pricePerUnit,
                data.valuation,
                data.companyAddress
            )
        );
    }

    function _isStockSecurityClass(SecurityClass cls) private pure returns (bool) {
        return
            cls == SecurityClass.CommonStock ||
            cls == SecurityClass.PreferredStock ||
            cls == SecurityClass.RestrictedStockPurchaseAgreement ||
            cls == SecurityClass.RestrictedStockUnit;
    }
}
