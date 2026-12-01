// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {SwapParams, ModifyLiquidityParams} from "v4-core/types/PoolOperation.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {Currency, CurrencyLibrary} from "v4-core/types/Currency.sol";
import {BeforeSwapDelta, BeforeSwapDeltaLibrary} from "v4-core/types/BeforeSwapDelta.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {LPFeeLibrary} from "v4-core/libraries/LPFeeLibrary.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {FixedPoint96} from "v4-core/libraries/FixedPoint96.sol";
import {IUnlockCallback} from "v4-core/interfaces/callback/IUnlockCallback.sol";
import {IERC20Minimal} from "v4-core/interfaces/external/IERC20Minimal.sol";

import {OffsetDelta} from "./libraries/OffsetDelta.sol";
import {BeliefState} from "./libraries/BeliefState.sol";
import {KappaLib} from "./libraries/KappaLib.sol";
import {DepthLib} from "./libraries/DepthLib.sol";
import {Q64x64} from "./libraries/Q64x64.sol";
import {HorizonVariance} from "./libraries/HorizonVariance.sol";
import {FlowVariance} from "./libraries/FlowVariance.sol";
import {VarianceRatio, ControllerParams} from "./libraries/VarianceRatio.sol";
import {PoolStateLib, PoolState, PoolStateAux} from "./libraries/PoolStateLib.sol";
import {VaneConfig, VaneConfigLib} from "./config/VaneConfig.sol";

interface IDecimals {
    function decimals() external view returns (uint8);
}

/// Implements only the IHooks callbacks its address flags enable: the PoolManager calls a
/// callback only when its permission bit is set, so the others would be dead code, and the
/// contract has no bytes to spare under the 24,576-byte limit.
contract VaneHook is IUnlockCallback {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    error Vane__NotPoolManager();
    error Vane__PoolNotAllowlisted();
    error Vane__NotOwner();
    error Vane__OwnerIsZero();
    error Vane__RecipientIsZero();
    /// The owner's funding transfer delivered less than it claimed (a fee-on-transfer or
    /// rebasing token), or the token reported failure, or it has no code.
    error Vane__FundingShortfall();
    error Vane__TokenTransferFailed();
    error Vane__NativeValueMismatch();

    error Vane__ReserveTargetOutOfRange();
    error Vane__CurrencyNotInPool();

    /// The payout bound and the payout haircut are both priced from `key.fee`. For a
    /// dynamic-fee pool that field is a flag, not a fee — 0x800000, read as 838% — while
    /// the fee actually charged is whatever was last set, and this hook never sets one.
    error Vane__DynamicFeeUnsupported();

    /// v4 expresses swap fees in hundredths of a basis point, so this is the denominator
    /// that turns a PoolKey fee into a fraction of price.
    uint256 private constant FEE_DENOMINATOR = 1_000_000;

    /// v4's ceiling on the protocol fee, in the same pips: 0.1%.
    uint256 private constant MAX_PROTOCOL_FEE = 1000;

    uint256 private constant ONE_X64_U = uint256(1) << 64;
    error Vane__UnexpectedNativeValue();

    event BeliefUpdated(PoolId indexed poolId, int256 deltaX64, uint256 kappaX64, uint256 varianceRatioX32);

    event OwnershipTransferStarted(address indexed previousOwner, address indexed newOwner);
    event OwnershipTransferred(address indexed previousOwner, address indexed newOwner);

    event PoolAllowed(PoolId indexed poolId, uint64 flowUnit);
    event PoolDisallowed(PoolId indexed poolId);

    event ReserveFunded(Currency indexed currency, uint256 amount, address indexed from);
    event ReserveWithdrawn(Currency indexed currency, uint256 amount, address indexed to);

    event FlowEstimateSaturated(PoolId indexed id, uint64 flowVar, uint64 flowUnit);

    event SaturationCleared(PoolId indexed id, uint64 flowUnit);

    /// A swap moved real notional that measured as zero flow. Emitted once per pool, on
    /// the transition, because the condition is persistent rather than per-swap: it means
    /// `flowUnit` is too large for this currency's decimals and the gain cannot turn on
    /// until an operator re-allowlists the pool with a smaller one.
    event FlowUnmeasurable(PoolId indexed id, uint64 flowUnit);

    event ReserveTargetSet(PoolId indexed id, Currency indexed currency, uint256 target);

    event PayoutTruncated(PoolId indexed id, Currency indexed currency, uint256 owed, uint256 available);

    event BeliefScaled(PoolId indexed poolId, uint256 scaleNumerator, uint256 scaleDenominator);

    uint8 private constant FUND = 0;
    uint8 private constant WITHDRAW = 1;

    IPoolManager public immutable POOL_MANAGER;

    address public owner;
    address public pendingOwner;

    uint64 private immutable THETA_X64;
    uint64 private immutable VAR_LAMBDA_X32;
    uint64 private immutable FLOW_LAMBDA_X32;
    uint16 private immutable HORIZON_K;
    uint64 private immutable CONTROLLER_GAIN_X32;
    uint64 private immutable CONTROLLER_LEAK_X32;
    uint64 private immutable CONTROLLER_DEADBAND_X32;
    uint64 private immutable KAPPA_MAX_X64;
    uint64 private immutable DELTA_MAX_X64;
    uint64 private immutable DELTA_DUST_X64;
    int24 private immutable MAX_TICK_DELTA;
    uint64 private immutable FLOW_UNIT;
    uint128 private immutable RESERVE_TARGET_DEFAULT;
    uint64 private immutable GAIN_SCALE_X32;

    mapping(PoolId => bytes32) internal _state;

    mapping(PoolId => bytes32) internal _aux;

    /// Per-pool settings, in one slot because the swap path reads them together: every swap
    /// reads the flow unit, every swap that walks a belief reads the allowlist, and every
    /// payout reads the reserve target. As three mappings that was three cold reads.
    struct PoolSettings {
        /// Wei of currency1 per flow unit; zero means the configured default.
        uint64 flowUnit;
        bool allowlisted;
        /// Liquidity at the last horizon checkpoint; zero until the first one. See
        /// `_manipulationResistantLiquidity`.
        uint128 checkpointLiquidity;
        /// Reserve targets for currency0 and currency1 payouts, compressed; zero means the
        /// configured default. See `_packTarget`.
        uint24 target0;
        uint24 target1;
    }

    mapping(PoolId => PoolSettings) internal _settings;

    /// Weight of each opening tick in the average, as a right shift: 1/64. A false price has
    /// to survive about 44 consecutive block boundaries to move the average halfway to it.
    uint8 private constant OPEN_TICK_AVG_SHIFT = 6;

    /// The most one opening can pull the average, in eighths of a tick: four times
    /// `maxTickDelta`, so one boundary moves it at most 125 ticks at the shipped 2,000. At one
    /// times, a trend faster than about 0.3% a block outran the average, and collections from
    /// honest buyers were sized at a price further and further behind, up to the 2% cap.
    int256 private immutable OPEN_FOLD_CLAMP_EIGHTHS;
    int256 private constant OPEN_FOLD_CLAMP_MULTIPLE = 4;

    modifier onlyPoolManager() {
        if (msg.sender != address(POOL_MANAGER)) revert Vane__NotPoolManager();
        _;
    }

    modifier onlyOwner() {
        if (msg.sender != owner) revert Vane__NotOwner();
        _;
    }

    constructor(IPoolManager manager, VaneConfig memory vaneConfig, address owner_) {
        VaneConfigLib.validate(vaneConfig);
        if (owner_ == address(0)) revert Vane__OwnerIsZero();

        // v4 decides which callbacks to make from the low bits of this contract's address,
        // and nothing else checks them. Deployed at an address without BEFORE_SWAP, the
        // block rollover would simply never run: no estimate, no gain, no belief, and the
        // conversion reference frozen at the pool's initial tick. That is a silent failure
        // on the scale of the whole mechanism, so a mis-mined address must not deploy.
        Hooks.validateHookPermissions(
            IHooks(address(this)),
            Hooks.Permissions({
                beforeInitialize: true,
                afterInitialize: true,
                beforeAddLiquidity: true,
                afterAddLiquidity: false,
                beforeRemoveLiquidity: false,
                afterRemoveLiquidity: false,
                beforeSwap: true,
                afterSwap: true,
                beforeDonate: false,
                afterDonate: false,
                beforeSwapReturnDelta: false,
                afterSwapReturnDelta: true,
                afterAddLiquidityReturnDelta: false,
                afterRemoveLiquidityReturnDelta: false
            })
        );

        POOL_MANAGER = manager;
        owner = owner_;
        emit OwnershipTransferred(address(0), owner_);

        THETA_X64 = vaneConfig.thetaX64;
        VAR_LAMBDA_X32 = vaneConfig.varLambdaX32;
        FLOW_LAMBDA_X32 = vaneConfig.flowLambdaX32;
        HORIZON_K = vaneConfig.horizonK;
        CONTROLLER_GAIN_X32 = vaneConfig.controllerGainX32;
        CONTROLLER_LEAK_X32 = vaneConfig.controllerLeakX32;
        CONTROLLER_DEADBAND_X32 = vaneConfig.controllerDeadbandX32;
        KAPPA_MAX_X64 = vaneConfig.kappaMaxX64;
        DELTA_MAX_X64 = vaneConfig.deltaMaxX64;
        DELTA_DUST_X64 = vaneConfig.deltaDustX64;
        MAX_TICK_DELTA = vaneConfig.maxTickDelta;
        OPEN_FOLD_CLAMP_EIGHTHS = int256(vaneConfig.maxTickDelta) * 8 * OPEN_FOLD_CLAMP_MULTIPLE;
        FLOW_UNIT = vaneConfig.flowUnit;
        RESERVE_TARGET_DEFAULT = vaneConfig.reserveTargetDefault;
        GAIN_SCALE_X32 = vaneConfig.gainScaleX32;
    }

    function transferOwnership(address newOwner) external onlyOwner {
        pendingOwner = newOwner;
        emit OwnershipTransferStarted(owner, newOwner);
    }

    function acceptOwnership() external {
        if (msg.sender == address(0) || msg.sender != pendingOwner) revert Vane__NotOwner();
        emit OwnershipTransferred(owner, msg.sender);
        owner = msg.sender;
        pendingOwner = address(0);
    }

    /// Allowlists a pool at the currently configured flow unit.
    ///
    /// Both overloads route through one implementation deliberately. They previously
    /// diverged: only the two-argument form recorded a flow unit and cleared a saturated
    /// estimate, so an operator re-allowlisting a pool through this one left it
    /// permanently disabled with nothing to indicate why.
    function allowPool(PoolKey calldata key) external onlyOwner {
        _allowPool(key, flowUnitOf(key.toId()));
    }

    /// Allowlists a pool and sizes its flow unit.
    ///
    /// `poolFlowUnit` is wei of `currency1` per flow unit. It is the divisor for every
    /// flow measurement, so it sets where the variance accumulator saturates: net
    /// per-block flow above `2^32 * poolFlowUnit` wei overflows the estimator and the
    /// gain is then held at zero until an operator re-allowlists with a larger value.
    function allowPool(PoolKey calldata key, uint64 poolFlowUnit) external onlyOwner {
        VaneConfigLib.validateFlowUnit(poolFlowUnit);
        _allowPool(key, poolFlowUnit);
    }

    function _allowPool(PoolKey calldata key, uint64 poolFlowUnit) private {
        PoolId id = key.toId();
        PoolSettings storage settings = _settings[id];
        // The default reserve target is stated for an 18-decimal currency. Applied as raw wei
        // to any other, it was 10^14 tokens of a 6-decimal one, so every USDC or USDT payout
        // was scaled to nothing while collections in it ran at full size. An unset target is
        // now taken from the currency's own decimals when the pool is allowlisted.
        if (settings.target0 == 0) settings.target0 = _defaultTargetFor(key.currency0);
        if (settings.target1 == 0) settings.target1 = _defaultTargetFor(key.currency1);
        // The gain is belief per flow unit and the flow variance is in flow units squared,
        // so both are in the old unit's terms. Kept verbatim across a change of unit, a gain
        // formed at 1e12 was applied to flow measured in units a thousand times smaller and
        // charged traders a thousand times as much per wei, with nothing in the market
        // changed. Both are converted to the new unit instead, which preserves the per-wei
        // gain and noise exactly. Zeroing them would not: an EWMA restarted from zero reads
        // the noise low for hundreds of blocks, and a low noise is a high gain.
        uint64 oldUnit = flowUnitOf(id);
        bool unitChanged = oldUnit != poolFlowUnit;
        // Only a pool coming back from `disallowPool`, or new, starts from no belief. Resetting
        // an allowlisted pool's belief was an instant owner lever on the next swap: a seller
        // quoted a payout for walking the belief back was charged for walking it from zero.
        bool fresh = !settings.allowlisted;
        settings.allowlisted = true;
        settings.flowUnit = poolFlowUnit;
        emit PoolAllowed(id, poolFlowUnit);

        // Re-allowlisting is how an operator corrects a flow unit that was too small for
        // the pool's real flow, so it is also the point at which a saturated estimate is
        // allowed to start over. Nothing else clears the flag: the gain stays off until
        // somebody fixes the cause.
        // disallowPool stops payouts but not accumulation: _advanceBlock and _stepHorizon
        // run regardless of the allowlist, so a belief keeps forming while the hook is
        // meant to be switched off. Re-allowlisting would otherwise re-arm it instantly at
        // full size, so the belief is discarded here along with any saturated estimate.
        PoolState memory st = PoolStateLib.unpackState(_state[id]);
        bool wasSaturated = st.saturated;
        bool rescaleVariance = unitChanged && !wasSaturated && st.flowVarUnitsSq != 0;
        if (wasSaturated || rescaleVariance || st.flowUnmeasurable || st.subUnitSwap || (fresh && st.deltaX64 != 0)) {
            st.saturated = false;
            // Cleared because re-allowlisting is how an operator corrects the flow unit
            // that caused it; if the new one is still too large it is raised again at the
            // next checkpoint.
            st.flowUnmeasurable = false;
            st.subUnitSwap = false;
            if (fresh) st.deltaX64 = 0;
            if (wasSaturated) st.flowVarUnitsSq = 0;
            // Rounded down, and saturating: a variance that no longer fits means the new
            // unit is too small for the pool's flow, and the saturation gate then holds the
            // gain at zero at the next checkpoint, as it would for a pool born that way.
            if (rescaleVariance) {
                uint256 v = FullMath.mulDiv(
                    uint256(st.flowVarUnitsSq), uint256(oldUnit) * oldUnit, uint256(poolFlowUnit) * poolFlowUnit
                );
                st.flowVarUnitsSq = v >= type(uint64).max ? type(uint64).max : uint64(v);
            }
            _state[id] = PoolStateLib.packState(st);
            if (wasSaturated) emit SaturationCleared(id, poolFlowUnit);
        }

        // The belief a swap is priced at is the stored belief PLUS the gain times the flow
        // accumulated so far this block, so zeroing the stored belief alone does not
        // re-arm the pool from nothing. Flow pushed while the pool was disallowed costs
        // nothing, because a disallowed pool prices no offset; left in the accumulator it
        // would still be paid out to whoever reverses it after this call lands. That is a
        // sandwich on the operator's own transaction. The price is one partial per-block
        // flow sample, once per allowlisting.
        PoolStateAux memory ax = PoolStateLib.unpackAux(_aux[id], st.lastBlock);
        if (
            ((fresh || unitChanged) && (ax.flowAccum != 0 || ax.envHiQ != 0 || ax.envLoQ != 0))
                || (unitChanged && ax.kappaX64 != 0)
        ) {
            ax.flowAccum = 0;
            ax.envHiQ = 0;
            ax.envLoQ = 0;
            if (unitChanged) {
                // Belief per new unit = belief per old unit * new/old, rounded down and held
                // at the per-unit cap.
                uint256 k = (uint256(ax.kappaX64) * poolFlowUnit) / oldUnit;
                ax.kappaX64 = k > KAPPA_MAX_X64 ? KAPPA_MAX_X64 : uint64(k);
            }
            _aux[id] = PoolStateLib.packAux(ax, st.lastBlock);
        }
    }

    function disallowPool(PoolKey calldata key) external onlyOwner {
        PoolId id = key.toId();
        _settings[id].allowlisted = false;
        emit PoolDisallowed(id);
    }

    function allowlisted(PoolId id) external view returns (bool) {
        return _settings[id].allowlisted;
    }

    function flowUnitOf(PoolId id) public view returns (uint64) {
        uint64 unit = _settings[id].flowUnit;
        return unit == 0 ? FLOW_UNIT : unit;
    }

    /// Collateralises the hook so it can pay out beliefs. Operator-only, deliberately.
    ///
    /// This was permissionless, which made the reserve a trap for anyone but the owner.
    /// `withdrawReserve` is owner-only, takes an arbitrary amount and an arbitrary
    /// recipient, and there is no per-funder ledger anywhere — `reserveOf` is one pooled
    /// number per currency. So a third party who collateralised the hook had no claim on
    /// what they put in and no way to take it back: their capital was a donation, and
    /// nothing in the interface said so.
    ///
    /// Restricting funding to the owner makes the trust model match the withdrawal
    /// semantics that already existed: the reserve is operator capital. Supporting genuine
    /// third-party funding would need a per-funder ledger and a pro-rata withdrawal path,
    /// which is a feature rather than a fix, and is not what this function was.
    function fundReserve(Currency currency, uint256 amount) external payable onlyOwner {
        if (CurrencyLibrary.isAddressZero(currency)) {
            if (msg.value != amount) revert Vane__NativeValueMismatch();
        } else if (msg.value != 0) {
            revert Vane__UnexpectedNativeValue();
        }

        emit ReserveFunded(currency, amount, msg.sender);
        POOL_MANAGER.unlock(abi.encode(FUND, msg.sender, currency, amount));
    }

    function unlockCallback(bytes calldata data) external override returns (bytes memory) {
        if (msg.sender != address(POOL_MANAGER)) revert Vane__NotPoolManager();

        (uint8 action, address counterparty, Currency currency, uint256 amount) =
            abi.decode(data, (uint8, address, Currency, uint256));

        if (action == FUND) {
            // Inlined rather than routed through v4-core's test `CurrencySettler`, whose
            // `transferFrom` decodes a bool: a token that returns nothing (USDT) reverted on
            // every funding, and one that returns `false` was funded and then could never be
            // withdrawn, because the manager's own transfer out rejects it.
            uint256 received;
            if (CurrencyLibrary.isAddressZero(currency)) {
                received = POOL_MANAGER.settle{value: amount}();
            } else {
                POOL_MANAGER.sync(currency);
                _safeTransferFrom(Currency.unwrap(currency), counterparty, address(POOL_MANAGER), amount);
                received = POOL_MANAGER.settle();
            }
            if (received != amount) revert Vane__FundingShortfall();
            POOL_MANAGER.mint(address(this), currency.toId(), amount);
        } else {
            POOL_MANAGER.burn(address(this), currency.toId(), amount);
            POOL_MANAGER.take(currency, counterparty, amount);
        }

        return "";
    }

    function withdrawReserve(Currency currency, uint256 amount, address recipient) external onlyOwner {
        // The hook holds no token balance it can move and the manager credits nobody for a
        // surplus, so either address strands the withdrawal for good.
        if (recipient == address(0) || recipient == address(this) || recipient == address(POOL_MANAGER)) {
            revert Vane__RecipientIsZero();
        }
        emit ReserveWithdrawn(currency, amount, recipient);
        POOL_MANAGER.unlock(abi.encode(WITHDRAW, recipient, currency, amount));
    }

    /// Sets the reserve level below which beliefs are scaled down for this currency.
    ///
    /// Bounded to uint128 to match the type of the configured default. The scaling in
    /// BeliefState.scaleForReserve multiplies the belief by the reserve before dividing,
    /// so an unbounded target admits both a checked-multiply revert inside afterSwap and,
    /// above 2^255, an int256 cast that reinterprets the target as negative and inverts
    /// the payout direction. Zero is rejected rather than silently meaning "use the
    /// default", which is what targetFor would otherwise do with it.
    ///
    /// Set per pool rather than per currency, so the payout path reads it from the slot it
    /// already holds for the flow unit and allowlist instead of a mapping of its own: a cold
    /// read that cost 2,200 gas on every payout. Stored compressed and rounded UP, so the
    /// effective target is never below the one asked for, and reported by the event.
    function setReserveTarget(PoolKey calldata key, Currency currency, uint256 target) external onlyOwner {
        if (target == 0 || target > type(uint128).max) revert Vane__ReserveTargetOutOfRange();
        PoolId id = key.toId();
        PoolSettings storage settings = _settings[id];
        uint24 packed = _packTarget(target);
        if (Currency.unwrap(currency) == Currency.unwrap(key.currency0)) settings.target0 = packed;
        else if (Currency.unwrap(currency) == Currency.unwrap(key.currency1)) settings.target1 = packed;
        else revert Vane__CurrencyNotInPool();
        emit ReserveTargetSet(id, currency, _unpackTarget(packed));
    }

    function reserveOf(Currency currency) public view returns (uint256) {
        return POOL_MANAGER.balanceOf(address(this), currency.toId());
    }

    function targetFor(PoolKey calldata key, Currency currency) external view returns (uint256) {
        PoolSettings storage settings = _settings[key.toId()];
        if (Currency.unwrap(currency) == Currency.unwrap(key.currency0)) return _targetOf(settings.target0);
        if (Currency.unwrap(currency) == Currency.unwrap(key.currency1)) return _targetOf(settings.target1);
        revert Vane__CurrencyNotInPool();
    }

    /// The configured default, rescaled from 18 decimals to the currency's own. Zero, which
    /// reads as the default itself, for native ETH, an 18-decimal token, or a token whose
    /// `decimals` cannot be read.
    function _defaultTargetFor(Currency currency) private view returns (uint24) {
        if (CurrencyLibrary.isAddressZero(currency)) return 0;
        // A plain staticcall: a `decimals()` that reverts, returns nothing or returns a word
        // that is not a uint8 leaves the default in place, rather than reverting `allowPool`.
        bytes memory call = abi.encodeWithSelector(IDecimals.decimals.selector);
        // slither-disable-next-line low-level-calls
        (bool ok, bytes memory ret) = Currency.unwrap(currency).staticcall(call);
        if (!ok || ret.length != 32) return 0;
        uint256 dec = abi.decode(ret, (uint256));
        if (dec == 18 || dec > 255) return 0;
        uint256 scaled = FullMath.mulDiv(uint256(RESERVE_TARGET_DEFAULT), 10 ** (dec > 38 ? 38 : dec), 1e18);
        if (scaled == 0) scaled = 1;
        if (scaled > type(uint128).max) scaled = type(uint128).max;
        return _packTarget(scaled);
    }

    function _targetOf(uint24 packed) private view returns (uint256) {
        return packed == 0 ? uint256(RESERVE_TARGET_DEFAULT) : _unpackTarget(packed);
    }

    /// A target as a 24-bit float: a 7-bit exponent over a 17-bit mantissa, rounded up. That
    /// is within one part in 65,536 of the target asked for, and covers every uint128.
    function _packTarget(uint256 target) private pure returns (uint24) {
        uint256 exponent;
        uint256 mantissa = target;
        while (mantissa >= 1 << 17) {
            // Round up: carry any bit shifted out.
            mantissa = (mantissa >> 1) + (mantissa & 1);
            exponent++;
        }
        return uint24((exponent << 17) | mantissa);
    }

    function _unpackTarget(uint24 packed) private pure returns (uint256) {
        return uint256(packed & 0x1FFFF) << (packed >> 17);
    }

    function beliefOf(PoolId id) external view returns (int256) {
        return PoolStateLib.unpackState(_state[id]).deltaX64;
    }

    /// The slow average of opening ticks that currency0 conversions are bounded against,
    /// in eighths of a tick.

    function openTickAverageOf(PoolId id) external view returns (int256) {
        return int256(PoolStateLib.unpackAux(_aux[id], 0).openTickAvgEighths);
    }

    function kappaOf(PoolId id) external view returns (uint256) {
        return PoolStateLib.unpackAux(_aux[id], 0).kappaX64;
    }

    function config() external view returns (VaneConfig memory) {
        return VaneConfig({
            thetaX64: THETA_X64,
            varLambdaX32: VAR_LAMBDA_X32,
            flowLambdaX32: FLOW_LAMBDA_X32,
            horizonK: HORIZON_K,
            controllerGainX32: CONTROLLER_GAIN_X32,
            controllerLeakX32: CONTROLLER_LEAK_X32,
            controllerDeadbandX32: CONTROLLER_DEADBAND_X32,
            kappaMaxX64: KAPPA_MAX_X64,
            deltaMaxX64: DELTA_MAX_X64,
            deltaDustX64: DELTA_DUST_X64,
            maxTickDelta: MAX_TICK_DELTA,
            flowUnit: FLOW_UNIT,
            reserveTargetDefault: RESERVE_TARGET_DEFAULT,
            gainScaleX32: GAIN_SCALE_X32
        });
    }

    function poolState(PoolId id) external view returns (PoolState memory) {
        return PoolStateLib.unpackState(_state[id]);
    }

    function poolStateAux(PoolId id) external view returns (PoolStateAux memory) {
        return PoolStateLib.unpackAux(_aux[id], PoolStateLib.lastBlockOf(_state[id]));
    }

    /// Only the owner initializes. The allowlist chose which keys may exist but not who
    /// created them or at what price, and `allowPool` and `initialize` are separate
    /// transactions: anyone watching could initialize the key first, at any price, which
    /// spent the key and seeded the opening average far from the market.
    function beforeInitialize(address sender, PoolKey calldata key, uint160)
        external
        view
        onlyPoolManager
        returns (bytes4)
    {
        if (sender != owner) revert Vane__NotOwner();
        if (!_settings[key.toId()].allowlisted) revert Vane__PoolNotAllowlisted();
        if (LPFeeLibrary.isDynamicFee(key.fee)) revert Vane__DynamicFeeUnsupported();
        return IHooks.beforeInitialize.selector;
    }

    function afterInitialize(address, PoolKey calldata key, uint160, int24 tick)
        external
        onlyPoolManager
        returns (bytes4)
    {
        PoolId id = key.toId();

        PoolState memory s;
        s.lastTick = tick;
        s.lastBlock = uint32(block.number);
        _state[id] = PoolStateLib.packState(s);

        PoolStateAux memory a;
        a.checkpointTick = tick;
        a.checkpointBlock = uint32(block.number);
        // Seeded at the initial price, so the average starts where the pool does rather
        // than at tick zero. A tick is at most 887,272 in magnitude, so in eighths it fits
        // an int24 with room to spare.
        a.openTickAvgEighths = tick * 8;
        _aux[id] = PoolStateLib.packAux(a, uint32(block.number));

        return IHooks.afterInitialize.selector;
    }

    /// Rolls the pool into a new block before the block's first swap executes.
    ///
    /// The rollover used to run in afterSwap, after the block's first swap had already
    /// moved the price. That had two costs. The first swap's flow was folded into the
    /// PREVIOUS block's sample, so the measurement windows straddled blocks. And the only
    /// price the hook could record as "where this block started" was one that the block's
    /// own first swap had chosen — which is to say, one the first trader in a block could
    /// set to anything, trade against, and then put back, all in one transaction.
    ///
    /// Running here, the tick read is the price the previous block ended at. Nothing in the
    /// current block can move it, and it is what currency0 offsets are converted at for the
    /// rest of the block. See `_offsetAmount`.
    function beforeSwap(address, PoolKey calldata key, SwapParams calldata params, bytes calldata)
        external
        onlyPoolManager
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        PoolId id = key.toId();
        bytes32 word = _state[id];
        if (uint32(block.number) != PoolStateLib.lastBlockOf(word)) {
            PoolState memory s = PoolStateLib.unpackState(word);
            PoolStateAux memory a = PoolStateLib.unpackAux(_aux[id], s.lastBlock);
            _advanceBlock(id, s, a, params.zeroForOne);
            _state[id] = PoolStateLib.packState(s);
            _aux[id] = PoolStateLib.packAux(a, s.lastBlock);
        }
        return (IHooks.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, 0);
    }

    function afterSwap(address, PoolKey calldata key, SwapParams calldata params, BalanceDelta delta, bytes calldata)
        external
        onlyPoolManager
        returns (bytes4, int128)
    {
        return (IHooks.afterSwap.selector, _recordSwap(key, params, delta));
    }

    /// The most net flow in a block, in flow units, that the belief walk prices: 2^32, where
    /// the flow variance saturates. Beyond it the estimator has stopped measuring and the
    /// gain is withheld at the next checkpoint, so flow there is unmeasured, and unmeasured
    /// flow now walks nothing and pays nothing. That bounds what one block can be worth to
    /// anyone, at a scale the operator sets through the flow unit: a harvest that used to be
    /// priced on 199,000 ether of JIT-backed flow is priced on 4,295 at the default unit.
    int256 private constant PRICED_FLOW_BOUND = int256(1) << 32;

    function _priced(int64 accum) private pure returns (int256 v) {
        v = int256(accum);
        // One unsigned comparison for the common case: v + B lies in [0, 2B] exactly when
        // |v| <= B. An int64 plus 2^32 cannot overflow.
        unchecked {
            if (uint256(v + PRICED_FLOW_BOUND) > uint256(2 * PRICED_FLOW_BOUND)) {
                v = v > 0 ? PRICED_FLOW_BOUND : -PRICED_FLOW_BOUND;
            }
        }
    }

    /// One swap's walk of the belief: the unclamped belief before and after its own flow,
    /// that flow in wei of currency1, and the tick the block opened at.
    struct Walk {
        int256 x0;
        int256 x1;
        uint256 walkedWei;
        int24 refTick;
        int24 refAvgEighths;
        /// Share of the walk the swap paid for, in X64: all of it unless the take was capped.
        uint256 creditX64;
        /// Whether the hook has collected currency0, or currency1, earlier in this block. Read
        /// and updated by `_applyOffset`.
        bool took0;
        bool took1;
        /// The swap's unspecified currency, which the offset settles in, is currency0.
        bool in0;
        /// The priced accumulator before and after this swap's flow, in flow units.
        int256 p0;
        int256 p1;
        /// The range this block's priced flow has already walked, in flow units; see
        /// `PoolStateAux.envHiQ`. Always contains `p0`.
        int256 envLo;
        int256 envHi;
        /// Where on the walk a capped collection's credit is measured from: `p0`, or the
        /// point the belief crossed zero when the swap's walk crossed it.
        int256 creditFrom;
        /// The hook's claim balance in the settlement currency, read only when it pays.
        uint256 reserve;
    }

    /// One part of a swap's walk: the belief and the priced accumulator at each end, and
    /// the flow between them in wei of currency1.
    struct Segment {
        int256 xa;
        int256 xb;
        int256 pa;
        int256 pb;
        uint256 walkedWei;
        /// The average belief along the segment, clamped at deltaMax.
        int256 d;
    }

    function _recordSwap(PoolKey calldata key, SwapParams calldata params, BalanceDelta delta)
        private
        returns (int128 hookDeltaUnspecified)
    {
        PoolId id = key.toId();
        PoolState memory s = PoolStateLib.unpackState(_state[id]);
        PoolStateAux memory a = PoolStateLib.unpackAux(_aux[id], s.lastBlock);

        uint64 unit = flowUnitOf(id);
        bool stateChanged;
        int64 accumBefore = a.flowAccum;
        {
            int256 magnitude1 = int256(Q64x64.abs(int256(delta.amount1())));
            int256 signedNotional = params.zeroForOne ? -magnitude1 : magnitude1;
            int256 flowUnits = FlowVariance.toFlowUnits(signedNotional, unit);
            // Flow against liquidity this transaction added is the trader's own: only the share
            // the resident liquidity absorbed is measured.
            uint256 added = _jitLiquidity(id);
            if (flowUnits != 0 && added != 0) {
                uint256 total = POOL_MANAGER.getLiquidity(id);
                // resident > 0 implies total > 0.
                uint256 share = added >= total ? 0 : FullMath.mulDiv(Q64x64.abs(flowUnits), total - added, total);
                flowUnits = flowUnits < 0 ? -int256(share) : int256(share);
            }

            // The mirror image of saturation, and the only failure mode in this contract
            // that was entirely silent. `flowUnit` is wei per flow unit, so its correct
            // magnitude depends on the currency's decimals — which nothing here knows. At
            // the shipped default of 1e12 a six-decimal quote token needs a swap of a
            // million tokens before this division returns anything but zero, so the flow
            // variance stays at zero, the noise scale stays at zero, lambda* stays at zero
            // and the gain never turns on. Nothing reverted, nothing was clamped, and no
            // event fired: the mechanism simply did nothing, for a reason no observer
            // could see. Recording it does not change the arithmetic, it makes the
            // condition diagnosable.
            // Only noted here, and diagnosed at the checkpoint: a dust swap on a pool whose
            // ordinary flow measures fine used to raise the alarm on its own.
            if (flowUnits == 0 && magnitude1 != 0 && !s.subUnitSwap) {
                s.subUnitSwap = true;
                stateChanged = true;
            }

            (int64 nextAccum, bool accumSaturated) = FlowVariance.accumulateChecked(a.flowAccum, flowUnits);
            a.flowAccum = nextAccum;
            if (accumSaturated && !s.saturated) {
                s.saturated = true;
                stateChanged = true;
            }
        }

        // With no belief and no gain the walk is identically zero and there is nothing to
        // price. That is the state almost every pool is in — the replay simulator finds the
        // gain at zero outside strongly trending regimes — so it skips the walk entirely.
        if (s.deltaX64 != 0 || a.kappaX64 != 0) {
            // The belief before and after this swap's own flow. The swap is priced along
            // that segment rather than at the stored belief, so it pays for the belief it
            // creates and is paid only for belief it removes. The walked flow is read back
            // from the accumulator rather than taken from `flowUnits`, so that a clamped
            // accumulator prices exactly the segment the belief actually moved along.
            //
            // Unchecked because every term is bounded by its storage type: kappa is a
            // uint64 and the accumulator an int64, so each product is below 2^127, the
            // belief adds at most 2^63, and the walked flow times a uint64 unit is below
            // 2^129.
            Walk memory w;
            unchecked {
                int256 kappa = int256(uint256(a.kappaX64));
                int256 pricedBefore = _priced(accumBefore);
                int256 pricedAfter = _priced(a.flowAccum);
                w.x0 = int256(s.deltaX64) + kappa * pricedBefore;
                w.x1 = int256(s.deltaX64) + kappa * pricedAfter;
                w.walkedWei = Q64x64.abs(pricedAfter - pricedBefore) * uint256(unit);
                w.p0 = pricedBefore;
                w.p1 = pricedAfter;
                w.envHi = int256(uint256(a.envHiQ)) * PoolStateLib.ENVELOPE_QUANTUM;
                w.envLo = -int256(uint256(a.envLoQ)) * PoolStateLib.ENVELOPE_QUANTUM;
                w.creditFrom = pricedBefore;
            }
            // beforeSwap has already rolled the block, so this is the tick the previous
            // block ended at, fixed for every swap in this one.
            w.refTick = s.lastTick;
            w.refAvgEighths = a.openTickAvgEighths;
            w.creditX64 = ONE_X64_U;
            w.took0 = s.took0;
            w.took1 = s.took1;
            w.in0 = _unspecifiedIs0(params);
            hookDeltaUnspecified = _applyOffset(id, key, params, delta, w);
            if (w.took0 != s.took0 || w.took1 != s.took1) {
                s.took0 = w.took0;
                s.took1 = w.took1;
                stateChanged = true;
            }
            if (w.creditX64 < ONE_X64_U) {
                // The take was capped (see `_capTake`), so only the share of the walk that
                // was paid for moves the belief. The share is of the priced walk, and the
                // accumulator lands at the priced point that was paid for: scaling the raw
                // walk instead left a swap past the priced bound still past it, holding the
                // whole priced walk for a fraction of its price. Rounded toward zero.
                int256 landed = w.creditFrom + ((w.p1 - w.creditFrom) * int256(w.creditX64)) / int256(ONE_X64_U);
                a.flowAccum = landed == w.p0 ? accumBefore : int64(landed);
            }
            _widenEnvelope(a);
        }

        // The state word changes here only when one of its two flags is first raised, so it is
        // rewritten only then; every swap paid to repack and store an unchanged word.
        if (stateChanged) _state[id] = PoolStateLib.packState(s);
        _aux[id] = PoolStateLib.packAux(a, s.lastBlock);

        // Settled last, after every state write, in ERC-6909 claims of the swap's unspecified
        // currency.
        if (hookDeltaUnspecified != 0) {
            _settleOrTake(_unspecifiedIs0(params) ? key.currency0 : key.currency1, hookDeltaUnspecified);
        }
    }

    /// Horizon checkpoints are postponed past a swap that may be paid, but never by more
    /// than this many blocks beyond the horizon itself. See `_advanceBlock`.
    uint256 private constant MAX_CHECKPOINT_DEFERRAL_HORIZONS = 1;

    function _advanceBlock(PoolId id, PoolState memory s, PoolStateAux memory a, bool zeroForOne) private {
        (uint160 sqrtPriceX96, int24 tickNow,,) = POOL_MANAGER.getSlot0(id);

        // A block whose flow measured nothing is not a sample. Its price moved, if it moved,
        // with no measurable trade behind it: through an empty range, where a price costs
        // nothing to move, or by swaps below one flow unit, which cost nothing either. Taken
        // as samples, the first let one free excursion before a pool's first LP switch the
        // gain on in a martingale market, and the second let a stream of dust swaps decay the
        // flow and one-block variances faster than the horizon variance until the gain grew
        // without bound. The move is also taken out of the horizon, so neither estimator sees
        // it, and the block is skipped rather than recorded as zero.
        if (a.flowAccum == 0) {
            // Accumulates over every zero-flow block until the next checkpoint, so it is held
            // to twice the tick range rather than left to wrap int24; the horizon move it feeds
            // is clamped at maxTickDelta times the horizon anyway.
            int256 anchor = int256(a.checkpointTick) + int256(tickNow) - int256(s.lastTick);
            int256 limit = 2 * int256(TickMath.MAX_TICK);
            if (anchor > limit) anchor = limit;
            else if (anchor < -limit) anchor = -limit;
            a.checkpointTick = int24(anchor);
        } else {
            (uint64 nextVarOne, bool varOneSaturated) =
                HorizonVariance.updateVarOne(s.varOneX32, tickNow, s.lastTick, MAX_TICK_DELTA, VAR_LAMBDA_X32);
            s.varOneX32 = nextVarOne;
            if (varOneSaturated) s.saturated = true;
            (uint64 nextFlowVar, bool flowVarSaturated) =
                FlowVariance.updateFlowVarChecked(s.flowVarUnitsSq, a.flowAccum, FLOW_LAMBDA_X32);
            s.flowVarUnitsSq = nextFlowVar;
            if (flowVarSaturated) s.saturated = true;
        }

        // A clamped accumulator sits exactly on an int64 bound, and at that point it is no
        // longer a measurement of anything — the library says so in its own comment. Both
        // consumers below would otherwise treat the fabricated magnitude as real: it pins
        // the belief straight to its clamp through BeliefState.update, and it writes a
        // fictitious sample into the autocovariance that Route B then carries for two more
        // blocks. A flow we could not measure contributes nothing to the estimate, and the
        // belief it walked is discarded rather than kept: zero is the only value whose
        // liability cannot exceed what the window's swaps were priced at.
        int64 blockFlow = a.flowAccum;
        bool fabricated = blockFlow == FlowVariance.ACCUM_BOUND || blockFlow == -FlowVariance.ACCUM_BOUND;
        if (fabricated) {
            s.saturated = true;
            blockFlow = 0;
        }
        a.flowAccum = 0;
        a.envHiQ = 0;
        a.envLoQ = 0;

        a.openTickAvgEighths = _foldOpening(a.openTickAvgEighths, s.lastTick);

        // Commit the belief the window's swaps walked to, at the gain they were priced at,
        // and only then decay it. The order matters for the liability: decaying first and
        // adding the flow after can leave a belief LARGER in magnitude than the one the
        // last swap was priced at — a belief at +1% walked back to zero by sellers would
        // be committed at -0.05% — which is liability nobody paid for. Decaying the walked
        // value can only shrink it.
        //
        // Narrowing is safe without a checked cast, and deliberately so: this runs inside
        // afterSwap, where a revert bricks the pool permanently. The bound comes from
        // VaneConfigLib.validate rejecting deltaMaxX64 above int64.max, update clamps to
        // it, and decay is contracting.
        s.deltaX64 = fabricated
            ? int64(0)
            : int64(
                BeliefState.decay(
                    BeliefState.update(
                        s.deltaX64, int256(uint256(a.kappaX64)), _priced(blockFlow), int256(uint256(DELTA_MAX_X64))
                    ),
                    THETA_X64
                )
            );
        s.lastTick = tickNow;
        s.lastBlock = uint32(block.number);
        s.took0 = false;
        s.took1 = false;

        if (_horizonDue(a.checkpointBlock, s.deltaX64, zeroForOne)) {
            uint64 kappaBefore = a.kappaX64;
            uint256 vrX32 = _stepHorizon(id, s, a, tickNow, sqrtPriceX96);
            // A gain that falls must take the belief down with it, or the belief stops
            // walking back as fast as it was built and the reserve owes the difference.
            // At a gain of zero — which the saturation gate installs on purpose — it
            // stops walking back at all. `revise` never widens, so the cast is safe.
            s.deltaX64 = int64(BeliefState.revise(s.deltaX64, a.kappaX64, kappaBefore));

            // Emitted at checkpoints, where the gain is set, rather than every block. Between
            // them the belief moves only by the committed walk and a fixed decay, both
            // recoverable from `beliefOf`, and the per-block log cost 2,000 gas on the first
            // swap of every block — enough on its own to put a paid opening swap over budget.
            emit BeliefUpdated(id, s.deltaX64, a.kappaX64, vrX32);
        }
    }

    /// Folds the PREVIOUS block's opening tick into the average, and deliberately not this
    /// block's. The average is a reference for currency0 conversions made during this block
    /// (see `_offsetAmount`), and this block's opening price is exactly what someone
    /// controlling the boundary can choose. Folding it in let that choice move the reference
    /// it is checked against: measured at 0.00014 ether out of the reserve, against 0.138
    /// with no average. Lagged by a block, a false price has to survive two boundaries to
    /// touch the average, and at a weight of 1/64 about 44 consecutive ones to move it
    /// halfway. Rounded to nearest, so it settles within four ticks of a price that holds
    /// still; the result lies between two values that each fit, so it cannot truncate.
    ///
    /// "Halfway" bounds a fraction of the deviation, and nothing bounded the deviation:
    /// beyond the last initialised tick a price moves for free, so one opening at MAX_TICK
    /// moved the average 13,863 ticks, a factor of four in price, and a reference that far
    /// off was worth hundreds of ether. Each opening's pull is now clamped at `maxTickDelta`,
    /// the same bound the variance places on one block's tick move, so one boundary moves
    /// the average at most maxTickDelta/64 ticks, about 31 at the shipped 2,000.
    function _foldOpening(int24 avgEighths, int24 previousOpen) private view returns (int24) {
        // Unchecked: both operands are ticks in eighths, below 2^23 in magnitude.
        unchecked {
            int256 avg = int256(avgEighths);
            int256 deviation = (int256(previousOpen) * 8) - avg;
            int256 clamp = OPEN_FOLD_CLAMP_EIGHTHS;
            if (deviation > clamp) deviation = clamp;
            else if (deviation < -clamp) deviation = -clamp;
            avg += (deviation + int256(1 << (OPEN_TICK_AVG_SHIFT - 1))) >> OPEN_TICK_AVG_SHIFT;
            return int24(avg);
        }
    }

    function _stepHorizon(PoolId id, PoolState memory s, PoolStateAux memory a, int24 tickNow, uint160 sqrtPriceX96)
        private
        returns (uint256 vrX32)
    {
        uint256 elapsed = _blocksSinceCheckpoint(a.checkpointBlock);
        uint16 horizon = elapsed > type(uint16).max ? type(uint16).max : uint16(elapsed);

        {
            (uint64 nextVarK, bool varKSaturated) = HorizonVariance.updateVarK(
                a.varKX32, tickNow, a.checkpointTick, MAX_TICK_DELTA, horizon, VAR_LAMBDA_X32
            );
            a.varKX32 = nextVarK;
            if (varKSaturated) s.saturated = true;
        }
        a.checkpointTick = tickNow;
        a.checkpointBlock = uint32(block.number);

        uint256 sigmaX64 = HorizonVariance.sigmaX64(a.varKX32, horizon);
        // At full precision. Rounded down to whole flow units, the noise read up to half low on a
        // pool with little flow per block, and a low noise is a high gain.
        uint256 noiseX64 = FlowVariance.noiseScaleX64(s.flowVarUnitsSq);

        // Swaps moved currency1 but measured no flow, across a horizon in which no flow was
        // measured at all: the flow unit is too large for this currency. A dust swap on a pool
        // whose ordinary flow measures fine no longer raises it, and it clears itself.
        if (s.subUnitSwap && s.flowVarUnitsSq == 0) {
            if (!s.flowUnmeasurable) emit FlowUnmeasurable(id, flowUnitOf(id));
            s.flowUnmeasurable = true;
        } else if (s.flowVarUnitsSq != 0) {
            s.flowUnmeasurable = false;
        }
        s.subUnitSwap = false;

        uint256 depth = DepthLib.depthX64(_manipulationResistantLiquidity(id), sqrtPriceX96, flowUnitOf(id));

        // Scaled by a fixed fraction. This stood where Route B's divergence check did, and
        // reproduces what that check did in practice: it never once identified a noise scale
        // in the replay simulator, so it always applied its unidentified penalty, a quarter.
        uint256 openLoop = (KappaLib.kappaX64(depth, sigmaX64, noiseX64, KAPPA_MAX_X64) * uint256(GAIN_SCALE_X32)) >> 32;

        // A saturated flow estimate is not a small noise scale, it is an unknown one, and
        // the two enter the gain identically: the clamp caps U while sigma keeps rising,
        // so lambda* is inflated and kappa turns positive for no reason the market gave.
        // Refusing to act is the only safe reading of an overflowed measurement, and the
        // flag is sticky because the EWMA carries the corrupted level forward.
        //
        // The gain is zeroed directly rather than by zeroing the controller's anchor.
        // Setting `openLoop = 0` and falling through to VarianceRatio.step looks
        // equivalent and is not: with a zero anchor the drive term vanishes but the leak
        // term becomes rho * kappa, which removes only one percent of the gain per
        // horizon step. A saturated pool kept 99% of its gain for the next horizon and
        // half of it for 1,380 blocks — the same fail-open shape this guard exists to
        // close, just slower. Returning here also skips the variance-ratio step, which
        // would otherwise be computed from the saturated varK.
        //
        // The gate reads the CURRENT levels and is deliberately NOT sticky. The two
        // regimes are opposites: while an update overflows, the stored value UNDERSTATES
        // the true variance, so U is understated and lambda* overstated — the dangerous
        // direction. Once ordinary flow resumes, that same stored value OVERSTATES the
        // true variance, so U is overstated and lambda* understated — conservative, and
        // safe to act on. A sticky flag therefore held the pool disabled for hundreds of
        // blocks after its own justification had expired, and that was a denial of
        // mechanism an attacker could simply buy: one 43,000-ether round trip costs 258
        // ether at the 0.3% tier and switched the hook off until a human re-allowlisted
        // the pool. Reading the live level makes recovery automatic as the corrupted
        // sample washes out, while a genuine misconfiguration keeps re-saturating every
        // block and so keeps the gain off until the cause is fixed.
        if (
            FlowVariance.isSaturated(s.flowVarUnitsSq) || HorizonVariance.isSaturated(a.varKX32)
                || HorizonVariance.isSaturated(s.varOneX32)
        ) {
            // Kept as a durable record for operators and indexers, never as the gate.
            s.saturated = true;
            emit FlowEstimateSaturated(id, s.flowVarUnitsSq, flowUnitOf(id));
            a.kappaX64 = 0;
            return 0;
        }

        if (s.varOneX32 == 0) {
            // Bounded by KAPPA_MAX_X64, which is a uint64, so this cannot truncate.
            a.kappaX64 = uint64(openLoop);
            return 0;
        }

        vrX32 = HorizonVariance.varianceRatioX32(a.varKX32, s.varOneX32, horizon);

        a.kappaX64 = uint64(
            VarianceRatio.step(
                a.kappaX64,
                openLoop,
                openLoop,
                vrX32,
                ControllerParams({
                    etaX32: CONTROLLER_GAIN_X32,
                    rhoX32: CONTROLLER_LEAK_X32,
                    deadbandX32: CONTROLLER_DEADBAND_X32,
                    kappaMaxX64: KAPPA_MAX_X64
                })
            )
        );
    }

    /// Whether this block's opening swap should run the horizon checkpoint.
    ///
    /// A checkpoint and a payout are each the most expensive thing a swap can do, and
    /// together they cost 73,000 gas against a budget of 45,000. So a checkpoint that falls
    /// due on a swap that may be paid — one that runs against the committed belief — waits
    /// for a later block's opening swap. Nothing is lost by waiting: the variance estimators
    /// normalise by the horizon actually elapsed, the walk prices soundly at any fixed gain,
    /// and the gain it would have replaced keeps applying meanwhile. The wait is bounded, so
    /// the gain cannot be frozen by keeping every block's first swap on the paying side;
    /// past the bound the checkpoint runs anyway, and that swap pays for both.
    function _horizonDue(uint32 checkpointBlock, int64 belief, bool zeroForOne) private view returns (bool) {
        uint256 since = _blocksSinceCheckpoint(checkpointBlock);
        if (since < HORIZON_K) return false;
        bool mayBePaid = zeroForOne ? belief > 0 : belief < 0;
        return !mayBePaid || since >= uint256(HORIZON_K) * (1 + MAX_CHECKPOINT_DEFERRAL_HORIZONS);
    }

    /// Blocks elapsed since a checkpoint, tolerating the truncation to uint32.
    ///
    /// The checkpoint is stored as a uint32 to fit the packed word. Once block.number
    /// passes a multiple of 2^32 the truncated value wraps below the stored checkpoint,
    /// and a plain subtraction underflows — inside afterSwap, which bricks the pool for
    /// every future swap, and unrecoverably, because the only writer of checkpointBlock
    /// sits downstream of the subtraction. A wrap is reported as a full horizon so the
    /// checkpoint re-anchors on the next swap instead.
    function _blocksSinceCheckpoint(uint32 checkpointBlock) private view returns (uint256) {
        // Wrapping, as both blocks are truncated to 32 bits; the stored age never exceeds
        // 65,535, so the difference is exact across the wrap.
        unchecked {
            return uint256(uint32(block.number) - checkpointBlock);
        }
    }

    function _manipulationResistantLiquidity(PoolId id) private returns (uint128) {
        uint128 liquidityNow = _residentLiquidity(id);
        PoolSettings storage settings = _settings[id];
        uint128 liquidityPrev = settings.checkpointLiquidity;
        settings.checkpointLiquidity = liquidityNow;

        if (liquidityPrev == 0) return 0;
        return liquidityPrev < liquidityNow ? liquidityPrev : liquidityNow;
    }

    /// `reserve` is passed in rather than read here so the payout path reads the hook's
    /// claim balance once instead of once per consumer. Note the reserve is the hook's
    /// GLOBAL balance in this currency, not this pool's share of it: pools sharing a
    /// currency share one pot, which the event parameters name explicitly.
    function _scaleForReserve(PoolId id, int256 d, bool payInCurrency1, uint256 reserve) private returns (int256) {
        PoolSettings storage settings = _settings[id];
        uint256 target = _targetOf(payInCurrency1 ? settings.target1 : settings.target0);
        if (reserve >= target) return d;

        emit BeliefScaled(id, reserve, target);
        return BeliefState.scaleForReserve(d, reserve, target);
    }

    /// Prices one swap against the belief and settles the offset with the pool manager.
    ///
    /// `w.x0` and `w.x1` are the unclamped belief before and after this swap's own flow,
    /// and `w.walkedWei` is that flow in wei of currency1. Three things keep a closed loop
    /// of swaps from being paid out of the reserve, and each closes a route the audit used:
    ///
    /// 1. The swap is priced at the average belief across its own walk, so what the hook
    ///    collects and pays telescopes. A swap that creates a belief pays for it; the
    ///    atomic build-then-harvest no longer has a free first leg.
    ///
    /// 2. The offset is sized from the flow that moved the belief, not from the swap's
    ///    notional. Flow is measured in whole flow units, so a swap smaller than one unit
    ///    moves the belief by nothing — and if it were still priced on its notional, it
    ///    could be repeated against a belief that never shrinks. The two now agree to the
    ///    wei: no walk, no offset.
    ///
    /// 3. A currency0 offset is converted at the price the block opened at, never at a
    ///    price the trader's own transaction produced. The potential is kept in currency1;
    ///    an offset collected in currency0 at a price the trader has pushed up is worth
    ///    less than the potential it stands for once the price is put back. See
    ///    `_offsetAmount`.
    ///
    /// The fee bound and the dust threshold apply to payouts, and payouts are discounted by
    /// one fee to cover a reference that is stale by up to a block.
    ///
    /// 4. In one block the hook does not pay in one currency after it has collected in the
    ///    other. A loop that collects in currency0 and pays in currency1 (or the mirror) is
    ///    the one loop a stale reference can leak through: after a real move between blocks
    ///    every reference the hook has, the opening, the average and the execution rate a JIT
    ///    position can pin, still sits at the old price, so the collection is worth less than
    ///    the payout by the move less a fee. Each loop returns the flow accumulator to where
    ///    it started, so the per-block bound on priced flow never bound the loop count, and
    ///    the audit drained 20 ether in one block on a 3% candle. A loop in one currency
    ///    telescopes whatever the reference, because the collection is converted at a price
    ///    no higher than the payout's. A payout withheld this way still walks the belief, so
    ///    it is never a free build: the trader gets the curve price and no bonus.
    function _applyOffset(
        PoolId id,
        PoolKey calldata key,
        SwapParams calldata params,
        BalanceDelta delta,
        Walk memory w
    ) private returns (int128) {
        if (w.walkedWei == 0 || !_settings[id].allowlisted) return 0;

        // 5. A walk that crosses zero belief is two walks: one toward zero, which the hook
        //    pays for under the fee clamp, and one away from it, which it charges for. Priced
        //    as one, its average belief sat near zero, the fee clamp never bound, and
        //    alternating such swaps walked any belief back for its whole unclamped potential.
        uint256 take;
        uint256 pay;
        if ((w.x0 > 0 && w.x1 < 0) || (w.x0 < 0 && w.x1 > 0)) {
            (take, pay) = _crossingWalk(id, key, params, delta, w);
        } else {
            int256 d = BeliefState.walkAverage(w.x0, w.x1, int256(uint256(DELTA_MAX_X64)));
            if (d == 0) return 0;
            Segment memory seg = Segment(w.x0, w.x1, w.p0, w.p1, w.walkedWei, d);
            if (params.zeroForOne ? (d < 0) : (d > 0)) take = _take(params, delta, w, seg, key.fee);
            else pay = _payout(id, key, params, delta, w, seg);
        }

        Currency unspecified = w.in0 ? key.currency0 : key.currency1;
        int128 hookDelta;
        if (take >= pay) {
            hookDelta = _signedOffset(true, take - pay);
        } else {
            uint256 shortfall;
            (hookDelta, shortfall) = _capToReserve(_signedOffset(false, pay - take), w.reserve);
            // The only degradation with a funding remedy, and it was silent. BeliefScaled does
            // not cover it: that fires when the reserve is below target, whereas a payout can
            // exceed the entire holding at any reserve level because it scales with notional
            // while the holding does not. An operator cannot top up what they cannot see.
            if (shortfall != 0) {
                emit PayoutTruncated(id, unspecified, shortfall + uint256(uint128(-hookDelta)), w.reserve);
            }
        }
        if (take != 0) {
            if (w.in0) w.took0 = true;
            else w.took1 = true;
        }
        return hookDelta;
    }

    /// Splits a walk that crosses zero belief at the crossing, into a payout toward zero and a
    /// collection away from it, and measures a capped collection's credit from the crossing.
    function _crossingWalk(
        PoolId id,
        PoolKey calldata key,
        SwapParams calldata params,
        BalanceDelta delta,
        Walk memory w
    ) private returns (uint256 take, uint256 pay) {
        Segment memory toZero;
        Segment memory fromZero;
        {
            int256 span = w.x0 - w.x1;
            int256 pz = w.p0 + ((w.p1 - w.p0) * w.x0) / span;
            uint256 walkedToZero = FullMath.mulDiv(w.walkedWei, Q64x64.abs(w.x0), Q64x64.abs(span));
            toZero = Segment(w.x0, 0, w.p0, pz, walkedToZero, 0);
            fromZero = Segment(0, w.x1, pz, w.p1, w.walkedWei - walkedToZero, 0);
            w.creditFrom = pz;
        }
        toZero.d = BeliefState.walkAverage(toZero.xa, 0, int256(uint256(DELTA_MAX_X64)));
        fromZero.d = BeliefState.walkAverage(0, fromZero.xb, int256(uint256(DELTA_MAX_X64)));
        pay = _payout(id, key, params, delta, w, toZero);
        take = _take(params, delta, w, fromZero, key.fee);
    }

    /// What the hook collects for a segment walked away from zero belief.
    function _take(SwapParams calldata params, BalanceDelta delta, Walk memory w, Segment memory seg, uint24 fee)
        private
        view
        returns (uint256 amount)
    {
        if (seg.walkedWei == 0 || seg.d == 0) return 0;
        // Rounded up, by one wei, so no sequence of collections can each round to nothing.
        amount = _offsetAmount(params, delta, seg.d, seg.walkedWei, w, true, fee) + 1;
        if (w.in0) (amount, w.creditX64) = _capTake(amount, Q64x64.abs(int256(delta.amount0())));
    }

    /// What the hook pays for a segment walked toward zero belief, before the reserve cap.
    ///
    /// After the hook has collected in the other currency this block, it pays only for the
    /// part of the segment that lies outside the range this block's flow has already walked.
    /// A loop that collects in one currency and is paid in the other is the one loop a stale
    /// reference leaks through: after a real move between blocks every reference the hook
    /// has, the opening, the average and an execution rate a JIT position can pin, still sits
    /// at the old price, so the collection is worth less than the payout by the move less a
    /// fee. Each loop returned the accumulator to where it started, so the bound on a block's
    /// priced flow never bounded the loop count, and the audit drained 20 ether in one block
    /// on a 3% candle. A loop re-walks ground, so it is not paid twice; a payout that unwinds
    /// belief carried in from earlier blocks walks new ground and is paid as before. A loop
    /// in one currency telescopes whatever the reference, because a collection is converted
    /// at a price no higher than a payout's.
    function _payout(
        PoolId id,
        PoolKey calldata key,
        SwapParams calldata params,
        BalanceDelta delta,
        Walk memory w,
        Segment memory seg
    ) private returns (uint256 amount) {
        if (seg.walkedWei == 0) return 0;
        if (w.in0 ? w.took1 : w.took0) {
            int256 edge = seg.pb < seg.pa ? w.envLo : w.envHi;
            if (seg.pb < seg.pa ? seg.pb >= edge : seg.pb <= edge) return 0;
            // The part beyond the edge: the belief and the flow from the edge on.
            int256 run = seg.pb - seg.pa;
            seg.xa += ((seg.xb - seg.xa) * (edge - seg.pa)) / run;
            seg.walkedWei = FullMath.mulDiv(seg.walkedWei, Q64x64.abs(seg.pb - edge), Q64x64.abs(run));
            if (seg.walkedWei == 0) return 0;
            seg.d = BeliefState.walkAverage(seg.xa, seg.xb, int256(uint256(DELTA_MAX_X64)));
        }
        int256 d = seg.d;
        w.reserve = reserveOf(w.in0 ? key.currency0 : key.currency1);
        d = _clampPayout(_scaleForReserve(id, d, !w.in0, w.reserve), key.fee);
        if (d == 0) return 0;
        amount = _feeHaircut(_offsetAmount(params, delta, d, seg.walkedWei, w, false, key.fee), key.fee);
    }

    /// Records how far this block's priced flow has walked, rounded outward to whole quanta.
    function _widenEnvelope(PoolStateAux memory a) private pure {
        int256 p = _priced(a.flowAccum);
        // |p| <= 2^32, so every quantity here is small; ENVELOPE_QUANTUM is 2^21.
        unchecked {
            if (p > 0) {
                uint256 hi = (uint256(p) + ((1 << 21) - 1)) >> 21;
                if (hi > a.envHiQ) a.envHiQ = uint16(hi);
            } else if (p < 0) {
                uint256 lo = (uint256(-p) + ((1 << 21) - 1)) >> 21;
                if (lo > a.envLoQ) a.envLoQ = uint16(lo);
            }
        }
    }

    /// Caps a currency0 collection at twice the largest belief's share of the swap's own
    /// currency0 leg, and reports what fraction of the walk that still pays for.
    ///
    /// A collection converted at the reference price can exceed everything the swap
    /// delivers in currency0 when the reference sits far below the execution price. That
    /// happened in the replay simulator when a trend ran the pool past its liquidity to the
    /// minimum tick: the block then opened at a price of about 1e-38, so every buy that
    /// walked the belief upward owed more currency0 than it received and reverted, and the
    /// pool could not climb back. Honest swaps never reach the cap, because their execution
    /// and reference prices are within a factor of two.
    ///
    /// Capping alone would reopen the attack the reference exists to stop: jump the
    /// execution price through empty ticks with JIT liquidity, pay the capped amount, and
    /// harvest the belief. So a capped swap is credited with only the share of its walk it
    /// paid for, and the belief moves by that share and no more.
    function _capTake(uint256 amount, uint256 leg0) private view returns (uint256, uint256 creditX64) {
        uint256 cap = (leg0 * 2 * uint256(DELTA_MAX_X64)) >> 64;
        if (amount <= cap) return (amount, ONE_X64_U);
        // amount > cap >= 0, so this is below 2^64.
        return (cap, (cap << 64) / amount);
    }

    /// Clamps a payout by the pool's own fee, and drops it below the dust threshold.
    ///
    /// `deltaMaxX64` is a single global parameter and was the only bound here, so nothing
    /// tied the size of the correction to the pool it was applied to. On any pool whose
    /// fee is below deltaMax that opens an edge: the favourable leg is priced better than
    /// the curve by delta while costing only the fee, so a trader nets delta - fee against
    /// the true market and the hook pays the difference out of its reserve. At the shipped
    /// deltaMax of 1% against a 5bp pool that is 0.95% of notional, and a single
    /// well-sized trade realises it — measured at 7.53 ether on 1,000 of notional.
    ///
    /// Bounding the paying side by the fee removes the edge rather than capping it: the
    /// best the favourable leg can do is break even against the market. The taking side is
    /// left on deltaMax alone, which `walkAverage` already enforces, because there the hook
    /// collects and a trader paying more than the fee is the correction working.
    ///
    /// Dust applies to payouts only. Applied to both sides it was a free band: a belief
    /// built through it in small steps paid nothing, and walked back through it in one
    /// large step was paid for all of it, worth up to dust^2 / (2 * kappa) a loop. A take
    /// too small to matter is left to round to zero in `offsetAmount` instead.
    function _clampPayout(int256 d, uint24 fee) private view returns (int256) {
        int256 cap = int256(uint256(DELTA_MAX_X64));

        // v4 fees are hundredths of a basis point, so a fee of `f` is f/1e6 of price.
        int256 feeCap = (int256(uint256(fee)) * int256(uint256(ONE_X64_U))) / int256(FEE_DENOMINATOR);
        if (feeCap < cap) cap = feeCap;

        if (d > cap) d = cap;
        if (d < -cap) d = -cap;
        return Q64x64.abs(d) < uint256(DELTA_DUST_X64) ? int256(0) : d;
    }

    /// The offset owed on the flow this swap walked, in the unspecified currency.
    ///
    /// The potential the walk telescopes is denominated in currency1, because flow is. When
    /// the unspecified currency is currency1 the base is the walked flow itself, which is
    /// below the swap's notional only by the part of a flow unit that measured as nothing.
    ///
    /// When it is currency0 the walked flow has to be converted, and the rate is where the
    /// remaining exploit lived. The swap's own execution rate is a price the trader sets:
    /// push the pool up with liquidity of your own, buy into the belief while it is high so
    /// the hook collects currency0 at the inflated rate, sell back for currency1, and put
    /// the price back. Valued where it started, the currency0 the hook collected is worth
    /// less than the potential it was charged against — measured at 0.093 ether lost on a
    /// twelve-leg loop, with the loss growing in the size of the price excursion.
    ///
    /// So the conversion is bounded by three prices, taking whichever favours the hook: the
    /// larger currency0 amount when it collects, the smaller when it pays. The swap's own
    /// rate, so the hook is never worse off than at execution. The price the block opened
    /// at, which `beforeSwap` read before anything in this block could move it. And a slow
    /// average of opening prices, because the opening price alone can still be chosen by
    /// whoever controls the last transaction of one block and the first of the next:
    /// push the price in block N, hold it across the boundary, harvest in block N+1. That
    /// was measured at 0.138 ether out of the reserve. The average excludes the current
    /// block's opening price, so the false price has to be held across many boundaries
    /// instead of one, each of them open to arbitrage.
    ///
    /// The cost lands on honest traders only while the price is genuinely trending, as the
    /// average lags it: the offset is then overcharged by the offset times the price's
    /// drift from that average. The bias always favours the reserve. A tick is a floor of the
    /// log price, so each reference is read on the hook's side of its true value.
    ///
    /// The exponent's sign follows the unspecified currency. A belief `d` scales the price
    /// of currency0 by e^d, so an amount of currency1 scales by e^d and an amount of
    /// currency0 by e^-d — in both directions and both exactness modes. Using e^d for both
    /// mispriced the currency0 quadrants at second order, and in the exact-output sell it
    /// did so in the trader's favour.
    function _offsetAmount(
        SwapParams calldata params,
        BalanceDelta delta,
        int256 d,
        uint256 walkedWei,
        Walk memory w,
        bool hookTakes,
        uint24 fee
    ) private pure returns (uint256) {
        bool unspecifiedIsOne = params.zeroForOne == (params.amountSpecified < 0);
        if (unspecifiedIsOne) return OffsetDelta.offsetAmount(walkedWei, d);
        uint256 base = _toCurrency0(
            delta, walkedWei, _referenceTick(w.refTick, w.refAvgEighths, hookTakes), hookTakes, params.zeroForOne, fee
        );
        // Full width, deliberately not `OffsetDelta.offsetAmount`. That returns zero for any
        // amount past int128 as an overflow guard, which is the safe answer for a payout and
        // a free belief for a collection: converted at a reference near the minimum tick, a
        // currency0 amount reaches 10^62, and a buy that jumped the price through empty
        // ticks walked the belief for nothing — then the sell back was paid 235 ether for
        // it, three times over, in the replay simulator. The true amount goes to
        // `_capTake`, which credits the walk by what was actually collected. It cannot
        // overflow: the base is below 2^220 and the factor below 2^58.
        return FullMath.mulDiv(base, Q64x64.abs(OffsetDelta.taylorFactorX64(-d)), Q64x64.ONE_X64_U);
    }

    /// The reference tick a currency0 conversion is made at: of the block's opening tick
    /// and the slow average, the lower when the hook collects (a lower price, so more
    /// currency0) and the higher when it pays, each rounded on the hook's side.
    function _referenceTick(int24 openTick, int24 avgEighths, bool hookTakes) private pure returns (int24) {
        int256 avg = int256(avgEighths);
        if (hookTakes) {
            int256 floorAvg = avg >> 3;
            return floorAvg < int256(openTick) ? int24(floorAvg) : openTick;
        }
        int256 ceilEwma = -((-avg) >> 3);
        int256 tick = int256(openTick) + 1;
        if (ceilEwma > tick) tick = ceilEwma;
        return tick > int256(TickMath.MAX_TICK) ? TickMath.MAX_TICK : int24(tick);
    }

    /// Converts the walked flow into currency0. See `_offsetAmount`.
    ///
    /// No overflow and no revert: the walked flow is below 2^128 and the reference sqrt
    /// price above 2^32, so each mulDiv result is below 2^192 and then 2^256; the execution
    /// leg multiplies two int128 magnitudes; and amount1 is nonzero because at least one
    /// whole flow unit was walked.
    function _toCurrency0(
        BalanceDelta delta,
        uint256 walkedWei,
        int24 refTick,
        bool hookTakes,
        bool zeroForOne,
        uint24 fee
    ) private pure returns (uint256) {
        uint160 sqrtRef = TickMath.getSqrtPriceAtTick(refTick);
        uint256 atReference =
            FullMath.mulDiv(FullMath.mulDiv(walkedWei, FixedPoint96.Q96, sqrtRef), FixedPoint96.Q96, sqrtRef);

        // The swap's own rate, with the LP fee taken back out of whichever leg was the input.
        // Left in, it shaded every currency0 conversion by the fee, in the trader's favour on
        // a buy: when both references have been pushed above the market, this rate is what a
        // collection falls back to, and the fee was a free part of the error.
        uint256 a0 = Q64x64.abs(int256(delta.amount0()));
        uint256 a1 = Q64x64.abs(int256(delta.amount1()));
        // The LP fee is removed from the input leg. A protocol fee, up to MAX_PROTOCOL_FEE, is
        // also charged on it and is not known here, so it is also removed in whichever case
        // that keeps the rate on the hook's side: a collection takes the larger of the
        // reference and this rate, a payout the smaller.
        uint256 keep = FEE_DENOMINATOR - uint256(fee);
        if (zeroForOne != hookTakes) keep = keep > MAX_PROTOCOL_FEE ? keep - MAX_PROTOCOL_FEE : 0;
        unchecked {
            if (zeroForOne) a0 = (a0 * keep) / FEE_DENOMINATOR;
            else a1 = (a1 * keep) / FEE_DENOMINATOR;
        }
        if (a1 == 0) return atReference;
        uint256 atExecution;
        unchecked {
            atExecution = (a0 * walkedWei) / a1;
        }

        if (hookTakes) return atReference > atExecution ? atReference : atExecution;
        return atReference < atExecution ? atReference : atExecution;
    }

    /// Discounts a payout by one fee, for a reference price that can be up to a block
    /// stale against the market the trader exits into.
    ///
    /// Unchecked: the amount is below 2^128 and the factor below 2^20. The fee is at most
    /// 1e6 for a static-fee pool, which `beforeInitialize` makes the only kind.
    function _feeHaircut(uint256 amount, uint24 fee) private pure returns (uint256) {
        unchecked {
            return (amount * (FEE_DENOMINATOR - uint256(fee))) / FEE_DENOMINATOR;
        }
    }

    function _signedOffset(bool hookTakes, uint256 amount) private pure returns (int128) {
        if (amount == 0) return 0;
        return hookTakes ? int128(int256(amount)) : -int128(int256(amount));
    }

    function _unspecifiedIs0(SwapParams calldata params) private pure returns (bool) {
        return params.zeroForOne != (params.amountSpecified < 0);
    }

    /// Bounds a payout at what the hook actually holds, and reports the shortfall.
    ///
    /// Both parameters were previously named for the v4 `specified` currency, which is the
    /// opposite of what every caller passes and of what `afterSwap` returns — the value is
    /// the UNSPECIFIED delta. The shortfall is returned rather than emitted here so the
    /// arithmetic stays pure and unit-testable; the caller announces it.
    function _capToReserve(int128 hookDeltaUnspecified, uint256 available)
        private
        pure
        returns (int128 capped, uint256 shortfall)
    {
        if (hookDeltaUnspecified >= 0) return (hookDeltaUnspecified, 0);

        uint256 owed = uint256(uint128(-hookDeltaUnspecified));
        if (owed <= available) return (hookDeltaUnspecified, 0);

        return (-int128(uint128(available)), owed - available);
    }

    /// Settles the hook's offset in ERC-6909 claims only: a collection mints claims to the
    /// hook and a payout burns them, so no token is ever called on the swap path.
    function _settleOrTake(Currency currency, int128 delta) private {
        if (delta > 0) {
            POOL_MANAGER.mint(address(this), currency.toId(), uint128(delta));
        } else if (delta < 0) {
            POOL_MANAGER.burn(address(this), currency.toId(), uint256(-int256(delta)));
        }
    }

    /// `transferFrom` that accepts a token returning nothing (USDT) and rejects one that
    /// returns `false` or has no code at all.
    function _safeTransferFrom(address token, address from, address to, uint256 amount) private {
        if (token.code.length == 0) revert Vane__TokenTransferFailed();
        // A low-level call on purpose: a typed one would revert on a token that returns nothing.
        // slither-disable-next-line low-level-calls
        (bool ok, bytes memory ret) = token.call(abi.encodeCall(IERC20Minimal.transferFrom, (from, to, amount)));
        if (!ok || (ret.length != 0 && (ret.length != 32 || abi.decode(ret, (uint256)) != 1))) {
            revert Vane__TokenTransferFailed();
        }
    }

    /// Records liquidity added in this transaction, which swaps and checkpoints then discount.
    /// Liquidity added and removed around a swap inside one unlock needs no capital under flash
    /// accounting, and counted as the pool's own it let anyone trade against themselves: a
    /// 43,000-ether wash through a temporary position saturated the flow estimate and held the
    /// gain at zero for the cost of gas, and a position held across every checkpoint dialled
    /// the depth, and so the gain. Across transactions the same position needs real capital.
    /// Every positive add is counted, in range or not, so a position placed just beyond the
    /// price and swapped into is counted too; an honest LP who adds and swaps in one
    /// transaction only has that swap's flow measured on the rest of the pool.
    function beforeAddLiquidity(address, PoolKey calldata key, ModifyLiquidityParams calldata params, bytes calldata)
        external
        onlyPoolManager
        returns (bytes4)
    {
        bytes32 slot = _jitSlot(key.toId());
        // liquidityDelta is positive here, as the manager calls this hook only for adds. The
        // total is held below 2^128 and tagged with the block, so a reading from another block,
        // which on chain can only be a test running many blocks in one transaction, is zero.
        uint256 added = _jitLiquidity(key.toId()) + uint256(params.liquidityDelta);
        if (added > type(uint128).max) added = type(uint128).max;
        uint256 tagged = (block.number << 128) | added;
        // Transient storage has no Solidity syntax before 0.8.28.
        // slither-disable-next-line assembly
        assembly ("memory-safe") {
            tstore(slot, tagged)
        }
        return IHooks.beforeAddLiquidity.selector;
    }

    function _jitSlot(PoolId id) private pure returns (bytes32 slot) {
        // Transient storage has no Solidity syntax before 0.8.28.
        // slither-disable-next-line assembly
        assembly ("memory-safe") {
            mstore(0x00, id)
            mstore(0x20, 0x56414e455f4a4954) // "VANE_JIT"
            slot := keccak256(0x00, 0x40)
        }
    }

    function _jitLiquidity(PoolId id) private view returns (uint256 added) {
        bytes32 slot = _jitSlot(id);
        uint256 tagged;
        // Transient storage has no Solidity syntax before 0.8.28.
        // slither-disable-next-line assembly
        assembly ("memory-safe") {
            tagged := tload(slot)
        }
        if (tagged >> 128 == block.number) added = uint128(tagged);
    }

    /// The pool's in-range liquidity less what this transaction added.
    function _residentLiquidity(PoolId id) private view returns (uint128) {
        uint128 liquidity = POOL_MANAGER.getLiquidity(id);
        uint256 added = _jitLiquidity(id);
        return added >= liquidity ? 0 : uint128(liquidity - added);
    }
}
