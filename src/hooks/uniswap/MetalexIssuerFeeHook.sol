// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {BaseHook} from "uniswap-hooks/src/base/BaseHook.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {SafeCast} from "v4-core/src/libraries/SafeCast.sol";
import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {Currency} from "v4-core/src/types/Currency.sol";
import {PoolId} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {SwapParams} from "v4-core/src/types/PoolOperation.sol";

import {BorgAuth, IBorgAuthACL} from "../../libs/auth.sol";

/// @title  MetalexIssuerFeeHook
/// @author MetaLeX Labs, Inc.
/// @notice Uniswap v4 hook for pools of a company's scrip. It takes 1% of each swap and splits it equally
///         between MetaLeX and the company that issued the scrip.
///
///         - The fee and the split are constants. MetaLeX can switch its own half off for all pools of this
///           hook. The company's half continues, and the trader pays that much less. Nobody can raise the fee,
///           change the split, switch the company's half off or switch MetaLeX's half on again.
///         - A pool cannot exist before an owner of the company registers it and names the issuer recipient.
///           The hook reads that authority live from the scrip's own BorgAuth. MetaLeX has no part in it.
///         - The fee comes from the side of the swap that the trader did not fix: the output of an exact-input
///           swap, the input of an exact-output swap. It is rounded up, so split swaps cannot avoid it.
///         - A swap moves no fee tokens. The hook holds the fees as ERC-6909 claims on the PoolManager until
///           someone calls a payout. A recipient that the scrip refuses can therefore never stop trading.
///
///         The hook does no compliance check. A scrip's own transfer rules apply to every transfer into and
///         out of the PoolManager, and the conversion conditions apply when scrip converts back into a
///         Ledger Entry Token.
contract MetalexIssuerFeeHook is BaseHook, IUnlockCallback, IBorgAuthACL {
    using SafeCast for uint256;

    /// @notice Fees that a pool has collected in one currency and not yet paid out.
    struct AccruedFees {
        uint128 metalex;
        uint128 issuer;
    }

    /// @notice The total fee while both halves apply, in basis points of the swap side that the trader did not
    ///         fix.
    uint256 public constant FEE_BPS = 100;
    uint256 public constant BPS_DENOMINATOR = 10_000;

    /// @dev Gas for the `AUTH()` probe of a pool currency. WETH9 answers an unknown selector with a storage
    ///      write, which uses all the gas of a static call, so the probe needs a limit. A scrip uses about
    ///      15,000. A caller cannot starve the probe of a real scrip to hide it: a call that gets less than
    ///      it needs leaves 1/64 of the gas, too little to finish the registration.
    uint256 internal constant AUTH_PROBE_GAS = 100_000;

    /// @notice MetaLeX's access control. Its admins can call `switchOffMetalexFee` and nothing else.
    BorgAuth public immutable override AUTH;

    /// @notice Receives the MetaLeX half of every pool's fees.
    address public immutable metalexRecipient;

    /// @notice True after MetaLeX switches its half of the fee off. It never becomes false again.
    bool public metalexFeeSwitchedOff;

    /// @notice Receives the issuer half of a pool's fees. Zero for a pool that is not registered.
    mapping(PoolId id => address recipient) public issuerRecipient;

    mapping(PoolId id => mapping(Currency currency => AccruedFees)) public accruedFees;

    event PoolRegistered(
        PoolId indexed id,
        Currency indexed currency0,
        Currency indexed currency1,
        uint24 lpFee,
        int24 tickSpacing,
        address registrant,
        address issuerRecipient
    );
    event IssuerRecipientChanged(PoolId indexed id, address indexed from, address indexed to);
    event FeesAccrued(PoolId indexed id, Currency indexed currency, uint256 metalexAmount, uint256 issuerAmount);
    event FeesPaid(PoolId indexed id, Currency indexed currency, address indexed recipient, uint256 amount);
    event MetalexFeeSwitchedOff(address indexed admin);

    error ZeroAddress();
    error NotAContract(address account);
    error WrongHook();
    error PoolAlreadyRegistered();
    error PoolNotRegistered();
    error NoScripInPool();
    error NotIssuerRecipient();
    error NothingToPay();
    error MetalexFeeAlreadySwitchedOff();

    constructor(IPoolManager poolManager_, BorgAuth auth_, address metalexRecipient_) BaseHook(poolManager_) {
        if (address(poolManager_).code.length == 0) revert NotAContract(address(poolManager_));
        if (address(auth_).code.length == 0) revert NotAContract(address(auth_));
        if (metalexRecipient_ == address(0)) revert ZeroAddress();
        AUTH = auth_;
        metalexRecipient = metalexRecipient_;
    }

    function getHookPermissions() public pure override returns (Hooks.Permissions memory permissions) {
        permissions.beforeInitialize = true;
        permissions.afterSwap = true;
        permissions.afterSwapReturnDelta = true;
    }

    // ========================
    // Registration
    // ========================

    /// @notice Registers a pool and names the address that receives the issuer half of its fees. The pool can
    ///         be initialized only after this.
    /// @dev    The caller must be an owner of every scrip in the pool. A token that only pretends to be scrip
    ///         can name its own owner, but it cannot open a pool with a real company's scrip in it.
    function registerPool(PoolKey calldata key, address recipient) external returns (PoolId id) {
        if (address(key.hooks) != address(this)) revert WrongHook();
        if (recipient == address(0)) revert ZeroAddress();
        id = key.toId();
        if (issuerRecipient[id] != address(0)) revert PoolAlreadyRegistered();

        bool isScrip0 = _requireOwnerIfScrip(key.currency0);
        bool isScrip1 = _requireOwnerIfScrip(key.currency1);
        if (!isScrip0 && !isScrip1) revert NoScripInPool();

        issuerRecipient[id] = recipient;
        emit PoolRegistered(id, key.currency0, key.currency1, key.fee, key.tickSpacing, msg.sender, recipient);
    }

    /// @notice Moves the issuer half of a pool's fees to a new address. Only the current recipient can do this,
    ///         and fees that are not yet paid move with it.
    function setIssuerRecipient(PoolId id, address recipient) external {
        if (recipient == address(0)) revert ZeroAddress();
        if (msg.sender != issuerRecipient[id]) revert NotIssuerRecipient();
        issuerRecipient[id] = recipient;
        emit IssuerRecipientChanged(id, msg.sender, recipient);
    }

    /// @dev Returns false if the currency has no `AUTH()`, as with a stablecoin, WETH or native ETH. If it has
    ///      one, reverts unless the caller is an owner on it.
    function _requireOwnerIfScrip(Currency currency) private view returns (bool) {
        (bool success, bytes memory result) =
            Currency.unwrap(currency).staticcall{gas: AUTH_PROBE_GAS}(abi.encodeCall(IBorgAuthACL.AUTH, ()));
        if (!success || result.length < 32) return false;
        BorgAuth companyAuth = abi.decode(result, (BorgAuth));
        companyAuth.onlyRole(companyAuth.OWNER_ROLE(), msg.sender);
        return true;
    }

    // ========================
    // Fees
    // ========================

    /// @notice Switches MetaLeX's half of the fee off for all new swaps in all pools of this hook, permanently.
    ///         The company's half does not change. Fees that are already collected stay payable to both.
    function switchOffMetalexFee() external {
        AUTH.onlyRole(AUTH.ADMIN_ROLE(), msg.sender);
        if (metalexFeeSwitchedOff) revert MetalexFeeAlreadySwitchedOff();
        metalexFeeSwitchedOff = true;
        emit MetalexFeeSwitchedOff(msg.sender);
    }

    /// @notice Pays a pool's collected issuer fees in one currency to the issuer recipient. Anyone can call it.
    function payIssuer(PoolId id, Currency currency) external returns (uint256 amount) {
        amount = accruedFees[id][currency].issuer;
        accruedFees[id][currency].issuer = 0;
        _pay(id, currency, issuerRecipient[id], amount);
    }

    /// @notice Pays a pool's collected MetaLeX fees in one currency to the MetaLeX recipient. Anyone can call it.
    function payMetalex(PoolId id, Currency currency) external returns (uint256 amount) {
        amount = accruedFees[id][currency].metalex;
        accruedFees[id][currency].metalex = 0;
        _pay(id, currency, metalexRecipient, amount);
    }

    function _pay(PoolId id, Currency currency, address recipient, uint256 amount) private {
        if (amount == 0) revert NothingToPay();
        emit FeesPaid(id, currency, recipient, amount);
        poolManager.unlock(abi.encode(currency, recipient, amount));
    }

    /// @dev The PoolManager calls this only for an `unlock` that this contract started, so only from `_pay`.
    function unlockCallback(bytes calldata data) external override onlyPoolManager returns (bytes memory) {
        (Currency currency, address recipient, uint256 amount) = abi.decode(data, (Currency, address, uint256));
        poolManager.burn(address(this), currency.toId(), amount);
        poolManager.take(currency, recipient, amount);
        return "";
    }

    // ========================
    // Hook callbacks
    // ========================

    function _beforeInitialize(address, PoolKey calldata key, uint160) internal view override returns (bytes4) {
        if (issuerRecipient[key.toId()] == address(0)) revert PoolNotRegistered();
        return this.beforeInitialize.selector;
    }

    function _afterSwap(address, PoolKey calldata key, SwapParams calldata params, BalanceDelta delta, bytes calldata)
        internal
        override
        returns (bytes4, int128)
    {
        bool exactInput = params.amountSpecified < 0;
        (Currency currency, int256 signedAmount) = exactInput == params.zeroForOne
            ? (key.currency1, int256(delta.amount1()))
            : (key.currency0, int256(delta.amount0()));
        uint256 amount = uint256(signedAmount < 0 ? -signedAmount : signedAmount);
        if (amount == 0) return (this.afterSwap.selector, 0);

        uint256 fee = (amount * FEE_BPS + BPS_DENOMINATOR - 1) / BPS_DENOMINATOR;
        // An odd base unit goes to the issuer.
        uint256 metalexAmount = fee / 2;
        uint256 issuerAmount = fee - metalexAmount;
        if (metalexFeeSwitchedOff) {
            // The trader keeps MetaLeX's half. The issuer's half is the same as before.
            metalexAmount = 0;
            fee = issuerAmount;
        }

        PoolId id = key.toId();
        AccruedFees storage accrued = accruedFees[id][currency];
        accrued.metalex += metalexAmount.toUint128();
        accrued.issuer += issuerAmount.toUint128();
        emit FeesAccrued(id, currency, metalexAmount, issuerAmount);

        poolManager.mint(address(this), currency.toId(), fee);
        return (this.afterSwap.selector, fee.toInt128());
    }
}
