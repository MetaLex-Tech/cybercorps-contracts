// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {DeploymentConstants} from "../script/libs/DeploymentConstants.sol";
import {CyberAgreementRegistry} from "../src/CyberAgreementRegistry.sol";
import {PaymentAgreementFinalizer} from "../src/PaymentAgreementFinalizer.sol";
import {ICyberAgreementRegistry} from "../src/interfaces/ICyberAgreementRegistry.sol";
import {IPaymentAgreementFinalizer} from "../src/interfaces/IPaymentAgreementFinalizer.sol";
import {MockFeeOnTransferERC20, MockSafe1271} from "./PaymentAgreementFinalizer.t.sol";
import {CyberAgreementUtils} from "./libs/CyberAgreementUtils.sol";
import {Test} from "forge-std/Test.sol";
import {IERC20} from "openzeppelin-contracts/token/ERC20/IERC20.sol";

/// @notice Pinned Base and Ethereum Mainnet fork acceptance tests verifying `PaymentAgreementFinalizer`
///         against the live deployed `CyberAgreementRegistry` proxy (`0xa9E808B8eCBB60Bb19abF026B5b863215BC4c134`)
///         and real USDC with zero modifications to `CyberAgreementRegistry` or `DealManager`.
/// @dev Skips cleanly when `RPC_URL_BASE` / `RPC_URL_ETHEREUM` is unset so offline unit runs remain green.
contract PaymentAgreementFinalizerForkTest is Test {
    uint256 internal constant BASE_FORK_BLOCK = 61_900_000;
    uint256 internal constant ETH_FORK_BLOCK = 26_550_000;

    address internal constant BASE_USDC = 0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913;
    address internal constant ETH_USDC = 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48;

    uint16 internal constant FEE_BPS = 10; // 0.1%
    uint256 internal constant AMOUNT = 5_000e6; // $5,000 USDC

    string internal constant DOC_TITLE = "Fork Paid Document";
    string internal constant DOC_URI = "urn:metalex:private-document:fork-test:sha256-deadbeef";

    address internal alice;
    uint256 internal aliceKey;
    address internal bob;
    uint256 internal bobKey;
    address internal carol;
    uint256 internal carolKey;
    address internal vendorWallet;
    address internal treasury;
    address internal owner;

    string[] internal globalFields;
    string[] internal partyFields;
    string[] internal globalValues;

    function setUp() public {
        (alice, aliceKey) = makeAddrAndKey("fork-alice");
        (bob, bobKey) = makeAddrAndKey("fork-bob");
        (carol, carolKey) = makeAddrAndKey("fork-carol");
        vendorWallet = makeAddr("fork-vendor");
        treasury = makeAddr("fork-treasury");
        owner = makeAddr("fork-owner");

        globalFields = new string[](2);
        globalFields[0] = "documentSha256";
        globalFields[1] = "paymentAmount";
        partyFields = new string[](1);
        partyFields[0] = "capacity";
        globalValues = new string[](2);
        globalValues[0] = "deadbeef";
        globalValues[1] = "5000000000";
    }

    /// @notice Verifies core flows directly on the UNMODIFIED live Base `CyberAgreementRegistry` proxy
    ///         at pinned block `61_900_000` (before v5 registry upgrade) with real Base USDC.
    function test_BaseFork_LiveUnupgradedRegistry_CoreFlows() public {
        string memory rpc = vm.envOr("RPC_URL_BASE", string(""));
        if (bytes(rpc).length == 0) {
            vm.skip(true);
            return;
        }
        vm.createSelectFork(rpc, BASE_FORK_BLOCK);

        DeploymentConstants.CoreDeployment memory core = DeploymentConstants.coreV2(DeploymentConstants.BASE);
        CyberAgreementRegistry registry = CyberAgreementRegistry(core.cyberAgreementRegistry);
        PaymentAgreementFinalizer finalizer = new PaymentAgreementFinalizer(address(registry), owner, treasury, FEE_BPS);

        deal(BASE_USDC, alice, 100_000e6);
        deal(BASE_USDC, bob, 100_000e6);

        ICyberAgreementRegistry.Template memory tpl = _template();
        bytes32 templateId = finalizer.computeTemplateId(tpl);

        // 1. Personal sender 2-party atomic sign-and-pay against live unmodified proxy
        IPaymentAgreementFinalizer.ProposeParams memory params =
            _twoPartyParams(templateId, 1, BASE_USDC, alice, bob, block.timestamp + 7 days);
        bytes32 expectedId = finalizer.computeAgreementId(alice, params);
        bytes memory aliceSig = _sign(registry, expectedId, alice, params.partyValues[0], aliceKey);

        vm.prank(alice);
        (, bytes32 agreementId) =
            finalizer.proposeAndSignPaidAgreementWithTemplate(tpl, params, params.partyValues[0], aliceSig);
        assertEq(agreementId, expectedId, "live registry agreementId matches computeAgreementId");

        uint256 aliceBefore = IERC20(BASE_USDC).balanceOf(alice);
        bytes memory bobSig = _sign(registry, agreementId, bob, params.partyValues[1], bobKey);
        vm.startPrank(bob);
        IERC20(BASE_USDC).approve(address(finalizer), AMOUNT);
        finalizer.signPayAndFinalize(bob, agreementId, params.partyValues[1], bobSig, false, "");
        vm.stopPrank();

        uint256 fee = (AMOUNT * FEE_BPS) / 10_000;
        assertTrue(registry.isFinalized(agreementId));
        assertEq(IERC20(BASE_USDC).balanceOf(alice), aliceBefore + AMOUNT - fee);
        assertEq(IERC20(BASE_USDC).balanceOf(treasury), fee);
    }

    /// @notice Full acceptance suite on pinned Base fork with the v5 `CyberAgreementRegistry` implementation
    ///         (real Base USDC + live proxy address): 2-party atomic, 3-party N-party, company-paying-vendor,
    ///         Safe/ERC-1271 + setDelegation, FoT revert, expired void+refund, mutual void+refund,
    ///         solo revoke refusal on PAID deal, and expiry == 0 non-expiration.
    function test_BaseFork_UpgradedV5Registry_FullAcceptanceSuite() public {
        string memory rpc = vm.envOr("RPC_URL_BASE", string(""));
        if (bytes(rpc).length == 0) {
            vm.skip(true);
            return;
        }
        vm.createSelectFork(rpc, BASE_FORK_BLOCK);

        DeploymentConstants.CoreDeployment memory core = DeploymentConstants.coreV2(DeploymentConstants.BASE);
        CyberAgreementUtils.upgradeRegistry(vm, core.cyberAgreementRegistry, core.metalexSafe);
        _runFullForkMatrix(CyberAgreementRegistry(core.cyberAgreementRegistry), BASE_USDC);
    }

    /// @notice Full acceptance suite on pinned Ethereum Mainnet fork with the live proxy upgraded to v5
    ///         and real Mainnet USDC.
    function test_EthereumFork_UpgradedV5Registry_FullAcceptanceSuite() public {
        string memory rpc = vm.envOr("RPC_URL_ETHEREUM", string(""));
        if (bytes(rpc).length == 0) {
            vm.skip(true);
            return;
        }
        vm.createSelectFork(rpc, ETH_FORK_BLOCK);

        DeploymentConstants.CoreDeployment memory core = DeploymentConstants.coreV2(DeploymentConstants.ETH);
        CyberAgreementUtils.upgradeRegistry(vm, core.cyberAgreementRegistry, core.metalexSafe);
        _runFullForkMatrix(CyberAgreementRegistry(core.cyberAgreementRegistry), ETH_USDC);
    }

    function _runFullForkMatrix(CyberAgreementRegistry registry, address usdcAddr) internal {
        PaymentAgreementFinalizer finalizer = new PaymentAgreementFinalizer(address(registry), owner, treasury, FEE_BPS);
        deal(usdcAddr, alice, 200_000e6);
        deal(usdcAddr, bob, 200_000e6);
        deal(usdcAddr, carol, 200_000e6);

        ICyberAgreementRegistry.Template memory tpl = _template();
        bytes32 templateId = finalizer.computeTemplateId(tpl);

        // 1. 2-party atomic (personal sender)
        {
            IPaymentAgreementFinalizer.ProposeParams memory p =
                _twoPartyParams(templateId, 100, usdcAddr, alice, bob, block.timestamp + 7 days);
            bytes32 expectedId = finalizer.computeAgreementId(alice, p);
            vm.prank(alice);
            (, bytes32 id) = finalizer.proposeAndSignPaidAgreementWithTemplate(
                tpl, p, p.partyValues[0], _sign(registry, expectedId, alice, p.partyValues[0], aliceKey)
            );
            assertEq(id, expectedId);

            uint256 aliceBefore = IERC20(usdcAddr).balanceOf(alice);
            uint256 treasuryBefore = IERC20(usdcAddr).balanceOf(treasury);
            vm.startPrank(bob);
            IERC20(usdcAddr).approve(address(finalizer), AMOUNT);
            finalizer.signPayAndFinalize(
                bob, id, p.partyValues[1], _sign(registry, id, bob, p.partyValues[1], bobKey), false, ""
            );
            vm.stopPrank();
            uint256 fee = (AMOUNT * FEE_BPS) / 10_000;
            assertTrue(registry.isFinalized(id));
            assertEq(IERC20(usdcAddr).balanceOf(alice), aliceBefore + AMOUNT - fee);
            assertEq(IERC20(usdcAddr).balanceOf(treasury), treasuryBefore + fee);
        }

        // 2. 3-party N-party + Company-paying-vendor (arbitrary recipient wallet)
        {
            address[] memory parties = new address[](3);
            parties[0] = alice; // Company (payer)
            parties[1] = bob; // Vendor signer
            parties[2] = carol; // Witness / co-signer
            string[][] memory pv = new string[][](3);
            pv[0] = _val("Company");
            pv[1] = _val("Vendor");
            pv[2] = _val("Counsel");

            IPaymentAgreementFinalizer.ProposeParams memory p = IPaymentAgreementFinalizer.ProposeParams({
                templateId: templateId,
                userSalt: 101,
                globalValues: globalValues,
                parties: parties,
                partyValues: pv,
                secretHash: bytes32(0),
                paymentToken: usdcAddr,
                paymentAmount: AMOUNT,
                recipient: vendorWallet,
                payer: alice,
                expiry: block.timestamp + 7 days,
                maxFeeBps: FEE_BPS,
                conditions: new address[](0)
            });

            vm.prank(alice);
            bytes32 id = finalizer.proposePaidAgreement(p);

            finalizer.signAgreement(bob, id, pv[1], _sign(registry, id, bob, pv[1], bobKey), false, "");
            finalizer.signAgreement(carol, id, pv[2], _sign(registry, id, carol, pv[2], carolKey), false, "");

            uint256 vendorBefore = IERC20(usdcAddr).balanceOf(vendorWallet);
            vm.startPrank(alice);
            IERC20(usdcAddr).approve(address(finalizer), AMOUNT);
            finalizer.signPayAndFinalize(alice, id, pv[0], _sign(registry, id, alice, pv[0], aliceKey), false, "");
            vm.stopPrank();

            assertTrue(registry.isFinalized(id));
            assertEq(IERC20(usdcAddr).balanceOf(vendorWallet), vendorBefore + AMOUNT - ((AMOUNT * FEE_BPS) / 10_000));
        }

        // 3. Safe / ERC-1271 signer + registry setDelegation
        {
            (address safeOwner, uint256 safeOwnerKey) = makeAddrAndKey("fork-safe-owner");
            (address delegateEOA, uint256 delegateKey) = makeAddrAndKey("fork-safe-delegate");
            MockSafe1271 safe = new MockSafe1271(safeOwner);
            deal(usdcAddr, address(safe), AMOUNT * 2);

            safe.exec(address(registry), abi.encodeCall(CyberAgreementRegistry.setDelegation, (delegateEOA, 0)));
            safe.exec(usdcAddr, abi.encodeCall(IERC20.approve, (address(finalizer), AMOUNT)));

            address[] memory parties = new address[](2);
            parties[0] = alice;
            parties[1] = address(safe);
            string[][] memory pv = new string[][](2);
            pv[0] = _val("Vendor");
            pv[1] = _val("SafePayer");

            IPaymentAgreementFinalizer.ProposeParams memory p = IPaymentAgreementFinalizer.ProposeParams({
                templateId: templateId,
                userSalt: 102,
                globalValues: globalValues,
                parties: parties,
                partyValues: pv,
                secretHash: bytes32(0),
                paymentToken: usdcAddr,
                paymentAmount: AMOUNT,
                recipient: alice,
                payer: address(safe),
                expiry: block.timestamp + 7 days,
                maxFeeBps: FEE_BPS,
                conditions: new address[](0)
            });

            bytes32 expectedId = finalizer.computeAgreementId(alice, p);
            vm.prank(alice);
            bytes32 id =
                finalizer.proposeAndSignPaidAgreement(p, pv[0], _sign(registry, expectedId, alice, pv[0], aliceKey));

            uint256 deadline = block.timestamp + 1 hours;
            uint256 nonce = finalizer.authNonces(id, address(safe));
            bytes32 structHash =
                keccak256(abi.encode(finalizer.PAYER_AUTH_TYPEHASH(), id, address(safe), nonce, deadline));
            bytes32 digest = keccak256(abi.encodePacked("\x19\x01", finalizer.domainSeparator(), structHash));
            (uint8 v, bytes32 r, bytes32 s) = vm.sign(safeOwnerKey, digest);
            bytes memory safe1271Sig = abi.encodePacked(r, s, v);
            bytes memory delegateRegSig = _sign(registry, id, address(safe), pv[1], delegateKey);

            finalizer.signPayAndFinalizeWithAuth(
                address(safe), id, pv[1], delegateRegSig, false, "", deadline, safe1271Sig
            );
            assertTrue(registry.isFinalized(id));
        }

        // 4. Fee-on-transfer revert
        {
            MockFeeOnTransferERC20 fot = new MockFeeOnTransferERC20(100);
            fot.mint(bob, AMOUNT);
            IPaymentAgreementFinalizer.ProposeParams memory p =
                _twoPartyParams(templateId, 103, address(fot), alice, bob, block.timestamp + 7 days);
            bytes32 expectedId = finalizer.computeAgreementId(alice, p);
            vm.prank(alice);
            bytes32 id = finalizer.proposeAndSignPaidAgreement(
                p, p.partyValues[0], _sign(registry, expectedId, alice, p.partyValues[0], aliceKey)
            );
            bytes memory bobSig = _sign(registry, id, bob, p.partyValues[1], bobKey);
            vm.startPrank(bob);
            fot.approve(address(finalizer), AMOUNT);
            vm.expectRevert(
                abi.encodeWithSelector(
                    IPaymentAgreementFinalizer.TokenTransferMismatch.selector,
                    address(fot),
                    AMOUNT,
                    AMOUNT - ((AMOUNT * 100) / 10_000)
                )
            );
            finalizer.signPayAndFinalize(bob, id, p.partyValues[1], bobSig, false, "");
            vm.stopPrank();
        }

        // 5. Mutual void + refund + solo revoke refusal on PAID deal (MTLX1-4)
        {
            IPaymentAgreementFinalizer.ProposeParams memory p =
                _twoPartyParams(templateId, 104, usdcAddr, alice, bob, block.timestamp + 7 days);
            bytes32 expectedId = finalizer.computeAgreementId(alice, p);
            vm.prank(alice);
            bytes32 id = finalizer.proposeAndSignPaidAgreement(
                p, p.partyValues[0], _sign(registry, expectedId, alice, p.partyValues[0], aliceKey)
            );

            uint256 bobBefore = IERC20(usdcAddr).balanceOf(bob);
            vm.startPrank(bob);
            IERC20(usdcAddr).approve(address(finalizer), AMOUNT);
            finalizer.signAndPay(
                bob, id, p.partyValues[1], _sign(registry, id, bob, p.partyValues[1], bobKey), false, ""
            );
            vm.stopPrank();

            vm.prank(alice);
            vm.expectRevert(IPaymentAgreementFinalizer.EscrowNotPending.selector);
            finalizer.revoke(id, alice);

            vm.prank(bob);
            finalizer.signToVoid(id, bob);
            assertFalse(registry.isVoided(id));
            assertEq(IERC20(usdcAddr).balanceOf(bob), bobBefore - AMOUNT);

            vm.prank(alice);
            finalizer.signToVoid(id, alice);
            assertTrue(registry.isVoided(id));
            assertEq(IERC20(usdcAddr).balanceOf(bob), bobBefore);
        }

        // 6. Expired void + refund AND expiry == 0 non-expiration (MTLX1-7)
        {
            uint256 expiry = block.timestamp + 2 days;
            IPaymentAgreementFinalizer.ProposeParams memory pTimed =
                _twoPartyParams(templateId, 105, usdcAddr, alice, bob, expiry);
            bytes32 idTimed = finalizer.computeAgreementId(alice, pTimed);
            vm.prank(alice);
            finalizer.proposeAndSignPaidAgreement(
                pTimed, pTimed.partyValues[0], _sign(registry, idTimed, alice, pTimed.partyValues[0], aliceKey)
            );

            uint256 bobBefore = IERC20(usdcAddr).balanceOf(bob);
            vm.startPrank(bob);
            IERC20(usdcAddr).approve(address(finalizer), AMOUNT);
            finalizer.signAndPay(
                bob,
                idTimed,
                pTimed.partyValues[1],
                _sign(registry, idTimed, bob, pTimed.partyValues[1], bobKey),
                false,
                ""
            );
            vm.stopPrank();

            IPaymentAgreementFinalizer.ProposeParams memory pZero =
                _twoPartyParams(templateId, 106, usdcAddr, alice, bob, 0);
            bytes32 idZero = finalizer.computeAgreementId(alice, pZero);
            vm.prank(alice);
            finalizer.proposeAndSignPaidAgreement(
                pZero, pZero.partyValues[0], _sign(registry, idZero, alice, pZero.partyValues[0], aliceKey)
            );

            vm.warp(expiry + 1);
            finalizer.voidExpired(idTimed);
            assertTrue(registry.isVoided(idTimed));
            assertEq(IERC20(usdcAddr).balanceOf(bob), bobBefore);

            // expiry == 0 must NEVER expire via voidExpired
            vm.expectRevert(IPaymentAgreementFinalizer.AgreementNotExpired.selector);
            finalizer.voidExpired(idZero);
        }

        assertEq(finalizer.totalEscrowed(usdcAddr), 0);
    }

    function _template() internal view returns (ICyberAgreementRegistry.Template memory) {
        return ICyberAgreementRegistry.Template({
            legalContractUri: DOC_URI, title: DOC_TITLE, globalFields: globalFields, partyFields: partyFields
        });
    }

    function _val(string memory c) internal pure returns (string[] memory v) {
        v = new string[](1);
        v[0] = c;
    }

    function _twoPartyParams(
        bytes32 templateId,
        uint256 salt,
        address token,
        address recipient_,
        address payer_,
        uint256 expiry_
    ) internal view returns (IPaymentAgreementFinalizer.ProposeParams memory) {
        address[] memory parties = new address[](2);
        parties[0] = alice;
        parties[1] = bob;
        string[][] memory pv = new string[][](2);
        pv[0] = _val("Sender");
        pv[1] = _val("Counterparty");
        return IPaymentAgreementFinalizer.ProposeParams({
            templateId: templateId,
            userSalt: salt,
            globalValues: globalValues,
            parties: parties,
            partyValues: pv,
            secretHash: bytes32(0),
            paymentToken: token,
            paymentAmount: AMOUNT,
            recipient: recipient_,
            payer: payer_,
            expiry: expiry_,
            maxFeeBps: FEE_BPS,
            conditions: new address[](0)
        });
    }

    function _sign(
        CyberAgreementRegistry registry,
        bytes32 agreementId,
        address signer,
        string[] memory vals,
        uint256 key
    ) internal view returns (bytes memory) {
        return CyberAgreementUtils.signAgreementTypedData(
            vm,
            registry.DOMAIN_SEPARATOR(),
            registry.SIGNATUREDATA_TYPEHASH(),
            agreementId,
            DOC_URI,
            globalFields,
            partyFields,
            globalValues,
            vals,
            signer,
            key
        );
    }
}
