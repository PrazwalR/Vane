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

import {VaneHookHarness} from "./VaneHookHarness.sol";
import {Fixtures} from "./Fixtures.sol";
import {PoolState, PoolStateAux} from "../../src/libraries/PoolStateLib.sol";

/// Shared setup for the oracle-domain PoCs. Same deployment pattern as test/AtomicHarvest.t.sol:
/// v4 Deployers, the harness at a flag-mined address, production parameters.
abstract contract OrcBase is Test, Deployers {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    VaneHookHarness internal hook;
    address internal arb;

    function _deployHook(uint16 salt) internal {
        deployFreshManagerAndRouters();
        deployMintAndApprove2Currencies();
        uint160 flags = uint160(
            Hooks.BEFORE_INITIALIZE_FLAG | Hooks.AFTER_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG
                | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG | Hooks.AFTER_SWAP_RETURNS_DELTA_FLAG
        );
        address hookAddr = address(flags ^ (uint160(salt) << 144));
        deployCodeTo(
            "VaneHookHarness.sol:VaneHookHarness", abi.encode(manager, Fixtures.config(), address(this)), hookAddr
        );
        hook = VaneHookHarness(hookAddr);
        MockERC20(Currency.unwrap(currency0)).approve(hookAddr, type(uint256).max);
        MockERC20(Currency.unwrap(currency1)).approve(hookAddr, type(uint256).max);

        arb = makeAddr("arb");
        MockERC20(Currency.unwrap(currency0)).mint(arb, 1e30);
        MockERC20(Currency.unwrap(currency1)).mint(arb, 1e30);
        vm.startPrank(arb);
        MockERC20(Currency.unwrap(currency0)).approve(address(swapRouter), type(uint256).max);
        MockERC20(Currency.unwrap(currency1)).approve(address(swapRouter), type(uint256).max);
        vm.stopPrank();
    }

    function _swap(PoolKey memory k, bool zeroForOne, int256 amount, uint160 limit) internal {
        (uint160 now_,,,) = manager.getSlot0(k.toId());
        if (zeroForOne ? now_ <= limit : now_ >= limit) return;
        swapRouter.swap(
            k,
            SwapParams({zeroForOne: zeroForOne, amountSpecified: amount, sqrtPriceLimitX96: limit}),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ""
        );
    }

    function _swapFree(PoolKey memory k, bool zeroForOne, int256 amount) internal {
        _swap(k, zeroForOne, amount, zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1);
    }

    /// Moves the price to `target` with one large exact-input swap that stops at the limit.
    function _moveTo(PoolKey memory k, uint160 target) internal {
        (uint160 now_,,,) = manager.getSlot0(k.toId());
        if (now_ == target) return;
        _swap(k, now_ > target, -int256(1e27), target);
    }

    function _arbTo(PoolKey memory k, uint160 target) internal {
        vm.startPrank(arb);
        _moveTo(k, target);
        vm.stopPrank();
    }

    struct Snap {
        uint256 t0;
        uint256 t1;
        uint256 h0;
        uint256 h1;
    }

    function _snap() internal view returns (Snap memory s) {
        s.t0 = currency0.balanceOfSelf();
        s.t1 = currency1.balanceOfSelf();
        s.h0 = hook.reserveOf(currency0);
        s.h1 = hook.reserveOf(currency1);
    }

    /// Valued at 1:1, which is the true (market) price in every scenario here.
    function _pnl(Snap memory s) internal view returns (int256 attacker, int256 reserve) {
        attacker = _diff(currency0.balanceOfSelf(), s.t0) + _diff(currency1.balanceOfSelf(), s.t1);
        reserve = _diff(hook.reserveOf(currency0), s.h0) + _diff(hook.reserveOf(currency1), s.h1);
    }

    function _diff(uint256 now_, uint256 before) internal pure returns (int256) {
        return now_ >= before ? int256(now_ - before) : -int256(before - now_);
    }

    function _accum(PoolKey memory k) internal view returns (int64) {
        return hook.poolStateAux(k.toId()).flowAccum;
    }
}
