// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {BaseHook} from "uniswap-hooks/src/base/BaseHook.sol";
import {IERC20} from "openzeppelin-contracts/token/ERC20/IERC20.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {CustomRevert} from "v4-core/src/libraries/CustomRevert.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {BalanceDelta, BalanceDeltaLibrary} from "v4-core/src/types/BalanceDelta.sol";
import {Currency} from "v4-core/src/types/Currency.sol";
import {PoolId} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {ModifyLiquidityParams, SwapParams} from "v4-core/src/types/PoolOperation.sol";

import {MetalexIssuerFeeHook} from "../src/hooks/uniswap/MetalexIssuerFeeHook.sol";
import {ITransferRestrictionHook} from "../src/interfaces/ITransferRestrictionHook.sol";
import {BorgAuth} from "../src/libs/auth.sol";
import {ScripPoolFixture} from "./libs/ScripPoolFixture.sol";
import {MockERC20} from "./mock/MockERC20.sol";

/// @dev Answers unknown calls the way WETH9 does: with a deposit, which writes storage.
contract Weth9Like {
    mapping(address => uint256) public balanceOf;

    fallback() external payable {
        balanceOf[msg.sender] += msg.value;
    }
}

/// @dev Names its own BorgAuth, as a token that pretends to be scrip can do.
contract FakeScrip {
    BorgAuth public AUTH;

    constructor(BorgAuth auth) {
        AUTH = auth;
    }
}

/// @dev Blocks one account from receiving scrip.
contract BlockReceiverHook is ITransferRestrictionHook {
    address internal immutable blocked;

    constructor(address blocked_) {
        blocked = blocked_;
    }

    function checkTransferRestriction(address, address to, uint256, bytes memory)
        external
        view
        returns (bool, string memory)
    {
        return to == blocked ? (false, "blocked") : (true, "");
    }

    function checkLegalTransferRestriction(address, address, uint256, bytes memory)
        external
        pure
        returns (bool, string memory)
    {
        return (true, "");
    }
}

/// @dev Tries to collect the same fees again when it receives native ETH.
contract ReentrantRecipient {
    MetalexIssuerFeeHook internal immutable hook;
    PoolId internal id;
    bool public reentered;

    constructor(MetalexIssuerFeeHook hook_) {
        hook = hook_;
    }

    function setPool(PoolId id_) external {
        id = id_;
    }

    receive() external payable {
        try hook.payIssuer(id, Currency.wrap(address(0))) {
            reentered = true;
        } catch {}
        try hook.payMetalex(id, Currency.wrap(address(0))) {
            reentered = true;
        } catch {}
    }
}

contract MetalexIssuerFeeHookTest is ScripPoolFixture {
    using BalanceDeltaLibrary for BalanceDelta;

    uint256 internal constant SUPPLY = 1_000_000_000 ether;
    int256 internal constant LIQUIDITY = 100_000_000 ether;

    Company internal acme;
    MockERC20 internal usd;
    PoolKey internal key;
    PoolId internal id;
    bool internal scripIs0;

    function setUp() public {
        _installPoolManager();
        _deployPoolContracts();
        acme = _deployCompany("Acme", SUPPLY);
        usd = new MockERC20("USD", "USD", 18);
        usd.mint(acme.owner, SUPPLY);
        usd.mint(trader, SUPPLY);

        key = _key(address(acme.scrip), address(usd));
        id = key.toId();
        scripIs0 = Currency.unwrap(key.currency0) == address(acme.scrip);

        vm.prank(acme.owner);
        acme.scrip.transfer(trader, SUPPLY / 4);
        address[2] memory accounts = [acme.owner, trader];
        for (uint256 i = 0; i < accounts.length; i++) {
            _approveRouters(accounts[i], address(acme.scrip));
            _approveRouters(accounts[i], address(usd));
        }
    }

    function _open(PoolKey memory poolKey, Company memory company) internal {
        vm.prank(company.owner);
        hook.registerPool(poolKey, issuerRecipient);
        poolManager.initialize(poolKey, SQRT_PRICE_1_1);
        _addLiquidity(poolKey, company.owner, LIQUIDITY);
    }

    function _wrapped(bytes4 callback, bytes memory reason) internal view returns (bytes memory) {
        return abi.encodeWithSelector(
            CustomRevert.WrappedError.selector,
            address(hook),
            callback,
            reason,
            abi.encodeWithSelector(Hooks.HookCallFailed.selector)
        );
    }

    function _notAuthorized(uint256 role, address user) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(BorgAuth.BorgAuth_NotAuthorized.selector, role, user);
    }

    // ========================
    // Deployment
    // ========================

    function test_constructor_setsFixedTerms() public view {
        assertEq(address(hook.poolManager()), POOL_MANAGER);
        assertEq(address(hook.AUTH()), address(metalexAuth));
        assertEq(hook.metalexRecipient(), metalexRecipient);
        assertEq(hook.FEE_BPS(), 100);
        assertFalse(hook.metalexFeeSwitchedOff());
        assertEq(uint160(address(hook)) & Hooks.ALL_HOOK_MASK, HOOK_FLAGS);
    }

    function test_constructor_refusesAddressWithoutThePermissionFlags() public {
        vm.expectRevert();
        new MetalexIssuerFeeHook(poolManager, metalexAuth, metalexRecipient);
    }

    function test_constructor_refusesMissingContractsAndRecipient() public {
        // `deployCodeTo` runs the constructor at an address with the right flags.
        address target = address(HOOK_FLAGS | (uint160(1) << 40));
        string memory artifact = "MetalexIssuerFeeHook.sol:MetalexIssuerFeeHook";
        vm.expectRevert();
        this.deployAt(artifact, abi.encode(stranger, metalexAuth, metalexRecipient), target);
        vm.expectRevert();
        this.deployAt(artifact, abi.encode(poolManager, stranger, metalexRecipient), target);
        vm.expectRevert();
        this.deployAt(artifact, abi.encode(poolManager, metalexAuth, address(0)), target);
        this.deployAt(artifact, abi.encode(poolManager, metalexAuth, metalexRecipient), target);
    }

    function deployAt(string calldata artifact, bytes calldata args, address target) external {
        deployCodeTo(artifact, args, target);
    }

    // ========================
    // Registration
    // ========================

    function test_registerPool_recordsTheRecipientThatTheOwnerNames() public {
        vm.expectEmit(true, true, true, true, address(hook));
        emit MetalexIssuerFeeHook.PoolRegistered(
            id, key.currency0, key.currency1, LP_FEE, TICK_SPACING, acme.owner, issuerRecipient
        );
        vm.prank(acme.owner);
        hook.registerPool(key, issuerRecipient);
        assertEq(hook.issuerRecipient(id), issuerRecipient);
    }

    function test_registerPool_refusesAStranger() public {
        vm.prank(stranger);
        vm.expectRevert(_notAuthorized(99, stranger));
        hook.registerPool(key, stranger);
    }

    function test_registerPool_refusesMetalex() public {
        vm.prank(metalexAdmin);
        vm.expectRevert(_notAuthorized(99, metalexAdmin));
        hook.registerPool(key, metalexRecipient);
    }

    function test_registerPool_refusesACompanyRoleBelowOwner() public {
        address admin = makeAddr("companyAdmin");
        vm.prank(acme.owner);
        acme.auth.updateRole(admin, 98);
        vm.prank(admin);
        vm.expectRevert(_notAuthorized(99, admin));
        hook.registerPool(key, admin);
    }

    function test_registerPool_readsTheOwnerLive() public {
        address successor = makeAddr("successor");
        vm.startPrank(acme.owner);
        acme.auth.updateRole(successor, 200);
        acme.auth.updateRole(acme.owner, 0);
        vm.expectRevert(_notAuthorized(99, acme.owner));
        hook.registerPool(key, issuerRecipient);
        vm.stopPrank();

        vm.prank(successor);
        hook.registerPool(key, issuerRecipient);
    }

    function test_registerPool_refusesASecondRegistration() public {
        vm.startPrank(acme.owner);
        hook.registerPool(key, issuerRecipient);
        vm.expectRevert(MetalexIssuerFeeHook.PoolAlreadyRegistered.selector);
        hook.registerPool(key, acme.owner);
        vm.stopPrank();
    }

    function test_registerPool_refusesBadInputs() public {
        vm.startPrank(acme.owner);
        vm.expectRevert(MetalexIssuerFeeHook.ZeroAddress.selector);
        hook.registerPool(key, address(0));

        PoolKey memory other = key;
        other.hooks = IHooks(address(0));
        vm.expectRevert(MetalexIssuerFeeHook.WrongHook.selector);
        hook.registerPool(other, issuerRecipient);

        PoolKey memory noScrip = _key(address(usd), address(0));
        vm.expectRevert(MetalexIssuerFeeHook.NoScripInPool.selector);
        hook.registerPool(noScrip, issuerRecipient);
        vm.stopPrank();
    }

    /// A fake token names the attacker as its owner. That gives the attacker no pool with the company's scrip.
    function test_registerPool_refusesAFakeScripPairedWithRealScrip() public {
        vm.startPrank(stranger);
        FakeScrip fake = new FakeScrip(new BorgAuth(stranger));
        vm.expectRevert(_notAuthorized(99, stranger));
        hook.registerPool(_key(address(acme.scrip), address(fake)), stranger);
        vm.stopPrank();
    }

    function test_registerPool_acceptsNativeEthAndWeth() public {
        Weth9Like weth = new Weth9Like();
        vm.startPrank(acme.owner);
        hook.registerPool(_key(address(acme.scrip), address(0)), issuerRecipient);
        uint256 gasBefore = gasleft();
        hook.registerPool(_key(address(acme.scrip), address(weth)), issuerRecipient);
        assertLt(gasBefore - gasleft(), 250_000, "the WETH probe is limited");
        vm.stopPrank();
    }

    /// With any gas limit, a stranger's registration fails. A low limit must not hide the scrip's owner check.
    function testFuzz_registerPool_strangerCannotStarveTheOwnerCheck(uint256 gasLimit) public {
        gasLimit = bound(gasLimit, 25_000, 400_000);
        vm.startPrank(stranger);
        FakeScrip fake = new FakeScrip(new BorgAuth(stranger));
        PoolKey memory poolKey = _key(address(acme.scrip), address(fake));
        (bool success,) =
            address(hook).call{gas: gasLimit}(abi.encodeCall(MetalexIssuerFeeHook.registerPool, (poolKey, stranger)));
        vm.stopPrank();
        assertFalse(success);
        assertEq(hook.issuerRecipient(poolKey.toId()), address(0));
    }

    function test_initialize_refusesAPoolThatIsNotRegistered() public {
        vm.expectRevert(
            _wrapped(
                IHooks.beforeInitialize.selector, abi.encodeWithSelector(MetalexIssuerFeeHook.PoolNotRegistered.selector)
            )
        );
        poolManager.initialize(key, SQRT_PRICE_1_1);

        // A registration covers one exact pool, not the pair.
        vm.prank(acme.owner);
        hook.registerPool(key, issuerRecipient);
        PoolKey memory otherTier = key;
        otherTier.fee = 500;
        vm.expectRevert();
        poolManager.initialize(otherTier, SQRT_PRICE_1_1);
    }

    /// The registration comes first, so a stranger who opens the pool cannot make a swap without a fee.
    function test_initialize_byAStrangerStillPaysTheFee() public {
        vm.prank(acme.owner);
        hook.registerPool(key, issuerRecipient);
        vm.prank(stranger);
        poolManager.initialize(key, SQRT_PRICE_1_1);
        _addLiquidity(key, trader, 1_000_000 ether);
        _swap(key, trader, true, -1 ether);
        (uint256 metalex, uint256 issuer) = _accrued(id, key.currency1);
        assertGt(metalex, 0);
        assertLe(issuer - metalex, 1);
    }

    // ========================
    // Fees
    // ========================

    /// All four swap types: 1% of the side that the trader did not fix, split equally, with no token transfer.
    function testFuzz_swap_takesOnePercentOfTheUnspecifiedSide(bool zeroForOne, bool exactInput, uint256 size) public {
        _open(key, acme);
        size = bound(size, 1, 1_000_000 ether);
        uint256 holders = acme.scrip.currentHolderCount();
        uint256 before0 = key.currency0.balanceOf(trader);
        uint256 before1 = key.currency1.balanceOf(trader);

        BalanceDelta delta = _swap(key, trader, zeroForOne, exactInput ? -int256(size) : int256(size));

        assertEq(int256(key.currency0.balanceOf(trader)) - int256(before0), delta.amount0(), "currency0 moved");
        assertEq(int256(key.currency1.balanceOf(trader)) - int256(before1), delta.amount1(), "currency1 moved");

        bool feeIn1 = exactInput == zeroForOne;
        Currency feeCurrency = feeIn1 ? key.currency1 : key.currency0;
        (uint256 metalex, uint256 issuer) = _accrued(id, feeCurrency);
        uint256 fee = metalex + issuer;
        int256 net = feeIn1 ? delta.amount1() : delta.amount0();
        // What the pool itself paid or charged, before the fee.
        uint256 gross = exactInput ? uint256(net) + fee : uint256(-net) - fee;

        assertEq(fee, (gross + 99) / 100, "1%, rounded up");
        assertLe(issuer - metalex, 1, "equal halves");
        assertEq(_claims(feeCurrency), fee, "claims back the fees");
        assertEq(_claims(feeIn1 ? key.currency0 : key.currency1), 0, "one currency only");
        // The specified side is exact.
        if (!exactInput) assertEq(feeIn1 ? delta.amount0() : delta.amount1(), int256(size), "exact output");

        assertEq(feeCurrency.balanceOf(metalexRecipient) + feeCurrency.balanceOf(issuerRecipient), 0);
        assertEq(acme.scrip.currentHolderCount(), holders, "a swap adds no scrip holder for the fee");
    }

    /// Splitting a swap into many small ones never reduces the fee.
    function testFuzz_swap_splittingDoesNotAvoidTheFee(uint256 size, uint256 parts) public {
        _open(key, acme);
        parts = bound(parts, 2, 20);
        size = bound(size, parts, 10_000);
        for (uint256 i = 0; i < parts; i++) {
            _swap(key, trader, true, int256(size / parts));
        }
        (uint256 metalex, uint256 issuer) = _accrued(id, key.currency0);
        // Each exact output of n needs an input of at least n at this price.
        assertGe((metalex + issuer) * 100, (size / parts) * parts);
        assertGe(metalex + issuer, parts, "at least one base unit for each swap");
    }

    function test_swap_countsThePoolManagerOnceAsAHolder() public {
        assertEq(acme.scrip.currentHolderCount(), 2);
        _open(key, acme);
        assertEq(acme.scrip.currentHolderCount(), 3);
        _swap(key, trader, true, -1 ether);
        _swap(key, trader, false, -1 ether);
        assertEq(acme.scrip.currentHolderCount(), 3);
    }

    function test_removeLiquidity_takesNoFee() public {
        _open(key, acme);
        BalanceDelta delta = _addLiquidity(key, acme.owner, -LIQUIDITY);
        assertGt(delta.amount0(), 0);
        assertGt(delta.amount1(), 0);
        assertEq(_claims(key.currency0) + _claims(key.currency1), 0);
    }

    // ========================
    // Payouts
    // ========================

    function test_pay_anyoneCanTriggerItAndOnlyTheRecipientsReceive() public {
        _open(key, acme);
        _swap(key, trader, true, -1000 ether);
        (uint256 metalex, uint256 issuer) = _accrued(id, key.currency1);

        vm.startPrank(stranger);
        assertEq(hook.payIssuer(id, key.currency1), issuer);
        assertEq(hook.payMetalex(id, key.currency1), metalex);
        vm.stopPrank();

        assertEq(key.currency1.balanceOf(issuerRecipient), issuer);
        assertEq(key.currency1.balanceOf(metalexRecipient), metalex);
        assertEq(key.currency1.balanceOf(stranger), 0);
        assertEq(_claims(key.currency1), 0);

        vm.expectRevert(MetalexIssuerFeeHook.NothingToPay.selector);
        hook.payIssuer(id, key.currency1);
        vm.expectRevert(MetalexIssuerFeeHook.NothingToPay.selector);
        hook.payMetalex(id, key.currency1);
    }

    function test_pay_refusesAnUnknownPool() public {
        vm.expectRevert(MetalexIssuerFeeHook.NothingToPay.selector);
        hook.payIssuer(PoolId.wrap(bytes32(uint256(1))), key.currency0);
    }

    /// Two companies share one currency, so the hook holds one claim balance for both pools.
    function testFuzz_pay_neverSpendsAnotherPoolsFees(uint256 sizeA, uint256 sizeB) public {
        Company memory beta = _deployCompany("Beta", SUPPLY);
        usd.mint(beta.owner, SUPPLY);
        vm.prank(beta.owner);
        beta.scrip.transfer(trader, SUPPLY / 4);
        address[2] memory accounts = [beta.owner, trader];
        for (uint256 i = 0; i < accounts.length; i++) {
            _approveRouters(accounts[i], address(beta.scrip));
            _approveRouters(accounts[i], address(usd));
        }
        PoolKey memory keyB = _key(address(beta.scrip), address(usd));
        address recipientB = makeAddr("recipientB");
        _open(key, acme);
        vm.prank(beta.owner);
        hook.registerPool(keyB, recipientB);
        poolManager.initialize(keyB, SQRT_PRICE_1_1);
        _addLiquidity(keyB, beta.owner, LIQUIDITY);

        // Sell scrip for USD in both pools.
        _swap(key, trader, scripIs0, -int256(bound(sizeA, 1000, 1_000_000 ether)));
        _swap(keyB, trader, address(beta.scrip) < address(usd), -int256(bound(sizeB, 1000, 1_000_000 ether)));

        Currency usdc = Currency.wrap(address(usd));
        (uint256 metalexA, uint256 issuerA) = _accrued(id, usdc);
        (uint256 metalexB, uint256 issuerB) = _accrued(keyB.toId(), usdc);
        assertEq(_claims(usdc), metalexA + issuerA + metalexB + issuerB);

        hook.payIssuer(id, usdc);
        hook.payMetalex(id, usdc);
        assertEq(usd.balanceOf(issuerRecipient), issuerA);
        assertEq(_claims(usdc), metalexB + issuerB, "the other pool keeps its fees");
        hook.payIssuer(keyB.toId(), usdc);
        assertEq(usd.balanceOf(recipientB), issuerB);
    }

    /// A recipient that the scrip refuses stops its own payout and nothing else.
    function test_pay_aBlockedRecipientStopsOnlyItsOwnPayout() public {
        _open(key, acme);
        ITransferRestrictionHook[] memory rules = new ITransferRestrictionHook[](1);
        rules[0] = new BlockReceiverHook(issuerRecipient);
        vm.prank(acme.owner);
        acme.scrip.setRestrictionHook(rules);

        // Buy scrip with an exact input, so that the fee is in scrip.
        Currency scrip = Currency.wrap(address(acme.scrip));
        _swap(key, trader, !scripIs0, -1000 ether);
        (uint256 metalex, uint256 issuer) = _accrued(id, scrip);

        vm.expectRevert();
        hook.payIssuer(id, scrip);
        (, uint256 stillOwed) = _accrued(id, scrip);
        assertEq(stillOwed, issuer, "the amount stays recorded");
        hook.payMetalex(id, scrip);
        assertEq(acme.scrip.balanceOf(metalexRecipient), metalex);
        _swap(key, trader, !scripIs0, -1000 ether);

        // The recipient moves to an address that the scrip accepts.
        address next = makeAddr("next");
        vm.prank(issuerRecipient);
        hook.setIssuerRecipient(id, next);
        hook.payIssuer(id, scrip);
        assertGt(acme.scrip.balanceOf(next), issuer);
    }

    function test_pay_aFullHolderCapDoesNotStopTrading() public {
        _open(key, acme);
        vm.prank(acme.owner);
        acme.scrip.setMaxHolderCount(3);
        Currency scrip = Currency.wrap(address(acme.scrip));
        _swap(key, trader, !scripIs0, -1000 ether);
        vm.expectRevert();
        hook.payIssuer(id, scrip);
        _swap(key, trader, !scripIs0, -1000 ether);

        vm.prank(acme.owner);
        acme.scrip.setMaxHolderCount(0);
        assertGt(hook.payIssuer(id, scrip), 0);
    }

    function test_pay_nativeEthRecipientCannotReenter() public {
        ReentrantRecipient recipient = new ReentrantRecipient(hook);
        PoolKey memory ethKey = _key(address(acme.scrip), address(0));
        recipient.setPool(ethKey.toId());
        vm.deal(acme.owner, 1_000_000 ether);
        vm.deal(trader, 1000 ether);
        vm.prank(acme.owner);
        hook.registerPool(ethKey, address(recipient));
        poolManager.initialize(ethKey, SQRT_PRICE_1_1);
        _addLiquidity(ethKey, acme.owner, 10_000 ether);

        // Sell scrip for ETH.
        _swap(ethKey, trader, false, -100 ether);
        (uint256 metalex, uint256 issuer) = _accrued(ethKey.toId(), ethKey.currency0);
        hook.payIssuer(ethKey.toId(), ethKey.currency0);
        assertEq(address(recipient).balance, issuer);
        assertFalse(recipient.reentered());
        assertEq(_claims(ethKey.currency0), metalex);
    }

    function test_setIssuerRecipient_onlyTheCurrentRecipientCanMoveIt() public {
        _open(key, acme);
        _swap(key, trader, true, -1000 ether);
        address[4] memory others = [acme.owner, metalexAdmin, address(this), stranger];
        for (uint256 i = 0; i < others.length; i++) {
            vm.prank(others[i]);
            vm.expectRevert(MetalexIssuerFeeHook.NotIssuerRecipient.selector);
            hook.setIssuerRecipient(id, others[i]);
        }
        address next = makeAddr("next");
        vm.startPrank(issuerRecipient);
        vm.expectRevert(MetalexIssuerFeeHook.ZeroAddress.selector);
        hook.setIssuerRecipient(id, address(0));
        hook.setIssuerRecipient(id, next);
        vm.expectRevert(MetalexIssuerFeeHook.NotIssuerRecipient.selector);
        hook.setIssuerRecipient(id, issuerRecipient);
        vm.stopPrank();

        uint256 paid = hook.payIssuer(id, key.currency1);
        assertEq(key.currency1.balanceOf(next), paid, "unpaid fees follow the recipient");
        assertEq(key.currency1.balanceOf(issuerRecipient), 0);
    }

    // ========================
    // Switch-off
    // ========================

    function test_switchOffMetalexFee_onlyAMetalexAdminAndOnlyOnce() public {
        address[3] memory others = [stranger, acme.owner, metalexRecipient];
        for (uint256 i = 0; i < others.length; i++) {
            vm.prank(others[i]);
            vm.expectRevert(_notAuthorized(98, others[i]));
            hook.switchOffMetalexFee();
        }
        assertFalse(hook.metalexFeeSwitchedOff());

        vm.startPrank(metalexAdmin);
        vm.expectEmit(true, true, true, true, address(hook));
        emit MetalexIssuerFeeHook.MetalexFeeSwitchedOff(metalexAdmin);
        hook.switchOffMetalexFee();
        assertTrue(hook.metalexFeeSwitchedOff());
        vm.expectRevert(MetalexIssuerFeeHook.MetalexFeeAlreadySwitchedOff.selector);
        hook.switchOffMetalexFee();
        vm.stopPrank();
    }

    /// The same swap before and after the switch, for all four swap types and down to one base unit: the issuer
    /// gets the same amount, MetaLeX gets nothing, and the trader keeps exactly MetaLeX's half.
    function testFuzz_switchOffMetalexFee_leavesTheIssuerHalfAndLowersTheTradersCost(
        bool zeroForOne,
        bool exactInput,
        bool tiny,
        uint256 size
    ) public {
        _open(key, acme);
        size = bound(size, 1, tiny ? 1000 : 1_000_000 ether);
        _checkSwapAcrossTheSwitch(zeroForOne, exactInput, size);
    }

    /// Sizes at each side of the points where the fee grows by one base unit.
    function test_switchOffMetalexFee_roundsTinySwapsAsBefore() public {
        _open(key, acme);
        uint256[9] memory sizes = [uint256(1), 2, 98, 99, 100, 101, 199, 200, 301];
        for (uint256 i = 0; i < sizes.length; i++) {
            for (uint256 kind = 0; kind < 4; kind++) {
                _checkSwapAcrossTheSwitch(kind % 2 == 0, kind < 2, sizes[i]);
            }
        }
    }

    function _checkSwapAcrossTheSwitch(bool zeroForOne, bool exactInput, uint256 size) internal {
        int256 amountSpecified = exactInput ? -int256(size) : int256(size);
        bool feeIn1 = exactInput == zeroForOne;
        Currency feeCurrency = feeIn1 ? key.currency1 : key.currency0;

        uint256 snapshot = vm.snapshotState();
        BalanceDelta delta = _swap(key, trader, zeroForOne, amountSpecified);
        int256 fixedBefore = feeIn1 ? delta.amount0() : delta.amount1();
        int256 otherBefore = feeIn1 ? delta.amount1() : delta.amount0();
        (uint256 metalexBefore, uint256 issuerBefore) = _accrued(id, feeCurrency);

        assertTrue(vm.revertToState(snapshot));
        vm.prank(metalexAdmin);
        hook.switchOffMetalexFee();
        delta = _swap(key, trader, zeroForOne, amountSpecified);
        (uint256 metalex, uint256 issuer) = _accrued(id, feeCurrency);

        assertEq(metalex, 0, "nothing for MetaLeX");
        assertEq(issuer, issuerBefore, "the issuer's half is the same");
        assertEq(feeIn1 ? delta.amount0() : delta.amount1(), fixedBefore, "the side that the trader fixed");
        assertEq(
            feeIn1 ? delta.amount1() : delta.amount0(),
            otherBefore + int256(metalexBefore),
            "the trader keeps MetaLeX's half"
        );
        assertEq(_claims(feeCurrency), issuer, "claims back the issuer's half only");
        assertEq(_claims(feeIn1 ? key.currency0 : key.currency1), 0, "one currency only");

        // The pool moved `other + metalex + issuer` on this side, so the total fee was 1% of that, rounded up.
        uint256 gross = exactInput
            ? uint256(otherBefore) + metalexBefore + issuerBefore
            : uint256(-otherBefore) - metalexBefore - issuerBefore;
        uint256 total = (gross + 99) / 100;
        assertEq(issuer, total - total / 2, "half of 1%, odd unit to the issuer");
        assertTrue(vm.revertToState(snapshot));
    }

    /// Fees from before the switch stay payable to both, and only the issuer's grow after it.
    function test_switchOffMetalexFee_paysBothSidesAcrossTheSwitch() public {
        _open(key, acme);
        _swap(key, trader, true, -1000 ether);
        (uint256 metalexOld, uint256 issuerOld) = _accrued(id, key.currency1);
        assertGt(metalexOld, 0);

        vm.prank(metalexAdmin);
        hook.switchOffMetalexFee();
        _swap(key, trader, true, -1000 ether);
        _swap(key, trader, false, 1000 ether);
        _swap(key, trader, true, 1000 ether);
        _swap(key, trader, false, -1000 ether);

        (uint256 metalex1, uint256 issuer1) = _accrued(id, key.currency1);
        (uint256 metalex0, uint256 issuer0) = _accrued(id, key.currency0);
        assertEq(metalex1, metalexOld, "MetaLeX's old fees do not change");
        assertEq(metalex0, 0);
        assertGt(issuer1, issuerOld);
        assertGt(issuer0, 0);
        assertEq(_claims(key.currency1), metalex1 + issuer1, "claims back the fees");
        assertEq(_claims(key.currency0), issuer0);

        assertEq(hook.payMetalex(id, key.currency1), metalexOld);
        assertEq(key.currency1.balanceOf(metalexRecipient), metalexOld);
        assertEq(hook.payIssuer(id, key.currency1), issuer1);
        assertEq(hook.payIssuer(id, key.currency0), issuer0);
        assertEq(key.currency1.balanceOf(issuerRecipient), issuer1);
        assertEq(key.currency0.balanceOf(issuerRecipient), issuer0);
        assertEq(_claims(key.currency0) + _claims(key.currency1), 0);

        // After the payouts, a new swap owes the issuer only.
        _swap(key, trader, true, -1000 ether);
        vm.expectRevert(MetalexIssuerFeeHook.NothingToPay.selector);
        hook.payMetalex(id, key.currency1);
        assertGt(hook.payIssuer(id, key.currency1), 0);
        _addLiquidity(key, acme.owner, -LIQUIDITY);
    }

    /// A pool that opens after the switch pays the issuer's half from its first swap.
    function test_switchOffMetalexFee_appliesToAPoolThatOpensLater() public {
        vm.prank(metalexAdmin);
        hook.switchOffMetalexFee();
        _open(key, acme);
        _swap(key, trader, true, -1000 ether);
        (uint256 metalex, uint256 issuer) = _accrued(id, key.currency1);
        assertEq(metalex, 0);
        assertGt(issuer, 0);
    }

    // ========================
    // Callbacks
    // ========================

    function test_callbacks_refuseEveryCallerButThePoolManager() public {
        vm.startPrank(stranger);
        vm.expectRevert(BaseHook.NotPoolManager.selector);
        hook.beforeInitialize(stranger, key, SQRT_PRICE_1_1);
        vm.expectRevert(BaseHook.NotPoolManager.selector);
        hook.afterSwap(stranger, key, SwapParams(true, -1 ether, 0), BalanceDeltaLibrary.ZERO_DELTA, "");
        vm.expectRevert(BaseHook.NotPoolManager.selector);
        hook.unlockCallback(abi.encode(key.currency0, stranger, 1));
        vm.stopPrank();
    }
}
