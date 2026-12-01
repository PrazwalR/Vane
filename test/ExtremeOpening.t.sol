// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {console2} from "forge-std/Test.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {ModifyLiquidityParams} from "v4-core/types/PoolOperation.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";

import {OrcBase} from "./utils/StaleReferenceBase.sol";

/// The audit's reproduction of finding ORC-4, now with each opening's pull clamped at
/// maxTickDelta and the assertions inverted: one boundary moves the average about 31 ticks, and
/// the harvest below costs the attacker rather than the reserve. The finding: the opening-tick average is a linear EWMA in ticks with no bound on the deviation
/// it folds in. Its resistance is a FRACTION of the deviation (1/64 per boundary), and in a
/// concentrated-liquidity pool the deviation is free beyond the last initialised tick: an
/// opening pushed through the empty ticks to MAX_TICK costs exactly what crossing the
/// resident band costs, and moves the average by 887,271 / 64 = 13,863 ticks, a factor of 4
/// in price, in ONE fold.
///
/// This is the README's own held-price model, including its cost: an arbitrageur trades the
/// price back as the FIRST transaction of every block, the attacker pushes as the LAST. The
/// attacker holds two boundaries (one opening at MAX_TICK to drag the average, one at the
/// average so the opening agrees), loses both pushes to the arbitrageur, then harvests
/// with the ORC-1 loop at a reference four times the market. Gain at the organically
/// measured level for this depth (OrganicKappaProbe), installed as the README's fuzz does.
contract ExtremeOpeningTest is OrcBase {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    uint256 internal constant UNIT = 1e12;
    uint256 internal constant JIT = 1_000_000_000 ether;
    int256 internal constant N_UNITS = int256(1 << 32) - int256(1 << 22);

    PoolKey internal k;
    PoolId internal id;

    function _loop() internal {
        int256 a = _accum(k);
        int256 up = N_UNITS - a;
        if (up > 0) _swapFree(k, false, -up * int256(UNIT));
        a = _accum(k);
        if (a <= 0) return;
        (uint160 sp,,,) = manager.getSlot0(id);
        uint256 c0 = FullMath.mulDiv(FullMath.mulDiv(uint256(a) * UNIT, 1 << 96, sp), 1 << 96, sp);
        _swapFree(k, true, -int256((c0 * 1_000_000) / (1_000_000 - k.fee)));
    }

    function _fold(int256 avgEighths, int256 tick) internal pure returns (int256) {
        int256 d = (tick * 8) - avgEighths;
        if (d > 64000) d = 64000;
        if (d < -64000) d = -64000;
        return avgEighths + ((d + 32) >> 6);
    }

    struct Params {
        int24 band;
        uint256 resident;
        uint64 kappa;
        uint256 loops;
    }

    function _run(Params memory p) internal returns (int256 attacker, int256 reserve, int24 refTick) {
        _deployHook(0x0C5E);
        k = PoolKey(currency0, currency1, 3000, 60, IHooks(address(hook)));
        id = k.toId();
        hook.allowPool(k);
        manager.initialize(k, SQRT_PRICE_1_1);
        // Concentrated resident liquidity: the ordinary shape of a v4 position.
        modifyLiquidityRouter.modifyLiquidity(k, ModifyLiquidityParams(-p.band, p.band, int256(p.resident), 0), "");
        hook.fundReserve(currency0, 100_000 ether);
        hook.fundReserve(currency1, 100_000 ether);

        // Block C (H-2): a checkpoint runs on an honest sub-unit opening swap; gain installed.
        vm.roll(block.number + 6);
        vm.startPrank(arb);
        _swapFree(k, false, -1e6);
        vm.stopPrank();
        require(hook.poolStateAux(id).checkpointBlock == uint32(block.number), "checkpoint");
        hook.setKappa(k, p.kappa);

        Snap memory s0 = _snap();

        // H-2, last transaction: push through the band and the empty ticks to the maximum.
        _swap(k, false, int256(1e27), TickMath.MAX_SQRT_PRICE - 1);
        (, int24 top,,) = manager.getSlot0(id);

        // H-1: the arbitrageur takes it straight back, first thing.
        vm.roll(block.number + 1);
        _arbTo(k, SQRT_PRICE_1_1);
        // The rollover just recorded `top` as H-1's opening; it is folded at H's rollover.
        int256 predicted = _fold(hook.openTickAverageOf(id), top);
        refTick = int24(predicted >> 3);
        // H-1, last transaction: push the price to the coming average, so the opening agrees.
        _swap(k, false, int256(1e27), TickMath.getSqrtPriceAtTick(refTick + 60));

        // H: the arbitrageur again goes first and takes the price back to the market.
        vm.roll(block.number + 1);
        _arbTo(k, SQRT_PRICE_1_1);
        assertEq(hook.openTickAverageOf(id), predicted, "one extreme opening moved the average");
        (, int24 t,,) = manager.getSlot0(id);
        assertLe(t < 0 ? -t : t, 1, "and the pool is at the market when the attacker acts");

        // Harvest: lift the price to the reference (a round trip on the resident band, closed
        // below), JIT there, loop, unwind, close at the market.
        _swap(k, false, int256(1e27), TickMath.getSqrtPriceAtTick(refTick + 1));
        int24 lo = ((refTick - 1200) / 60) * 60;
        int24 hi = ((refTick + 1200) / 60) * 60;
        modifyLiquidityRouter.modifyLiquidity(k, ModifyLiquidityParams(lo, hi, int256(JIT), 0), "");
        for (uint256 i = 0; i < p.loops; i++) {
            _loop();
        }
        modifyLiquidityRouter.modifyLiquidity(k, ModifyLiquidityParams(lo, hi, -int256(JIT), 0), "");
        _moveTo(k, SQRT_PRICE_1_1);

        (attacker, reserve) = _pnl(s0);
        console2.log("opening pushed to tick", int256(top));
        console2.log("average after one fold, ticks", int256(refTick));
        console2.log("band +- ticks", int256(p.band));
        console2.log("resident liquidity (ether)", p.resident / 1e18);
        console2.log("kappaX64", p.kappa);
        console2.log("loops", p.loops);
        console2.log("attacker pnl, both lost boundaries included (wei)", attacker);
        console2.log("reserve pnl at market (wei)", reserve);
    }

    /// 20,000 ether in +-12.7%, the organic gain for that depth, 80 loops (~11M gas in one
    /// unlock; break-even is ~38).
    function test_OneExtremeOpeningMovesTheAverageOnlyByTheClamp() public {
        (int256 attacker, int256 reserve, int24 refTick) = _run(Params(1200, 20_000 ether, 7_268_715, 80));

        assertLe(attacker, 0, "the attacker is paid after paying the arbitrageur twice");
        assertGe(reserve, 0, "out of the reserve");
    }

    /// No loop at all: ONE build-and-unwind, the shape the README's held-price fuzz uses, in
    /// a shallow concentrated pool. The bound fails without the ORC-1 amplifier.
    function test_ASingleHarvestInAShallowBandDoesNotPay() public {
        (int256 attacker, int256 reserve,) = _run(Params(600, 1_000 ether, 12_000_000, 1));
        assertLe(attacker, 0, "a single harvest pays after both boundaries are paid for");
        assertGe(reserve, 0, "out of the reserve");
    }
}
