// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {IERC20} from "openzeppelin-contracts/token/ERC20/IERC20.sol";
import {IERC721} from "openzeppelin-contracts/token/ERC721/IERC721.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {LiquidityAmounts} from "v4-core/test/utils/LiquidityAmounts.sol";
import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {Currency} from "v4-core/src/types/Currency.sol";
import {PoolId} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";

import {DeployScripPoolFeeHookScript} from "../script/deploy-scrip-pool-fee-hook.s.sol";
import {CompanyOfficer} from "../src/CyberCorpConstants.sol";
import {CyberCorpFactory} from "../src/CyberCorpFactory.sol";
import {CyberScrip} from "../src/CyberScrip.sol";
import {IssuanceManager} from "../src/IssuanceManager.sol";
import {MetalexIssuerFeeHook} from "../src/hooks/uniswap/MetalexIssuerFeeHook.sol";
import {ScripPoolFixture} from "./libs/ScripPoolFixture.sol";
import {MockERC20} from "./mock/MockERC20.sol";

interface IPositionManager {
    function multicall(bytes[] calldata data) external payable returns (bytes[] memory);
    function initializePool(PoolKey calldata key, uint160 sqrtPriceX96) external payable returns (int24);
    function modifyLiquidities(bytes calldata unlockData, uint256 deadline) external payable;
    function nextTokenId() external view returns (uint256);
    function getPositionLiquidity(uint256 tokenId) external view returns (uint128);
}

interface IPermit2 {
    function approve(address token, address spender, uint160 amount, uint48 expiration) external;
}

/// @dev Opens pools the way the app does, against the contracts that are live on Base: the company factory, its
///      IssuanceManager and scrip, and Uniswap's PoolManager, PositionManager and Permit2.
contract UniswapV4CyberScripPoolForkTest is ScripPoolFixture {
    using StateLibrary for IPoolManager;

    CyberCorpFactory internal constant FACTORY = CyberCorpFactory(0x51413048f3Dfc4516e95BC8e249341B1D53B6cB2);
    IPositionManager internal constant POSITION_MANAGER = IPositionManager(0x7C5f5A4bBd8fD63184577525326123B519429bDc);
    IPermit2 internal constant PERMIT2 = IPermit2(0x000000000022D473030F116dDEE9F6B43aC78BA3);
    address internal constant USDC = 0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913;
    address internal constant WETH = 0x4200000000000000000000000000000000000006;
    /// Test tokens that sort before and after every scrip, so that the scrip is currency1 and currency0.
    address internal constant LOW_6 = address(0x10006);
    address internal constant LOW_18 = address(0x10018);
    address internal constant HIGH_6 = address(type(uint160).max - 6);
    address internal constant HIGH_18 = address(type(uint160).max - 18);
    address internal constant BURN = 0x000000000000000000000000000000000000dEaD;

    bytes1 internal constant DECREASE_LIQUIDITY = 0x01;
    bytes1 internal constant MINT_POSITION = 0x02;
    bytes1 internal constant SETTLE_PAIR = 0x0d;
    bytes1 internal constant TAKE_PAIR = 0x11;
    bytes1 internal constant SWEEP = 0x14;
    /// SlippageCheck.MaximumAmountExceeded(uint128 maximumAmount, uint128 amountRequested)
    bytes4 internal constant MAXIMUM_AMOUNT_EXCEEDED = 0x31e30ad0;

    uint256 internal constant SUPPLY = 10_000_000 ether;
    uint256 internal constant DEPOSIT = 1_000_000 ether;
    uint256 internal constant TOLERANCE_BPS = 100;

    address internal owner;
    CyberScrip internal scrip;

    struct Launch {
        PoolKey key;
        uint160 sqrtPriceX96;
        int24 tickLower;
        int24 tickUpper;
        uint128 liquidity;
        uint128 max0;
        uint128 max1;
        address positionOwner;
    }

    function setUp() public {
        vm.createSelectFork("base");
        _deployPoolContracts();

        owner = makeAddr("companyOfficer");
        (,, address issuanceManager,,) = FACTORY.deployCyberCorp(
            keccak256("UniswapV4CyberScripPoolForkTest"),
            "Pool Test Corp",
            "Corporation",
            "Delaware",
            "pool@example.com",
            "Arbitration",
            owner,
            CompanyOfficer({eoa: owner, name: "Officer", contact: "officer@example.com", title: "CEO"})
        );
        scrip = _issueScrip(IssuanceManager(issuanceManager), owner, SUPPLY);

        address[6] memory tokens = [USDC, WETH, LOW_6, LOW_18, HIGH_6, HIGH_18];
        for (uint256 i = 2; i < tokens.length; i++) {
            deployCodeTo("MockERC20.sol:MockERC20", abi.encode("Test", "TEST", uint8(i % 2 == 0 ? 6 : 18)), tokens[i]);
        }
        for (uint256 i = 0; i < tokens.length; i++) {
            deal(tokens[i], owner, 100_000_000 ether);
            deal(tokens[i], trader, 100_000_000 ether);
            _approveRouters(trader, tokens[i]);
        }
        _approveRouters(trader, address(scrip));
        vm.deal(owner, 100_000_000 ether);
        vm.deal(trader, 100_000_000 ether);
        vm.prank(owner);
        scrip.transfer(trader, 1_000_000 ether);
    }

    // ========================
    // The app's launch sequence
    // ========================

    function _scripIs0(PoolKey memory key) internal view returns (bool) {
        return Currency.unwrap(key.currency0) == address(scrip);
    }

    function _paired(PoolKey memory key) internal view returns (address) {
        return Currency.unwrap(_scripIs0(key) ? key.currency1 : key.currency0);
    }

    function _pairedUnit(PoolKey memory key) internal view returns (uint256) {
        address paired = _paired(key);
        return paired == address(0) ? 1 ether : 10 ** MockERC20(paired).decimals();
    }

    /// @dev A start tick near 0.50 paired units for one scrip, on the tick grid.
    function _startTick(PoolKey memory key) internal view returns (int24) {
        // log(0.5) / log(1.0001) = -6932; six decimals instead of eighteen is another -276324.
        int24 scripPriceTick = _pairedUnit(key) == 1e6 ? int24(-6932 - 276_324) : int24(-6932);
        int24 aligned = (scripPriceTick / TICK_SPACING) * TICK_SPACING;
        return _scripIs0(key) ? aligned : -aligned;
    }

    function _fullRange(PoolKey memory key, uint256 scripAmount) internal view returns (Launch memory launch) {
        launch.key = key;
        launch.sqrtPriceX96 = TickMath.getSqrtPriceAtTick(_startTick(key));
        launch.tickLower = TickMath.minUsableTick(TICK_SPACING);
        launch.tickUpper = TickMath.maxUsableTick(TICK_SPACING);
        uint160 lower = TickMath.getSqrtPriceAtTick(launch.tickLower);
        uint160 upper = TickMath.getSqrtPriceAtTick(launch.tickUpper);
        launch.liquidity = _scripIs0(key)
            ? LiquidityAmounts.getLiquidityForAmount0(launch.sqrtPriceX96, upper, scripAmount)
            : LiquidityAmounts.getLiquidityForAmount1(lower, launch.sqrtPriceX96, scripAmount);
        (uint256 amount0, uint256 amount1) =
            LiquidityAmounts.getAmountsForLiquidity(launch.sqrtPriceX96, lower, upper, launch.liquidity);
        launch.max0 = uint128((amount0 + 1) * (10_000 + TOLERANCE_BPS) / 10_000 + 1);
        launch.max1 = uint128((amount1 + 1) * (10_000 + TOLERANCE_BPS) / 10_000 + 1);
        launch.positionOwner = owner;
    }

    function _scripOnly(PoolKey memory key, uint256 scripAmount) internal view returns (Launch memory launch) {
        launch.key = key;
        int24 start = _startTick(key);
        launch.sqrtPriceX96 = TickMath.getSqrtPriceAtTick(start);
        bool scripIs0 = _scripIs0(key);
        launch.tickLower = scripIs0 ? start : TickMath.minUsableTick(TICK_SPACING);
        launch.tickUpper = scripIs0 ? TickMath.maxUsableTick(TICK_SPACING) : start;
        uint160 lower = TickMath.getSqrtPriceAtTick(launch.tickLower);
        uint160 upper = TickMath.getSqrtPriceAtTick(launch.tickUpper);
        launch.liquidity = scripIs0
            ? LiquidityAmounts.getLiquidityForAmount0(lower, upper, scripAmount)
            : LiquidityAmounts.getLiquidityForAmount1(lower, upper, scripAmount);
        launch.max0 = scripIs0 ? uint128(scripAmount) : 0;
        launch.max1 = scripIs0 ? 0 : uint128(scripAmount);
        launch.positionOwner = owner;
    }

    function _register(PoolKey memory key) internal {
        vm.prank(owner);
        hook.registerPool(key, issuerRecipient);
    }

    /// @dev Initializes the pool and mints the position in one PositionManager transaction. If someone else has
    ///      initialized the pool, `initializePool` returns without a revert and only the maximum amounts protect
    ///      the company.
    function _send(Launch memory launch, bytes memory expectedRevert) internal returns (uint256 tokenId) {
        Currency[2] memory currencies = [launch.key.currency0, launch.key.currency1];
        uint128[2] memory maxima = [launch.max0, launch.max1];
        vm.startPrank(owner);
        for (uint256 i = 0; i < 2; i++) {
            address token = Currency.unwrap(currencies[i]);
            if (token == address(0) || maxima[i] == 0) continue;
            IERC20(token).approve(address(PERMIT2), maxima[i]);
            PERMIT2.approve(token, address(POSITION_MANAGER), maxima[i], uint48(block.timestamp + 20 minutes));
        }

        bool native = Currency.unwrap(launch.key.currency0) == address(0);
        bytes[] memory params = new bytes[](native ? 3 : 2);
        params[0] = abi.encode(
            launch.key,
            launch.tickLower,
            launch.tickUpper,
            uint256(launch.liquidity),
            launch.max0,
            launch.max1,
            launch.positionOwner,
            bytes("")
        );
        params[1] = abi.encode(launch.key.currency0, launch.key.currency1);
        if (native) params[2] = abi.encode(launch.key.currency0, owner);
        bytes memory actions = native
            ? abi.encodePacked(MINT_POSITION, SETTLE_PAIR, SWEEP)
            : abi.encodePacked(MINT_POSITION, SETTLE_PAIR);

        bytes[] memory calls = new bytes[](2);
        calls[0] = abi.encodeCall(IPositionManager.initializePool, (launch.key, launch.sqrtPriceX96));
        calls[1] = abi.encodeCall(
            IPositionManager.modifyLiquidities, (abi.encode(actions, params), block.timestamp + 20 minutes)
        );
        tokenId = POSITION_MANAGER.nextTokenId();
        if (expectedRevert.length == 4) vm.expectPartialRevert(bytes4(expectedRevert));
        POSITION_MANAGER.multicall{value: native ? launch.max0 : 0}(calls);
        vm.stopPrank();
    }

    function _launch(Launch memory launch) internal returns (uint256) {
        _register(launch.key);
        return _send(launch, "");
    }

    /// @dev Buys and sells scrip, each with an exact input and an exact output. Each swap pays 1%, split equally.
    function _checkFeeOnEverySwapType(PoolKey memory key, bool firstPurchaseOnly) internal {
        bool sell = _scripIs0(key);
        _checkSwapFee(key, !sell, 1000 ether);
        if (firstPurchaseOnly) return;
        int256 paired = int256(10 * _pairedUnit(key));
        _checkSwapFee(key, !sell, -paired);
        _checkSwapFee(key, sell, -100 ether);
        _checkSwapFee(key, sell, paired);
    }

    function _checkSwapFee(PoolKey memory key, bool zeroForOne, int256 amount) internal {
        Currency feeCurrency = (amount < 0) == zeroForOne ? key.currency1 : key.currency0;
        (uint256 metalexBefore, uint256 issuerBefore) = _accrued(key.toId(), feeCurrency);
        BalanceDelta delta = _swap(key, trader, zeroForOne, amount);
        (uint256 metalex, uint256 issuer) = _accrued(key.toId(), feeCurrency);
        metalex -= metalexBefore;
        issuer -= issuerBefore;
        int256 net = (amount < 0) == zeroForOne ? delta.amount1() : delta.amount0();
        uint256 fee = metalex + issuer;
        uint256 gross = amount < 0 ? uint256(net) + fee : uint256(-net) - fee;
        assertGt(fee, 0);
        assertEq(fee, (gross + 99) / 100);
        assertLe(issuer - metalex, 1);
    }

    // ========================
    // Both modes, both currency orders, 18/6 and 18/18 decimals, native ETH
    // ========================

    function _checkFullRange(address paired) internal {
        PoolKey memory key = _key(address(scrip), paired);
        uint256 scripBefore = scrip.balanceOf(owner);
        uint256 holders = scrip.currentHolderCount();
        Launch memory launch = _fullRange(key, DEPOSIT);
        uint256 tokenId = _launch(launch);

        assertEq(IERC721(address(POSITION_MANAGER)).ownerOf(tokenId), owner);
        assertEq(POSITION_MANAGER.getPositionLiquidity(tokenId), launch.liquidity);
        assertApproxEqRel(scripBefore - scrip.balanceOf(owner), DEPOSIT, 1e12);
        assertEq(scrip.currentHolderCount(), holders + 1, "the PoolManager is one holder");
        _checkFeeOnEverySwapType(key, false);
        assertEq(scrip.currentHolderCount(), holders + 1);
    }

    function _checkScripOnly(address paired) internal {
        PoolKey memory key = _key(address(scrip), paired);
        uint256 pairedBefore = _scripIs0(key) ? key.currency1.balanceOf(owner) : key.currency0.balanceOf(owner);
        uint256 scripBefore = scrip.balanceOf(owner);
        _launch(_scripOnly(key, DEPOSIT));
        assertEq(
            _scripIs0(key) ? key.currency1.balanceOf(owner) : key.currency0.balanceOf(owner),
            pairedBefore,
            "no paired currency spent"
        );
        assertLe(scripBefore - scrip.balanceOf(owner), DEPOSIT);
        assertApproxEqRel(scripBefore - scrip.balanceOf(owner), DEPOSIT, 1e12);
        // The first trade in this mode can only be a purchase.
        _checkFeeOnEverySwapType(key, false);
    }

    function test_fullRange_usdc() public {
        _checkFullRange(USDC);
    }

    function test_fullRange_weth() public {
        _checkFullRange(WETH);
    }

    function test_fullRange_scripIsCurrency0_6decimals() public {
        assertTrue(_scripIs0(_key(address(scrip), HIGH_6)));
        _checkFullRange(HIGH_6);
    }

    function test_fullRange_scripIsCurrency0_18decimals() public {
        assertTrue(_scripIs0(_key(address(scrip), HIGH_18)));
        _checkFullRange(HIGH_18);
    }

    function test_fullRange_scripIsCurrency1_6decimals() public {
        assertFalse(_scripIs0(_key(address(scrip), LOW_6)));
        _checkFullRange(LOW_6);
    }

    function test_fullRange_scripIsCurrency1_18decimals() public {
        assertFalse(_scripIs0(_key(address(scrip), LOW_18)));
        _checkFullRange(LOW_18);
    }

    function test_fullRange_nativeEth() public {
        uint256 ethBefore = owner.balance;
        PoolKey memory key = _key(address(scrip), address(0));
        Launch memory launch = _fullRange(key, DEPOSIT);
        _launch(launch);
        uint256 spent = ethBefore - owner.balance;
        assertLt(spent, launch.max0, "the tolerance comes back");
        assertApproxEqRel(spent, DEPOSIT / 2, 0.01e18);
        assertEq(address(POSITION_MANAGER).balance, 0);
        _checkFeeOnEverySwapType(key, false);
    }

    function test_scripOnly_usdc() public {
        _checkScripOnly(USDC);
    }

    function test_scripOnly_weth() public {
        _checkScripOnly(WETH);
    }

    function test_scripOnly_scripIsCurrency0_6decimals() public {
        assertTrue(_scripIs0(_key(address(scrip), HIGH_6)));
        _checkScripOnly(HIGH_6);
    }

    function test_scripOnly_scripIsCurrency0_18decimals() public {
        assertTrue(_scripIs0(_key(address(scrip), HIGH_18)));
        _checkScripOnly(HIGH_18);
    }

    function test_scripOnly_scripIsCurrency1_6decimals() public {
        assertFalse(_scripIs0(_key(address(scrip), LOW_6)));
        _checkScripOnly(LOW_6);
    }

    function test_scripOnly_scripIsCurrency1_18decimals() public {
        assertFalse(_scripIs0(_key(address(scrip), LOW_18)));
        _checkScripOnly(LOW_18);
    }

    function test_scripOnly_nativeEth() public {
        _checkScripOnly(address(0));
    }

    // ========================
    // Permanent lock
    // ========================

    function _checkLock(Launch memory launch) internal {
        launch.positionOwner = BURN;
        uint256 owned = IERC721(address(POSITION_MANAGER)).balanceOf(owner);
        uint256 tokenId = _launch(launch);
        assertEq(IERC721(address(POSITION_MANAGER)).ownerOf(tokenId), BURN);
        assertEq(IERC721(address(POSITION_MANAGER)).balanceOf(owner), owned);

        bytes[] memory params = new bytes[](2);
        params[0] = abi.encode(tokenId, uint256(launch.liquidity), uint128(0), uint128(0), bytes(""));
        params[1] = abi.encode(launch.key.currency0, launch.key.currency1, owner);
        bytes memory data = abi.encode(abi.encodePacked(DECREASE_LIQUIDITY, TAKE_PAIR), params);
        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSignature("NotApproved(address)", owner));
        POSITION_MANAGER.modifyLiquidities(data, block.timestamp + 20 minutes);

        // The issuer still earns its half of the hook fee.
        _checkFeeOnEverySwapType(launch.key, true);
    }

    function test_lock_fullRange() public {
        _checkLock(_fullRange(_key(address(scrip), USDC), DEPOSIT));
    }

    function test_lock_scripOnly() public {
        _checkLock(_scripOnly(_key(address(scrip), USDC), DEPOSIT));
    }

    // ========================
    // Someone else moves first
    // ========================

    function _openAt(Launch memory launch, int24 tick) internal {
        _register(launch.key);
        vm.prank(stranger);
        poolManager.initialize(launch.key, TickMath.getSqrtPriceAtTick(tick));
    }

    function _checkRefused(Launch memory launch) internal {
        uint256 scripBefore = scrip.balanceOf(owner);
        _send(launch, abi.encodePacked(MAXIMUM_AMOUNT_EXCEEDED));
        assertEq(scrip.balanceOf(owner), scripBefore, "no scrip spent");
        assertEq(poolManager.getLiquidity(launch.key.toId()), 0, "no position");
    }

    function _checkFullRangeFrontRun(address paired) internal {
        Launch memory launch = _fullRange(_key(address(scrip), paired), DEPOSIT);
        int24 start = _startTick(launch.key);
        uint256 state = vm.snapshotState();

        _openAt(launch, start + 50); // 0.5%, inside the 1% tolerance
        uint256 tokenId = _send(launch, "");
        assertEq(POSITION_MANAGER.getPositionLiquidity(tokenId), launch.liquidity);

        vm.revertToState(state);
        _openAt(launch, start + 1000);
        _checkRefused(launch);

        vm.revertToState(state);
        _openAt(launch, start - 1000);
        _checkRefused(launch);
    }

    function test_frontRun_fullRange_scripIsCurrency0() public {
        _checkFullRangeFrontRun(HIGH_6);
    }

    function test_frontRun_fullRange_scripIsCurrency1() public {
        _checkFullRangeFrontRun(LOW_6);
    }

    /// Runs with the scrip as currency0 and as currency1. `towardsRange` is a price inside the scrip range.
    function _checkScripOnlyFrontRun(address paired, bool towardsRange) internal {
        PoolKey memory key = _key(address(scrip), paired);
        Launch memory launch = _scripOnly(key, DEPOSIT);
        int24 step = towardsRange == _scripIs0(key) ? int24(1000) : int24(-1000);
        _openAt(launch, _startTick(key) + step);
        if (towardsRange) {
            _checkRefused(launch);
            return;
        }
        uint256 scripBefore = scrip.balanceOf(owner);
        uint256 pairedBefore = IERC20(paired).balanceOf(owner);
        _send(launch, "");
        assertApproxEqRel(scripBefore - scrip.balanceOf(owner), DEPOSIT, 1e12);
        assertEq(IERC20(paired).balanceOf(owner), pairedBefore);

        // A buyer still pays at least the company's starting price of about 0.50.
        BalanceDelta delta = _swap(key, trader, !_scripIs0(key), 1000 ether);
        int256 paid = _scripIs0(key) ? -delta.amount1() : -delta.amount0();
        assertGt(paid, int256(499 * _pairedUnit(key)));
    }

    function test_frontRun_scripOnly_priceInsideTheRange_scripIsCurrency0() public {
        _checkScripOnlyFrontRun(HIGH_6, true);
    }

    function test_frontRun_scripOnly_priceInsideTheRange_scripIsCurrency1() public {
        _checkScripOnlyFrontRun(LOW_6, true);
    }

    function test_frontRun_scripOnly_priceOnTheScripSide_scripIsCurrency0() public {
        _checkScripOnlyFrontRun(HIGH_6, false);
    }

    function test_frontRun_scripOnly_priceOnTheScripSide_scripIsCurrency1() public {
        _checkScripOnlyFrontRun(LOW_6, false);
    }

    /// A stranger opens the registered pool, adds liquidity and trades before the company does. The fee applies.
    function test_frontRun_strangersPoolStillPaysTheFee() public {
        PoolKey memory key = _key(address(scrip), USDC);
        _openAt(_fullRange(key, DEPOSIT), _startTick(key));
        _addLiquidity(key, trader, 1e15);
        _checkSwapFee(key, _scripIs0(key), -1 ether);
        _checkSwapFee(key, !_scripIs0(key), 1 ether);
    }

    // ========================
    // Deployment script
    // ========================

    function test_deploymentScript() public {
        DeployScripPoolFeeHookScript script = new DeployScripPoolFeeHookScript();
        MetalexIssuerFeeHook deployed = script.run();
        assertEq(uint160(address(deployed)) & HOOK_MASK, HOOK_FLAGS);
        assertEq(deployed.metalexRecipient(), script.TREASURY_SAFE());
        assertEq(address(script.run()), address(deployed), "a second run finds the first deployment");

        // Only the Safe can switch MetaLeX's half of the fee off. The deployer has no role.
        vm.expectRevert();
        deployed.switchOffMetalexFee();
        vm.prank(script.TREASURY_SAFE());
        deployed.switchOffMetalexFee();

        vm.chainId(324); // ZKsync Era has no Uniswap v4
        vm.expectRevert(abi.encodeWithSelector(DeployScripPoolFeeHookScript.UnsupportedChain.selector, 324));
        script.run();
    }

    uint160 internal constant HOOK_MASK = uint160((1 << 14) - 1);
}
