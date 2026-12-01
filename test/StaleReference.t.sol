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

/// The property is on the reserve: what the hook pays. A looping arbitrageur who brings JIT
/// liquidity can still end slightly above the plain arbitrage, by the LP fee its own position
/// earns on its own swaps, which is ordinary v4 JIT economics and paid by nobody's reserve; the
/// hook discounts flow against same-transaction liquidity, so those loops walk almost nothing.
///
/// The audit's reproductions of finding ORC-1, with their assertions inverted: these loops no
/// longer pay, because the hook does not pay in one currency in a block after collecting in the
/// other (see `VaneHook._applyOffset`). The finding: both currency0 references go stale together when the market moves, and the
/// one-fee payout haircut only covers staleness up to one fee. PRICED_FLOW_BOUND caps the
/// NET flow a block can walk, not the gross, so a closed loop (walk up 2^32 units, walk
/// back) can be repeated inside one block as often as gas allows. Each loop sells currency0
/// to the reserve at the stale reference.
///
/// Scenario A, no manipulation at all: the pool sits at a price, the market moves by more
/// than the pool fee between two blocks, and whoever trades first in the next block (the
/// arbitrageur) loops against the stale reference before arbitraging the pool to the market.
///
/// Scenario B, the README's own threat model (an arbitrageur trades the price back as the
/// first transaction of every block): after a genuine move the slow average is stale by
/// construction, so it does not bound the opening price on the side that matters, and the
/// attacker needs to hold the price across ONE boundary, not ~44.
///
/// Gains are set with the harness exactly as test/AtomicHarvest.t.sol does, at the level the
/// shipped estimators produce organically for this pool (OrganicKappaProbe: 7.27e6 for a
/// 0.3% pool with 20,000 ether of wide liquidity), or at the optimum f / 2^32 for the tier,
/// which is inside the 1e4..1e9 range the README's held-price fuzz covers.
contract StaleReferenceTest is OrcBase {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    uint256 internal constant UNIT = 1e12; // Fixtures flow unit
    int256 internal constant N_UNITS = int256(1 << 32) - int256(1 << 22); // just inside PRICED_FLOW_BOUND

    /// JIT liquidity for the loop. Inside one unlock it costs no capital (add and remove net
    /// out under flash accounting); its only job is to keep the loop at one price and return
    /// the LP fee to the attacker, so the resident LPs' share of the fee is what it leaks.
    uint256 internal constant JIT = 1_000_000_000 ether;

    PoolKey internal k;

    function _setUpPool(uint24 fee, int24 spacing, int24 staleTick, uint256 resident) internal {
        _deployHook(0x0C1A);
        k = PoolKey(currency0, currency1, fee, spacing, IHooks(address(hook)));
        hook.allowPool(k);
        manager.initialize(k, TickMath.getSqrtPriceAtTick(staleTick));
        int24 r = (120000 / spacing) * spacing;
        modifyLiquidityRouter.modifyLiquidity(k, ModifyLiquidityParams(-r, r, int256(resident), 0), "");
        hook.fundReserve(currency0, 100_000 ether);
        hook.fundReserve(currency1, 100_000 ether);
    }

    /// Runs a checkpoint with a sub-unit swap (zero flow), then installs the gain, so the next
    /// block does not re-run the controller and the gain is the one the loop is priced at.
    function _installKappa(uint64 kappa) internal {
        vm.roll(block.number + 6);
        vm.startPrank(arb);
        _swapFree(k, false, -1e6); // 1e6 wei < one flow unit: rolls the block, walks nothing
        vm.stopPrank();
        assertEq(hook.poolStateAux(k.toId()).checkpointBlock, uint32(block.number), "checkpoint ran");
        assertEq(_accum(k), 0, "no flow walked");
        hook.setKappa(k, kappa);
    }

    function _jitRange(int24 aroundTick) internal view returns (int24 lo, int24 hi) {
        int24 s = k.tickSpacing;
        lo = ((aroundTick - 1200) / s) * s;
        hi = ((aroundTick + 1200) / s) * s;
    }

    /// One closed loop at the current price: an exact-input buy walks the accumulator up to
    /// N_UNITS (the hook collects currency0 at the reference), then an exact-input sell walks
    /// it back to about zero (the hook pays currency1, which carries no reference at all).
    function _loop() internal {
        int256 a = _accum(k);
        int256 up = N_UNITS - a;
        if (up > 0) _swapFree(k, false, -up * int256(UNIT));
        a = _accum(k);
        if (a <= 0) return;
        (uint160 sp,,,) = manager.getSlot0(k.toId());
        // currency0 that buys back `a` units of currency1 at the current price, before the fee.
        uint256 c1 = uint256(a) * UNIT;
        uint256 c0 = FullMath.mulDiv(FullMath.mulDiv(c1, 1 << 96, sp), 1 << 96, sp);
        c0 = (c0 * 1_000_000) / (1_000_000 - k.fee);
        _swapFree(k, true, -int256(c0));
    }

    struct Result {
        int256 attacker;
        int256 reserve;
        uint256 gasPerLoop;
    }

    function _attackA(int24 staleTick, uint256 loops) internal returns (Result memory r) {
        Snap memory s0 = _snap();
        (int24 lo, int24 hi) = _jitRange(staleTick);
        ModifyLiquidityParams memory jit = ModifyLiquidityParams(lo, hi, int256(JIT), 0);
        modifyLiquidityRouter.modifyLiquidity(k, jit, "");
        uint256 g = gasleft();
        for (uint256 i = 0; i < loops; i++) {
            _loop();
        }
        r.gasPerLoop = (g - gasleft()) / loops;
        jit.liquidityDelta = -jit.liquidityDelta;
        modifyLiquidityRouter.modifyLiquidity(k, jit, "");
        _moveTo(k, SQRT_PRICE_1_1); // then arbitrage the pool to the market, as usual
        (r.attacker, r.reserve) = _pnl(s0);
    }

    function _baselineA() internal returns (int256 attacker, int256 reserve) {
        Snap memory s0 = _snap();
        _moveTo(k, SQRT_PRICE_1_1); // the plain arbitrage, nothing else
        (attacker, reserve) = _pnl(s0);
    }

    function _runA(uint24 fee, int24 spacing, int24 staleTick, uint64 kappa, uint256 loops)
        internal
        returns (Result memory r, int256 baseAttacker)
    {
        _setUpPool(fee, spacing, staleTick, 20_000 ether);
        _installKappa(kappa);

        // The market moves to 1:1 between this block and the next. Nothing on chain sees it.
        vm.roll(block.number + 1);

        uint256 snap = vm.snapshotState();
        (baseAttacker,) = _baselineA();
        vm.revertToState(snap);

        r = _attackA(staleTick, loops);
        console2.log("fee (hundredths of a bp)", fee);
        console2.log("  market move, ticks", staleTick);
        console2.log("  kappaX64", kappa);
        console2.log("  loops", loops);
        console2.log("  gas per loop (test routers)", r.gasPerLoop);
        console2.log("  plain arbitrage pnl     (wei)", baseAttacker);
        console2.log("  arbitrage + loops pnl   (wei)", r.attacker);
        console2.log("  reserve pnl at market   (wei)", r.reserve);
        console2.log("  reserve loss per loop   (wei)", -r.reserve / int256(loops));
    }

    // ------------------------------------------------------------------ scenario A

    /// 0.3% pool, a 1% move between blocks, the organically measured gain for this pool.
    function test_A_organicGain_30bp_1pctMove() public {
        (Result memory r, int256 base) = _runA(3000, 60, 100, 7_268_715, 40);
        assertGe(r.reserve, 0, "the reserve does not buy currency0 at the stale price at a loss");
    }

    /// 1% pool, a 3% move, gain at the tier optimum f/2^32 (inside the README's fuzzed range).
    function test_A_optimalGain_100bp_3pctMove() public {
        (Result memory r, int256 base) = _runA(10000, 200, 300, 42_000_000, 40);
        assertGe(r.reserve, 0, "nothing out of the reserve on a 3% candle");
    }

    /// 0.05% pool, a 0.3% move (a routine volatile block for ETH/USDC), gain f/2^32.
    function test_A_optimalGain_5bp_30bpMove() public {
        (Result memory r, int256 base) = _runA(500, 10, 30, 2_100_000, 40);
        assertGe(r.reserve, 0, "the lowest tier does not lose when the move exceeds its fee");
    }

    /// Control: the same loops with NO market move. The haircut covers a correct reference
    /// and the reserve gains on every loop. The leak is entirely the stale reference.
    function test_A_control_noMove_reserveGains() public {
        _setUpPool(3000, 60, 0, 20_000 ether);
        _installKappa(7_268_715);
        vm.roll(block.number + 1);
        Result memory r = _attackA(0, 40);
        console2.log("control: reserve pnl, no move (wei)", r.reserve);
        console2.log("control: attacker pnl, no move (wei)", r.attacker);
        assertGt(r.reserve, 0, "with a fresh reference the loop pays the reserve");
    }

    /// The mirror image, for a market that moved UP: the hook now pays currency0 at a stale-low
    /// reference. Belief walked down by exact-input sells (the hook collects currency1, which
    /// needs no reference) and back up by exact-input buys (the hook pays currency0 at
    /// max(avg, open + 1), both stale-low, bounded by an execution rate the attacker's own JIT
    /// pins at the same stale price). Payouts are fee-clamped and haircut, so the walk is kept
    /// inside the fee band.
    function test_A_upMove_payoutInCurrency0() public {
        _setUpPool(3000, 60, -100, 20_000 ether);
        _installKappa(12_000_000);
        vm.roll(block.number + 1);

        uint256 snap = vm.snapshotState();
        (int256 base,) = _baselineA();
        vm.revertToState(snap);

        Snap memory s0 = _snap();
        (int24 lo, int24 hi) = _jitRange(-100);
        ModifyLiquidityParams memory jit = ModifyLiquidityParams(lo, hi, int256(JIT), 0);
        modifyLiquidityRouter.modifyLiquidity(k, jit, "");
        int256 n = (int256((uint256(k.fee) << 64) / 1_000_000) * 95 / 100) / 12_000_000;
        uint256 loops = 40;
        for (uint256 i = 0; i < loops; i++) {
            int256 a = _accum(k);
            int256 down = n + a; // walk to -n
            if (down > 0) {
                (uint160 sp,,,) = manager.getSlot0(k.toId());
                uint256 c0 = FullMath.mulDiv(FullMath.mulDiv(uint256(down) * UNIT, 1 << 96, sp), 1 << 96, sp);
                _swapFree(k, true, -int256((c0 * 1_000_000) / (1_000_000 - k.fee)));
            }
            a = _accum(k);
            if (a < 0) _swapFree(k, false, a * int256(UNIT)); // exact-input buy of |a| units
        }
        jit.liquidityDelta = -jit.liquidityDelta;
        modifyLiquidityRouter.modifyLiquidity(k, jit, "");
        _moveTo(k, SQRT_PRICE_1_1);
        (int256 attacker, int256 reserve) = _pnl(s0);
        console2.log("up-move, payout side: plain arbitrage pnl (wei)", base);
        console2.log("up-move, payout side: arbitrage + loops pnl (wei)", attacker);
        console2.log("up-move, payout side: reserve pnl at market (wei)", reserve);
        assertGe(reserve, 0, "the reserve does not overpay currency0 at the stale-low price");
    }

    // ------------------------------------------------------------------ scenario B

    /// The README model: the arbitrageur takes the price back first in every block. A genuine
    /// 1% move happened some blocks ago, so the 1/64 average is still ~0.9% high. The attacker
    /// pushes the price up to the average as the LAST transaction of one block (and loses that
    /// push to the arbitrageur at the top of the next), then harvests in that next block. One
    /// boundary held, not 44, and everything the attacker paid is in the P&L below.
    function test_B_staleAverage_oneBoundary_30bp() public {
        _setUpPool(3000, 60, 100, 20_000 ether);
        PoolId id = k.toId();

        // The market moves to 1:1; an honest arbitrageur takes the pool there.
        vm.roll(block.number + 1);
        _arbTo(k, SQRT_PRICE_1_1);
        // Quiet honest blocks at the new price, each folding an honest opening into the average.
        for (uint256 i = 0; i < 6; i++) {
            vm.roll(block.number + 1);
            vm.startPrank(arb);
            _swapFree(k, false, -1e6);
            vm.stopPrank();
        }
        // Next checkpoint block: the gain is installed right after its sub-unit opening swap.
        while (true) {
            vm.roll(block.number + 1);
            vm.startPrank(arb);
            _swapFree(k, false, -1e6);
            vm.stopPrank();
            if (hook.poolStateAux(id).checkpointBlock == uint32(block.number)) break;
        }
        hook.setKappa(k, 12_000_000); // just under f / 2^32 for the 0.3% tier

        int256 avg = hook.openTickAverageOf(id);
        int24 avgTick = int24(avg >> 3);
        console2.log("stale average, ticks", avgTick);
        assertGt(avgTick, 80, "the average is still most of the way back at the old price");

        Snap memory s0 = _snap();

        // Block C, last transaction: push the price to the stale average, settled in currency1.
        _swap(k, false, int256(1e27), TickMath.getSqrtPriceAtTick(avgTick + 1));

        // Block H: the arbitrageur goes first and takes the price straight back.
        vm.roll(block.number + 1);
        _arbTo(k, SQRT_PRICE_1_1);
        (, int24 tickAfterArb,,) = manager.getSlot0(id);
        assertLe(tickAfterArb < 0 ? -tickAfterArb : tickAfterArb, 1, "the price is honest again when the attacker acts");

        // Harvest: lift the price to the reference through the resident liquidity (a round
        // trip on the resident curve, closed below), JIT at that price, loop, unwind, close.
        _swap(k, false, int256(1e27), TickMath.getSqrtPriceAtTick(avgTick + 1));
        (int24 lo, int24 hi) = _jitRange(avgTick);
        ModifyLiquidityParams memory jit = ModifyLiquidityParams(lo, hi, int256(JIT), 0);
        modifyLiquidityRouter.modifyLiquidity(k, jit, "");
        uint256 loops = 60;
        for (uint256 i = 0; i < loops; i++) {
            _loop();
        }
        jit.liquidityDelta = -jit.liquidityDelta;
        modifyLiquidityRouter.modifyLiquidity(k, jit, "");
        _moveTo(k, SQRT_PRICE_1_1);

        (int256 attacker, int256 reserve) = _pnl(s0);
        console2.log("scenario B, loops", loops);
        console2.log("  attacker pnl incl. the boundary it lost to the arb (wei)", attacker);
        console2.log("  reserve pnl at market (wei)", reserve);
        assertLe(attacker, 0, "one held boundary after a genuine move does not pay");
        assertGe(reserve, 0, "nor drain the reserve");
    }
}
