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

import {VaneHook} from "../src/VaneHook.sol";
import {VaneHookHarness} from "./utils/VaneHookHarness.sol";
import {Fixtures} from "./utils/Fixtures.sol";

import {ZigzagAttacker} from "./utils/FlashAttackers.sol";

/// [FL-2] `_clampPayout` bounds a payout by the pool fee, but it clamps the AVERAGE belief over
/// the swap's walk. A swap that walks the belief from +a through zero to -(a - 2*fee) averages
/// exactly `fee`, so the clamp never binds, and it is paid the full potential drop
/// G(a) - G(a - 2*fee). Alternating such legs walks any belief back at its unclamped potential
/// G(X) = X^2 / (2 kappa), instead of the fee-clamped integral fee*X - fee^2/2 the README
/// promises ("the side the hook pays is bounded by the pool's own fee"). JIT liquidity returns
/// the LP fee on the large gross notional the legs trade.
///
/// Scenario: honest informed buyers build a belief in block N and pay for it. In block N+1 an
/// attacker walks it back to zero, once in small legs (what the clamp is designed for) and
/// once by zigzag, from the same state.
/// A swap whose walk crosses zero belief used to be priced at its average belief, near zero, so
/// the payout's fee clamp never bound, and alternating such swaps walked a belief back for its
/// whole unclamped potential. The walk is now split at zero. The audit's reproduction (FL-2), with
/// its assertions inverted.
contract FL2ZigzagFeeClampTest is Test, Deployers {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    VaneHookHarness internal hook;
    ZigzagAttacker internal attacker;
    PoolKey internal k;

    uint64 internal constant KAPPA = 264_511_594; // the replay simulator's median live gain

    function setUp() public {
        deployFreshManagerAndRouters();
        deployMintAndApprove2Currencies();

        uint160 flags = uint160(
            Hooks.BEFORE_INITIALIZE_FLAG | Hooks.AFTER_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG
                | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG | Hooks.AFTER_SWAP_RETURNS_DELTA_FLAG
        );
        address hookAddr = address(flags ^ (0xF1A6 << 144));
        deployCodeTo(
            "VaneHookHarness.sol:VaneHookHarness", abi.encode(manager, Fixtures.config(), address(this)), hookAddr
        );
        hook = VaneHookHarness(hookAddr);
        MockERC20(Currency.unwrap(currency0)).approve(hookAddr, type(uint256).max);
        MockERC20(Currency.unwrap(currency1)).approve(hookAddr, type(uint256).max);
        hook.fundReserve(currency0, 100_000 ether);
        hook.fundReserve(currency1, 100_000 ether);

        attacker = new ZigzagAttacker(manager, VaneHook(hookAddr));
        MockERC20(Currency.unwrap(currency0)).mint(address(attacker), 1_000_000 ether);
        MockERC20(Currency.unwrap(currency1)).mint(address(attacker), 1_000_000 ether);
    }

    function _pool(uint24 fee, int24 spacing) internal {
        k = PoolKey(currency0, currency1, fee, spacing, IHooks(address(hook)));
        hook.allowPool(k);
        manager.initialize(k, SQRT_PRICE_1_1);
        // Deep honest liquidity, so the informed flow barely moves the price.
        modifyLiquidityRouter.modifyLiquidity(k, ModifyLiquidityParams(-60_000, 60_000, 1_000_000 ether, 0), "");
        hook.setKappa(k, KAPPA);
    }

    function _bal(Currency c, address who) internal view returns (uint256) {
        return MockERC20(Currency.unwrap(c)).balanceOf(who);
    }

    function _reserve() internal view returns (int256) {
        return int256(hook.reserveOf(currency0)) + int256(hook.reserveOf(currency1));
    }

    /// Block N: honest informed buyers walk the belief up, paying the hook as they go.
    function _honestBuild(uint256 notional) internal returns (int256 paid) {
        vm.roll(block.number + 1);
        int256 r0 = _reserve();
        swapRouter.swap(
            k,
            SwapParams({
                zeroForOne: false, amountSpecified: -int256(notional), sqrtPriceLimitX96: TickMath.MAX_SQRT_PRICE - 1
            }),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ""
        );
        paid = _reserve() - r0;
    }

    function _walkBack(bool zigzag) internal returns (int256 pnl, int256 reserveDelta) {
        (uint160 start,,,) = manager.getSlot0(k.toId());
        int24 w = k.tickSpacing * 60;
        ZigzagAttacker.Plan memory p = ZigzagAttacker.Plan({
            jitLo: -w,
            jitHi: w,
            jitL: 100_000_000 ether,
            legs: 200,
            zigzag: zigzag,
            startSqrt: start,
            steps: zigzag ? 10 : 50
        });
        uint256 a0 = _bal(currency0, address(attacker));
        uint256 a1 = _bal(currency1, address(attacker));
        int256 r0 = _reserve();
        attacker.run(k, p);
        pnl = int256(_bal(currency0, address(attacker))) - int256(a0) + int256(_bal(currency1, address(attacker)))
            - int256(a1);
        reserveDelta = _reserve() - r0;
    }

    function _run(uint24 fee, int24 spacing, uint256 notional, int256 minRatioX10) internal {
        _pool(fee, spacing);
        int256 builderPaid = _honestBuild(notional);
        vm.roll(block.number + 1);

        uint256 snap = vm.snapshotState();
        (int256 plainPnl, int256 plainReserve) = _walkBack(false);
        vm.revertToState(snap);
        (int256 zzPnl, int256 zzReserve) = _walkBack(true);

        console2.log("fee tier (pips)", uint256(fee));
        console2.log("  honest builders paid the reserve        ", builderPaid);
        console2.log("  plain walk-back: attacker P&L           ", plainPnl);
        console2.log("  plain walk-back: reserve change         ", plainReserve);
        console2.log("  zigzag walk-back: attacker P&L          ", zzPnl);
        console2.log("  zigzag walk-back: reserve change        ", zzReserve);
        console2.log("  reserve net over build+walk, plain      ", builderPaid + plainReserve);
        console2.log("  reserve net over build+walk, zigzag     ", builderPaid + zzReserve);

        minRatioX10;
        assertLe(zzPnl, plainPnl, "zigzagging across zero earns no more than walking straight back");
        assertGe(builderPaid + zzReserve, 0, "the reserve keeps what the builders paid, less clamped payouts");
    }

    /// 5bp tier: the clamp should hold a payout to 0.05%; zigzag collects ~10x that.
    function test_ZigzagAcrossZeroIsClamped_5bp() public {
        _run(500, 10, 650 ether, 80);
    }

    /// 0.3% tier.
    function test_ZigzagAcrossZeroIsClamped_30bp() public {
        _run(3000, 60, 650 ether, 15);
    }
}
