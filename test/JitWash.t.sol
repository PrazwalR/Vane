// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test, console2} from "forge-std/Test.sol";
import {Deployers} from "v4-core-test/utils/Deployers.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {SwapParams, ModifyLiquidityParams} from "v4-core/types/PoolOperation.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {TransientStateLibrary} from "v4-core/libraries/TransientStateLibrary.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";

import {VaneHookHarness} from "./utils/VaneHookHarness.sol";
import {Fixtures} from "./utils/Fixtures.sol";
import {FlowVariance} from "../src/libraries/FlowVariance.sol";

/// Self-JIT wash flow. In ONE unlock the attacker adds a huge, narrow position around the
/// current price, swaps through it, and removes it. The swap's delta.amount1 is measured by
/// the hook as real net flow, but the attacker is its own counterparty: the LP fee comes
/// back to the attacker's position, the price barely moves, and with v4 flash accounting
/// only the net of the three legs is ever settled, so no capital is needed either.
contract JitWashAttacker is IUnlockCallback {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;
    using TransientStateLibrary for IPoolManager;

    IPoolManager internal immutable manager;

    constructor(IPoolManager m) {
        manager = m;
    }

    function attack(PoolKey calldata key, uint128 liquidity, bool zeroForOne, int256 amountSpecified) external {
        manager.unlock(abi.encode(key, liquidity, zeroForOne, amountSpecified));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        require(msg.sender == address(manager), "pm");
        (PoolKey memory key, uint128 liquidity, bool zeroForOne, int256 amountSpecified) =
            abi.decode(data, (PoolKey, uint128, bool, int256));

        (, int24 tick,,) = manager.getSlot0(key.toId());
        int24 s = key.tickSpacing;
        int24 base = tick / s * s;
        if (tick < 0 && tick % s != 0) base -= s;
        ModifyLiquidityParams memory p =
            ModifyLiquidityParams(base - 2 * s, base + 3 * s, int256(uint256(liquidity)), 0);

        manager.modifyLiquidity(key, p, "");
        manager.swap(
            key,
            SwapParams({
                zeroForOne: zeroForOne,
                amountSpecified: amountSpecified,
                sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            }),
            ""
        );
        p.liquidityDelta = -p.liquidityDelta;
        manager.modifyLiquidity(key, p, "");

        _clear(key.currency0);
        _clear(key.currency1);
        return "";
    }

    function _clear(Currency c) internal {
        int256 d = manager.currencyDelta(address(this), c);
        if (d < 0) {
            manager.sync(c);
            MockERC20(Currency.unwrap(c)).transfer(address(manager), uint256(-d));
            manager.settle();
        } else if (d > 0) {
            manager.take(c, address(this), uint256(d));
        }
    }
}

/// Wash flow through the trader's own temporary liquidity, added and removed inside one unlock,
/// used to count as the pool's flow: about 43,000 ether of it, nearly free under flash
/// accounting, pinned the flow estimate and held the gain at zero. Liquidity added in the
/// transaction is now discounted from every swap's flow and every checkpoint's depth. These are
/// the audit's reproductions (DOS-1, FL-4) with their assertions inverted.
contract JitWashTest is Test, Deployers {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    VaneHookHarness internal hook;
    PoolKey internal vaneKey;
    PoolId internal id;
    JitWashAttacker internal attacker;

    /// Enough net flow in one block to pin the flow variance at its ceiling at the default
    /// flow unit (the threshold is 10 * 2^32 units = 42,950 ether). Same order as the
    /// 43,000-ether swap in test/SaturationDoS.t.sol.
    int256 internal constant WASH = -50_000 ether;
    /// Attacker JIT liquidity: 500,000x the resident 2M-ether position, so residents see
    /// one part in 500,000 of the fee. Needs no capital: only the net delta is settled.
    uint128 internal constant JIT_L = 1e30;

    function setUp() public {
        deployFreshManagerAndRouters();
        deployMintAndApprove2Currencies();

        uint160 flags = uint160(
            Hooks.BEFORE_INITIALIZE_FLAG | Hooks.AFTER_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG
                | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG | Hooks.AFTER_SWAP_RETURNS_DELTA_FLAG
        );
        address hookAddr = address(flags ^ (0xD05E << 144));
        deployCodeTo(
            "VaneHookHarness.sol:VaneHookHarness", abi.encode(manager, Fixtures.config(), address(this)), hookAddr
        );
        hook = VaneHookHarness(hookAddr);

        vaneKey = PoolKey(currency0, currency1, 3000, 60, IHooks(hookAddr));
        id = vaneKey.toId();
        hook.allowPool(vaneKey);
        manager.initialize(vaneKey, SQRT_PRICE_1_1);

        // Identical to test/SaturationDoS.t.sol: a deep pool, 2M ether of resident liquidity.
        MockERC20(Currency.unwrap(currency0)).mint(address(this), 100_000_000 ether);
        MockERC20(Currency.unwrap(currency1)).mint(address(this), 100_000_000 ether);
        MockERC20(Currency.unwrap(currency0)).approve(address(modifyLiquidityRouter), type(uint256).max);
        MockERC20(Currency.unwrap(currency1)).approve(address(modifyLiquidityRouter), type(uint256).max);
        modifyLiquidityRouter.modifyLiquidity(vaneKey, ModifyLiquidityParams(-60000, 60000, 2_000_000 ether, 0), "");

        MockERC20(Currency.unwrap(currency0)).approve(address(hook), type(uint256).max);
        MockERC20(Currency.unwrap(currency1)).approve(address(hook), type(uint256).max);
        hook.fundReserve(currency0, 10_000 ether);
        hook.fundReserve(currency1, 10_000 ether);

        MockERC20(Currency.unwrap(currency0)).approve(address(swapRouter), type(uint256).max);
        MockERC20(Currency.unwrap(currency1)).approve(address(swapRouter), type(uint256).max);

        // The attacker holds a modest float, only to pay the net of each wash.
        attacker = new JitWashAttacker(manager);
        MockERC20(Currency.unwrap(currency0)).transfer(address(attacker), 1_000 ether);
        MockERC20(Currency.unwrap(currency1)).transfer(address(attacker), 1_000 ether);
    }

    function _swap(bool zeroForOne, int256 amount) internal {
        swapRouter.swap(
            vaneKey,
            SwapParams({
                zeroForOne: zeroForOne,
                amountSpecified: amount,
                sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            }),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ""
        );
    }

    /// The honest trending flow of test/SaturationDoS.t.sol, which brings the gain to life.
    function _honestBlock(uint256 i) internal {
        vm.roll(block.number + 1);
        _swap((i / 20) % 2 == 0, -100 ether);
        _swap((i / 20) % 2 == 0, -100 ether);
    }

    /// Attacker's holdings marked at the pool price, in currency1.
    function _attackerValue() internal view returns (uint256) {
        (uint160 sqrtP,,,) = manager.getSlot0(id);
        uint256 b0 = MockERC20(Currency.unwrap(currency0)).balanceOf(address(attacker));
        uint256 b1 = MockERC20(Currency.unwrap(currency1)).balanceOf(address(attacker));
        return FullMath.mulDiv(FullMath.mulDiv(b0, sqrtP, 1 << 96), sqrtP, 1 << 96) + b1;
    }

    /// One wash, as the last transaction of the current block. Returns its gas and the
    /// attacker's value change, marked at the same price before and after so honest-flow
    /// price drift does not enter the number.
    function _wash() internal returns (uint256 gasUsed, int256 pnl) {
        uint256 v0 = _attackerValue();
        uint256 g = gasleft();
        attacker.attack(vaneKey, JIT_L, false, WASH);
        gasUsed = g - gasleft();
        pnl = int256(_attackerValue()) - int256(v0);
    }

    /// Control: without the attacker the same honest flow switches the gain on.
    function test_Control_HonestFlowTurnsTheGainOn() public {
        uint256 firstLive = type(uint256).max;
        for (uint256 i = 0; i < 400; i++) {
            _honestBlock(i);
            if (firstLive == type(uint256).max && hook.kappaOf(id) > 0) firstLive = i;
        }
        console2.log("control: first block with kappa > 0:", firstLive);
        console2.log("control: kappa after 400 blocks     :", hook.kappaOf(id));
        assertGt(hook.kappaOf(id), 0, "control: the mechanism goes live");
    }

    /// One self-JIT wash every 200 blocks, starting before the gain exists, keeps the gain at
    /// zero through 1,200 blocks of the honest trending flow that switches it on by block 299
    /// in the control. With no belief and no gain the hook never prices the attacker's swaps,
    /// so the only costs are gas and the residents' sliver of the LP fee.
    function test_AWashDoesNotFreezeTheGain() public {
        uint256 maxKappa;
        uint256 washes;
        uint256 gasTotal;
        int256 pnlTotal;
        for (uint256 i = 0; i < 1200; i++) {
            _honestBlock(i);
            if (i % 200 == 0) {
                (uint256 g, int256 p) = _wash();
                gasTotal += g;
                pnlTotal += p;
                washes++;
            }
            uint256 k = hook.kappaOf(id);
            if (k > maxKappa) maxKappa = k;
        }

        console2.log("washes                         :", washes);
        console2.log("max kappa over 1,200 blocks    :", maxKappa);
        console2.log("attacker pnl, all washes (wei) :", pnlTotal);
        console2.log("attacker gas, all washes       :", gasTotal);
        console2.log("saturated record               :", hook.poolState(id).saturated);

        assertGt(maxKappa, 0, "the gain still turns on while the attacker washes");
        // 258 ether per round is the cost test/SaturationDoS.t.sol attributes to this attack.
    }

    /// Against a LIVE gain. A wash pins the flow variance for one sample, and the gate only
    /// zeroes the gain if a checkpoint reads that sample, so the attacker washes once per block
    /// until one does (bounded, because a checkpoint cannot be deferred past 2K blocks).
    /// The hook prices the priced part of the walk, which at a realistic gain is small.
    function test_AWashDoesNotKillALiveGain() public {
        for (uint256 i = 0; i < 400; i++) {
            _honestBlock(i);
        }
        uint256 live = hook.kappaOf(id);
        assertGt(live, 0, "precondition: the mechanism is live");

        uint256 washes;
        uint256 gasTotal;
        int256 pnlTotal;
        for (uint256 i = 0; i < 2 * uint256(Fixtures.config().horizonK) + 1 && hook.kappaOf(id) != 0; i++) {
            _honestBlock(400 + i);
            (uint256 g, int256 p) = _wash();
            gasTotal += g;
            pnlTotal += p;
            washes++;
            // The next block's opening swap rolls the wash into the estimate.
            vm.roll(block.number + 1);
            _swap(true, -1 ether);
        }
        assertGt(hook.kappaOf(id), 0, "washing through a temporary position does not withdraw the gain");

        uint256 back = type(uint256).max;
        for (uint256 i = 0; i < 2000; i++) {
            _honestBlock(i);
            if (hook.kappaOf(id) > 0) {
                back = i + 1;
                break;
            }
        }

        console2.log("kappa before attack                   :", live);
        console2.log("washes needed to hit a checkpoint     :", washes);
        console2.log("attacker gas, all washes              :", gasTotal);
        console2.log("attacker pnl, all washes (wei)        :", pnlTotal);
        console2.log("honest blocks until kappa > 0 again   :", back);
        assertLe(back, 1, "so nothing has to bring it back");
    }

    /// The same root cause through the other saturation path. A wash large enough to clamp
    /// the int64 flow accumulator is treated as "fabricated" at the next rollover, which
    /// discards the committed belief outright, whatever its size and whoever paid for it,
    /// without waiting for a checkpoint. Shown at the minimum flow unit an operator may set,
    /// where the bound is 9.2e9 ether of measured flow, carried by JIT liquidity for free.
    function test_AWashCannotClampTheAccumulator() public {
        hook.allowPool(vaneKey, 1e9);
        for (uint256 i = 0; i < 400; i++) {
            _honestBlock(i);
        }
        // A belief as honest flow would leave it, set directly to isolate the rollover rule.
        hook.setBelief(vaneKey, int256(uint256(1 << 64)) / 200);
        vm.roll(block.number + 1);
        _swap(true, -1 ether);
        int256 before = hook.beliefOf(id);
        assertGt(before, 0, "precondition: a live belief");

        uint256 v0 = _attackerValue();
        attacker.attack(vaneKey, 1e33, true, -1e28);
        int256 pnl = int256(_attackerValue()) - int256(v0);
        assertGt(hook.poolStateAux(id).flowAccum, -FlowVariance.ACCUM_BOUND, "the wash does not clamp the accumulator");

        vm.roll(block.number + 1);
        _swap(true, -1 ether);
        console2.log("belief before the wash          :", before);
        console2.log("belief after the next rollover  :", hook.beliefOf(id));
        console2.log("attacker pnl (wei)              :", pnl);
        assertTrue(hook.beliefOf(id) != 0, "the belief survives the next rollover");
    }

    /// The operator's only lever, the flow unit, does not raise the cost: at the maximum unit
    /// of 1e18 the ceiling is 4.3e10 ether of measured flow per block, which JIT liquidity
    /// below maxLiquidityPerTick still carries inside int128 deltas.
    function test_AWashCannotPinTheEstimate() public {
        hook.allowPool(vaneKey, 1e18);
        vm.roll(block.number + 1);
        uint256 v0 = _attackerValue();
        attacker.attack(vaneKey, 1e34, false, -5e28);
        int256 pnl = int256(_attackerValue()) - int256(v0);
        vm.roll(block.number + 1);
        _swap(true, -1 ether);
        console2.log("flowVar after one wash at unit 1e18:", hook.poolState(id).flowVarUnitsSq);
        console2.log("attacker pnl (wei)                 :", pnl);
        assertLt(hook.poolState(id).flowVarUnitsSq, type(uint64).max, "the estimate is not pinned at the ceiling");
    }
}
