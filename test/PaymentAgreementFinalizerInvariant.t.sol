// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {CyberAgreementRegistry} from "../src/CyberAgreementRegistry.sol";
import {PaymentAgreementFinalizer} from "../src/PaymentAgreementFinalizer.sol";
import {ICyberAgreementRegistry} from "../src/interfaces/ICyberAgreementRegistry.sol";
import {IPaymentAgreementFinalizer} from "../src/interfaces/IPaymentAgreementFinalizer.sol";
import {BorgAuth} from "../src/libs/auth.sol";
import {CyberAgreementUtils} from "./libs/CyberAgreementUtils.sol";
import {MockERC20} from "./mock/MockERC20.sol";
import {StdInvariant} from "forge-std/StdInvariant.sol";
import {Test} from "forge-std/Test.sol";
import {ERC1967Proxy} from "openzeppelin-contracts/proxy/ERC1967/ERC1967Proxy.sol";

/// @notice Stateful handler driving random multi-agreement lifecycles against `PaymentAgreementFinalizer`
///         and the real `CyberAgreementRegistry`.
contract PaymentAgreementHandler is Test {
    CyberAgreementRegistry public immutable registry;
    PaymentAgreementFinalizer public immutable finalizer;
    MockERC20 public immutable token;
    address public immutable owner;
    bytes32 public immutable templateId;

    address[4] public actors;
    uint256[4] public actorKeys;
    address public recipient;

    string[] internal globalFields;
    string[] internal partyFields;
    string[] internal globalValues;

    bytes32[] public agreementIds;
    mapping(bytes32 => uint16) public proposalMaxFeeBps;
    mapping(bytes32 => uint16) public snapshottedFeeBps;
    mapping(bytes32 => address) public snapshottedPlatformPayable;
    mapping(bytes32 => address[]) public agreementParties;
    uint256 internal nextSalt = 1;

    constructor(
        CyberAgreementRegistry registry_,
        PaymentAgreementFinalizer finalizer_,
        MockERC20 token_,
        address owner_,
        bytes32 templateId_,
        address[4] memory actors_,
        uint256[4] memory actorKeys_,
        address recipient_,
        string[] memory globalFields_,
        string[] memory partyFields_,
        string[] memory globalValues_
    ) {
        registry = registry_;
        finalizer = finalizer_;
        token = token_;
        owner = owner_;
        templateId = templateId_;
        actors = actors_;
        actorKeys = actorKeys_;
        recipient = recipient_;
        globalFields = globalFields_;
        partyFields = partyFields_;
        globalValues = globalValues_;
    }

    function agreementCount() external view returns (uint256) {
        return agreementIds.length;
    }

    function proposeAgreement(
        uint8 partyCountSeed,
        uint8 payerSlotSeed,
        uint96 amountSeed,
        uint32 durationSeed,
        bool zeroExpiry
    ) external {
        if (agreementIds.length >= 24) return;

        uint256 partyCount = 2 + (uint256(partyCountSeed) % 3); // 2, 3, or 4 parties
        address[] memory parties = new address[](partyCount);
        string[][] memory pv = new string[][](partyCount);
        for (uint256 i = 0; i < partyCount; i++) {
            parties[i] = actors[i];
            pv[i] = new string[](1);
            pv[i][0] = "Signer";
        }

        uint256 payerIdx = uint256(payerSlotSeed) % partyCount;
        address payer = parties[payerIdx];
        uint256 amount = bound(uint256(amountSeed), 1, 50_000e6);
        uint256 expiry = zeroExpiry ? 0 : block.timestamp + bound(uint256(durationSeed), 1 hours, 14 days);
        uint16 liveFee = finalizer.feeBps();
        uint16 maxFee = liveFee;

        IPaymentAgreementFinalizer.ProposeParams memory params = IPaymentAgreementFinalizer.ProposeParams({
            templateId: templateId,
            userSalt: nextSalt++,
            globalValues: globalValues,
            parties: parties,
            partyValues: pv,
            secretHash: bytes32(0),
            paymentToken: address(token),
            paymentAmount: amount,
            recipient: recipient,
            payer: payer,
            expiry: expiry,
            maxFeeBps: maxFee,
            conditions: new address[](0)
        });

        vm.prank(actors[0]);
        bytes32 agreementId = finalizer.proposePaidAgreement(params);

        IPaymentAgreementFinalizer.PaymentEscrow memory e = finalizer.getEscrow(agreementId);
        agreementIds.push(agreementId);
        proposalMaxFeeBps[agreementId] = maxFee;
        snapshottedFeeBps[agreementId] = e.feeBps;
        snapshottedPlatformPayable[agreementId] = e.platformPayable;
        agreementParties[agreementId] = parties;
    }

    function signNonPayer(uint256 agreementSeed, uint8 actorSeed) external {
        if (agreementIds.length == 0) return;
        bytes32 agreementId = agreementIds[agreementSeed % agreementIds.length];
        IPaymentAgreementFinalizer.PaymentEscrow memory e = finalizer.getEscrow(agreementId);
        if (
            e.status != IPaymentAgreementFinalizer.PaymentEscrowStatus.PENDING
                && e.status != IPaymentAgreementFinalizer.PaymentEscrowStatus.PAID
        ) return;

        address[] memory parties = agreementParties[agreementId];
        uint256 idx = uint256(actorSeed) % parties.length;
        address signer = parties[idx];
        if (signer == e.payer) return;

        string[] memory pv = new string[](1);
        pv[0] = "Signer";
        bytes memory sig = _sign(agreementId, signer, pv, actorKeys[idx]);

        try finalizer.signAgreement(signer, agreementId, pv, sig, false, "") {} catch {}
    }

    function payerSignAndPay(uint256 agreementSeed, bool atomic) external {
        if (agreementIds.length == 0) return;
        bytes32 agreementId = agreementIds[agreementSeed % agreementIds.length];
        IPaymentAgreementFinalizer.PaymentEscrow memory e = finalizer.getEscrow(agreementId);
        if (e.status != IPaymentAgreementFinalizer.PaymentEscrowStatus.PENDING) return;

        address payer = e.payer;
        uint256 key = _keyOf(payer);
        string[] memory pv = new string[](1);
        pv[0] = "Signer";
        bytes memory sig = _sign(agreementId, payer, pv, key);

        token.mint(payer, e.paymentAmount);
        vm.startPrank(payer);
        token.approve(address(finalizer), e.paymentAmount);
        if (atomic) {
            try finalizer.signPayAndFinalize(payer, agreementId, pv, sig, false, "") {} catch {}
        } else {
            try finalizer.signAndPay(payer, agreementId, pv, sig, false, "") {} catch {}
        }
        vm.stopPrank();
    }

    function finalizeAgreement(uint256 agreementSeed) external {
        if (agreementIds.length == 0) return;
        bytes32 agreementId = agreementIds[agreementSeed % agreementIds.length];
        try finalizer.finalize(agreementId) {} catch {}
    }

    function revokeOrSignToVoid(uint256 agreementSeed, uint8 actorSeed, bool useRevoke) external {
        if (agreementIds.length == 0) return;
        bytes32 agreementId = agreementIds[agreementSeed % agreementIds.length];
        address[] memory parties = agreementParties[agreementId];
        address signer = parties[uint256(actorSeed) % parties.length];

        vm.prank(signer);
        if (useRevoke) {
            try finalizer.revoke(agreementId, signer) {} catch {}
        } else {
            try finalizer.signToVoid(agreementId, signer) {} catch {}
        }
    }

    function warpAndVoidExpired(uint256 agreementSeed, uint32 warpSeconds) external {
        vm.warp(block.timestamp + bound(uint256(warpSeconds), 1, 5 days));
        if (agreementIds.length == 0) return;
        bytes32 agreementId = agreementIds[agreementSeed % agreementIds.length];
        try finalizer.voidExpired(agreementId) {} catch {}
    }

    function mutateFeeConfig(uint16 nextFeeBps, uint8 treasurySeed) external {
        nextFeeBps = uint16(bound(nextFeeBps, 0, finalizer.MAX_FEE_BPS()));
        address nextTreasury = address(uint160(0xBEEF0000 + (uint256(treasurySeed) % 5) + 1));
        vm.prank(owner);
        finalizer.setFeeConfig(nextFeeBps, nextTreasury);
    }

    function _keyOf(address actor) internal view returns (uint256) {
        for (uint256 i = 0; i < 4; i++) {
            if (actors[i] == actor) return actorKeys[i];
        }
        revert("unknown actor");
    }

    function _sign(bytes32 agreementId, address signer, string[] memory vals, uint256 key)
        internal
        view
        returns (bytes memory)
    {
        return CyberAgreementUtils.signAgreementTypedData(
            vm,
            registry.DOMAIN_SEPARATOR(),
            registry.SIGNATUREDATA_TYPEHASH(),
            agreementId,
            "urn:metalex:invariant-doc",
            globalFields,
            partyFields,
            globalValues,
            vals,
            signer,
            key
        );
    }
}

/// @notice Stateful invariant test suite verifying INV-1..INV-7 for `PaymentAgreementFinalizer`.
contract PaymentAgreementFinalizerInvariantTest is StdInvariant, Test {
    CyberAgreementRegistry internal registry;
    PaymentAgreementFinalizer internal finalizer;
    MockERC20 internal token;
    PaymentAgreementHandler internal handler;

    function setUp() public {
        address admin = makeAddr("inv-admin");
        address owner = makeAddr("inv-owner");
        address treasury = makeAddr("inv-treasury");
        address recipient = makeAddr("inv-recipient");

        BorgAuth auth = new BorgAuth(admin);
        CyberAgreementRegistry impl = new CyberAgreementRegistry();
        ERC1967Proxy proxy =
            new ERC1967Proxy(address(impl), abi.encodeCall(CyberAgreementRegistry.initialize, (address(auth))));
        registry = CyberAgreementRegistry(address(proxy));

        finalizer = new PaymentAgreementFinalizer(address(registry), owner, treasury, 10);
        token = new MockERC20("Invariant USDC", "iUSDC", 6);

        string[] memory globalFields = new string[](1);
        globalFields[0] = "doc";
        string[] memory partyFields = new string[](1);
        partyFields[0] = "capacity";
        string[] memory globalValues = new string[](1);
        globalValues[0] = "sha256-inv";

        ICyberAgreementRegistry.Template memory tpl = ICyberAgreementRegistry.Template({
            legalContractUri: "urn:metalex:invariant-doc",
            title: "Invariant Paid Doc",
            globalFields: globalFields,
            partyFields: partyFields
        });
        bytes32 templateId = finalizer.computeTemplateId(tpl);
        registry.createTemplate(templateId, tpl.title, tpl.legalContractUri, tpl.globalFields, tpl.partyFields);

        address[4] memory actors;
        uint256[4] memory actorKeys;
        (actors[0], actorKeys[0]) = makeAddrAndKey("inv-a0");
        (actors[1], actorKeys[1]) = makeAddrAndKey("inv-a1");
        (actors[2], actorKeys[2]) = makeAddrAndKey("inv-a2");
        (actors[3], actorKeys[3]) = makeAddrAndKey("inv-a3");

        handler = new PaymentAgreementHandler(
            registry,
            finalizer,
            token,
            owner,
            templateId,
            actors,
            actorKeys,
            recipient,
            globalFields,
            partyFields,
            globalValues
        );

        targetContract(address(handler));
    }

    /// @notice INV-1: Token balance >= totalEscrowed, and totalEscrowed == exact sum of all PAID escrows.
    /// forge-config: default.invariant.runs = 64
    /// forge-config: default.invariant.depth = 64
    function invariant_SolvencyAndTotalEscrowed() public view {
        uint256 count = handler.agreementCount();
        uint256 expectedEscrowed;
        for (uint256 i = 0; i < count; i++) {
            bytes32 id = handler.agreementIds(i);
            IPaymentAgreementFinalizer.PaymentEscrow memory e = finalizer.getEscrow(id);
            if (e.status == IPaymentAgreementFinalizer.PaymentEscrowStatus.PAID) {
                expectedEscrowed += e.paymentAmount;
            }
        }
        assertEq(finalizer.totalEscrowed(address(token)), expectedEscrowed, "totalEscrowed must equal PAID sum");
        assertGe(token.balanceOf(address(finalizer)), expectedEscrowed, "custody balance must cover all PAID escrows");
    }

    /// @notice INV-4 & INV-7: Terminal registry-escrow lockstep and no PENDING + allPartiesSigned deadlock.
    /// forge-config: default.invariant.runs = 64
    /// forge-config: default.invariant.depth = 64
    function invariant_RegistryEscrowLockstepAndNoDeadlock() public view {
        uint256 count = handler.agreementCount();
        for (uint256 i = 0; i < count; i++) {
            bytes32 id = handler.agreementIds(i);
            IPaymentAgreementFinalizer.PaymentEscrow memory e = finalizer.getEscrow(id);
            bool regFinalized = registry.isFinalized(id);
            bool regVoided = registry.isVoided(id);
            bool regAllSigned = registry.allPartiesSigned(id);

            if (e.status == IPaymentAgreementFinalizer.PaymentEscrowStatus.FINALIZED) {
                assertTrue(regFinalized, "FINALIZED escrow must be finalized in registry");
                assertTrue(regAllSigned, "FINALIZED escrow must have all parties signed");
                assertFalse(regVoided, "FINALIZED escrow cannot be voided");
            } else if (e.status == IPaymentAgreementFinalizer.PaymentEscrowStatus.VOIDED) {
                assertTrue(regVoided, "VOIDED escrow must be voided in registry");
                assertFalse(regFinalized, "VOIDED escrow cannot be finalized");
            } else if (e.status == IPaymentAgreementFinalizer.PaymentEscrowStatus.PENDING) {
                assertFalse(regFinalized, "PENDING escrow cannot be finalized");
                assertFalse(regAllSigned, "INV-7: PENDING escrow can never have allPartiesSigned");
            } else if (e.status == IPaymentAgreementFinalizer.PaymentEscrowStatus.PAID) {
                assertFalse(regFinalized, "PAID escrow cannot already be finalized");
            }
        }
    }

    /// @notice INV-2 & INV-3: Snapshotted fee config never mutates after creation and stays within maxFeeBps.
    /// forge-config: default.invariant.runs = 64
    /// forge-config: default.invariant.depth = 64
    function invariant_SnapshottedFeeImmutabilityAndBounds() public view {
        uint256 count = handler.agreementCount();
        for (uint256 i = 0; i < count; i++) {
            bytes32 id = handler.agreementIds(i);
            IPaymentAgreementFinalizer.PaymentEscrow memory e = finalizer.getEscrow(id);
            assertEq(e.feeBps, handler.snapshottedFeeBps(id), "snapshotted feeBps must never change");
            assertEq(
                e.platformPayable,
                handler.snapshottedPlatformPayable(id),
                "snapshotted platformPayable must never change"
            );
            assertLe(e.feeBps, handler.proposalMaxFeeBps(id), "feeBps must respect proposal maxFeeBps");
            assertLe(e.feeBps, finalizer.MAX_FEE_BPS(), "feeBps must respect hard MAX_FEE_BPS");

            (uint256 net, uint256 fee,) = finalizer.previewPayout(id);
            assertEq(net + fee, e.paymentAmount, "INV-2: net + fee must equal gross paymentAmount");
        }
    }
}
