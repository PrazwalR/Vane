// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {console2} from "forge-std/Test.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {ModifyLiquidityParams} from "v4-core/types/PoolOperation.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";

import {OrcBase} from "./utils/StaleReferenceBase.sol";

/// [ORC-2] `_manipulationResistantLiquidity` takes the minimum of the liquidity read at two
/// consecutive checkpoints, which defeats flash liquidity at ONE checkpoint
/// (test/Hardening.t.sol). It does not defeat flash liquidity at EVERY checkpoint, and that
/// costs nothing: the checkpoint is read in beforeSwap of the opening swap of a due block, so
/// "add liquidity, sub-unit swap, remove liquidity" inside one unlock sets the reading, and
/// under flash accounting the add and remove net out. Whoever opens the due block chooses the
/// depth, and with a sub-unit swap that walks no flow it also chooses WHEN the checkpoint runs
/// (direction picked so `_horizonDue` never defers it).
///
/// Inflating depth drives lambda_amm = 2/D toward zero, so kappa = (lambda* - lambda_amm)/4
/// turns positive on a pool whose price is a martingale, where the honest estimate is zero,
/// and the attacker sets its level by sizing the JIT. That is the gain the ORC-1 loop is
/// priced at.
/// Depth is read at a checkpoint from in-range liquidity, which liquidity added and removed
/// around every checkpoint inside one unlock used to inflate for free, switching the gain on in a
/// martingale market at a level the attacker chose. Liquidity added in the transaction is now
/// discounted from the reading. The audit's reproduction (ORC-2) with its assertions inverted.
contract CheckpointDepthTest is OrcBase {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    PoolKey internal k;

    function _setUp() internal {
        _deployHook(0x0C2B);
        k = PoolKey(currency0, currency1, 3000, 60, IHooks(address(hook)));
        hook.allowPool(k);
        manager.initialize(k, SQRT_PRICE_1_1);
        modifyLiquidityRouter.modifyLiquidity(k, ModifyLiquidityParams(-120000, 120000, 20_000 ether, 0), "");
        hook.fundReserve(currency0, 1000 ether);
        hook.fundReserve(currency1, 1000 ether);
    }

    /// Martingale order flow: each block one 5-ether swap in a pseudo-random direction.
    function _honest(uint256 i) internal {
        bool z = uint256(keccak256(abi.encode("flow", i))) & 1 == 1;
        vm.startPrank(arb);
        _swapFree(k, z, -5 ether);
        vm.stopPrank();
    }

    function _run(bool attack, uint256 jitLiquidity) internal returns (uint256 maxKappa) {
        _setUp();
        PoolId id = k.toId();
        for (uint256 i = 0; i < 600; i++) {
            vm.roll(block.number + 1);
            uint256 since = uint32(block.number) - hook.poolStateAux(id).checkpointBlock;
            if (attack && since >= 5) {
                // Top of the due block: JIT, a sub-unit swap on the side that cannot be paid
                // (so the checkpoint is not deferred), JIT out. One unlock on mainnet.
                // The belief _horizonDue reads is the one committed at this rollover.
                int256 belief = int256(hook.poolState(id).deltaX64) + int256(uint256(hook.kappaOf(id)))
                    * int256(hook.poolStateAux(id).flowAccum);
                (, int24 t,,) = manager.getSlot0(id);
                int24 lo = ((t - 600) / 60) * 60;
                int24 hi = ((t + 600) / 60) * 60;
                modifyLiquidityRouter.modifyLiquidity(k, ModifyLiquidityParams(lo, hi, int256(jitLiquidity), 0), "");
                _swapFree(k, belief < 0, -1e6);
                modifyLiquidityRouter.modifyLiquidity(k, ModifyLiquidityParams(lo, hi, -int256(jitLiquidity), 0), "");
                assertEq(hook.poolStateAux(id).checkpointBlock, uint32(block.number), "attacker ran the checkpoint");
            }
            _honest(i);
            uint256 kk = hook.kappaOf(id);
            if (kk > maxKappa) maxKappa = kk;
        }
        console2.log(attack ? "with JIT at every checkpoint" : "honest flow only");
        console2.log("  final kappaX64", hook.kappaOf(id));
        console2.log("  max kappaX64  ", maxKappa);
    }

    function test_honestMartingaleFlowKeepsGainOff() public {
        uint256 m = _run(false, 0);
        assertEq(m, 0, "control: a martingale price never switches the gain on");
    }

    function test_JitAtEveryCheckpointDoesNotSwitchTheGainOn() public {
        uint256 m = _run(true, 1_000_000_000 ether);
        assertEq(m, 0, "JIT at every checkpoint no longer switches the gain on in a martingale market");
    }

    /// The attacker sizes the JIT to place the gain: smaller JIT, smaller inflation.
    function test_JitSizeDoesNotTuneTheGain() public {
        uint256 big = _run(true, 1_000_000_000 ether);
        uint256 small = _run(true, 60_000 ether);
        console2.log("gain with 1e9-ether JIT", big);
        console2.log("gain with 6e4-ether JIT", small);
        assertEq(big, small, "and the JIT size no longer tunes it");
    }
}
