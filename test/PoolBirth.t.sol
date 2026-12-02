// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test, console2} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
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
import {PoolState, PoolStateAux} from "../src/libraries/PoolStateLib.sol";

/// [GEN-1] The estimators are seeded from whatever price the pool is born at, and a pool
/// with no liquidity yet can be moved across any number of ticks for free. A single such
/// move, before the first LP arrives, writes one clamped sample into varOneX32 and varKX32.
/// varK decays only 1% per horizon CHECKPOINT, so that one free sample dominates sigma for
/// thousands of blocks and switches the gain on in a market whose price is a martingale.
///
/// [GEN-3] Any swap whose currency1 leg is below one flow unit raises the sticky
/// `flowUnmeasurable` flag and emits `FlowUnmeasurable`, whose documented meaning is "flowUnit
/// is too large for this currency's decimals". A one-wei-scale swap spoofs it on a pool
/// whose unit is correctly sized.
/// Price moves with no liquidity behind them, before a pool's first LP, used to train the
/// estimators: one free excursion switched the gain on in a martingale market and every honest
/// trade then paid about 1%. Blocks whose flow measures nothing are no longer samples, and only
/// the owner initializes. A dust swap also used to raise FlowUnmeasurable on a healthy pool; it
/// is now diagnosed at a checkpoint. The audit's reproductions (GEN-1, GEN-3), inverted.
contract PoolBirthTest is Test, Deployers {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    VaneHookHarness internal hook;
    PoolKey internal control;
    PoolKey internal polluted;

    address internal constant ATTACKER = address(0xBAD);

    function setUp() public {
        deployFreshManagerAndRouters();
        deployMintAndApprove2Currencies();

        uint160 flags = uint160(
            Hooks.BEFORE_INITIALIZE_FLAG | Hooks.AFTER_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG
                | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG | Hooks.AFTER_SWAP_RETURNS_DELTA_FLAG
        );
        address hookAddr = address(flags ^ (0x6E02 << 144));
        deployCodeTo(
            "VaneHookHarness.sol:VaneHookHarness", abi.encode(manager, Fixtures.config(), address(this)), hookAddr
        );
        hook = VaneHookHarness(hookAddr);

        // Two pools that differ only in tick spacing, which the hook never reads.
        control = PoolKey(currency0, currency1, 3000, 60, IHooks(hookAddr));
        polluted = PoolKey(currency0, currency1, 3000, 120, IHooks(hookAddr));
        hook.allowPool(control);
        hook.allowPool(polluted);
        manager.initialize(control, SQRT_PRICE_1_1);
        manager.initialize(polluted, SQRT_PRICE_1_1);

        MockERC20(Currency.unwrap(currency0)).mint(address(this), 10_000_000 ether);
        MockERC20(Currency.unwrap(currency1)).mint(address(this), 10_000_000 ether);
        MockERC20(Currency.unwrap(currency0)).approve(address(hook), type(uint256).max);
        MockERC20(Currency.unwrap(currency1)).approve(address(hook), type(uint256).max);
        hook.fundReserve(currency0, 1000 ether);
        hook.fundReserve(currency1, 1000 ether);
    }

    function _swap(PoolKey memory key, bool zeroForOne, int256 amount, uint160 limit) internal {
        swapRouter.swap(
            key,
            SwapParams({zeroForOne: zeroForOne, amountSpecified: amount, sqrtPriceLimitX96: limit}),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ""
        );
    }

    function _market(PoolKey memory key, bool zeroForOne, int256 amount) internal {
        _swap(key, zeroForOne, amount, zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1);
    }

    function _tick(PoolKey memory key) internal view returns (int24 t) {
        (, t,,) = manager.getSlot0(key.toId());
    }

    /// A free excursion before liquidity: the price is walked up 2,000 ticks a block for
    /// twelve blocks, across two horizon checkpoints, then put straight back to 1:1. The
    /// attacker holds no tokens and spends only gas: with no liquidity every swap exchanges
    /// nothing.
    function _freeExcursion() internal {
        MockERC20 t0 = MockERC20(Currency.unwrap(currency0));
        MockERC20 t1 = MockERC20(Currency.unwrap(currency1));
        assertEq(t0.balanceOf(ATTACKER) + t1.balanceOf(ATTACKER), 0, "the attacker has no tokens at all");

        vm.startPrank(ATTACKER);
        for (uint256 i = 0; i < 12; i++) {
            vm.roll(block.number + 1);
            _swap(polluted, false, -1, TickMath.getSqrtPriceAtTick(int24(int256((i + 1) * 2000))));
        }
        vm.roll(block.number + 1);
        _swap(polluted, true, -1, SQRT_PRICE_1_1);
        vm.stopPrank();

        assertEq(t0.balanceOf(ATTACKER) + t1.balanceOf(ATTACKER), 0, "and it cost none");
        (uint160 sp,,,) = manager.getSlot0(polluted.toId());
        assertEq(sp, SQRT_PRICE_1_1, "and the price is back where it was born");
    }

    /// The same martingale market on both pools: every block one 10-ether swap, direction
    /// alternating, which aligned windows read as zero gain (README, "Status"). Returns the
    /// NET offsets the hook kept from each pool's flow (takes minus payouts), in wei; the
    /// pool trades near 1:1 so the two currencies are summed.
    function _martingale(uint256 blocks) internal returns (uint256 tookControl, uint256 tookPolluted) {
        int256 netC;
        int256 netP;
        for (uint256 i = 0; i < blocks; i++) {
            vm.roll(block.number + 1);
            bool z = i % 2 == 0;
            int256 r = int256(hook.reserveOf(currency0) + hook.reserveOf(currency1));
            _market(control, z, -10 ether);
            int256 r2 = int256(hook.reserveOf(currency0) + hook.reserveOf(currency1));
            _market(polluted, z, -10 ether);
            int256 r3 = int256(hook.reserveOf(currency0) + hook.reserveOf(currency1));
            netC += r2 - r;
            netP += r3 - r2;
        }
        assertGe(netC, 0, "control net");
        assertGe(netP, 0, "polluted net");
        tookControl = uint256(netC);
        tookPolluted = uint256(netP);
    }

    function test_AFreeExcursionAtBirthLeavesTheGainOff() public {
        _freeExcursion();

        // The LPs arrive, identically, on both pools.
        modifyLiquidityRouter.modifyLiquidity(control, ModifyLiquidityParams(-120000, 120000, 200_000 ether, 0), "");
        modifyLiquidityRouter.modifyLiquidity(polluted, ModifyLiquidityParams(-120000, 120000, 200_000 ether, 0), "");

        PoolStateAux memory ac = hook.poolStateAux(control.toId());
        PoolStateAux memory ap = hook.poolStateAux(polluted.toId());
        console2.log("varK after birth, control  :", ac.varKX32);
        console2.log("varK after birth, polluted :", ap.varKX32);

        (uint256 tookControl, uint256 tookPolluted) = _martingale(400);

        uint256 kc = hook.kappaOf(control.toId());
        uint256 kp = hook.kappaOf(polluted.toId());
        console2.log("kappa after 400 martingale blocks, control  :", kc);
        console2.log("kappa after 400 martingale blocks, polluted :", kp);
        console2.log("varK, control  :", hook.poolStateAux(control.toId()).varKX32);
        console2.log("varK, polluted :", hook.poolStateAux(polluted.toId()).varKX32);
        console2.log("offsets taken from honest flow, control  :", tookControl);
        console2.log("offsets taken from honest flow, polluted :", tookPolluted);

        assertEq(kc, 0, "a martingale market leaves the gain off");
        assertEq(kp, 0, "a free excursion before any liquidity no longer switches it on");
        assertLe(tookPolluted, tookControl, "and honest flow on that pool is not charged for it");
    }

    /// varK forgets 1% per checkpoint, not per block, so the one free sample is still
    /// switching the gain on two thousand blocks (about seven hours at 12 s) later.
    function test_NoFreeSampleSurvivesThousandsOfBlocks() public {
        _freeExcursion();
        modifyLiquidityRouter.modifyLiquidity(control, ModifyLiquidityParams(-120000, 120000, 200_000 ether, 0), "");
        modifyLiquidityRouter.modifyLiquidity(polluted, ModifyLiquidityParams(-120000, 120000, 200_000 ether, 0), "");

        (, uint256 tookEarly) = _martingale(1000);
        (uint256 tookControl, uint256 tookLate) = _martingale(1000);
        console2.log("taken from honest flow, polluted, blocks    0-1000:", tookEarly);
        console2.log("taken from honest flow, polluted, blocks 1000-2000:", tookLate);
        console2.log("taken from honest flow, control,  blocks 1000-2000:", tookControl);
        console2.log("kappa after 2000 blocks, control  :", hook.kappaOf(control.toId()));
        console2.log("kappa after 2000 blocks, polluted :", hook.kappaOf(polluted.toId()));
        assertEq(hook.kappaOf(control.toId()), 0, "control stays off");
        assertEq(hook.kappaOf(polluted.toId()), 0, "nor 2,000 blocks later");
        assertEq(tookLate, 0, "and honest flow is never charged");
    }

    /// GEN-3: a dust swap on a correctly sized pool raises the "flow unit too large" record.
    function test_ADustSwapDoesNotRaiseFlowUnmeasurable() public {
        modifyLiquidityRouter.modifyLiquidity(control, ModifyLiquidityParams(-120000, 120000, 200_000 ether, 0), "");

        // Ordinary flow measures fine at the shipped unit: the unit is not too large.
        for (uint256 i = 0; i < 3; i++) {
            vm.roll(block.number + 1);
            _market(control, i % 2 == 0, -10 ether);
        }
        vm.roll(block.number + 1);
        _market(control, true, -1 ether);
        assertGt(hook.poolState(control.toId()).flowVarUnitsSq, 0, "real flow is measured");
        assertFalse(hook.poolState(control.toId()).flowUnmeasurable, "precondition: no record");

        // Anyone: a swap of 1e9 wei of currency1, a millionth of the unit, then ordinary flow
        // through the next checkpoint, where the condition is now diagnosed.
        vm.recordLogs();
        vm.prank(address(this));
        _market(control, false, -1e9);
        for (uint256 i = 0; i < 12; i++) {
            vm.roll(block.number + 1);
            _market(control, i % 2 == 0, -10 ether);
        }

        bytes32 wanted = keccak256("FlowUnmeasurable(bytes32,uint64)");
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bool found;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics.length > 0 && logs[i].topics[0] == wanted) found = true;
        }
        assertFalse(found, "a dust swap no longer raises the 'flow unit too large' alarm");
        assertFalse(hook.poolState(control.toId()).flowUnmeasurable, "and sets no record");
    }
}
