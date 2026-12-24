// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {ERC1967Proxy} from "openzeppelin-contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {IERC20} from "openzeppelin-contracts/token/ERC20/IERC20.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {PoolModifyLiquidityTest} from "v4-core/src/test/PoolModifyLiquidityTest.sol";
import {PoolSwapTest} from "v4-core/src/test/PoolSwapTest.sol";
import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {Currency} from "v4-core/src/types/Currency.sol";
import {PoolId} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {ModifyLiquidityParams, SwapParams} from "v4-core/src/types/PoolOperation.sol";

import {HookAddressMiner} from "../../script/libs/HookAddressMiner.sol";
import {SecurityClass, SecuritySeries} from "../../src/CyberCorpConstants.sol";
import {CyberScrip} from "../../src/CyberScrip.sol";
import {IssuanceManager} from "../../src/IssuanceManager.sol";
import {IssuanceManagerFactory} from "../../src/IssuanceManagerFactory.sol";
import {LedgerEntryToken} from "../../src/LedgerEntryToken.sol";
import {MetalexIssuerFeeHook} from "../../src/hooks/uniswap/MetalexIssuerFeeHook.sol";
import {ICondition} from "../../src/interfaces/ICondition.sol";
import {CertificateDetails} from "../../src/interfaces/ILedgerEntryToken.sol";
import {ITransferRestrictionHook} from "../../src/interfaces/ITransferRestrictionHook.sol";
import {BorgAuth} from "../../src/libs/auth.sol";

contract FixtureCorp {
    string public cyberCORPName = "Fixture Corp";
    string public cyberCORPType = "Corporation";
    string public cyberCORPJurisdiction = "Delaware";
    string public cyberCORPContactDetails = "fixture@example.com";
    address public dealManager = address(0xD34D);
    address public roundManager = address(0xB0B0);
}

/// @dev Deploys companies with this repository's IssuanceManager, LedgerEntryToken and CyberScrip, and opens
///      Uniswap v4 pools for the scrip that they mint.
abstract contract ScripPoolFixture is Test {
    using StateLibrary for IPoolManager;

    struct Company {
        address owner;
        BorgAuth auth;
        IssuanceManager issuanceManager;
        CyberScrip scrip;
    }

    /// The Uniswap v4 PoolManager on Base.
    address internal constant POOL_MANAGER = 0x498581fF718922c3f8e6A244956aF099B2652b2b;
    uint160 internal constant HOOK_FLAGS = uint160((1 << 13) | (1 << 6) | (1 << 2));
    uint160 internal constant SQRT_PRICE_1_1 = 1 << 96;
    uint24 internal constant LP_FEE = 3000;
    int24 internal constant TICK_SPACING = 60;

    IPoolManager internal poolManager = IPoolManager(POOL_MANAGER);
    PoolSwapTest internal swapRouter;
    PoolModifyLiquidityTest internal liquidityRouter;
    IssuanceManagerFactory internal imFactory;
    BorgAuth internal metalexAuth;
    MetalexIssuerFeeHook internal hook;

    address internal metalexAdmin = makeAddr("metalexAdmin");
    address internal metalexRecipient = makeAddr("metalexRecipient");
    address internal issuerRecipient = makeAddr("issuerRecipient");
    address internal trader = makeAddr("trader");
    address internal stranger = makeAddr("stranger");

    /// @dev Installs the PoolManager's deployed bytecode at its Base address. The bytecode holds that address as
    ///      an immutable, so it works at no other address.
    function _installPoolManager() internal {
        vm.etch(POOL_MANAGER, vm.parseBytes(vm.trim(vm.readFile("test/res/uniswap-v4-pool-manager-base.hex"))));
    }

    function _deployPoolContracts() internal {
        swapRouter = new PoolSwapTest(poolManager);
        liquidityRouter = new PoolModifyLiquidityTest(poolManager);
        metalexAuth = new BorgAuth(address(this));
        metalexAuth.updateRole(metalexAdmin, metalexAuth.ADMIN_ROLE());
        hook = _deployHook(poolManager, metalexAuth, metalexRecipient);
    }

    function _deployHook(IPoolManager manager, BorgAuth auth, address recipient)
        internal
        returns (MetalexIssuerFeeHook deployed)
    {
        bytes32 initCodeHash =
            keccak256(abi.encodePacked(type(MetalexIssuerFeeHook).creationCode, abi.encode(manager, auth, recipient)));
        (bytes32 salt, address expected) = HookAddressMiner.find(address(this), HOOK_FLAGS, initCodeHash);
        deployed = new MetalexIssuerFeeHook{salt: salt}(manager, auth, recipient);
        assertEq(address(deployed), expected, "hook address");
    }

    /// @dev `owner` holds role 200, the role that a company factory gives an officer, and all of the scrip.
    function _deployCompany(string memory name, uint256 supply) internal returns (Company memory company) {
        company.owner = makeAddr(name);
        company.auth = new BorgAuth(address(this));
        company.auth.updateRole(company.owner, 200);

        if (address(imFactory) == address(0)) {
            imFactory = IssuanceManagerFactory(
                address(
                    new ERC1967Proxy(
                        address(new IssuanceManagerFactory()),
                        abi.encodeWithSelector(
                            IssuanceManagerFactory.initialize.selector,
                            address(new BorgAuth(address(this))),
                            address(new IssuanceManager()),
                            address(new LedgerEntryToken()),
                            address(new CyberScrip())
                        )
                    )
                )
            );
        }
        company.issuanceManager = IssuanceManager(imFactory.deployIssuanceManager(keccak256(bytes(name))));
        company.issuanceManager.initialize(
            address(company.auth), address(new FixtureCorp()), address(0xBEEF), address(imFactory)
        );
        company.auth.updateRole(address(company.issuanceManager), 99);
        company.auth.updateRole(address(this), 0);
        company.scrip = _issueScrip(company.issuanceManager, company.owner, supply);
    }

    /// @dev Class, certificate, scrip token and scripify, as the app does it. No transfer rules.
    function _issueScrip(IssuanceManager issuanceManager, address owner, uint256 supply)
        internal
        returns (CyberScrip scrip)
    {
        CertificateDetails memory details;
        details.unitsRepresented = supply;

        vm.startPrank(owner);
        address cert = issuanceManager.createCertPrinter(
            new string[](0), "Common", "CMN", "", SecurityClass.CommonStock, SecuritySeries.NA, address(0), ""
        );
        uint256 id = issuanceManager.createCertAndAssign(cert, owner, details);
        scrip = CyberScrip(
            issuanceManager.deployCyberScrip(
                cert,
                new ITransferRestrictionHook[](0),
                new ICondition[](0),
                new ICondition[](0),
                0,
                1,
                1,
                new uint256[](0),
                false,
                true,
                true,
                true
            )
        );
        issuanceManager.scripifyCert(cert, id, supply, address(0));
        vm.stopPrank();
        assertEq(scrip.balanceOf(owner), supply, "scrip minted");
    }

    function _key(address tokenA, address tokenB) internal view returns (PoolKey memory) {
        (address currency0, address currency1) = tokenA < tokenB ? (tokenA, tokenB) : (tokenB, tokenA);
        return PoolKey({
            currency0: Currency.wrap(currency0),
            currency1: Currency.wrap(currency1),
            fee: LP_FEE,
            tickSpacing: TICK_SPACING,
            hooks: IHooks(address(hook))
        });
    }

    function _approveRouters(address account, address token) internal {
        vm.startPrank(account);
        IERC20(token).approve(address(swapRouter), type(uint256).max);
        IERC20(token).approve(address(liquidityRouter), type(uint256).max);
        vm.stopPrank();
    }

    function _addLiquidity(PoolKey memory key, address provider, int256 liquidity) internal returns (BalanceDelta) {
        ModifyLiquidityParams memory params = ModifyLiquidityParams({
            tickLower: TickMath.minUsableTick(key.tickSpacing),
            tickUpper: TickMath.maxUsableTick(key.tickSpacing),
            liquidityDelta: liquidity,
            salt: 0
        });
        uint256 value = Currency.unwrap(key.currency0) == address(0) ? provider.balance : 0;
        vm.prank(provider);
        return liquidityRouter.modifyLiquidity{value: value}(key, params, "");
    }

    /// @dev Negative `amountSpecified` is an exact input, positive is an exact output.
    function _swap(PoolKey memory key, address account, bool zeroForOne, int256 amountSpecified)
        internal
        returns (BalanceDelta)
    {
        SwapParams memory params = SwapParams({
            zeroForOne: zeroForOne,
            amountSpecified: amountSpecified,
            sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
        });
        uint256 value = zeroForOne && Currency.unwrap(key.currency0) == address(0) ? account.balance : 0;
        vm.prank(account);
        return
            swapRouter.swap{value: value}(key, params, PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}), "");
    }

    function _claims(Currency currency) internal view returns (uint256) {
        return poolManager.balanceOf(address(hook), currency.toId());
    }

    function _accrued(PoolId id, Currency currency) internal view returns (uint256 metalex, uint256 issuer) {
        (uint128 m, uint128 i) = hook.accruedFees(id, currency);
        return (m, i);
    }
}
