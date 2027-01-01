// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {CyberAgreementRegistry} from "../src/CyberAgreementRegistry.sol";
import {PaymentAgreementFinalizer} from "../src/PaymentAgreementFinalizer.sol";
import {ICondition} from "../src/interfaces/ICondition.sol";
import {ICyberAgreementRegistry} from "../src/interfaces/ICyberAgreementRegistry.sol";
import {IPaymentAgreementFinalizer} from "../src/interfaces/IPaymentAgreementFinalizer.sol";
import {BorgAuth} from "../src/libs/auth.sol";
import {CyberAgreementUtils} from "./libs/CyberAgreementUtils.sol";
import {MockERC20} from "./mock/MockERC20.sol";
import {Test} from "forge-std/Test.sol";
import {Ownable} from "openzeppelin-contracts/access/Ownable.sol";
import {IERC1271} from "openzeppelin-contracts/interfaces/IERC1271.sol";
import {ERC1967Proxy} from "openzeppelin-contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {ERC20} from "openzeppelin-contracts/token/ERC20/ERC20.sol";
import {IERC20} from "openzeppelin-contracts/token/ERC20/IERC20.sol";
import {ReentrancyGuard} from "openzeppelin-contracts/utils/ReentrancyGuard.sol";
import {ECDSA} from "openzeppelin-contracts/utils/cryptography/ECDSA.sol";

/// @notice Fee-on-transfer ERC-20 that burns `feeBps` on every `transferFrom` to verify `_pullExact` reverts.
contract MockFeeOnTransferERC20 is ERC20 {
    uint256 public immutable transferFeeBps;

    constructor(uint256 feeBps_) ERC20("FeeToken", "FEE") {
        transferFeeBps = feeBps_;
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    function _update(address from, address to, uint256 value) internal override {
        if (from != address(0) && to != address(0) && transferFeeBps > 0) {
            uint256 burnAmount = (value * transferFeeBps) / 10_000;
            if (burnAmount > 0) {
                super._update(from, address(0), burnAmount);
                super._update(from, to, value - burnAmount);
                return;
            }
        }
        super._update(from, to, value);
    }
}

/// @notice Malicious ERC-20 that attempts to re-enter `PaymentAgreementFinalizer` during `transferFrom` or `transfer`.
contract MockReentrantERC20 is ERC20 {
    address public target;
    bytes public reentryData;
    bool public armed;
    bool public reentryAttempted;
    bool public reentrySucceeded;

    constructor() ERC20("ReentrantToken", "REENT") {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    function arm(address target_, bytes memory data_) external {
        target = target_;
        reentryData = data_;
        armed = true;
        reentryAttempted = false;
        reentrySucceeded = false;
    }

    function _update(address from, address to, uint256 value) internal override {
        super._update(from, to, value);
        if (armed && from != address(0) && to != address(0)) {
            armed = false;
            reentryAttempted = true;
            (bool ok,) = target.call(reentryData);
            reentrySucceeded = ok;
            require(!ok, "reentrancy should have reverted");
        }
    }
}

/// @notice Toggleable `ICondition` that also records the last selector it was called with.
contract MockToggleCondition is ICondition {
    bool public passing;
    bytes4 public requiredSelector;

    constructor(bool initialPassing, bytes4 requiredSelector_) {
        passing = initialPassing;
        requiredSelector = requiredSelector_;
    }

    function setPassing(bool next) external {
        passing = next;
    }

    function checkCondition(address, bytes4 selector, bytes memory) external view returns (bool) {
        if (requiredSelector != bytes4(0) && selector != requiredSelector) return false;
        return passing;
    }
}

/// @notice Minimal Safe-like ERC-1271 smart wallet for testing `setDelegation`, batched execution, and ERC-1271 auth.
contract MockSafe1271 is IERC1271 {
    using ECDSA for bytes32;

    address public immutable ownerSigner;
    mapping(bytes32 => bool) public approvedHashes;

    constructor(address ownerSigner_) {
        ownerSigner = ownerSigner_;
    }

    function approveHash(bytes32 hash) external {
        approvedHashes[hash] = true;
    }

    function exec(address to, bytes calldata data) external returns (bytes memory) {
        (bool ok, bytes memory ret) = to.call(data);
        if (!ok) {
            assembly {
                revert(add(ret, 32), mload(ret))
            }
        }
        return ret;
    }

    function execBatch(address[] calldata targets, bytes[] calldata calls) external {
        require(targets.length == calls.length, "len mismatch");
        for (uint256 i = 0; i < targets.length; i++) {
            (bool ok, bytes memory ret) = targets[i].call(calls[i]);
            if (!ok) {
                assembly {
                    revert(add(ret, 32), mload(ret))
                }
            }
        }
    }

    function isValidSignature(bytes32 hash, bytes calldata signature) external view returns (bytes4) {
        if (approvedHashes[hash]) return IERC1271.isValidSignature.selector;
        (address recovered, ECDSA.RecoverError err,) = ECDSA.tryRecover(hash, signature);
        if (err == ECDSA.RecoverError.NoError && recovered == ownerSigner) {
            return IERC1271.isValidSignature.selector;
        }
        return bytes4(0xffffffff);
    }
}

/// @notice Comprehensive unit, refusal, security, and fuzz tests for `PaymentAgreementFinalizer`
///         against the real `CyberAgreementRegistry` implementation.
contract PaymentAgreementFinalizerTest is Test {
    CyberAgreementRegistry internal registry;
    PaymentAgreementFinalizer internal finalizer;
    MockERC20 internal usdc;

    address internal registryAdmin;
    address internal finalizerOwner;
    address internal platformPayable;

    address internal alice;
    uint256 internal aliceKey;
    address internal bob;
    uint256 internal bobKey;
    address internal carol;
    uint256 internal carolKey;
    address internal dave;
    uint256 internal daveKey;
    address internal vendor;
    address internal relayer;

    uint16 internal constant INITIAL_FEE_BPS = 10; // 0.1%
    uint256 internal constant AMOUNT = 10_000e6; // $10,000 USDC
    uint256 internal constant DEFAULT_EXPIRY_OFFSET = 7 days;

    string internal constant DOC_TITLE = "Private paid agreement";
    string internal constant DOC_URI = "urn:metalex:private-document:test-artifact:sha256-abc123";

    string[] internal globalFields;
    string[] internal partyFields;
    string[] internal globalValues;

    function setUp() public {
        registryAdmin = makeAddr("registryAdmin");
        finalizerOwner = makeAddr("finalizerOwner");
        platformPayable = makeAddr("platformPayable");
        vendor = makeAddr("vendor");
        relayer = makeAddr("relayer");

        (alice, aliceKey) = makeAddrAndKey("alice");
        (bob, bobKey) = makeAddrAndKey("bob");
        (carol, carolKey) = makeAddrAndKey("carol");
        (dave, daveKey) = makeAddrAndKey("dave");

        BorgAuth auth = new BorgAuth(registryAdmin);
        CyberAgreementRegistry registryImpl = new CyberAgreementRegistry();
        ERC1967Proxy registryProxy =
            new ERC1967Proxy(address(registryImpl), abi.encodeCall(CyberAgreementRegistry.initialize, (address(auth))));
        registry = CyberAgreementRegistry(address(registryProxy));

        finalizer = new PaymentAgreementFinalizer(address(registry), finalizerOwner, platformPayable, INITIAL_FEE_BPS);

        usdc = new MockERC20("USD Coin", "USDC", 6);
        usdc.mint(alice, 1_000_000e6);
        usdc.mint(bob, 1_000_000e6);
        usdc.mint(carol, 1_000_000e6);
        usdc.mint(dave, 1_000_000e6);

        globalFields = new string[](3);
        globalFields[0] = "documentSha256";
        globalFields[1] = "paymentToken";
        globalFields[2] = "paymentAmount";

        partyFields = new string[](1);
        partyFields[0] = "capacity";

        globalValues = new string[](3);
        globalValues[0] = "abc123";
        globalValues[1] = "usdc";
        globalValues[2] = "10000000000";
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Helpers
    // ─────────────────────────────────────────────────────────────────────────

    function _defaultTemplate() internal view returns (ICyberAgreementRegistry.Template memory) {
        return ICyberAgreementRegistry.Template({
            legalContractUri: DOC_URI, title: DOC_TITLE, globalFields: globalFields, partyFields: partyFields
        });
    }

    function _createDefaultTemplate() internal returns (bytes32 templateId) {
        ICyberAgreementRegistry.Template memory tpl = _defaultTemplate();
        templateId = finalizer.computeTemplateId(tpl);
        registry.createTemplate(templateId, tpl.title, tpl.legalContractUri, tpl.globalFields, tpl.partyFields);
    }

    function _partyValue(string memory capacity) internal pure returns (string[] memory vals) {
        vals = new string[](1);
        vals[0] = capacity;
    }

    function _signRegistry(bytes32 agreementId, address signer, string[] memory vals, uint256 key)
        internal
        view
        returns (bytes memory)
    {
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

    function _signPayerAuth(bytes32 agreementId, address payer, uint256 deadline, uint256 key)
        internal
        view
        returns (bytes memory)
    {
        uint256 nonce = finalizer.authNonces(agreementId, payer);
        bytes32 structHash = keccak256(abi.encode(finalizer.PAYER_AUTH_TYPEHASH(), agreementId, payer, nonce, deadline));
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", finalizer.domainSeparator(), structHash));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(key, digest);
        return abi.encodePacked(r, s, v);
    }

    function _signRevokeAuth(bytes32 agreementId, address signer, uint256 deadline, uint256 key)
        internal
        view
        returns (bytes memory)
    {
        uint256 nonce = finalizer.authNonces(agreementId, signer);
        bytes32 structHash =
            keccak256(abi.encode(finalizer.REVOKE_AUTH_TYPEHASH(), agreementId, signer, nonce, deadline));
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", finalizer.domainSeparator(), structHash));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(key, digest);
        return abi.encodePacked(r, s, v);
    }

    function _signVoidAuth(bytes32 agreementId, address signer, uint256 deadline, uint256 key)
        internal
        view
        returns (bytes memory)
    {
        uint256 nonce = finalizer.authNonces(agreementId, signer);
        bytes32 structHash = keccak256(abi.encode(finalizer.VOID_AUTH_TYPEHASH(), agreementId, signer, nonce, deadline));
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", finalizer.domainSeparator(), structHash));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(key, digest);
        return abi.encodePacked(r, s, v);
    }

    function _twoPartyParams(bytes32 templateId, uint256 salt, address recipient_, address payer_, uint256 expiry_)
        internal
        view
        returns (IPaymentAgreementFinalizer.ProposeParams memory params)
    {
        address[] memory parties = new address[](2);
        parties[0] = alice;
        parties[1] = bob;
        string[][] memory partyValues = new string[][](2);
        partyValues[0] = _partyValue("Sender");
        partyValues[1] = _partyValue("Counterparty");
        params = IPaymentAgreementFinalizer.ProposeParams({
            templateId: templateId,
            userSalt: salt,
            globalValues: globalValues,
            parties: parties,
            partyValues: partyValues,
            secretHash: bytes32(0),
            paymentToken: address(usdc),
            paymentAmount: AMOUNT,
            recipient: recipient_,
            payer: payer_,
            expiry: expiry_,
            maxFeeBps: INITIAL_FEE_BPS,
            conditions: new address[](0)
        });
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 1. Constructor & Admin Fee Config
    // ─────────────────────────────────────────────────────────────────────────

    function test_ConstructorGuardsAndInitialState() public {
        assertEq(address(finalizer.REGISTRY()), address(registry));
        assertEq(finalizer.owner(), finalizerOwner);
        assertEq(finalizer.platformPayable(), platformPayable);
        assertEq(finalizer.feeBps(), INITIAL_FEE_BPS);

        vm.expectRevert(IPaymentAgreementFinalizer.ZeroAddress.selector);
        new PaymentAgreementFinalizer(address(0), finalizerOwner, platformPayable, INITIAL_FEE_BPS);

        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableInvalidOwner.selector, address(0)));
        new PaymentAgreementFinalizer(address(registry), address(0), platformPayable, INITIAL_FEE_BPS);

        vm.expectRevert(IPaymentAgreementFinalizer.InvalidPlatformPayable.selector);
        new PaymentAgreementFinalizer(address(registry), finalizerOwner, address(0), INITIAL_FEE_BPS);

        vm.expectRevert(abi.encodeWithSelector(IPaymentAgreementFinalizer.FeeBpsTooHigh.selector, 1001, 1000));
        new PaymentAgreementFinalizer(address(registry), finalizerOwner, platformPayable, 1001);
    }

    function test_SetFeeConfig_Ownable2StepAndGuards() public {
        address newOwner = makeAddr("newOwner");
        address newTreasury = makeAddr("newTreasury");

        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, alice));
        finalizer.setFeeConfig(25, newTreasury);

        vm.prank(finalizerOwner);
        vm.expectRevert(abi.encodeWithSelector(IPaymentAgreementFinalizer.FeeBpsTooHigh.selector, 1001, 1000));
        finalizer.setFeeConfig(1001, newTreasury);

        vm.prank(finalizerOwner);
        vm.expectRevert(IPaymentAgreementFinalizer.InvalidPlatformPayable.selector);
        finalizer.setFeeConfig(25, address(0));

        vm.prank(finalizerOwner);
        vm.expectRevert(IPaymentAgreementFinalizer.InvalidPlatformPayable.selector);
        finalizer.setFeeConfig(25, address(finalizer));

        // Ownable2Step properly revokes previous owner (unlike BorgAuth MTLX1-14)
        vm.prank(finalizerOwner);
        finalizer.transferOwnership(newOwner);
        assertEq(finalizer.owner(), finalizerOwner);
        vm.prank(newOwner);
        finalizer.acceptOwnership();
        assertEq(finalizer.owner(), newOwner);

        vm.prank(finalizerOwner);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, finalizerOwner));
        finalizer.setFeeConfig(50, newTreasury);

        vm.prank(newOwner);
        vm.expectEmit(true, true, true, true);
        emit IPaymentAgreementFinalizer.FeeConfigUpdated(INITIAL_FEE_BPS, 50, platformPayable, newTreasury, newOwner);
        finalizer.setFeeConfig(50, newTreasury);
        assertEq(finalizer.feeBps(), 50);
        assertEq(finalizer.platformPayable(), newTreasury);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 2. Gap 1: Personal / Permissionless 2-Party Atomic Sign-and-Pay
    // ─────────────────────────────────────────────────────────────────────────

    function test_PersonalSender_2PartyAtomic_WithInlineTemplateAndReuse() public {
        ICyberAgreementRegistry.Template memory tpl = _defaultTemplate();
        bytes32 templateId = finalizer.computeTemplateId(tpl);

        IPaymentAgreementFinalizer.ProposeParams memory params =
            _twoPartyParams(templateId, 1, alice, bob, block.timestamp + DEFAULT_EXPIRY_OFFSET);
        bytes32 expectedId = finalizer.computeAgreementId(alice, params);
        bytes memory aliceSig = _signRegistry(expectedId, alice, params.partyValues[0], aliceKey);

        // Anyone (even a relayer) can submit Alice's pre-signed proposal + template creation in 1 tx
        vm.prank(relayer);
        (bytes32 createdTplId, bytes32 agreementId) =
            finalizer.proposeAndSignPaidAgreementWithTemplate(tpl, params, params.partyValues[0], aliceSig);
        assertEq(createdTplId, templateId);
        assertEq(agreementId, expectedId);
        assertTrue(registry.hasSigned(agreementId, alice));
        assertFalse(registry.hasSigned(agreementId, bob));

        uint256 aliceBefore = usdc.balanceOf(alice);
        uint256 bobBefore = usdc.balanceOf(bob);
        uint256 platformBefore = usdc.balanceOf(platformPayable);

        bytes memory bobSig = _signRegistry(agreementId, bob, params.partyValues[1], bobKey);
        vm.startPrank(bob);
        usdc.approve(address(finalizer), AMOUNT);
        finalizer.signPayAndFinalize(bob, agreementId, params.partyValues[1], bobSig, false, "");
        vm.stopPrank();

        uint256 expectedFee = (AMOUNT * INITIAL_FEE_BPS) / 10_000;
        uint256 expectedNet = AMOUNT - expectedFee;

        assertTrue(registry.isFinalized(agreementId));
        assertEq(
            uint256(finalizer.getEscrow(agreementId).status),
            uint256(IPaymentAgreementFinalizer.PaymentEscrowStatus.FINALIZED)
        );
        assertEq(usdc.balanceOf(bob), bobBefore - AMOUNT);
        assertEq(usdc.balanceOf(alice), aliceBefore + expectedNet);
        assertEq(usdc.balanceOf(platformPayable), platformBefore + expectedFee);
        assertEq(finalizer.totalEscrowed(address(usdc)), 0);

        // Second agreement reuses the same template cleanly without reverting
        params.userSalt = 2;
        bytes32 expectedId2 = finalizer.computeAgreementId(alice, params);
        bytes memory aliceSig2 = _signRegistry(expectedId2, alice, params.partyValues[0], aliceKey);
        vm.prank(alice);
        (, bytes32 agreementId2) =
            finalizer.proposeAndSignPaidAgreementWithTemplate(tpl, params, params.partyValues[0], aliceSig2);
        assertEq(agreementId2, expectedId2);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 3. Gap 2: Company-Paying-Vendor (parties[0] is payer, arbitrary recipient)
    // ─────────────────────────────────────────────────────────────────────────

    function test_CompanyPayingVendor_VendorSignsFirstThenCompanyAtomicPays() public {
        bytes32 templateId = _createDefaultTemplate();
        // Alice = Company (parties[0], payer), Bob = Vendor Signer (parties[1]), vendor = Vendor Treasury (arbitrary recipient)
        IPaymentAgreementFinalizer.ProposeParams memory params =
            _twoPartyParams(templateId, 10, vendor, alice, block.timestamp + DEFAULT_EXPIRY_OFFSET);

        // proposeAndSignPaidAgreement refuses when payer == parties[0] so payer never signs without paying
        bytes32 expectedId = finalizer.computeAgreementId(alice, params);
        bytes memory aliceSig = _signRegistry(expectedId, alice, params.partyValues[0], aliceKey);
        vm.prank(alice);
        vm.expectRevert(IPaymentAgreementFinalizer.PayerMustUsePayPath.selector);
        finalizer.proposeAndSignPaidAgreement(params, params.partyValues[0], aliceSig);

        // Company proposes unsigned
        vm.prank(alice);
        bytes32 agreementId = finalizer.proposePaidAgreement(params);
        assertEq(agreementId, expectedId);

        // Vendor signs first via signAgreement (relayed)
        bytes memory bobSig = _signRegistry(agreementId, bob, params.partyValues[1], bobKey);
        vm.prank(relayer);
        finalizer.signAgreement(bob, agreementId, params.partyValues[1], bobSig, false, "");
        assertTrue(registry.hasSigned(agreementId, bob));

        // Company atomically signs + pays vendor treasury + finalizes in 1 tx
        uint256 vendorBefore = usdc.balanceOf(vendor);
        vm.startPrank(alice);
        usdc.approve(address(finalizer), AMOUNT);
        finalizer.signPayAndFinalize(alice, agreementId, params.partyValues[0], aliceSig, false, "");
        vm.stopPrank();

        uint256 expectedFee = (AMOUNT * INITIAL_FEE_BPS) / 10_000;
        assertTrue(registry.isFinalized(agreementId));
        assertEq(usdc.balanceOf(vendor), vendorBefore + AMOUNT - expectedFee);
        assertEq(usdc.balanceOf(platformPayable), expectedFee);
    }

    function test_CompanyPayingVendor_CompanyFundsUpfrontThenVendorSignsAndFinalizes() public {
        bytes32 templateId = _createDefaultTemplate();
        IPaymentAgreementFinalizer.ProposeParams memory params =
            _twoPartyParams(templateId, 11, vendor, alice, block.timestamp + DEFAULT_EXPIRY_OFFSET);

        vm.prank(alice);
        bytes32 agreementId = finalizer.proposePaidAgreement(params);

        // Company signs and locks funds in escrow upfront
        bytes memory aliceSig = _signRegistry(agreementId, alice, params.partyValues[0], aliceKey);
        vm.startPrank(alice);
        usdc.approve(address(finalizer), AMOUNT);
        finalizer.signAndPay(alice, agreementId, params.partyValues[0], aliceSig, false, "");
        vm.stopPrank();

        assertEq(finalizer.totalEscrowed(address(usdc)), AMOUNT);
        assertEq(
            uint256(finalizer.getEscrow(agreementId).status),
            uint256(IPaymentAgreementFinalizer.PaymentEscrowStatus.PAID)
        );

        // Finalize reverts while vendor has not signed
        vm.expectRevert(IPaymentAgreementFinalizer.AgreementNotFullySigned.selector);
        finalizer.finalize(agreementId);

        // Vendor signs, then anyone finalizes
        bytes memory bobSig = _signRegistry(agreementId, bob, params.partyValues[1], bobKey);
        vm.prank(bob);
        finalizer.signAgreement(bob, agreementId, params.partyValues[1], bobSig, false, "");

        vm.prank(relayer);
        finalizer.finalize(agreementId);

        uint256 expectedFee = (AMOUNT * INITIAL_FEE_BPS) / 10_000;
        assertTrue(registry.isFinalized(agreementId));
        assertEq(usdc.balanceOf(vendor), AMOUNT - expectedFee);
        assertEq(finalizer.totalEscrowed(address(usdc)), 0);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 4. Gap 3: N-Party Agreements (3+ Signers) & Open-Slot Payer
    // ─────────────────────────────────────────────────────────────────────────

    function test_ThreeParty_NonPayersSignFirst_ThenPayerAtomicFinalizes() public {
        bytes32 templateId = _createDefaultTemplate();
        address[] memory parties = new address[](3);
        parties[0] = alice;
        parties[1] = bob; // designated payer
        parties[2] = carol; // co-signer
        string[][] memory pv = new string[][](3);
        pv[0] = _partyValue("Client");
        pv[1] = _partyValue("Payer");
        pv[2] = _partyValue("Counsel");

        IPaymentAgreementFinalizer.ProposeParams memory params = IPaymentAgreementFinalizer.ProposeParams({
            templateId: templateId,
            userSalt: 20,
            globalValues: globalValues,
            parties: parties,
            partyValues: pv,
            secretHash: bytes32(0),
            paymentToken: address(usdc),
            paymentAmount: AMOUNT,
            recipient: vendor, // 4th address: law firm operating account
            payer: bob,
            expiry: block.timestamp + DEFAULT_EXPIRY_OFFSET,
            maxFeeBps: INITIAL_FEE_BPS,
            conditions: new address[](0)
        });

        bytes32 expectedId = finalizer.computeAgreementId(alice, params);
        bytes memory aliceSig = _signRegistry(expectedId, alice, pv[0], aliceKey);
        vm.prank(alice);
        bytes32 agreementId = finalizer.proposeAndSignPaidAgreement(params, pv[0], aliceSig);

        // Payer cannot use signAgreement without paying
        bytes memory bobSig = _signRegistry(agreementId, bob, pv[1], bobKey);
        vm.prank(bob);
        vm.expectRevert(IPaymentAgreementFinalizer.PayerMustUsePayPath.selector);
        finalizer.signAgreement(bob, agreementId, pv[1], bobSig, false, "");

        // Carol signs via signAgreement
        bytes memory carolSig = _signRegistry(agreementId, carol, pv[2], carolKey);
        vm.prank(carol);
        finalizer.signAgreement(carol, agreementId, pv[2], carolSig, false, "");

        // Bob is the last signer -> 1-tx signPayAndFinalize settles cleanly to vendor
        vm.startPrank(bob);
        usdc.approve(address(finalizer), AMOUNT);
        finalizer.signPayAndFinalize(bob, agreementId, pv[1], bobSig, false, "");
        vm.stopPrank();

        uint256 expectedFee = (AMOUNT * INITIAL_FEE_BPS) / 10_000;
        assertTrue(registry.isFinalized(agreementId));
        assertEq(usdc.balanceOf(vendor), AMOUNT - expectedFee);
        assertEq(usdc.balanceOf(platformPayable), expectedFee);
    }

    function test_FourParty_PayerPaysMidway_RemainingPartiesSign_PermissionlessFinalize() public {
        bytes32 templateId = _createDefaultTemplate();
        address[] memory parties = new address[](4);
        parties[0] = alice;
        parties[1] = bob;
        parties[2] = carol; // designated payer
        parties[3] = dave;
        string[][] memory pv = new string[][](4);
        pv[0] = _partyValue("Party1");
        pv[1] = _partyValue("Party2");
        pv[2] = _partyValue("Payer");
        pv[3] = _partyValue("Party4");

        IPaymentAgreementFinalizer.ProposeParams memory params = IPaymentAgreementFinalizer.ProposeParams({
            templateId: templateId,
            userSalt: 21,
            globalValues: globalValues,
            parties: parties,
            partyValues: pv,
            secretHash: bytes32(0),
            paymentToken: address(usdc),
            paymentAmount: AMOUNT,
            recipient: vendor,
            payer: carol,
            expiry: block.timestamp + DEFAULT_EXPIRY_OFFSET,
            maxFeeBps: INITIAL_FEE_BPS,
            conditions: new address[](0)
        });

        vm.prank(alice);
        bytes32 agreementId = finalizer.proposePaidAgreement(params);

        // Carol tries atomic signPayAndFinalize before others signed -> reverts AgreementNotFullySigned
        bytes memory carolSig = _signRegistry(agreementId, carol, pv[2], carolKey);
        vm.startPrank(carol);
        usdc.approve(address(finalizer), AMOUNT);
        vm.expectRevert(IPaymentAgreementFinalizer.AgreementNotFullySigned.selector);
        finalizer.signPayAndFinalize(carol, agreementId, pv[2], carolSig, false, "");

        // Carol uses two-step signAndPay instead
        finalizer.signAndPay(carol, agreementId, pv[2], carolSig, false, "");
        vm.stopPrank();

        assertEq(finalizer.totalEscrowed(address(usdc)), AMOUNT);

        // Alice (parties[0]), Bob, and Dave sign in arbitrary order via signAgreement
        finalizer.signAgreement(dave, agreementId, pv[3], _signRegistry(agreementId, dave, pv[3], daveKey), false, "");
        finalizer.signAgreement(
            alice, agreementId, pv[0], _signRegistry(agreementId, alice, pv[0], aliceKey), false, ""
        );
        finalizer.signAgreement(bob, agreementId, pv[1], _signRegistry(agreementId, bob, pv[1], bobKey), false, "");

        vm.prank(relayer);
        finalizer.finalize(agreementId);

        assertTrue(registry.isFinalized(agreementId));
        assertEq(usdc.balanceOf(vendor), AMOUNT - ((AMOUNT * INITIAL_FEE_BPS) / 10_000));
        assertEq(finalizer.totalEscrowed(address(usdc)), 0);
    }

    function test_OpenSlotPayer_SecretGuard_SlotReservation_AndLatchRefund() public {
        bytes32 templateId = _createDefaultTemplate();
        string memory secret = "top-secret-invite";
        bytes32 secretHash = keccak256(abi.encode(secret));

        // 3 parties: Alice (named), open slot 1, open slot 2; payer = address(0) (open slot)
        address[] memory parties = new address[](3);
        parties[0] = alice;
        parties[1] = address(0);
        parties[2] = address(0);
        string[][] memory pv = new string[][](1);
        pv[0] = _partyValue("Proposer");

        uint256 expiry = block.timestamp + DEFAULT_EXPIRY_OFFSET;
        IPaymentAgreementFinalizer.ProposeParams memory params = IPaymentAgreementFinalizer.ProposeParams({
            templateId: templateId,
            userSalt: 30,
            globalValues: globalValues,
            parties: parties,
            partyValues: pv,
            secretHash: secretHash,
            paymentToken: address(usdc),
            paymentAmount: AMOUNT,
            recipient: alice,
            payer: address(0),
            expiry: expiry,
            maxFeeBps: INITIAL_FEE_BPS,
            conditions: new address[](0)
        });

        bytes32 expectedId = finalizer.computeAgreementId(alice, params);
        bytes memory aliceSig = _signRegistry(expectedId, alice, pv[0], aliceKey);
        vm.prank(alice);
        bytes32 agreementId = finalizer.proposeAndSignPaidAgreement(params, pv[0], aliceSig);

        // Non-payer Bob fills 1st open slot (2 open slots -> leaves 1 reserved for payer)
        string[] memory bobVals = _partyValue("Witness");
        bytes memory bobSig = _signRegistry(agreementId, bob, bobVals, bobKey);

        // Wrong secret reverts
        vm.expectRevert(CyberAgreementRegistry.InvalidSecret.selector);
        finalizer.signAgreement(bob, agreementId, bobVals, bobSig, true, "wrong-secret");

        finalizer.signAgreement(bob, agreementId, bobVals, bobSig, true, secret);

        // Now only 1 open slot remains and payer == address(0): Carol CANNOT steal it via signAgreement
        string[] memory carolVals = _partyValue("Snatcher");
        bytes memory carolSig = _signRegistry(agreementId, carol, carolVals, carolKey);
        vm.expectRevert(IPaymentAgreementFinalizer.OpenSlotReservedForPayer.selector);
        finalizer.signAgreement(carol, agreementId, carolVals, carolSig, true, secret);

        // Named party Alice cannot hijack open-slot payer role
        vm.prank(alice);
        vm.expectRevert(IPaymentAgreementFinalizer.SignerAlreadyNamedParty.selector);
        finalizer.signAndPay(alice, agreementId, pv[0], aliceSig, true, secret);

        // Dave fills the final open slot as payer (two-step) -> latches escrow.payer = dave
        string[] memory daveVals = _partyValue("OpenPayer");
        bytes memory daveSig = _signRegistry(agreementId, dave, daveVals, daveKey);
        uint256 daveBefore = usdc.balanceOf(dave);
        vm.startPrank(dave);
        usdc.approve(address(finalizer), AMOUNT);
        finalizer.signAndPay(dave, agreementId, daveVals, daveSig, true, secret);
        vm.stopPrank();

        assertEq(finalizer.getEscrow(agreementId).payer, dave);
        assertEq(finalizer.totalEscrowed(address(usdc)), AMOUNT);

        // Let it expire -> voidExpired refunds latched payer Dave 100%
        vm.warp(expiry + 1);
        finalizer.voidExpired(agreementId);

        assertTrue(registry.isVoided(agreementId));
        assertEq(usdc.balanceOf(dave), daveBefore);
        assertEq(finalizer.totalEscrowed(address(usdc)), 0);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 5. ICondition[] Gating & Canonical Selector
    // ─────────────────────────────────────────────────────────────────────────

    function test_ConditionsGateFinalization_AndUseCanonicalSelector() public {
        bytes32 templateId = _createDefaultTemplate();
        // Condition strictly requires `finalizer.finalize.selector`
        MockToggleCondition cond = new MockToggleCondition(false, finalizer.finalize.selector);
        address[] memory conds = new address[](1);
        conds[0] = address(cond);

        IPaymentAgreementFinalizer.ProposeParams memory params =
            _twoPartyParams(templateId, 40, alice, bob, block.timestamp + DEFAULT_EXPIRY_OFFSET);
        params.conditions = conds;

        bytes32 expectedId = finalizer.computeAgreementId(alice, params);
        bytes memory aliceSig = _signRegistry(expectedId, alice, params.partyValues[0], aliceKey);
        vm.prank(alice);
        bytes32 agreementId = finalizer.proposeAndSignPaidAgreement(params, params.partyValues[0], aliceSig);

        assertFalse(finalizer.conditionCheck(agreementId));

        bytes memory bobSig = _signRegistry(agreementId, bob, params.partyValues[1], bobKey);
        vm.startPrank(bob);
        usdc.approve(address(finalizer), AMOUNT);
        vm.expectRevert(IPaymentAgreementFinalizer.AgreementConditionsNotMet.selector);
        finalizer.signPayAndFinalize(bob, agreementId, params.partyValues[1], bobSig, false, "");

        // Two-step signAndPay holds funds while condition is false
        finalizer.signAndPay(bob, agreementId, params.partyValues[1], bobSig, false, "");
        vm.stopPrank();

        vm.expectRevert(IPaymentAgreementFinalizer.AgreementConditionsNotMet.selector);
        finalizer.finalize(agreementId);

        // Flip condition to passing -> finalize succeeds
        cond.setPassing(true);
        assertTrue(finalizer.conditionCheck(agreementId));
        finalizer.finalize(agreementId);
        assertTrue(registry.isFinalized(agreementId));
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 6. Safe / ERC-1271 + CyberAgreementRegistry.setDelegation Compatibility
    // ─────────────────────────────────────────────────────────────────────────

    function test_SafeWallet_AtomicDelegateBatch_AndERC1271RelayedPaths() public {
        bytes32 templateId = _createDefaultTemplate();
        (address safeOwner, uint256 safeOwnerKey) = makeAddrAndKey("safeOwner");
        (address delegateEOA, uint256 delegateKey) = makeAddrAndKey("delegateEOA");
        MockSafe1271 safe = new MockSafe1271(safeOwner);
        usdc.mint(address(safe), 100_000e6);

        // Case A: Safe executes 1-tx atomic batch: [setDelegation, approve, signPayAndFinalize, revokeDelegation]
        address[] memory parties = new address[](2);
        parties[0] = alice;
        parties[1] = address(safe);
        string[][] memory pv = new string[][](2);
        pv[0] = _partyValue("Vendor");
        pv[1] = _partyValue("CompanySafe");

        IPaymentAgreementFinalizer.ProposeParams memory params = IPaymentAgreementFinalizer.ProposeParams({
            templateId: templateId,
            userSalt: 50,
            globalValues: globalValues,
            parties: parties,
            partyValues: pv,
            secretHash: bytes32(0),
            paymentToken: address(usdc),
            paymentAmount: AMOUNT,
            recipient: alice,
            payer: address(safe),
            expiry: block.timestamp + DEFAULT_EXPIRY_OFFSET,
            maxFeeBps: INITIAL_FEE_BPS,
            conditions: new address[](0)
        });

        bytes32 expectedId = finalizer.computeAgreementId(alice, params);
        vm.prank(alice);
        bytes32 agreementId =
            finalizer.proposeAndSignPaidAgreement(params, pv[0], _signRegistry(expectedId, alice, pv[0], aliceKey));

        bytes memory delegateSig = _signRegistry(agreementId, address(safe), pv[1], delegateKey);

        address[] memory targets = new address[](4);
        bytes[] memory calls = new bytes[](4);
        targets[0] = address(registry);
        calls[0] = abi.encodeCall(CyberAgreementRegistry.setDelegation, (delegateEOA, 0));
        targets[1] = address(usdc);
        calls[1] = abi.encodeCall(IERC20.approve, (address(finalizer), AMOUNT));
        targets[2] = address(finalizer);
        calls[2] = abi.encodeCall(
            IPaymentAgreementFinalizer.signPayAndFinalize, (address(safe), agreementId, pv[1], delegateSig, false, "")
        );
        targets[3] = address(registry);
        calls[3] = abi.encodeCall(CyberAgreementRegistry.revokeDelegation, ());

        safe.execBatch(targets, calls);

        assertTrue(registry.isFinalized(agreementId));
        assertFalse(registry.isValidDelegate(address(safe), delegateEOA));

        // Case B: Relayed `signPayAndFinalizeWithAuth` using ERC-1271 + security boundary against rogue delegate!
        params.userSalt = 51;
        bytes32 agreementId2 = finalizer.computeAgreementId(alice, params);
        vm.prank(alice);
        finalizer.proposeAndSignPaidAgreement(params, pv[0], _signRegistry(agreementId2, alice, pv[0], aliceKey));

        // Safe persistently delegates signing on registry and pre-approves USDC
        safe.exec(address(registry), abi.encodeCall(CyberAgreementRegistry.setDelegation, (delegateEOA, 0)));
        safe.exec(address(usdc), abi.encodeCall(IERC20.approve, (address(finalizer), AMOUNT)));

        bytes memory delegateSig2 = _signRegistry(agreementId2, address(safe), pv[1], delegateKey);
        uint256 authDeadline = block.timestamp + 1 hours;

        // INV-9: Rogue delegate CANNOT pull Safe funds via signPayAndFinalizeWithAuth using its own key!
        bytes memory rogueAuthSig = _signPayerAuth(agreementId2, address(safe), authDeadline, delegateKey);
        vm.prank(delegateEOA);
        vm.expectRevert(IPaymentAgreementFinalizer.InvalidPayerAuthorization.selector);
        finalizer.signPayAndFinalizeWithAuth(
            address(safe), agreementId2, pv[1], delegateSig2, false, "", authDeadline, rogueAuthSig
        );

        // Expired ERC-1271 auth reverts
        bytes memory expiredAuth = _signPayerAuth(agreementId2, address(safe), block.timestamp - 1, safeOwnerKey);
        vm.prank(relayer);
        vm.expectRevert(IPaymentAgreementFinalizer.AuthorizationExpired.selector);
        finalizer.signPayAndFinalizeWithAuth(
            address(safe), agreementId2, pv[1], delegateSig2, false, "", block.timestamp - 1, expiredAuth
        );

        // Valid ERC-1271 PayerAuthorization signed by Safe owner succeeds via relayer!
        bytes memory validSafe1271Auth = _signPayerAuth(agreementId2, address(safe), authDeadline, safeOwnerKey);
        vm.prank(relayer);
        finalizer.signPayAndFinalizeWithAuth(
            address(safe), agreementId2, pv[1], delegateSig2, false, "", authDeadline, validSafe1271Auth
        );
        assertTrue(registry.isFinalized(agreementId2));

        // Case C: Relayed `signToVoidWithAuth` via Safe ERC-1271 AND via delegate
        params.userSalt = 52;
        bytes32 agreementId3 = finalizer.computeAgreementId(alice, params);
        vm.prank(alice);
        finalizer.proposeAndSignPaidAgreement(params, pv[0], _signRegistry(agreementId3, alice, pv[0], aliceKey));

        safe.exec(address(usdc), abi.encodeCall(IERC20.approve, (address(finalizer), AMOUNT)));
        bytes memory delegateSig3 = _signRegistry(agreementId3, address(safe), pv[1], delegateKey);
        bytes memory payAuth3 = _signPayerAuth(agreementId3, address(safe), authDeadline, safeOwnerKey);
        vm.prank(relayer);
        finalizer.signAndPayWithAuth(
            address(safe), agreementId3, pv[1], delegateSig3, false, "", authDeadline, payAuth3
        );

        // Safe requests void via ERC-1271 relayed `signToVoidWithAuth`
        bytes memory safeVoid1271 = _signVoidAuth(agreementId3, address(safe), authDeadline, safeOwnerKey);
        vm.prank(relayer);
        finalizer.signToVoidWithAuth(agreementId3, address(safe), authDeadline, safeVoid1271);
        assertFalse(registry.isVoided(agreementId3)); // MTLX1-4: still PAID

        // Alice completes mutual void via relayed `signToVoidWithAuth` -> Safe gets 100% refund
        uint256 safeBefore = usdc.balanceOf(address(safe));
        bytes memory aliceVoidAuth = _signVoidAuth(agreementId3, alice, authDeadline, aliceKey);
        vm.prank(relayer);
        finalizer.signToVoidWithAuth(agreementId3, alice, authDeadline, aliceVoidAuth);
        assertTrue(registry.isVoided(agreementId3));
        assertEq(usdc.balanceOf(address(safe)), safeBefore + AMOUNT);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 7. Fee Economics, Zero-Fee Rules & Admin-Change Immunity (MTLX1-11)
    // ─────────────────────────────────────────────────────────────────────────

    function test_FeeSnapshotImmunity_ZeroFee_AndRecipientIsPlatformPayable() public {
        bytes32 templateId = _createDefaultTemplate();

        // Proposal reverts if live feeBps (10) > maxFeeBps (5)
        IPaymentAgreementFinalizer.ProposeParams memory tooLowCap =
            _twoPartyParams(templateId, 60, alice, bob, block.timestamp + DEFAULT_EXPIRY_OFFSET);
        tooLowCap.maxFeeBps = 5;
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPaymentAgreementFinalizer.FeeExceedsMax.selector, 10, 5));
        finalizer.proposePaidAgreement(tooLowCap);

        // Proposal succeeds at 10 bps, then admin raises fee to 1000 bps (10%) and rotates platformPayable
        IPaymentAgreementFinalizer.ProposeParams memory params =
            _twoPartyParams(templateId, 61, alice, bob, block.timestamp + DEFAULT_EXPIRY_OFFSET);
        bytes32 expectedId = finalizer.computeAgreementId(alice, params);
        vm.prank(alice);
        bytes32 agreementId = finalizer.proposeAndSignPaidAgreement(
            params, params.partyValues[0], _signRegistry(expectedId, alice, params.partyValues[0], aliceKey)
        );

        address rotatedTreasury = makeAddr("rotatedTreasury");
        vm.prank(finalizerOwner);
        finalizer.setFeeConfig(1000, rotatedTreasury);

        // Settlement STILL uses snapshotted 10 bps and original platformPayable!
        uint256 aliceBefore = usdc.balanceOf(alice);
        uint256 oldTreasuryBefore = usdc.balanceOf(platformPayable);
        vm.startPrank(bob);
        usdc.approve(address(finalizer), AMOUNT);
        finalizer.signPayAndFinalize(
            bob,
            agreementId,
            params.partyValues[1],
            _signRegistry(agreementId, bob, params.partyValues[1], bobKey),
            false,
            ""
        );
        vm.stopPrank();

        uint256 snapshottedFee = (AMOUNT * 10) / 10_000;
        assertEq(usdc.balanceOf(alice), aliceBefore + AMOUNT - snapshottedFee);
        assertEq(usdc.balanceOf(platformPayable), oldTreasuryBefore + snapshottedFee);
        assertEq(usdc.balanceOf(rotatedTreasury), 0);

        // Recipient == platformPayable -> zero fee!
        IPaymentAgreementFinalizer.ProposeParams memory toPlatform =
            _twoPartyParams(templateId, 62, rotatedTreasury, bob, block.timestamp + DEFAULT_EXPIRY_OFFSET);
        toPlatform.maxFeeBps = 1000;
        bytes32 toPlatformId = finalizer.computeAgreementId(alice, toPlatform);
        vm.prank(alice);
        finalizer.proposeAndSignPaidAgreement(
            toPlatform,
            toPlatform.partyValues[0],
            _signRegistry(toPlatformId, alice, toPlatform.partyValues[0], aliceKey)
        );
        (uint256 previewNet, uint256 previewFee,) = finalizer.previewPayout(toPlatformId);
        assertEq(previewNet, AMOUNT);
        assertEq(previewFee, 0);

        vm.startPrank(bob);
        usdc.approve(address(finalizer), AMOUNT);
        finalizer.signPayAndFinalize(
            bob,
            toPlatformId,
            toPlatform.partyValues[1],
            _signRegistry(toPlatformId, bob, toPlatform.partyValues[1], bobKey),
            false,
            ""
        );
        vm.stopPrank();
        assertEq(usdc.balanceOf(rotatedTreasury), AMOUNT);

        // feeBps == 0 -> zero fee!
        vm.prank(finalizerOwner);
        finalizer.setFeeConfig(0, rotatedTreasury);
        IPaymentAgreementFinalizer.ProposeParams memory zeroFeeParams =
            _twoPartyParams(templateId, 63, vendor, bob, block.timestamp + DEFAULT_EXPIRY_OFFSET);
        zeroFeeParams.maxFeeBps = 0;
        bytes32 zeroFeeId = finalizer.computeAgreementId(alice, zeroFeeParams);
        vm.prank(alice);
        finalizer.proposeAndSignPaidAgreement(
            zeroFeeParams,
            zeroFeeParams.partyValues[0],
            _signRegistry(zeroFeeId, alice, zeroFeeParams.partyValues[0], aliceKey)
        );
        uint256 vendorBefore = usdc.balanceOf(vendor);
        vm.startPrank(bob);
        usdc.approve(address(finalizer), AMOUNT);
        finalizer.signPayAndFinalize(
            bob,
            zeroFeeId,
            zeroFeeParams.partyValues[1],
            _signRegistry(zeroFeeId, bob, zeroFeeParams.partyValues[1], bobKey),
            false,
            ""
        );
        vm.stopPrank();
        assertEq(usdc.balanceOf(vendor), vendorBefore + AMOUNT);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 8. Exact-Pull (Fee-on-Transfer Revert) & Reentrancy Protection
    // ─────────────────────────────────────────────────────────────────────────

    function test_FeeOnTransferToken_RevertsTokenTransferMismatch() public {
        bytes32 templateId = _createDefaultTemplate();
        MockFeeOnTransferERC20 fot = new MockFeeOnTransferERC20(100); // 1% fee on transfer
        fot.mint(bob, AMOUNT * 2);

        IPaymentAgreementFinalizer.ProposeParams memory params =
            _twoPartyParams(templateId, 70, alice, bob, block.timestamp + DEFAULT_EXPIRY_OFFSET);
        params.paymentToken = address(fot);

        bytes32 expectedId = finalizer.computeAgreementId(alice, params);
        vm.prank(alice);
        bytes32 agreementId = finalizer.proposeAndSignPaidAgreement(
            params, params.partyValues[0], _signRegistry(expectedId, alice, params.partyValues[0], aliceKey)
        );

        bytes memory bobSig = _signRegistry(agreementId, bob, params.partyValues[1], bobKey);
        uint256 expectedReceived = AMOUNT - ((AMOUNT * 100) / 10_000);

        vm.startPrank(bob);
        fot.approve(address(finalizer), AMOUNT);

        vm.expectRevert(
            abi.encodeWithSelector(
                IPaymentAgreementFinalizer.TokenTransferMismatch.selector, address(fot), AMOUNT, expectedReceived
            )
        );
        finalizer.signPayAndFinalize(bob, agreementId, params.partyValues[1], bobSig, false, "");

        vm.expectRevert(
            abi.encodeWithSelector(
                IPaymentAgreementFinalizer.TokenTransferMismatch.selector, address(fot), AMOUNT, expectedReceived
            )
        );
        finalizer.signAndPay(bob, agreementId, params.partyValues[1], bobSig, false, "");
        vm.stopPrank();

        // State stayed cleanly PENDING
        assertEq(
            uint256(finalizer.getEscrow(agreementId).status),
            uint256(IPaymentAgreementFinalizer.PaymentEscrowStatus.PENDING)
        );
        assertFalse(registry.hasSigned(agreementId, bob));
        assertEq(finalizer.totalEscrowed(address(fot)), 0);
    }

    function test_ReentrancyGuard_BlocksCallbackReentry() public {
        bytes32 templateId = _createDefaultTemplate();
        MockReentrantERC20 rtoken = new MockReentrantERC20();
        rtoken.mint(bob, AMOUNT);

        IPaymentAgreementFinalizer.ProposeParams memory params =
            _twoPartyParams(templateId, 71, alice, bob, block.timestamp + DEFAULT_EXPIRY_OFFSET);
        params.paymentToken = address(rtoken);

        bytes32 expectedId = finalizer.computeAgreementId(alice, params);
        vm.prank(alice);
        bytes32 agreementId = finalizer.proposeAndSignPaidAgreement(
            params, params.partyValues[0], _signRegistry(expectedId, alice, params.partyValues[0], aliceKey)
        );

        // Arm reentrancy call back into `finalize` during `signAndPay`'s `transferFrom`
        rtoken.arm(address(finalizer), abi.encodeCall(IPaymentAgreementFinalizer.finalize, (agreementId)));

        vm.startPrank(bob);
        rtoken.approve(address(finalizer), AMOUNT);
        finalizer.signAndPay(
            bob,
            agreementId,
            params.partyValues[1],
            _signRegistry(agreementId, bob, params.partyValues[1], bobKey),
            false,
            ""
        );
        vm.stopPrank();

        assertTrue(rtoken.reentryAttempted());
        assertFalse(rtoken.reentrySucceeded());

        // Also arm reentrancy during `finalize` outbound transfer back into `finalize`
        rtoken.arm(address(finalizer), abi.encodeCall(IPaymentAgreementFinalizer.finalize, (agreementId)));
        finalizer.finalize(agreementId);
        assertTrue(rtoken.reentryAttempted());
        assertFalse(rtoken.reentrySucceeded());
        assertTrue(registry.isFinalized(agreementId));
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 9. Teardown & Recovery: MTLX1-4, MTLX1-7, Mutual Void, Expiry, External Void
    // ─────────────────────────────────────────────────────────────────────────

    function test_MTLX1_4_SoloRevokeRefusedOnPaidDeal_AndMutualVoidRefunds() public {
        bytes32 templateId = _createDefaultTemplate();
        address[] memory parties = new address[](3);
        parties[0] = alice;
        parties[1] = bob;
        parties[2] = carol;
        string[][] memory pv = new string[][](3);
        pv[0] = _partyValue("P0");
        pv[1] = _partyValue("Payer");
        pv[2] = _partyValue("P2");

        IPaymentAgreementFinalizer.ProposeParams memory params = IPaymentAgreementFinalizer.ProposeParams({
            templateId: templateId,
            userSalt: 80,
            globalValues: globalValues,
            parties: parties,
            partyValues: pv,
            secretHash: bytes32(0),
            paymentToken: address(usdc),
            paymentAmount: AMOUNT,
            recipient: alice,
            payer: bob,
            expiry: block.timestamp + DEFAULT_EXPIRY_OFFSET,
            maxFeeBps: INITIAL_FEE_BPS,
            conditions: new address[](0)
        });

        bytes32 expectedId = finalizer.computeAgreementId(alice, params);
        vm.prank(alice);
        bytes32 agreementId =
            finalizer.proposeAndSignPaidAgreement(params, pv[0], _signRegistry(expectedId, alice, pv[0], aliceKey));

        uint256 bobBefore = usdc.balanceOf(bob);
        vm.startPrank(bob);
        usdc.approve(address(finalizer), AMOUNT);
        finalizer.signAndPay(bob, agreementId, pv[1], _signRegistry(agreementId, bob, pv[1], bobKey), false, "");
        vm.stopPrank();

        // revoke reverts on PAID escrow
        vm.prank(alice);
        vm.expectRevert(IPaymentAgreementFinalizer.EscrowNotPending.selector);
        finalizer.revoke(agreementId, alice);

        // Solo signToVoid by Bob -> NOT voided, NO refund
        vm.prank(bob);
        finalizer.signToVoid(agreementId, bob);
        assertFalse(registry.isVoided(agreementId));
        assertEq(
            uint256(finalizer.getEscrow(agreementId).status),
            uint256(IPaymentAgreementFinalizer.PaymentEscrowStatus.PAID)
        );
        assertEq(usdc.balanceOf(bob), bobBefore - AMOUNT);

        // 2-of-3 signToVoid by Alice -> still NOT voided, NO refund
        vm.prank(alice);
        finalizer.signToVoid(agreementId, alice);
        assertFalse(registry.isVoided(agreementId));
        assertEq(
            uint256(finalizer.getEscrow(agreementId).status),
            uint256(IPaymentAgreementFinalizer.PaymentEscrowStatus.PAID)
        );
        assertEq(usdc.balanceOf(bob), bobBefore - AMOUNT);

        // 3-of-3 signToVoid by Carol -> registry voids AND Bob refunded 100%
        vm.prank(carol);
        finalizer.signToVoid(agreementId, carol);
        assertTrue(registry.isVoided(agreementId));
        assertEq(
            uint256(finalizer.getEscrow(agreementId).status),
            uint256(IPaymentAgreementFinalizer.PaymentEscrowStatus.VOIDED)
        );
        assertEq(usdc.balanceOf(bob), bobBefore);
        assertEq(finalizer.totalEscrowed(address(usdc)), 0);

        // Double refund via refundVoided reverts
        vm.expectRevert(IPaymentAgreementFinalizer.AgreementAlreadyTerminal.selector);
        finalizer.refundVoided(agreementId);
    }

    function test_MTLX1_4_BuyerRevokeBlocksStaleSignatureReplay() public {
        bytes32 templateId = _createDefaultTemplate();
        IPaymentAgreementFinalizer.ProposeParams memory params =
            _twoPartyParams(templateId, 81, alice, bob, block.timestamp + DEFAULT_EXPIRY_OFFSET);

        bytes32 expectedId = finalizer.computeAgreementId(alice, params);
        vm.prank(alice);
        bytes32 agreementId = finalizer.proposeAndSignPaidAgreement(
            params, params.partyValues[0], _signRegistry(expectedId, alice, params.partyValues[0], aliceKey)
        );

        // Bob had signed & approved earlier, then changes his mind and calls revoke
        bytes memory bobSig = _signRegistry(agreementId, bob, params.partyValues[1], bobKey);
        uint256 authDeadline = block.timestamp + 1 hours;
        bytes memory bobPayAuth = _signPayerAuth(agreementId, bob, authDeadline, bobKey);
        vm.startPrank(bob);
        usdc.approve(address(finalizer), AMOUNT);
        finalizer.revoke(agreementId, bob);
        vm.stopPrank();

        // Registry is not yet voided (only Bob requested), so escrow stays PENDING
        assertFalse(registry.isVoided(agreementId));
        assertEq(
            uint256(finalizer.getEscrow(agreementId).status),
            uint256(IPaymentAgreementFinalizer.PaymentEscrowStatus.PENDING)
        );

        // Relayer cannot replay Bob's stale signature to settle the revoked deal!
        vm.prank(relayer);
        vm.expectRevert(IPaymentAgreementFinalizer.SignerRequestedVoid.selector);
        finalizer.signPayAndFinalizeWithAuth(
            bob, agreementId, params.partyValues[1], bobSig, false, "", authDeadline, bobPayAuth
        );

        // Alice can still revoke cleanly (completing void)
        vm.prank(alice);
        finalizer.revoke(agreementId, alice);
        assertTrue(registry.isVoided(agreementId));
        assertEq(
            uint256(finalizer.getEscrow(agreementId).status),
            uint256(IPaymentAgreementFinalizer.PaymentEscrowStatus.VOIDED)
        );
    }

    function test_MTLX1_7_ZeroExpiryNeverExpires_AndFiniteExpiryRefundsAfterPriorVoidRequest() public {
        bytes32 templateId = _createDefaultTemplate();

        // Part A: expiry == 0 never expires
        IPaymentAgreementFinalizer.ProposeParams memory noExpiryParams = _twoPartyParams(templateId, 82, alice, bob, 0);
        bytes32 noExpiryId = finalizer.computeAgreementId(alice, noExpiryParams);
        vm.prank(alice);
        finalizer.proposeAndSignPaidAgreement(
            noExpiryParams,
            noExpiryParams.partyValues[0],
            _signRegistry(noExpiryId, alice, noExpiryParams.partyValues[0], aliceKey)
        );

        vm.warp(block.timestamp + 3650 days);
        vm.expectRevert(IPaymentAgreementFinalizer.AgreementNotExpired.selector);
        finalizer.voidExpired(noExpiryId);

        // Still signable & finalizable 10 years later!
        vm.startPrank(bob);
        usdc.approve(address(finalizer), AMOUNT);
        finalizer.signPayAndFinalize(
            bob,
            noExpiryId,
            noExpiryParams.partyValues[1],
            _signRegistry(noExpiryId, bob, noExpiryParams.partyValues[1], bobKey),
            false,
            ""
        );
        vm.stopPrank();
        assertTrue(registry.isFinalized(noExpiryId));

        // Part B: finite expiry refunds even after parties[0] already called signToVoid before expiry!
        uint256 expiry = block.timestamp + 3 days;
        IPaymentAgreementFinalizer.ProposeParams memory timedParams =
            _twoPartyParams(templateId, 83, alice, bob, expiry);
        bytes32 timedId = finalizer.computeAgreementId(alice, timedParams);
        vm.prank(alice);
        finalizer.proposeAndSignPaidAgreement(
            timedParams, timedParams.partyValues[0], _signRegistry(timedId, alice, timedParams.partyValues[0], aliceKey)
        );

        uint256 bobBefore = usdc.balanceOf(bob);
        vm.startPrank(bob);
        usdc.approve(address(finalizer), AMOUNT);
        finalizer.signAndPay(
            bob,
            timedId,
            timedParams.partyValues[1],
            _signRegistry(timedId, bob, timedParams.partyValues[1], bobKey),
            false,
            ""
        );
        vm.stopPrank();

        // Alice requests void before expiry (now parties[0] is in voidRequestedBy!)
        vm.prank(alice);
        finalizer.signToVoid(timedId, alice);
        assertFalse(registry.isVoided(timedId));

        // At exact expiry timestamp, still NOT expired
        vm.warp(expiry);
        vm.expectRevert(IPaymentAgreementFinalizer.AgreementNotExpired.selector);
        finalizer.voidExpired(timedId);

        // At expiry + 1, permissionless voidExpired finds Bob (not yet in voidRequestedBy) and refunds Bob!
        vm.warp(expiry + 1);
        vm.prank(relayer);
        finalizer.voidExpired(timedId);

        assertTrue(registry.isVoided(timedId));
        assertEq(
            uint256(finalizer.getEscrow(timedId).status), uint256(IPaymentAgreementFinalizer.PaymentEscrowStatus.VOIDED)
        );
        assertEq(usdc.balanceOf(bob), bobBefore);
        assertEq(finalizer.totalEscrowed(address(usdc)), 0);
    }

    function test_ExternalRegistryVoid_RefundVoidedRecoversFunds() public {
        bytes32 templateId = _createDefaultTemplate();
        IPaymentAgreementFinalizer.ProposeParams memory params =
            _twoPartyParams(templateId, 84, alice, bob, block.timestamp + DEFAULT_EXPIRY_OFFSET);
        bytes32 agreementId = finalizer.computeAgreementId(alice, params);
        vm.prank(alice);
        finalizer.proposeAndSignPaidAgreement(
            params, params.partyValues[0], _signRegistry(agreementId, alice, params.partyValues[0], aliceKey)
        );

        uint256 bobBefore = usdc.balanceOf(bob);
        vm.startPrank(bob);
        usdc.approve(address(finalizer), AMOUNT);
        finalizer.signAndPay(
            bob,
            agreementId,
            params.partyValues[1],
            _signRegistry(agreementId, bob, params.partyValues[1], bobKey),
            false,
            ""
        );
        vm.stopPrank();

        // Refund before registry is voided reverts
        vm.expectRevert(IPaymentAgreementFinalizer.AgreementNotVoided.selector);
        finalizer.refundVoided(agreementId);

        // Both parties void directly on CyberAgreementRegistry (bypassing finalizer)
        bytes memory aliceVoidSig = CyberAgreementUtils.signVoidAgreementTypedData(
            vm, registry.DOMAIN_SEPARATOR(), registry.VOIDSIGNATUREDATA_TYPEHASH(), agreementId, alice, aliceKey
        );
        bytes memory bobVoidSig = CyberAgreementUtils.signVoidAgreementTypedData(
            vm, registry.DOMAIN_SEPARATOR(), registry.VOIDSIGNATUREDATA_TYPEHASH(), agreementId, bob, bobKey
        );
        registry.voidContractFor(agreementId, alice, aliceVoidSig);
        registry.voidContractFor(agreementId, bob, bobVoidSig);
        assertTrue(registry.isVoided(agreementId));

        // Permissionless refundVoided syncs escrow and refunds Bob 100%
        vm.prank(relayer);
        finalizer.refundVoided(agreementId);
        assertEq(usdc.balanceOf(bob), bobBefore);
        assertEq(
            uint256(finalizer.getEscrow(agreementId).status),
            uint256(IPaymentAgreementFinalizer.PaymentEscrowStatus.VOIDED)
        );
        assertEq(finalizer.totalEscrowed(address(usdc)), 0);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 10. Attestation Binding, Front-Running & Input Validation (MTLX1-30, MTLX1-39)
    // ─────────────────────────────────────────────────────────────────────────

    function test_MTLX1_39_And_MTLX1_30_FrontRunningTamperedTermsReverts() public {
        bytes32 templateId = _createDefaultTemplate();
        uint256 expiry = block.timestamp + 2 days;
        IPaymentAgreementFinalizer.ProposeParams memory signedParams =
            _twoPartyParams(templateId, 90, alice, bob, expiry);
        bytes32 expectedId = finalizer.computeAgreementId(alice, signedParams);
        bytes memory aliceSig = _signRegistry(expectedId, alice, signedParams.partyValues[0], aliceKey);

        address attacker = makeAddr("attacker");

        // 1. Attacker tampers with expiry (MTLX1-39) -> derivedSalt changes -> agreementId changes -> sig fails
        IPaymentAgreementFinalizer.ProposeParams memory badExpiry =
            _twoPartyParams(templateId, 90, alice, bob, expiry + 365 days);
        vm.prank(attacker);
        vm.expectRevert(CyberAgreementRegistry.SignatureVerificationFailed.selector);
        finalizer.proposeAndSignPaidAgreement(badExpiry, badExpiry.partyValues[0], aliceSig);

        // 2. Attacker redirects recipient -> sig fails
        IPaymentAgreementFinalizer.ProposeParams memory badRecipient =
            _twoPartyParams(templateId, 90, attacker, bob, expiry);
        vm.prank(attacker);
        vm.expectRevert(CyberAgreementRegistry.SignatureVerificationFailed.selector);
        finalizer.proposeAndSignPaidAgreement(badRecipient, badRecipient.partyValues[0], aliceSig);

        // 3. Attacker alters paymentAmount -> sig fails
        IPaymentAgreementFinalizer.ProposeParams memory badAmount = _twoPartyParams(templateId, 90, alice, bob, expiry);
        badAmount.paymentAmount = AMOUNT * 10;
        vm.prank(attacker);
        vm.expectRevert(CyberAgreementRegistry.SignatureVerificationFailed.selector);
        finalizer.proposeAndSignPaidAgreement(badAmount, badAmount.partyValues[0], aliceSig);

        // 4. Attacker raises maxFeeBps -> sig fails
        IPaymentAgreementFinalizer.ProposeParams memory badFeeCap = _twoPartyParams(templateId, 90, alice, bob, expiry);
        badFeeCap.maxFeeBps = 500;
        vm.prank(attacker);
        vm.expectRevert(CyberAgreementRegistry.SignatureVerificationFailed.selector);
        finalizer.proposeAndSignPaidAgreement(badFeeCap, badFeeCap.partyValues[0], aliceSig);

        // 5. Attacker tries to squat via proposePaidAgreement (MTLX1-30) -> distinct creator => distinct agreementId!
        vm.prank(attacker);
        bytes32 attackerId = finalizer.proposePaidAgreement(signedParams);
        assertTrue(attackerId != expectedId);

        // Alice's original pre-signed proposal STILL succeeds cleanly!
        vm.prank(alice);
        bytes32 aliceId = finalizer.proposeAndSignPaidAgreement(signedParams, signedParams.partyValues[0], aliceSig);
        assertEq(aliceId, expectedId);
    }

    function test_TemplateSquattingWithMismatchedUriReverts() public {
        ICyberAgreementRegistry.Template memory tpl = _defaultTemplate();
        bytes32 templateId = finalizer.computeTemplateId(tpl);

        // Attacker pre-creates templateId with malicious URI
        registry.createTemplate(templateId, tpl.title, "ipfs://malicious-pdf", tpl.globalFields, tpl.partyFields);

        IPaymentAgreementFinalizer.ProposeParams memory params =
            _twoPartyParams(bytes32(0), 91, alice, bob, block.timestamp + DEFAULT_EXPIRY_OFFSET);
        vm.prank(alice);
        vm.expectRevert(IPaymentAgreementFinalizer.TemplateMismatch.selector);
        finalizer.proposePaidAgreementWithTemplate(tpl, params);
    }

    function test_InputValidationRefusals() public {
        bytes32 templateId = _createDefaultTemplate();
        uint256 expiry = block.timestamp + DEFAULT_EXPIRY_OFFSET;

        // Duplicate party
        IPaymentAgreementFinalizer.ProposeParams memory p = _twoPartyParams(templateId, 100, alice, alice, expiry);
        p.parties[1] = alice;
        vm.expectRevert(IPaymentAgreementFinalizer.DuplicateParty.selector);
        finalizer.proposePaidAgreement(p);

        // Fewer than 2 parties
        p = _twoPartyParams(templateId, 101, alice, alice, expiry);
        p.parties = new address[](1);
        p.parties[0] = alice;
        p.partyValues = new string[][](1);
        p.partyValues[0] = _partyValue("OnlyOne");
        vm.expectRevert(IPaymentAgreementFinalizer.InvalidPartyCount.selector);
        finalizer.proposePaidAgreement(p);

        // Payer not in parties
        p = _twoPartyParams(templateId, 102, alice, carol, expiry);
        vm.expectRevert(IPaymentAgreementFinalizer.PayerNotAParty.selector);
        finalizer.proposePaidAgreement(p);

        // Open payer with no open slot
        p = _twoPartyParams(templateId, 103, alice, address(0), expiry);
        vm.expectRevert(IPaymentAgreementFinalizer.OpenSlotRequiredForOpenPayer.selector);
        finalizer.proposePaidAgreement(p);

        // Recipient == address(this)
        p = _twoPartyParams(templateId, 104, address(finalizer), bob, expiry);
        vm.expectRevert(IPaymentAgreementFinalizer.InvalidRecipient.selector);
        finalizer.proposePaidAgreement(p);

        // Party == address(this)
        p = _twoPartyParams(templateId, 105, alice, address(finalizer), expiry);
        p.parties[1] = address(finalizer);
        vm.expectRevert(IPaymentAgreementFinalizer.InvalidParty.selector);
        finalizer.proposePaidAgreement(p);

        // Zero amount
        p = _twoPartyParams(templateId, 106, alice, bob, expiry);
        p.paymentAmount = 0;
        vm.expectRevert(IPaymentAgreementFinalizer.ZeroPaymentAmount.selector);
        finalizer.proposePaidAgreement(p);

        // Past expiry
        p = _twoPartyParams(templateId, 107, alice, bob, block.timestamp);
        vm.expectRevert(IPaymentAgreementFinalizer.ExpiryNotInFuture.selector);
        finalizer.proposePaidAgreement(p);

        // Duplicate condition
        p = _twoPartyParams(templateId, 108, alice, bob, expiry);
        address condAddr = address(new MockToggleCondition(true, bytes4(0)));
        p.conditions = new address[](2);
        p.conditions[0] = condAddr;
        p.conditions[1] = condAddr;
        vm.expectRevert(IPaymentAgreementFinalizer.DuplicateCondition.selector);
        finalizer.proposePaidAgreement(p);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 11. Fuzz Tests
    // ─────────────────────────────────────────────────────────────────────────

    function testFuzz_ComputeFee_Conservation(uint128 amount, uint16 bps, address recipient_, address feeRecipient_)
        public
        view
    {
        bps = uint16(bound(bps, 0, finalizer.MAX_FEE_BPS()));
        (uint256 net, uint256 fee) = finalizer.computeFee(amount, bps, recipient_, feeRecipient_);
        assertEq(net + fee, amount);
        if (bps == 0 || feeRecipient_ == address(0) || recipient_ == feeRecipient_) {
            assertEq(fee, 0);
            assertEq(net, amount);
        } else {
            assertEq(fee, (uint256(amount) * uint256(bps)) / 10_000);
            assertLe(fee, (uint256(amount) * finalizer.MAX_FEE_BPS()) / 10_000);
        }
    }

    function testFuzz_2PartyAtomic_ExactPayoutAndSolvency(
        uint96 amount,
        uint16 liveFeeBps,
        uint16 extraMaxFee,
        uint32 duration
    ) public {
        amount = uint96(bound(amount, 1, 10_000_000e6));
        liveFeeBps = uint16(bound(liveFeeBps, 0, finalizer.MAX_FEE_BPS()));
        uint16 maxFeeBps =
            uint16(bound(uint256(liveFeeBps) + uint256(extraMaxFee), liveFeeBps, finalizer.MAX_FEE_BPS()));
        uint256 expiry = duration == 0 ? 0 : block.timestamp + uint256(duration);

        vm.prank(finalizerOwner);
        finalizer.setFeeConfig(liveFeeBps, platformPayable);

        bytes32 templateId = _createDefaultTemplate();
        IPaymentAgreementFinalizer.ProposeParams memory params =
            _twoPartyParams(templateId, uint256(amount) ^ uint256(liveFeeBps), vendor, bob, expiry);
        params.paymentAmount = amount;
        params.maxFeeBps = maxFeeBps;

        bytes32 expectedId = finalizer.computeAgreementId(alice, params);
        vm.prank(alice);
        bytes32 agreementId = finalizer.proposeAndSignPaidAgreement(
            params, params.partyValues[0], _signRegistry(expectedId, alice, params.partyValues[0], aliceKey)
        );

        // Mutate admin fee after proposal to test immunity across all fuzz cases
        uint16 maxCap = finalizer.MAX_FEE_BPS();
        address otherTreasury = makeAddr("otherTreasury");
        vm.prank(finalizerOwner);
        finalizer.setFeeConfig(maxCap, otherTreasury);

        usdc.mint(bob, amount);
        uint256 vendorBefore = usdc.balanceOf(vendor);
        uint256 treasuryBefore = usdc.balanceOf(platformPayable);

        vm.startPrank(bob);
        usdc.approve(address(finalizer), amount);
        finalizer.signPayAndFinalize(
            bob,
            agreementId,
            params.partyValues[1],
            _signRegistry(agreementId, bob, params.partyValues[1], bobKey),
            false,
            ""
        );
        vm.stopPrank();

        uint256 expectedFee = (uint256(amount) * uint256(liveFeeBps)) / 10_000;
        assertEq(usdc.balanceOf(vendor) - vendorBefore, uint256(amount) - expectedFee);
        assertEq(usdc.balanceOf(platformPayable) - treasuryBefore, expectedFee);
        assertEq(finalizer.totalEscrowed(address(usdc)), 0);
        assertEq(usdc.balanceOf(address(finalizer)), 0);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 10. Cross-function Auth Replay Prevention & Per-Agreement Nonces (S-1)
    // ─────────────────────────────────────────────────────────────────────────

    function test_S1_RevokeAuthCannotReplayIntoSignToVoid_AndViceVersa() public {
        bytes32 templateId = _createDefaultTemplate();
        uint256 authDeadline = block.timestamp + 1 hours;

        // Case 1: Alice signs RevokeAuthorization while PENDING; Bob funds before relayer submits.
        IPaymentAgreementFinalizer.ProposeParams memory params =
            _twoPartyParams(templateId, 901, alice, bob, block.timestamp + DEFAULT_EXPIRY_OFFSET);
        bytes32 agreementId = finalizer.computeAgreementId(alice, params);
        vm.prank(alice);
        finalizer.proposeAndSignPaidAgreement(
            params, params.partyValues[0], _signRegistry(agreementId, alice, params.partyValues[0], aliceKey)
        );

        bytes memory aliceRevokeAuth = _signRevokeAuth(agreementId, alice, authDeadline, aliceKey);

        // Bob funds the escrow before relayer submits revokeWithAuth -> status moves PENDING -> PAID
        vm.startPrank(bob);
        usdc.approve(address(finalizer), AMOUNT);
        finalizer.signAndPay(
            bob,
            agreementId,
            params.partyValues[1],
            _signRegistry(agreementId, bob, params.partyValues[1], bobKey),
            false,
            ""
        );
        vm.stopPrank();

        // revokeWithAuth rejects PAID deals as intended
        vm.prank(relayer);
        vm.expectRevert(IPaymentAgreementFinalizer.EscrowNotPending.selector);
        finalizer.revokeWithAuth(agreementId, alice, authDeadline, aliceRevokeAuth);

        // Replaying the exact same RevokeAuthorization into signToVoidWithAuth MUST revert
        vm.prank(relayer);
        vm.expectRevert(IPaymentAgreementFinalizer.InvalidVoidAuthorization.selector);
        finalizer.signToVoidWithAuth(agreementId, alice, authDeadline, aliceRevokeAuth);

        // Deal remains PAID, Alice did not request void, and failed attempts did not consume nonce
        assertEq(
            uint256(finalizer.getEscrow(agreementId).status),
            uint256(IPaymentAgreementFinalizer.PaymentEscrowStatus.PAID)
        );
        assertEq(registry.getVoidRequestedBy(agreementId).length, 0);
        assertEq(finalizer.authNonces(agreementId, alice), 0);

        // Case 2: VoidAuthorization cannot be replayed into revokeWithAuth on a PENDING deal
        IPaymentAgreementFinalizer.ProposeParams memory pendingParams =
            _twoPartyParams(templateId, 902, alice, bob, block.timestamp + DEFAULT_EXPIRY_OFFSET);
        bytes32 pendingId = finalizer.computeAgreementId(alice, pendingParams);
        vm.prank(alice);
        finalizer.proposeAndSignPaidAgreement(
            pendingParams,
            pendingParams.partyValues[0],
            _signRegistry(pendingId, alice, pendingParams.partyValues[0], aliceKey)
        );

        bytes memory aliceVoidAuth = _signVoidAuth(pendingId, alice, authDeadline, aliceKey);
        vm.prank(relayer);
        vm.expectRevert(IPaymentAgreementFinalizer.InvalidRevokeAuthorization.selector);
        finalizer.revokeWithAuth(pendingId, alice, authDeadline, aliceVoidAuth);
        assertEq(finalizer.authNonces(pendingId, alice), 0);

        // Legitimate RevokeAuthorization succeeds on PENDING deal and consumes nonce 0 -> 1
        bytes memory validRevokeAuth = _signRevokeAuth(pendingId, alice, authDeadline, aliceKey);
        vm.prank(relayer);
        finalizer.revokeWithAuth(pendingId, alice, authDeadline, validRevokeAuth);
        assertEq(finalizer.authNonces(pendingId, alice), 1);
        assertEq(registry.getVoidRequestedBy(pendingId).length, 1);

        // Replaying the already-used RevokeAuthorization fails with InvalidRevokeAuthorization
        vm.prank(relayer);
        vm.expectRevert(IPaymentAgreementFinalizer.InvalidRevokeAuthorization.selector);
        finalizer.revokeWithAuth(pendingId, alice, authDeadline, validRevokeAuth);
    }

    function test_S1_InvalidateAuthNonceCancelsPendingSignaturesPerAgreement() public {
        bytes32 templateId = _createDefaultTemplate();
        uint256 authDeadline = block.timestamp + 1 hours;

        IPaymentAgreementFinalizer.ProposeParams memory paramsA =
            _twoPartyParams(templateId, 903, alice, bob, block.timestamp + DEFAULT_EXPIRY_OFFSET);
        bytes32 agreementA = finalizer.computeAgreementId(alice, paramsA);
        vm.prank(alice);
        finalizer.proposeAndSignPaidAgreement(
            paramsA, paramsA.partyValues[0], _signRegistry(agreementA, alice, paramsA.partyValues[0], aliceKey)
        );

        IPaymentAgreementFinalizer.ProposeParams memory paramsB =
            _twoPartyParams(templateId, 904, alice, bob, block.timestamp + DEFAULT_EXPIRY_OFFSET);
        bytes32 agreementB = finalizer.computeAgreementId(alice, paramsB);
        vm.prank(alice);
        finalizer.proposeAndSignPaidAgreement(
            paramsB, paramsB.partyValues[0], _signRegistry(agreementB, alice, paramsB.partyValues[0], aliceKey)
        );

        bytes memory aliceRevokeA = _signRevokeAuth(agreementA, alice, authDeadline, aliceKey);
        bytes memory aliceRevokeB = _signRevokeAuth(agreementB, alice, authDeadline, aliceKey);
        bytes memory bobPayAuthA = _signPayerAuth(agreementA, bob, authDeadline, bobKey);
        bytes memory bobRegSigA = _signRegistry(agreementA, bob, paramsA.partyValues[1], bobKey);

        // Alice invalidates her pending auth on agreementA only
        vm.prank(alice);
        vm.expectEmit(true, true, false, true);
        emit IPaymentAgreementFinalizer.AuthNonceInvalidated(agreementA, alice, 1);
        uint256 aliceNewNonce = finalizer.invalidateAuthNonce(agreementA);
        assertEq(aliceNewNonce, 1);
        assertEq(finalizer.authNonces(agreementA, alice), 1);
        assertEq(finalizer.authNonces(agreementB, alice), 0);

        // Stale nonce-0 RevokeAuthorization on agreementA reverts
        vm.prank(relayer);
        vm.expectRevert(IPaymentAgreementFinalizer.InvalidRevokeAuthorization.selector);
        finalizer.revokeWithAuth(agreementA, alice, authDeadline, aliceRevokeA);

        // Unrelated agreementB nonce-0 RevokeAuthorization still works
        vm.prank(relayer);
        finalizer.revokeWithAuth(agreementB, alice, authDeadline, aliceRevokeB);
        assertEq(finalizer.authNonces(agreementB, alice), 1);

        // Bob invalidates his pending PayerAuthorization on agreementA
        vm.startPrank(bob);
        usdc.approve(address(finalizer), AMOUNT);
        uint256 bobNewNonce = finalizer.invalidateAuthNonce(agreementA);
        vm.stopPrank();
        assertEq(bobNewNonce, 1);

        vm.prank(relayer);
        vm.expectRevert(IPaymentAgreementFinalizer.InvalidPayerAuthorization.selector);
        finalizer.signAndPayWithAuth(
            bob, agreementA, paramsA.partyValues[1], bobRegSigA, false, "", authDeadline, bobPayAuthA
        );

        // Re-signing PayerAuthorization at nonce 1 succeeds and consumes nonce 1 -> 2
        bytes memory freshBobPayAuthA = _signPayerAuth(agreementA, bob, authDeadline, bobKey);
        vm.prank(relayer);
        finalizer.signAndPayWithAuth(
            bob, agreementA, paramsA.partyValues[1], bobRegSigA, false, "", authDeadline, freshBobPayAuthA
        );
        assertEq(finalizer.authNonces(agreementA, bob), 2);
        assertEq(
            uint256(finalizer.getEscrow(agreementA).status),
            uint256(IPaymentAgreementFinalizer.PaymentEscrowStatus.PAID)
        );
    }
}
