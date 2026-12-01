// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test, console2} from "forge-std/Test.sol";
import {Deployers} from "v4-core-test/utils/Deployers.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {SwapParams, ModifyLiquidityParams} from "v4-core/types/PoolOperation.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";

import {VaneHookHarness} from "./utils/VaneHookHarness.sol";
import {Fixtures} from "./utils/Fixtures.sol";
import {PoolStateAux} from "../src/libraries/PoolStateLib.sol";

/// A capped currency0 take used to re-scale the RAW flow accumulator by its credit, while the
/// belief is read through `_priced`, which clamps the accumulator at +-2^32 flow units. A swap
/// whose raw flow exceeded the bound m times then kept the WHOLE priced walk for a credit
/// c >= 1/m, and unwinding it was paid from the reserve: +12 ether to the attacker per pass,
/// repeatable inside one block. The credit now applies to the priced walk. These are the
/// audit's reproductions with their assertions inverted.
contract CapOverCreditTest is Test, Deployers {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    VaneHookHarness internal hook;
    PoolKey internal k;

    uint256 internal constant UNIT = 1e12; // the shipped default flow unit
    int256 internal constant BOUND = int256(1) << 32; // PRICED_FLOW_BOUND
    // Gain chosen so the full priced walk of 2^32 units ends inside the 1% band:
    // 3.8e7 * 2^32 = 1.63e17 X64 = 0.88%.
    uint64 internal constant KAPPA = 3.8e7;

    function setUp() public {
        deployFreshManagerAndRouters();
        deployMintAndApprove2Currencies();

        uint160 flags = uint160(
            Hooks.BEFORE_INITIALIZE_FLAG | Hooks.AFTER_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG
                | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG | Hooks.AFTER_SWAP_RETURNS_DELTA_FLAG
        );
        address hookAddr = address(flags ^ (0xA70C << 144));
        deployCodeTo(
            "VaneHookHarness.sol:VaneHookHarness", abi.encode(manager, Fixtures.config(), address(this)), hookAddr
        );
        hook = VaneHookHarness(hookAddr);
        MockERC20(Currency.unwrap(currency0)).approve(hookAddr, type(uint256).max);
        MockERC20(Currency.unwrap(currency1)).approve(hookAddr, type(uint256).max);

        // 1% tier, so the payout fee cap equals deltaMax and only the haircut applies.
        k = PoolKey(currency0, currency1, 10_000, 200, IHooks(hookAddr));
        hook.allowPool(k); // default flow unit 1e12
        manager.initialize(k, SQRT_PRICE_1_1);
        // Honest resident liquidity, concentrated around the price as v4 liquidity usually is.
        // Everything above tick 600 is empty.
        modifyLiquidityRouter.modifyLiquidity(k, ModifyLiquidityParams(-600, 600, 1_000 ether, 0), "");

        hook.fundReserve(currency0, 100_000 ether);
        hook.fundReserve(currency1, 100_000 ether);
    }

    function test_ACappedTakePastThePricedBoundKeepsOnlyItsShare() public {
        _run(4 << 32, true);
    }

    /// Control: the same loop with the build kept at the priced bound. The credit then
    /// scales the priced walk exactly and the reserve does not lose.
    function test_Control_AtThePricedBoundTheCreditHolds() public {
        _run(1 << 32, false);
    }

    /// The loop leaves the accumulator back near zero, so it can simply be run again in the
    /// same block: each pass takes the same amount, bounded only by the reserve.
    function test_RepeatingTheLoopInOneBlockDoesNotPay() public {
        PoolId id = k.toId();
        hook.setKappa(k, KAPPA);
        vm.roll(block.number + 1);
        (start,,,) = manager.getSlot0(id);
        s0 = _snap();
        for (uint256 i = 0; i < 5; i++) {
            _build(4 << 32);
            _returnPrice();
            _harvest();
        }
        int256 attacker = _diff(currency0.balanceOfSelf(), s0.t0) + _diff(currency1.balanceOfSelf(), s0.t1);
        int256 reserve = _diff(hook.reserveOf(currency0), s0.h0) + _diff(hook.reserveOf(currency1), s0.h1);
        console2.log("5 passes: attacker pnl  ", attacker);
        console2.log("5 passes: reserve pnl   ", reserve);
        assertGe(reserve, 0, "five passes in one block do not drain the reserve");
        assertLe(attacker, 0, "and do not pay the attacker");
    }

    /// Across gains for which the 2^32-unit walk stays inside the band, at the 1% tier.
    function testFuzz_NoLeakAcrossGains(uint64 rawKappa) public {
        uint64 kappa = uint64(bound(rawKappa, 2e7, 4.2e7));
        PoolId id = k.toId();
        hook.setKappa(k, kappa);
        vm.roll(block.number + 1);
        (start,,,) = manager.getSlot0(id);
        s0 = _snap();
        _build(4 << 32);
        _returnPrice();
        _harvest();
        int256 reserve = _diff(hook.reserveOf(currency0), s0.h0) + _diff(hook.reserveOf(currency1), s0.h1);
        assertGe(reserve, 0, "the reserve does not lose at any gain in the range");
    }

    /// And at gains that saturate the belief: the walk then pays deltaMax per unit, and the
    /// retained share of it is still m times what the capped take paid for.
    function testFuzz_NoLeakAtSaturatingGains(uint64 rawKappa) public {
        uint64 kappa = uint64(bound(rawKappa, 4.3e7, 1e12));
        PoolId id = k.toId();
        hook.setKappa(k, kappa);
        vm.roll(block.number + 1);
        (start,,,) = manager.getSlot0(id);
        s0 = _snap();
        _build(4 << 32);
        _returnPrice();
        _harvest();
        int256 reserve = _diff(hook.reserveOf(currency0), s0.h0) + _diff(hook.reserveOf(currency1), s0.h1);
        assertGe(reserve, 0, "nor at saturating gains");
    }

    /// The 0.30% tier, where payouts are clamped at the fee rather than at deltaMax. A deeper
    /// overshoot of the bound (m = 16) and a higher JIT range (P ~ 500) restore the leak.
    function test_NoLeakAtTheThirtyBasisPointTier() public {
        k = PoolKey(currency0, currency1, 3000, 60, k.hooks);
        hook.allowPool(k);
        manager.initialize(k, SQRT_PRICE_1_1);
        modifyLiquidityRouter.modifyLiquidity(k, ModifyLiquidityParams(-600, 600, 1_000 ether, 0), "");
        LO = 62_400;
        HI = 62_460;
        hook.setKappa(k, 1e9);
        vm.roll(block.number + 1);
        (start,,,) = manager.getSlot0(k.toId());
        s0 = _snap();
        _build(16 << 32);
        _returnPrice();
        _harvest();
        int256 attacker = _diff(currency0.balanceOfSelf(), s0.t0) + _diff(currency1.balanceOfSelf(), s0.t1);
        int256 reserve = _diff(hook.reserveOf(currency0), s0.h0) + _diff(hook.reserveOf(currency1), s0.h1);
        console2.log("0.30% tier: attacker pnl", attacker);
        console2.log("0.30% tier: reserve pnl ", reserve);
        assertGe(reserve, 0, "the 0.30% tier does not leak");
        assertLe(attacker, 0);
    }

    struct Snap {
        uint256 t0;
        uint256 t1;
        uint256 h0;
        uint256 h1;
    }

    uint160 internal start;
    Snap internal s0;
    uint256 internal walkedPricedUnits;

    function _run(uint256 flowUnits, bool expectLeak) internal {
        PoolId id = k.toId();
        hook.setKappa(k, KAPPA);
        vm.roll(block.number + 1);

        (start,,,) = manager.getSlot0(id);
        s0 = _snap();

        _build(flowUnits);
        _returnPrice();
        _harvest();

        (uint160 end,,,) = manager.getSlot0(id);
        assertEq(end, start, "loop closed at the starting price");

        int256 attacker = _diff(currency0.balanceOfSelf(), s0.t0) + _diff(currency1.balanceOfSelf(), s0.t1);
        int256 reserve = _diff(hook.reserveOf(currency0), s0.h0) + _diff(hook.reserveOf(currency1), s0.h1);
        console2.log("attacker pnl (1:1)      ", attacker);
        console2.log("reserve pnl (1:1)       ", reserve);

        if (expectLeak) {
            // The capped swap paid for a fraction of the priced walk, yet the full 2^32-unit
            // walk was retained, and unwinding it was paid out of the reserve.
            assertLt(walkedPricedUnits, uint256(BOUND), "a capped take keeps only the share it paid for");
            assertGe(reserve, 0, "a loop from zero belief does not drain the reserve");
            assertLe(attacker, 0, "and does not pay the attacker");
        } else {
            assertGe(reserve, 0, "control: the reserve does not lose");
        }
    }

    int24 internal LO = 41_000;
    int24 internal HI = 41_200;
    int256 internal jitL;

    /// 1-2. JIT liquidity in an otherwise empty range far above the price, then one
    /// exact-input buy. Unspecified = currency0, so the take is converted at the opening
    /// price (1.0) and capped at 2 * deltaMax of the currency0 leg.
    function _build(uint256 flowUnits) internal {
        uint256 need = flowUnits * UNIT;
        uint160 sa = TickMath.getSqrtPriceAtTick(LO);
        uint160 sb = TickMath.getSqrtPriceAtTick(HI);
        jitL = int256(FullMath.mulDiv(need, 1 << 96, sb - sa) * 105 / 100);
        modifyLiquidityRouter.modifyLiquidity(k, ModifyLiquidityParams(LO, HI, jitL, 0), "");

        uint256 h0Before = hook.reserveOf(currency0);
        _swap(false, -int256(need), sb);
        uint256 take = hook.reserveOf(currency0) - h0Before;
        PoolStateAux memory ax = hook.poolStateAux(k.toId());
        console2.log("raw flow (units)        ", flowUnits);
        console2.log("accumulator after build ", int256(ax.flowAccum));
        console2.log("priced bound            ", BOUND);
        console2.log("hook take, currency0    ", take);
    }

    /// 3. Unwind the JIT position and bring the price back through the empty ticks. Only the
    /// resident band trades, so the accumulator barely moves.
    function _returnPrice() internal {
        modifyLiquidityRouter.modifyLiquidity(k, ModifyLiquidityParams(LO, HI, -jitL, 0), "");
        _swap(true, -int256(10_000_000 ether), start);
        PoolStateAux memory ax = hook.poolStateAux(k.toId());
        console2.log("accumulator after return", int256(ax.flowAccum));
        walkedPricedUnits = uint256(_priced(ax.flowAccum));
        console2.log("priced walk held        ", walkedPricedUnits);
    }

    /// 4. Harvest: JIT at the price, one exact-output sell that walks the accumulator to zero,
    /// then pull the JIT position and close at the starting price.
    function _harvest() internal {
        PoolStateAux memory ax = hook.poolStateAux(k.toId());
        ModifyLiquidityParams memory jit2 = ModifyLiquidityParams(-1_800, 1_800, 1e26, 0);
        modifyLiquidityRouter.modifyLiquidity(k, jit2, "");
        uint256 r1 = hook.reserveOf(currency1);
        uint256 r0 = hook.reserveOf(currency0);
        if (ax.flowAccum > 0) {
            _swap(true, int256(uint256(int256(ax.flowAccum)) * UNIT), TickMath.MIN_SQRT_PRICE + 1);
        }
        console2.log("harvest payout c0       ", r0 - hook.reserveOf(currency0));
        console2.log("harvest payout c1       ", r1 - hook.reserveOf(currency1));
        // Remove the JIT position before closing, so the close only crosses the resident
        // band: closing through the JIT range would re-walk the accumulator.
        jit2.liquidityDelta = -jit2.liquidityDelta;
        modifyLiquidityRouter.modifyLiquidity(k, jit2, "");
        (uint160 now_,,,) = manager.getSlot0(k.toId());
        if (now_ != start) _swap(now_ > start, -int256(10_000_000 ether), start);
        console2.log("accumulator at close    ", int256(hook.poolStateAux(k.toId()).flowAccum));
    }

    function _priced(int64 accum) internal pure returns (int256 v) {
        v = int256(accum);
        if (v > BOUND) v = BOUND;
        if (v < -BOUND) v = -BOUND;
    }

    function _snap() internal view returns (Snap memory s) {
        s.t0 = currency0.balanceOfSelf();
        s.t1 = currency1.balanceOfSelf();
        s.h0 = hook.reserveOf(currency0);
        s.h1 = hook.reserveOf(currency1);
    }

    function _diff(uint256 now_, uint256 before) internal pure returns (int256) {
        return now_ >= before ? int256(now_ - before) : -int256(before - now_);
    }

    function _swap(bool zeroForOne, int256 amount, uint160 limit) internal {
        swapRouter.swap(
            k,
            SwapParams({zeroForOne: zeroForOne, amountSpecified: amount, sqrtPriceLimitX96: limit}),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ""
        );
    }
}
