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

import {ICyberAgreementRegistry} from "./ICyberAgreementRegistry.sol";

/// @notice Extended view interface for functions present on deployed CyberAgreementRegistry proxies
///         that are not listed in `ICyberAgreementRegistry`.
interface ICyberAgreementRegistryExtended is ICyberAgreementRegistry {
    function getVoidRequestedBy(bytes32 contractId) external view returns (address[] memory);
    function isValidDelegate(address delegator, address delegate) external view returns (bool);
}

/// @title IPaymentAgreementFinalizer
/// @notice Interface for the permissionless, non-custodial ERC-20 payment escrow finalizer
///         integrating with `CyberAgreementRegistry`.
interface IPaymentAgreementFinalizer {
    enum PaymentEscrowStatus {
        NONE,
        PENDING,
        PAID,
        FINALIZED,
        VOIDED
    }

    struct PaymentEscrow {
        bytes32 agreementId;
        address creator;
        address paymentToken;
        uint256 paymentAmount;
        address recipient;
        address payer;
        uint256 expiry;
        uint16 feeBps;
        address platformPayable;
        PaymentEscrowStatus status;
    }

    struct ProposeParams {
        bytes32 templateId;
        uint256 userSalt;
        string[] globalValues;
        address[] parties;
        string[][] partyValues;
        bytes32 secretHash;
        address paymentToken;
        uint256 paymentAmount;
        address recipient;
        address payer;
        uint256 expiry;
        uint16 maxFeeBps;
        address[] conditions;
    }

    event FeeConfigUpdated(
        uint16 oldFeeBps,
        uint16 newFeeBps,
        address indexed oldPlatformPayable,
        address indexed newPlatformPayable,
        address indexed setter
    );

    event AgreementProposed(
        bytes32 indexed agreementId,
        address indexed creator,
        bytes32 indexed templateId,
        address paymentToken,
        uint256 paymentAmount,
        address recipient,
        address payer,
        uint256 expiry,
        uint16 feeBps,
        address platformPayable,
        address[] conditions
    );

    event AgreementPartySigned(bytes32 indexed agreementId, address indexed signer, address indexed submitter);

    event AgreementPaid(
        bytes32 indexed agreementId,
        address indexed payer,
        address indexed paymentToken,
        uint256 paymentAmount,
        uint256 timestamp
    );

    event AgreementFinalized(
        bytes32 indexed agreementId,
        address indexed finalizerCaller,
        address indexed payer,
        address recipient,
        address paymentToken,
        uint256 grossAmount,
        uint256 netAmount,
        uint256 feeAmount,
        address platformPayable
    );

    event AgreementVoided(
        bytes32 indexed agreementId,
        address indexed caller,
        bool refunded,
        address indexed refundRecipient,
        uint256 refundAmount
    );

    event AuthNonceInvalidated(bytes32 indexed agreementId, address indexed signer, uint256 newNonce);

    error ZeroAddress();
    error InvalidPlatformPayable();
    error FeeBpsTooHigh(uint16 feeBps, uint16 maxFeeBps);
    error FeeExceedsMax(uint16 liveFeeBps, uint16 maxFeeBps);
    error InvalidPaymentToken();
    error ZeroPaymentAmount();
    error InvalidRecipient();
    error ExpiryNotInFuture();
    error InvalidPartyCount();
    error FirstPartyZeroAddress();
    error InvalidParty();
    error DuplicateParty();
    error PartyValuesLengthMismatch();
    error OpenSlotPartyValuesNotAllowed();
    error PayerNotAParty();
    error OpenSlotRequiredForOpenPayer();
    error TooManyConditions();
    error DuplicateCondition();
    error InvalidTemplate();
    error TemplateMismatch();
    error AgreementAlreadyExists();
    error AgreementDoesNotExist();
    error AgreementAlreadyTerminal();
    error EscrowNotPending();
    error EscrowNotPaid();
    error AgreementVoidedError();
    error AgreementAlreadyFinalized();
    error AgreementNotFullySigned();
    error AgreementConditionsNotMet();
    error AgreementExpired();
    error AgreementNotExpired();
    error AgreementNotVoided();
    error PayerMustUsePayPath();
    error SignerNotPayer();
    error SignerAlreadyNamedParty();
    error InvalidOpenSlotFlag();
    error NotAParty();
    error OpenSlotReservedForPayer();
    error SignerRequestedVoid();
    error UnauthorizedCaller();
    error AuthorizationExpired();
    error InvalidPayerAuthorization();
    error InvalidRevokeAuthorization();
    error InvalidVoidAuthorization();
    error NoEligibleVoidParty();
    error TokenTransferMismatch(address token, uint256 expected, uint256 received);

    function setFeeConfig(uint16 newFeeBps, address newPlatformPayable) external;

    function proposePaidAgreement(ProposeParams calldata params) external returns (bytes32 agreementId);

    function proposeAndSignPaidAgreement(
        ProposeParams calldata params,
        string[] calldata proposerPartyValues,
        bytes calldata proposerSignature
    ) external returns (bytes32 agreementId);

    function proposePaidAgreementWithTemplate(
        ICyberAgreementRegistry.Template calldata template,
        ProposeParams calldata params
    ) external returns (bytes32 templateId, bytes32 agreementId);

    function proposeAndSignPaidAgreementWithTemplate(
        ICyberAgreementRegistry.Template calldata template,
        ProposeParams calldata params,
        string[] calldata proposerPartyValues,
        bytes calldata proposerSignature
    ) external returns (bytes32 templateId, bytes32 agreementId);

    function signAgreement(
        address signer,
        bytes32 agreementId,
        string[] calldata partyValues,
        bytes calldata signature,
        bool fillUnallocated,
        string calldata secret
    ) external;

    function signAndPay(
        address signer,
        bytes32 agreementId,
        string[] calldata partyValues,
        bytes calldata registrySignature,
        bool fillUnallocated,
        string calldata secret
    ) external;

    function signAndPayWithAuth(
        address signer,
        bytes32 agreementId,
        string[] calldata partyValues,
        bytes calldata registrySignature,
        bool fillUnallocated,
        string calldata secret,
        uint256 authDeadline,
        bytes calldata payerAuthSig
    ) external;

    function signPayAndFinalize(
        address signer,
        bytes32 agreementId,
        string[] calldata partyValues,
        bytes calldata registrySignature,
        bool fillUnallocated,
        string calldata secret
    ) external;

    function signPayAndFinalizeWithAuth(
        address signer,
        bytes32 agreementId,
        string[] calldata partyValues,
        bytes calldata registrySignature,
        bool fillUnallocated,
        string calldata secret,
        uint256 authDeadline,
        bytes calldata payerAuthSig
    ) external;

    function finalize(bytes32 agreementId) external;

    function revoke(bytes32 agreementId, address signer) external;

    function revokeWithAuth(bytes32 agreementId, address signer, uint256 authDeadline, bytes calldata revokeAuthSig)
        external;

    function signToVoid(bytes32 agreementId, address signer) external;

    function signToVoidWithAuth(bytes32 agreementId, address signer, uint256 authDeadline, bytes calldata voidAuthSig)
        external;

    function invalidateAuthNonce(bytes32 agreementId) external returns (uint256 newNonce);

    function authNonces(bytes32 agreementId, address signer) external view returns (uint256);

    function voidExpired(bytes32 agreementId) external;

    function refundVoided(bytes32 agreementId) external;

    function getEscrow(bytes32 agreementId) external view returns (PaymentEscrow memory);
    function getConditions(bytes32 agreementId) external view returns (address[] memory);
    function conditionCheck(bytes32 agreementId) external view returns (bool);
    function previewPayout(bytes32 agreementId)
        external
        view
        returns (uint256 netAmount, uint256 feeAmount, address feeRecipient);
    function computeFee(uint256 amount, uint16 bps, address recipient, address feeRecipient)
        external
        pure
        returns (uint256 netAmount, uint256 feeAmount);
    function computeTemplateId(ICyberAgreementRegistry.Template calldata template) external pure returns (bytes32);
    function computeDerivedSalt(address creator, ProposeParams calldata params) external view returns (uint256);
    function computeAgreementId(address creator, ProposeParams calldata params) external view returns (bytes32);
    function computeLegacyAgreementId(address creator, ProposeParams calldata params) external view returns (bytes32);
    function domainSeparator() external view returns (bytes32);
}
