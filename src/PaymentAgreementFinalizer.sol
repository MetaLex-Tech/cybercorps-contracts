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

import {ICondition} from "./interfaces/ICondition.sol";
import {ICyberAgreementRegistry} from "./interfaces/ICyberAgreementRegistry.sol";
import {ICyberAgreementRegistryExtended, IPaymentAgreementFinalizer} from "./interfaces/IPaymentAgreementFinalizer.sol";
import {Ownable} from "openzeppelin-contracts/access/Ownable.sol";
import {Ownable2Step} from "openzeppelin-contracts/access/Ownable2Step.sol";
import {IERC20} from "openzeppelin-contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "openzeppelin-contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "openzeppelin-contracts/utils/ReentrancyGuard.sol";
import {ECDSA} from "openzeppelin-contracts/utils/cryptography/ECDSA.sol";
import {EIP712} from "openzeppelin-contracts/utils/cryptography/EIP712.sol";
import {SignatureChecker} from "openzeppelin-contracts/utils/cryptography/SignatureChecker.sol";

/// @title PaymentAgreementFinalizer
/// @notice Permissionless, non-custodial, immutable ERC-20 payment escrow finalizer for arbitrary
///         N-party document agreements registered in `CyberAgreementRegistry`.
/// @dev Integrates with the existing deployed `CyberAgreementRegistry` via
///      `createContract(..., finalizer = address(this), expiry)` without modifying the registry or
///      `DealManager`. All economic, party, condition, fee-ceiling, and expiry terms are committed
///      into `derivedSalt`, binding them into `agreementId` and every party's registry `SignatureData`.
contract PaymentAgreementFinalizer is Ownable2Step, ReentrancyGuard, EIP712, IPaymentAgreementFinalizer {
    using SafeERC20 for IERC20;

    string public constant VERSION = "1.0";
    uint16 public constant BASIS_POINTS = 10_000;
    /// @notice Hard upper cap on protocol fee (10%, matching cyberSign USDC fee bounds and MTLX1-11).
    uint16 public constant MAX_FEE_BPS = 1_000;
    uint256 public constant MAX_PARTIES = 32;
    uint256 public constant MAX_CONDITIONS = 16;

    bytes32 public constant AGREEMENT_SALT_DOMAIN = keccak256("MetaLeX.PaymentAgreementFinalizer.Salt.v1");
    bytes32 public constant PAYER_AUTH_TYPEHASH =
        keccak256("PayerAuthorization(bytes32 agreementId,address payer,uint256 nonce,uint256 deadline)");
    bytes32 public constant REVOKE_AUTH_TYPEHASH =
        keccak256("RevokeAuthorization(bytes32 agreementId,address signer,uint256 nonce,uint256 deadline)");
    bytes32 public constant VOID_AUTH_TYPEHASH =
        keccak256("VoidAuthorization(bytes32 agreementId,address signer,uint256 nonce,uint256 deadline)");

    ICyberAgreementRegistryExtended public immutable REGISTRY;

    /// @notice Current protocol fee rate in basis points applied to new proposals (snapshotted per agreement).
    uint16 public feeBps;
    /// @notice Current protocol fee recipient applied to new proposals (snapshotted per agreement).
    address public platformPayable;

    /// @notice Total active `PAID` escrow principal currently held in custody per ERC-20 token.
    mapping(address => uint256) public totalEscrowed;
    /// @notice Per-`(agreementId, signer)` sequential nonce bound into relayed `*WithAuth` signatures.
    mapping(bytes32 => mapping(address => uint256)) public authNonces;

    mapping(bytes32 => PaymentEscrow) private _escrows;
    mapping(bytes32 => address[]) private _conditions;

    constructor(address registry_, address initialOwner_, address platformPayable_, uint16 feeBps_)
        Ownable(initialOwner_)
        EIP712("PaymentAgreementFinalizer", "1")
    {
        if (registry_ == address(0)) revert ZeroAddress();
        if (feeBps_ > MAX_FEE_BPS) revert FeeBpsTooHigh(feeBps_, MAX_FEE_BPS);
        if (platformPayable_ == address(0) || platformPayable_ == address(this)) {
            revert InvalidPlatformPayable();
        }
        REGISTRY = ICyberAgreementRegistryExtended(registry_);
        feeBps = feeBps_;
        platformPayable = platformPayable_;
        emit FeeConfigUpdated(0, feeBps_, address(0), platformPayable_, msg.sender);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Admin fee configuration (affects future proposals only; snapshotted per agreement)
    // ─────────────────────────────────────────────────────────────────────────

    /// @inheritdoc IPaymentAgreementFinalizer
    function setFeeConfig(uint16 newFeeBps, address newPlatformPayable) external onlyOwner {
        if (newFeeBps > MAX_FEE_BPS) revert FeeBpsTooHigh(newFeeBps, MAX_FEE_BPS);
        if (newPlatformPayable == address(0) || newPlatformPayable == address(this)) {
            revert InvalidPlatformPayable();
        }
        uint16 oldFeeBps = feeBps;
        address oldPlatformPayable = platformPayable;
        feeBps = newFeeBps;
        platformPayable = newPlatformPayable;
        emit FeeConfigUpdated(oldFeeBps, newFeeBps, oldPlatformPayable, newPlatformPayable, msg.sender);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Permissionless proposal entry points
    // ─────────────────────────────────────────────────────────────────────────

    /// @inheritdoc IPaymentAgreementFinalizer
    function proposePaidAgreement(ProposeParams calldata params) external returns (bytes32 agreementId) {
        agreementId = _propose(msg.sender, params.templateId, params);
    }

    /// @inheritdoc IPaymentAgreementFinalizer
    function proposeAndSignPaidAgreement(
        ProposeParams calldata params,
        string[] calldata proposerPartyValues,
        bytes calldata proposerSignature
    ) external returns (bytes32 agreementId) {
        if (params.parties.length == 0) revert InvalidPartyCount();
        address proposer = params.parties[0];
        if (proposer == address(0)) revert FirstPartyZeroAddress();
        if (params.payer == proposer) revert PayerMustUsePayPath();

        agreementId = _propose(proposer, params.templateId, params);
        REGISTRY.signContractFor(proposer, agreementId, proposerPartyValues, proposerSignature, false, "");
        emit AgreementPartySigned(agreementId, proposer, msg.sender);
    }

    /// @inheritdoc IPaymentAgreementFinalizer
    function proposePaidAgreementWithTemplate(
        ICyberAgreementRegistry.Template calldata template,
        ProposeParams calldata params
    ) external returns (bytes32 templateId, bytes32 agreementId) {
        templateId = _ensureTemplate(template);
        if (params.templateId != bytes32(0) && params.templateId != templateId) revert TemplateMismatch();
        agreementId = _propose(msg.sender, templateId, params);
    }

    /// @inheritdoc IPaymentAgreementFinalizer
    function proposeAndSignPaidAgreementWithTemplate(
        ICyberAgreementRegistry.Template calldata template,
        ProposeParams calldata params,
        string[] calldata proposerPartyValues,
        bytes calldata proposerSignature
    ) external returns (bytes32 templateId, bytes32 agreementId) {
        if (params.parties.length == 0) revert InvalidPartyCount();
        address proposer = params.parties[0];
        if (proposer == address(0)) revert FirstPartyZeroAddress();
        if (params.payer == proposer) revert PayerMustUsePayPath();

        templateId = _ensureTemplate(template);
        if (params.templateId != bytes32(0) && params.templateId != templateId) revert TemplateMismatch();
        agreementId = _propose(proposer, templateId, params);
        REGISTRY.signContractFor(proposer, agreementId, proposerPartyValues, proposerSignature, false, "");
        emit AgreementPartySigned(agreementId, proposer, msg.sender);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Signing, payment, and finalization
    // ─────────────────────────────────────────────────────────────────────────

    /// @inheritdoc IPaymentAgreementFinalizer
    function signAgreement(
        address signer,
        bytes32 agreementId,
        string[] calldata partyValues,
        bytes calldata signature,
        bool fillUnallocated,
        string calldata secret
    ) external {
        PaymentEscrow storage escrow = _escrows[agreementId];
        if (escrow.status == PaymentEscrowStatus.NONE) revert AgreementDoesNotExist();
        if (escrow.status != PaymentEscrowStatus.PENDING && escrow.status != PaymentEscrowStatus.PAID) {
            revert AgreementAlreadyTerminal();
        }
        if (REGISTRY.isVoided(agreementId)) revert AgreementVoidedError();
        if (REGISTRY.isFinalized(agreementId)) revert AgreementAlreadyFinalized();
        if (escrow.expiry > 0 && block.timestamp > escrow.expiry) revert AgreementExpired();
        if (signer == address(0) || signer == address(this)) revert InvalidParty();
        if (_hasRequestedVoid(agreementId, signer)) revert SignerRequestedVoid();

        if (escrow.payer != address(0)) {
            if (signer == escrow.payer) revert PayerMustUsePayPath();
        } else {
            // Preserve the final open slot for the open-slot payer so `allPartiesSigned` can never
            // be reached while `escrow.status == PENDING`.
            if (!_isAllocatedParty(agreementId, signer)) {
                if (!fillUnallocated) revert NotAParty();
                if (_countOpenSlots(agreementId) <= 1) revert OpenSlotReservedForPayer();
            }
        }

        REGISTRY.signContractFor(signer, agreementId, partyValues, signature, fillUnallocated, secret);
        emit AgreementPartySigned(agreementId, signer, msg.sender);
    }

    /// @inheritdoc IPaymentAgreementFinalizer
    function signAndPay(
        address signer,
        bytes32 agreementId,
        string[] calldata partyValues,
        bytes calldata registrySignature,
        bool fillUnallocated,
        string calldata secret
    ) external nonReentrant {
        if (msg.sender != signer) revert UnauthorizedCaller();
        _signAndPay(signer, agreementId, partyValues, registrySignature, fillUnallocated, secret);
    }

    /// @inheritdoc IPaymentAgreementFinalizer
    function signAndPayWithAuth(
        address signer,
        bytes32 agreementId,
        string[] calldata partyValues,
        bytes calldata registrySignature,
        bool fillUnallocated,
        string calldata secret,
        uint256 authDeadline,
        bytes calldata payerAuthSig
    ) external nonReentrant {
        _verifyPayerAuth(agreementId, signer, authDeadline, payerAuthSig);
        _signAndPay(signer, agreementId, partyValues, registrySignature, fillUnallocated, secret);
    }

    /// @inheritdoc IPaymentAgreementFinalizer
    function signPayAndFinalize(
        address signer,
        bytes32 agreementId,
        string[] calldata partyValues,
        bytes calldata registrySignature,
        bool fillUnallocated,
        string calldata secret
    ) external nonReentrant {
        if (msg.sender != signer) revert UnauthorizedCaller();
        _signPayAndFinalize(signer, agreementId, partyValues, registrySignature, fillUnallocated, secret);
    }

    /// @inheritdoc IPaymentAgreementFinalizer
    function signPayAndFinalizeWithAuth(
        address signer,
        bytes32 agreementId,
        string[] calldata partyValues,
        bytes calldata registrySignature,
        bool fillUnallocated,
        string calldata secret,
        uint256 authDeadline,
        bytes calldata payerAuthSig
    ) external nonReentrant {
        _verifyPayerAuth(agreementId, signer, authDeadline, payerAuthSig);
        _signPayAndFinalize(signer, agreementId, partyValues, registrySignature, fillUnallocated, secret);
    }

    /// @inheritdoc IPaymentAgreementFinalizer
    function finalize(bytes32 agreementId) external nonReentrant {
        PaymentEscrow storage escrow = _escrows[agreementId];
        if (escrow.status == PaymentEscrowStatus.NONE) revert AgreementDoesNotExist();
        if (escrow.status != PaymentEscrowStatus.PAID) revert EscrowNotPaid();
        if (REGISTRY.isVoided(agreementId)) revert AgreementVoidedError();
        if (REGISTRY.isFinalized(agreementId)) revert AgreementAlreadyFinalized();
        if (escrow.expiry > 0 && block.timestamp > escrow.expiry) revert AgreementExpired();
        if (!REGISTRY.allPartiesSigned(agreementId)) revert AgreementNotFullySigned();
        if (!conditionCheck(agreementId)) revert AgreementConditionsNotMet();

        // Effects before interactions
        escrow.status = PaymentEscrowStatus.FINALIZED;
        totalEscrowed[escrow.paymentToken] -= escrow.paymentAmount;

        // Interactions
        REGISTRY.finalizeContract(agreementId);
        _distributePayout(agreementId, escrow);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Safe teardown and recovery
    // ─────────────────────────────────────────────────────────────────────────

    /// @inheritdoc IPaymentAgreementFinalizer
    function revoke(bytes32 agreementId, address signer) external nonReentrant {
        if (msg.sender != signer) revert UnauthorizedCaller();
        _revoke(agreementId, signer);
    }

    /// @inheritdoc IPaymentAgreementFinalizer
    function revokeWithAuth(bytes32 agreementId, address signer, uint256 authDeadline, bytes calldata revokeAuthSig)
        external
        nonReentrant
    {
        _consumeSignerAuth(agreementId, signer, authDeadline, revokeAuthSig, REVOKE_AUTH_TYPEHASH, false);
        _revoke(agreementId, signer);
    }

    /// @inheritdoc IPaymentAgreementFinalizer
    function signToVoid(bytes32 agreementId, address signer) external nonReentrant {
        if (msg.sender != signer) revert UnauthorizedCaller();
        _signToVoid(agreementId, signer);
    }

    /// @inheritdoc IPaymentAgreementFinalizer
    function signToVoidWithAuth(bytes32 agreementId, address signer, uint256 authDeadline, bytes calldata voidAuthSig)
        external
        nonReentrant
    {
        _consumeSignerAuth(agreementId, signer, authDeadline, voidAuthSig, VOID_AUTH_TYPEHASH, true);
        _signToVoid(agreementId, signer);
    }

    /// @inheritdoc IPaymentAgreementFinalizer
    function invalidateAuthNonce(bytes32 agreementId) external returns (uint256 newNonce) {
        newNonce = ++authNonces[agreementId][msg.sender];
        emit AuthNonceInvalidated(agreementId, msg.sender, newNonce);
    }

    /// @inheritdoc IPaymentAgreementFinalizer
    function voidExpired(bytes32 agreementId) external nonReentrant {
        PaymentEscrow storage escrow = _escrows[agreementId];
        if (escrow.status == PaymentEscrowStatus.NONE) revert AgreementDoesNotExist();
        if (escrow.status != PaymentEscrowStatus.PENDING && escrow.status != PaymentEscrowStatus.PAID) {
            revert AgreementAlreadyTerminal();
        }
        // MTLX1-7: expiry == 0 means no deadline and must never be voidable via voidExpired.
        if (escrow.expiry == 0 || block.timestamp <= escrow.expiry) revert AgreementNotExpired();

        if (!REGISTRY.isVoided(agreementId)) {
            address eligibleParty = _findEligibleVoidParty(agreementId);
            REGISTRY.voidContractFor(agreementId, eligibleParty, "");
            if (!REGISTRY.isVoided(agreementId)) revert AgreementNotVoided();
        }

        _voidAndMaybeRefund(agreementId, escrow);
    }

    /// @inheritdoc IPaymentAgreementFinalizer
    function refundVoided(bytes32 agreementId) external nonReentrant {
        PaymentEscrow storage escrow = _escrows[agreementId];
        if (escrow.status == PaymentEscrowStatus.NONE) revert AgreementDoesNotExist();
        if (escrow.status != PaymentEscrowStatus.PENDING && escrow.status != PaymentEscrowStatus.PAID) {
            revert AgreementAlreadyTerminal();
        }
        if (!REGISTRY.isVoided(agreementId)) revert AgreementNotVoided();

        _voidAndMaybeRefund(agreementId, escrow);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Views and deterministic ID helpers
    // ─────────────────────────────────────────────────────────────────────────

    /// @inheritdoc IPaymentAgreementFinalizer
    function getEscrow(bytes32 agreementId) external view returns (PaymentEscrow memory) {
        return _escrows[agreementId];
    }

    /// @inheritdoc IPaymentAgreementFinalizer
    function getConditions(bytes32 agreementId) external view returns (address[] memory) {
        return _conditions[agreementId];
    }

    /// @inheritdoc IPaymentAgreementFinalizer
    function conditionCheck(bytes32 agreementId) public view returns (bool) {
        address[] storage conditions = _conditions[agreementId];
        bytes memory agreementIdBytes = abi.encodePacked(agreementId);
        // Canonical selector across view, `signPayAndFinalize`, and `finalize` (prevents selector mismatch).
        bytes4 canonicalSelector = this.finalize.selector;
        for (uint256 i = 0; i < conditions.length; i++) {
            if (!ICondition(conditions[i]).checkCondition(address(this), canonicalSelector, agreementIdBytes)) {
                return false;
            }
        }
        return true;
    }

    /// @inheritdoc IPaymentAgreementFinalizer
    function previewPayout(bytes32 agreementId)
        external
        view
        returns (uint256 netAmount, uint256 feeAmount, address feeRecipient)
    {
        PaymentEscrow storage escrow = _escrows[agreementId];
        if (escrow.status == PaymentEscrowStatus.NONE) revert AgreementDoesNotExist();
        feeRecipient = escrow.platformPayable;
        (netAmount, feeAmount) = computeFee(escrow.paymentAmount, escrow.feeBps, escrow.recipient, feeRecipient);
    }

    /// @inheritdoc IPaymentAgreementFinalizer
    function computeFee(uint256 amount, uint16 bps, address recipient, address feeRecipient)
        public
        pure
        returns (uint256 netAmount, uint256 feeAmount)
    {
        if (bps == 0 || feeRecipient == address(0) || recipient == feeRecipient) {
            return (amount, 0);
        }
        feeAmount = (amount * uint256(bps)) / uint256(BASIS_POINTS);
        netAmount = amount - feeAmount;
    }

    /// @inheritdoc IPaymentAgreementFinalizer
    function computeTemplateId(ICyberAgreementRegistry.Template calldata template) public pure returns (bytes32) {
        return
            keccak256(
                abi.encode(template.title, template.legalContractUri, template.globalFields, template.partyFields)
            );
    }

    /// @inheritdoc IPaymentAgreementFinalizer
    function computeDerivedSalt(address creator, ProposeParams calldata params) public view returns (uint256) {
        return uint256(
            keccak256(
                abi.encode(
                    AGREEMENT_SALT_DOMAIN,
                    block.chainid,
                    address(this),
                    creator,
                    params.userSalt,
                    params.paymentToken,
                    params.paymentAmount,
                    params.recipient,
                    params.payer,
                    params.expiry,
                    params.maxFeeBps,
                    keccak256(abi.encode(params.conditions)),
                    keccak256(abi.encode(params.partyValues)),
                    params.secretHash
                )
            )
        );
    }

    /// @inheritdoc IPaymentAgreementFinalizer
    function computeAgreementId(address creator, ProposeParams calldata params) external view returns (bytes32) {
        uint256 derivedSalt = computeDerivedSalt(creator, params);
        return keccak256(
            abi.encode(
                params.templateId, derivedSalt, params.globalValues, params.parties, params.secretHash, address(this)
            )
        );
    }

    /// @inheritdoc IPaymentAgreementFinalizer
    function computeLegacyAgreementId(address creator, ProposeParams calldata params) external view returns (bytes32) {
        uint256 derivedSalt = computeDerivedSalt(creator, params);
        return keccak256(abi.encode(params.templateId, derivedSalt, params.globalValues, params.parties));
    }

    /// @inheritdoc IPaymentAgreementFinalizer
    function domainSeparator() external view returns (bytes32) {
        return _domainSeparatorV4();
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Internal logic
    // ─────────────────────────────────────────────────────────────────────────

    function _propose(address creator, bytes32 templateId, ProposeParams calldata params)
        internal
        returns (bytes32 agreementId)
    {
        if (params.paymentToken == address(0) || params.paymentToken == address(this)) {
            revert InvalidPaymentToken();
        }
        if (params.paymentAmount == 0) revert ZeroPaymentAmount();
        if (params.recipient == address(0) || params.recipient == address(this)) revert InvalidRecipient();
        if (params.expiry != 0 && params.expiry <= block.timestamp) revert ExpiryNotInFuture();
        if (params.maxFeeBps > MAX_FEE_BPS) revert FeeBpsTooHigh(params.maxFeeBps, MAX_FEE_BPS);

        uint16 currentFeeBps = feeBps;
        if (currentFeeBps > params.maxFeeBps) revert FeeExceedsMax(currentFeeBps, params.maxFeeBps);

        uint256 partyCount = params.parties.length;
        if (partyCount < 2 || partyCount > MAX_PARTIES) revert InvalidPartyCount();
        if (params.parties[0] == address(0)) revert FirstPartyZeroAddress();
        if (params.partyValues.length > partyCount) revert PartyValuesLengthMismatch();

        bool payerIsNamedParty;
        uint256 openSlots;
        for (uint256 i = 0; i < partyCount; i++) {
            address party = params.parties[i];
            if (party == address(this)) revert InvalidParty();
            if (party == address(0)) {
                if (i < params.partyValues.length) revert OpenSlotPartyValuesNotAllowed();
                openSlots++;
                continue;
            }
            if (party == params.payer) {
                payerIsNamedParty = true;
            }
            for (uint256 j = 0; j < i; j++) {
                if (params.parties[j] == party) revert DuplicateParty();
            }
        }

        if (params.payer != address(0)) {
            if (params.payer == address(this)) revert InvalidParty();
            if (!payerIsNamedParty) revert PayerNotAParty();
        } else {
            if (openSlots == 0) revert OpenSlotRequiredForOpenPayer();
        }

        uint256 condCount = params.conditions.length;
        if (condCount > MAX_CONDITIONS) revert TooManyConditions();
        for (uint256 i = 0; i < condCount; i++) {
            address cond = params.conditions[i];
            if (cond == address(0)) revert ZeroAddress();
            for (uint256 j = 0; j < i; j++) {
                if (params.conditions[j] == cond) revert DuplicateCondition();
            }
        }

        uint256 derivedSalt = computeDerivedSalt(creator, params);
        agreementId = REGISTRY.createContract(
            templateId,
            derivedSalt,
            params.globalValues,
            params.parties,
            params.partyValues,
            params.secretHash,
            address(this),
            params.expiry
        );
        if (_escrows[agreementId].status != PaymentEscrowStatus.NONE) revert AgreementAlreadyExists();

        address currentPlatformPayable = platformPayable;
        _escrows[agreementId] = PaymentEscrow({
            agreementId: agreementId,
            creator: creator,
            paymentToken: params.paymentToken,
            paymentAmount: params.paymentAmount,
            recipient: params.recipient,
            payer: params.payer,
            expiry: params.expiry,
            feeBps: currentFeeBps,
            platformPayable: currentPlatformPayable,
            status: PaymentEscrowStatus.PENDING
        });

        if (condCount > 0) {
            _conditions[agreementId] = params.conditions;
        }

        emit AgreementProposed(
            agreementId,
            creator,
            templateId,
            params.paymentToken,
            params.paymentAmount,
            params.recipient,
            params.payer,
            params.expiry,
            currentFeeBps,
            currentPlatformPayable,
            params.conditions
        );
    }

    function _ensureTemplate(ICyberAgreementRegistry.Template calldata template) internal returns (bytes32 templateId) {
        if (bytes(template.title).length == 0 || bytes(template.legalContractUri).length == 0) {
            revert InvalidTemplate();
        }
        templateId = computeTemplateId(template);
        try REGISTRY.getTemplateDetails(templateId) returns (
            string memory existingUri,
            string memory existingTitle,
            string[] memory existingGlobalFields,
            string[] memory existingPartyFields
        ) {
            if (
                keccak256(abi.encode(existingTitle, existingUri, existingGlobalFields, existingPartyFields))
                    != keccak256(
                        abi.encode(
                            template.title, template.legalContractUri, template.globalFields, template.partyFields
                        )
                    )
            ) {
                revert TemplateMismatch();
            }
        } catch {
            REGISTRY.createTemplate(
                templateId, template.title, template.legalContractUri, template.globalFields, template.partyFields
            );
        }
    }

    function _signAndPay(
        address signer,
        bytes32 agreementId,
        string[] calldata partyValues,
        bytes calldata registrySignature,
        bool fillUnallocated,
        string calldata secret
    ) internal {
        PaymentEscrow storage escrow = _validatePayerAction(signer, agreementId, fillUnallocated);

        // Effects before interactions
        if (escrow.payer == address(0)) {
            escrow.payer = signer;
        }
        escrow.status = PaymentEscrowStatus.PAID;
        totalEscrowed[escrow.paymentToken] += escrow.paymentAmount;

        // Interactions
        REGISTRY.signContractFor(signer, agreementId, partyValues, registrySignature, fillUnallocated, secret);
        _pullExact(escrow.paymentToken, signer, escrow.paymentAmount);

        emit AgreementPartySigned(agreementId, signer, msg.sender);
        emit AgreementPaid(agreementId, signer, escrow.paymentToken, escrow.paymentAmount, block.timestamp);
    }

    function _signPayAndFinalize(
        address signer,
        bytes32 agreementId,
        string[] calldata partyValues,
        bytes calldata registrySignature,
        bool fillUnallocated,
        string calldata secret
    ) internal {
        PaymentEscrow storage escrow = _validatePayerAction(signer, agreementId, fillUnallocated);

        if (escrow.payer == address(0)) {
            escrow.payer = signer;
        }

        REGISTRY.signContractFor(signer, agreementId, partyValues, registrySignature, fillUnallocated, secret);
        if (!REGISTRY.allPartiesSigned(agreementId)) revert AgreementNotFullySigned();
        if (!conditionCheck(agreementId)) revert AgreementConditionsNotMet();

        _pullExact(escrow.paymentToken, signer, escrow.paymentAmount);

        // Mark terminal state before outbound payout transfers
        escrow.status = PaymentEscrowStatus.FINALIZED;
        REGISTRY.finalizeContract(agreementId);

        emit AgreementPartySigned(agreementId, signer, msg.sender);
        emit AgreementPaid(agreementId, signer, escrow.paymentToken, escrow.paymentAmount, block.timestamp);

        _distributePayout(agreementId, escrow);
    }

    function _validatePayerAction(address signer, bytes32 agreementId, bool fillUnallocated)
        internal
        view
        returns (PaymentEscrow storage escrow)
    {
        escrow = _escrows[agreementId];
        if (escrow.status == PaymentEscrowStatus.NONE) revert AgreementDoesNotExist();
        if (escrow.status != PaymentEscrowStatus.PENDING) revert EscrowNotPending();
        if (REGISTRY.isVoided(agreementId)) revert AgreementVoidedError();
        if (REGISTRY.isFinalized(agreementId)) revert AgreementAlreadyFinalized();
        if (escrow.expiry > 0 && block.timestamp > escrow.expiry) revert AgreementExpired();
        if (signer == address(0) || signer == address(this)) revert InvalidParty();
        if (_hasRequestedVoid(agreementId, signer)) revert SignerRequestedVoid();

        if (escrow.payer != address(0)) {
            if (signer != escrow.payer) revert SignerNotPayer();
            if (fillUnallocated) revert InvalidOpenSlotFlag();
        } else {
            if (!fillUnallocated) revert InvalidOpenSlotFlag();
            if (_isAllocatedParty(agreementId, signer)) revert SignerAlreadyNamedParty();
        }
    }

    function _revoke(bytes32 agreementId, address signer) internal {
        PaymentEscrow storage escrow = _escrows[agreementId];
        if (escrow.status == PaymentEscrowStatus.NONE) revert AgreementDoesNotExist();
        if (escrow.status != PaymentEscrowStatus.PENDING) revert EscrowNotPending();

        REGISTRY.voidContractFor(agreementId, signer, "");
        // MTLX1-4: never tear down escrow unless the registry actually reached voided state.
        if (!REGISTRY.isVoided(agreementId)) return;

        escrow.status = PaymentEscrowStatus.VOIDED;
        emit AgreementVoided(agreementId, msg.sender, false, address(0), 0);
    }

    function _signToVoid(bytes32 agreementId, address signer) internal {
        PaymentEscrow storage escrow = _escrows[agreementId];
        if (escrow.status == PaymentEscrowStatus.NONE) revert AgreementDoesNotExist();
        if (escrow.status != PaymentEscrowStatus.PENDING && escrow.status != PaymentEscrowStatus.PAID) {
            revert AgreementAlreadyTerminal();
        }

        REGISTRY.voidContractFor(agreementId, signer, "");
        // MTLX1-4: never tear down or refund unless the registry actually reached voided state.
        if (!REGISTRY.isVoided(agreementId)) return;

        _voidAndMaybeRefund(agreementId, escrow);
    }

    function _voidAndMaybeRefund(bytes32 agreementId, PaymentEscrow storage escrow) internal {
        bool wasPaid = escrow.status == PaymentEscrowStatus.PAID;
        escrow.status = PaymentEscrowStatus.VOIDED;

        if (wasPaid) {
            address refundRecipient = escrow.payer;
            uint256 refundAmount = escrow.paymentAmount;
            totalEscrowed[escrow.paymentToken] -= refundAmount;
            IERC20(escrow.paymentToken).safeTransfer(refundRecipient, refundAmount);
            emit AgreementVoided(agreementId, msg.sender, true, refundRecipient, refundAmount);
        } else {
            emit AgreementVoided(agreementId, msg.sender, false, address(0), 0);
        }
    }

    function _distributePayout(bytes32 agreementId, PaymentEscrow storage escrow) internal {
        address feeRecipient = escrow.platformPayable;
        (uint256 netAmount, uint256 feeAmount) =
            computeFee(escrow.paymentAmount, escrow.feeBps, escrow.recipient, feeRecipient);

        IERC20 token = IERC20(escrow.paymentToken);
        if (netAmount > 0) {
            token.safeTransfer(escrow.recipient, netAmount);
        }
        if (feeAmount > 0) {
            token.safeTransfer(feeRecipient, feeAmount);
        }

        emit AgreementFinalized(
            agreementId,
            msg.sender,
            escrow.payer,
            escrow.recipient,
            escrow.paymentToken,
            escrow.paymentAmount,
            netAmount,
            feeAmount,
            feeRecipient
        );
    }

    /// @dev Pulls `amount` of `token` from `from` and requires exact received balance delta.
    ///      Reverts on fee-on-transfer or rebasing shortfalls so pooled custody across escrows
    ///      cannot desync (matches `LexScrowStorage.pullExact`).
    function _pullExact(address token, address from, uint256 amount) internal {
        uint256 balanceBefore = IERC20(token).balanceOf(address(this));
        IERC20(token).safeTransferFrom(from, address(this), amount);
        uint256 balanceAfter = IERC20(token).balanceOf(address(this));
        if (balanceAfter < balanceBefore) revert TokenTransferMismatch(token, amount, 0);
        uint256 received = balanceAfter - balanceBefore;
        if (received != amount) revert TokenTransferMismatch(token, amount, received);
    }

    /// @dev Relayed payer authorization strictly accepts EOA ECDSA or ERC-1271 from `payer` itself —
    ///      never a `CyberAgreementRegistry` signing delegate — so a signing-only delegate cannot
    ///      pull funds from a Safe/principal's ERC-20 allowance. Consumes `authNonces[agreementId][payer]`.
    function _verifyPayerAuth(bytes32 agreementId, address payer, uint256 deadline, bytes calldata signature) internal {
        if (deadline == 0 || block.timestamp > deadline) revert AuthorizationExpired();
        uint256 nonce = authNonces[agreementId][payer]++;
        bytes32 digest =
            _hashTypedDataV4(keccak256(abi.encode(PAYER_AUTH_TYPEHASH, agreementId, payer, nonce, deadline)));
        if (!SignatureChecker.isValidSignatureNow(payer, digest, signature)) {
            revert InvalidPayerAuthorization();
        }
    }

    /// @dev Relayed revoke/void authorization uses distinct EIP-712 typehashes (`REVOKE_AUTH_TYPEHASH`
    ///      vs `VOID_AUTH_TYPEHASH`) so a signature intended only to cancel an unpaid `PENDING` deal
    ///      cannot be replayed into `signToVoidWithAuth` after funding. Accepts EOA ECDSA, ERC-1271
    ///      from `signer`, or a live `CyberAgreementRegistry` delegate for `signer`, and consumes
    ///      `authNonces[agreementId][signer]`.
    function _consumeSignerAuth(
        bytes32 agreementId,
        address signer,
        uint256 deadline,
        bytes calldata signature,
        bytes32 typehash,
        bool isVoid
    ) internal {
        if (deadline == 0 || block.timestamp > deadline) revert AuthorizationExpired();
        uint256 nonce = authNonces[agreementId][signer]++;
        bytes32 digest = _hashTypedDataV4(keccak256(abi.encode(typehash, agreementId, signer, nonce, deadline)));
        if (SignatureChecker.isValidSignatureNow(signer, digest, signature)) {
            return;
        }
        (address recovered, ECDSA.RecoverError err,) = ECDSA.tryRecover(digest, signature);
        if (err == ECDSA.RecoverError.NoError && REGISTRY.isValidDelegate(signer, recovered)) {
            return;
        }
        if (isVoid) revert InvalidVoidAuthorization();
        revert InvalidRevokeAuthorization();
    }

    function _isAllocatedParty(bytes32 agreementId, address candidate) internal view returns (bool) {
        if (candidate == address(0)) return false;
        address[] memory parties = REGISTRY.getParties(agreementId);
        for (uint256 i = 0; i < parties.length; i++) {
            if (parties[i] == candidate) return true;
        }
        return false;
    }

    function _countOpenSlots(bytes32 agreementId) internal view returns (uint256 count) {
        address[] memory parties = REGISTRY.getParties(agreementId);
        for (uint256 i = 0; i < parties.length; i++) {
            if (parties[i] == address(0)) count++;
        }
    }

    function _hasRequestedVoid(bytes32 agreementId, address party) internal view returns (bool) {
        address[] memory requesters = REGISTRY.getVoidRequestedBy(agreementId);
        for (uint256 i = 0; i < requesters.length; i++) {
            if (requesters[i] == party) return true;
        }
        return false;
    }

    /// @dev Finds an allocated (non-zero) party not yet in `voidRequestedBy` so `voidExpired`
    ///      cannot be bricked by prior partial `signToVoid` calls.
    function _findEligibleVoidParty(bytes32 agreementId) internal view returns (address) {
        address[] memory parties = REGISTRY.getParties(agreementId);
        address[] memory requesters = REGISTRY.getVoidRequestedBy(agreementId);
        for (uint256 i = 0; i < parties.length; i++) {
            address party = parties[i];
            if (party == address(0)) continue;
            bool alreadyRequested;
            for (uint256 j = 0; j < requesters.length; j++) {
                if (requesters[j] == party) {
                    alreadyRequested = true;
                    break;
                }
            }
            if (!alreadyRequested) return party;
        }
        revert NoEligibleVoidParty();
    }
}
