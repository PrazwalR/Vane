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
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";

import {VaneHookHarness} from "./utils/VaneHookHarness.sol";
import {Fixtures} from "./utils/Fixtures.sol";

/// A randomized attempt at the economic guarantee: starting from no belief, no sequence of
/// swaps (all four quadrants, random price limits so partial fills and empty-tick jumps
/// occur), JIT liquidity, block boundaries with an arbitrageur restoring the price first in
/// every block, across two pools that share one reserve, may leave the reserve worse off
/// once every pool is closed back at its starting price. It also requires that the hook
/// never makes a swap revert.
abstract contract EconomicFuzzBase is Test, Deployers {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    VaneHookHarness internal hook;
    PoolKey[2] internal keys;
    address internal lp = makeAddr("honestLP");
    address internal arb = makeAddr("arb");

    uint24[3] internal FEES = [uint24(500), 3000, 10_000];
    int24[3] internal SPACINGS = [int24(10), 60, 200];

    struct Jit {
        uint8 pool;
        int24 lo;
        int24 hi;
        uint256 liq;
    }

    Jit[] internal jits;
    uint256 internal unexpectedReverts;

    function _artifact() internal pure virtual returns (string memory);

    function setUp() public {
        deployFreshManagerAndRouters();
        deployMintAndApprove2Currencies();
        uint160 flags = uint160(
            Hooks.BEFORE_INITIALIZE_FLAG | Hooks.AFTER_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG
                | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG | Hooks.AFTER_SWAP_RETURNS_DELTA_FLAG
        );
        address hookAddr = address(flags ^ (0xA333 << 144));
        deployCodeTo(_artifact(), abi.encode(manager, Fixtures.config(), address(this)), hookAddr);
        hook = VaneHookHarness(hookAddr);
        MockERC20(Currency.unwrap(currency0)).approve(hookAddr, type(uint256).max);
        MockERC20(Currency.unwrap(currency1)).approve(hookAddr, type(uint256).max);
        hook.fundReserve(currency0, 100_000 ether);
        hook.fundReserve(currency1, 100_000 ether);

        address[2] memory who = [lp, arb];
        for (uint256 i = 0; i < 2; i++) {
            MockERC20(Currency.unwrap(currency0)).mint(who[i], 1e32);
            MockERC20(Currency.unwrap(currency1)).mint(who[i], 1e32);
            vm.startPrank(who[i]);
            MockERC20(Currency.unwrap(currency0)).approve(address(modifyLiquidityRouter), type(uint256).max);
            MockERC20(Currency.unwrap(currency1)).approve(address(modifyLiquidityRouter), type(uint256).max);
            MockERC20(Currency.unwrap(currency0)).approve(address(swapRouter), type(uint256).max);
            MockERC20(Currency.unwrap(currency1)).approve(address(swapRouter), type(uint256).max);
            vm.stopPrank();
        }
    }

    function testFuzz_NoSequenceDrainsTheReserve(
        uint8 tierA,
        uint8 tierB,
        uint64 rawKappaA,
        uint64 rawKappaB,
        uint16 rawDepth,
        uint8 rawSteps,
        uint256 seed
    ) public {
        uint256 depth = bound(rawDepth, 1, 10_000) * 1 ether; // 1 to 10,000 ether of L, wide
        for (uint256 p = 0; p < 2; p++) {
            uint256 t = bound(p == 0 ? tierA : tierB, 0, 2);
            // Distinct keys even on equal tiers: the second pool's spacing is doubled.
            keys[p] = PoolKey(currency0, currency1, FEES[t], SPACINGS[t] * int24(int256(p + 1)), IHooks(address(hook)));
            hook.allowPool(keys[p]);
            manager.initialize(keys[p], SQRT_PRICE_1_1);
            int24 edge = (60_000 / keys[p].tickSpacing) * keys[p].tickSpacing;
            vm.prank(lp);
            modifyLiquidityRouter.modifyLiquidity(
                keys[p], ModifyLiquidityParams(-edge, edge, int256(depth), bytes32(uint256(1))), ""
            );
        }
        hook.setKappa(keys[0], uint64(bound(rawKappaA, 1e6, 1e12)));
        hook.setKappa(keys[1], uint64(bound(rawKappaB, 1e6, 1e12)));
        vm.roll(block.number + 1);

        Snap memory s0 = _snap();
        uint256 steps = bound(rawSteps, 1, 24);
        for (uint256 i = 0; i < steps; i++) {
            seed = uint256(keccak256(abi.encode(seed, i)));
            uint256 action = seed % 10;
            uint8 p = uint8((seed >> 8) & 1);
            if (action < 6) _randomSwap(address(this), keys[p], seed >> 16);
            else if (action < 8) _addJit(p, seed >> 16);
            else if (action == 8) _removeJits();
            else _nextBlock();
        }

        _removeJits();
        for (uint256 p = 0; p < 2; p++) {
            _closeAt(address(this), keys[p], SQRT_PRICE_1_1);
        }

        (int256 attacker, int256 reserve) = _pnl(s0);
        assertEq(unexpectedReverts, 0, "the hook must never make a swap revert");
        assertGe(reserve, 0, "no sequence may leave the reserve worse off");
        attacker; // reported by -vv on failure via the reserve assertion
    }

    // ------------------------------------------------------------------ actions

    function _randomSwap(address who, PoolKey memory k, uint256 r) internal {
        bool zeroForOne = r & 1 == 1;
        bool exactIn = r & 2 == 2;
        // Log-uniform size between 1e15 and ~3e22 wei.
        uint256 size = (uint256(1e15) << ((r >> 2) % 25)) + ((r >> 8) % 1e15);
        uint160 limit;
        (uint160 now_, int24 tick,,) = manager.getSlot0(k.toId());
        if ((r >> 64) % 3 == 0) {
            limit = zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1;
        } else {
            int256 off = int256((r >> 80) % 40_000) + 1;
            int256 t = zeroForOne ? int256(tick) - off : int256(tick) + off;
            if (t < TickMath.MIN_TICK + 1) t = TickMath.MIN_TICK + 1;
            if (t > TickMath.MAX_TICK - 1) t = TickMath.MAX_TICK - 1;
            limit = TickMath.getSqrtPriceAtTick(int24(t));
        }
        if (zeroForOne ? limit >= now_ : limit <= now_) return;
        _trySwap(who, k, zeroForOne, exactIn ? -int256(size) : int256(size), limit);
    }

    function _addJit(uint8 p, uint256 r) internal {
        PoolKey memory k = keys[p];
        (, int24 tick,,) = manager.getSlot0(k.toId());
        int24 s = k.tickSpacing;
        int256 centre = int256(tick) + int256((r % 20_001)) - 10_000;
        int256 half = int256(((r >> 32) % 50) + 1) * s;
        int256 lo = ((centre - half) / s) * s;
        int256 hi = lo + 2 * half;
        if (lo < (TickMath.MIN_TICK / s) * s || hi > (TickMath.MAX_TICK / s) * s) return;
        uint256 liq = (((r >> 64) % 10_000_000) + 1) * 1 ether;
        // Positions far from 1:1 can need more than int128 of a token; that is v4, not the hook.
        try modifyLiquidityRouter.modifyLiquidity(k, ModifyLiquidityParams(int24(lo), int24(hi), int256(liq), 0), "") {
            jits.push(Jit(p, int24(lo), int24(hi), liq));
        } catch {}
    }

    function _removeJits() internal {
        while (jits.length > 0) {
            Jit memory j = jits[jits.length - 1];
            jits.pop();
            modifyLiquidityRouter.modifyLiquidity(
                keys[j.pool], ModifyLiquidityParams(j.lo, j.hi, -int256(j.liq), 0), ""
            );
        }
    }

    /// A new block, whose first transaction is an arbitrageur trading each pool back to the
    /// market price of 1:1.
    function _nextBlock() internal {
        vm.roll(block.number + 1);
        for (uint256 p = 0; p < 2; p++) {
            _closeAt(arb, keys[p], SQRT_PRICE_1_1);
        }
    }

    function _closeAt(address who, PoolKey memory k, uint160 target) internal {
        (uint160 now_,,,) = manager.getSlot0(k.toId());
        if (now_ == target) return;
        _trySwap(who, k, now_ > target, -int256(1e27), target);
    }

    function _trySwap(address who, PoolKey memory k, bool zeroForOne, int256 amount, uint160 limit) internal {
        vm.prank(who);
        try swapRouter.swap(
            k,
            SwapParams({zeroForOne: zeroForOne, amountSpecified: amount, sqrtPriceLimitX96: limit}),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ""
        ) {}
        catch (bytes memory reason) {
            // v4's own SafeCastOverflow inside Pool.swap (an exact-output amount that needs
            // more than int128 of input at an extreme price) happens before afterSwap and is
            // not the hook's doing. Anything else (a wrapped hook revert, or the router's
            // sign checks failing because of the hook's delta) is counted.
            if (reason.length == 4 && bytes4(reason) == bytes4(0x93dafdf1)) return;
            console2.log("swap reverted, exactIn / zeroForOne:", amount < 0, zeroForOne);
            console2.logBytes(reason);
            unexpectedReverts++;
        }
    }

    // ------------------------------------------------------------------ accounting

    struct Snap {
        uint256 h0;
        uint256 h1;
        uint256 t0;
        uint256 t1;
    }

    function _snap() internal view returns (Snap memory s) {
        s.h0 = hook.reserveOf(currency0);
        s.h1 = hook.reserveOf(currency1);
        s.t0 = currency0.balanceOfSelf();
        s.t1 = currency1.balanceOfSelf();
    }

    function _pnl(Snap memory s) internal view returns (int256 attacker, int256 reserve) {
        reserve = _diff(hook.reserveOf(currency0), s.h0) + _diff(hook.reserveOf(currency1), s.h1);
        attacker = _diff(currency0.balanceOfSelf(), s.t0) + _diff(currency1.balanceOfSelf(), s.t1);
    }

    function _diff(uint256 a, uint256 b) internal pure returns (int256) {
        return a >= b ? int256(a - b) : -int256(b - a);
    }
}

contract EconomicFuzzLiveTest is EconomicFuzzBase {
    function _artifact() internal pure override returns (string memory) {
        return "VaneHookHarness.sol:VaneHookHarness";
    }
}
