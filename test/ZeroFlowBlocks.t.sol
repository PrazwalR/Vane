// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {console2} from "forge-std/Test.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {ModifyLiquidityParams} from "v4-core/types/PoolOperation.sol";

import {OrcBase} from "./utils/StaleReferenceBase.sol";
import {FlowVariance} from "../src/libraries/FlowVariance.sol";
import {HorizonVariance} from "../src/libraries/HorizonVariance.sol";

/// [ORC-3] The three estimators decay at different rates when fed zero samples. varOne and
/// the flow variance take one EWMA step per ACTIVE block, varK one per checkpoint (every
/// HORIZON_K = 5 blocks), all at lambda = 0.99. A sub-unit swap makes a block active with a
/// zero price move and zero flow, so a stream of them in a quiet pool shrinks U ~ 0.99^(n/2)
/// and varOne ~ 0.99^n while sigma shrinks only ~ 0.99^(n/10) and varK ~ 0.99^(n/5). lambda*
/// = sigma/2U then grows ~ 0.99^(-0.4n) and VR = varK/(K varOne) ~ 0.99^(-0.8n): the gain
/// switches on with no information in the market at all, and the controller multiplies it by
/// the inflated VR. A fully idle pool (no swaps) updates nothing, so this is the attacker's
/// doing, at one sub-unit swap per block.
/// A stream of swaps below one flow unit used to feed zero samples into the one-block variance
/// and the flow variance, decaying them faster than the horizon variance until the variance ratio
/// and the gain grew without bound, in a market with no information. Such blocks are no longer
/// samples. The audit's reproduction (ORC-3), inverted.
contract ZeroFlowBlocksTest is OrcBase {
    using PoolIdLibrary for PoolKey;

    PoolKey internal k;
    PoolId internal id;

    function _warm() internal {
        _deployHook(0x0C4D);
        k = PoolKey(currency0, currency1, 3000, 60, IHooks(address(hook)));
        id = k.toId();
        hook.allowPool(k);
        manager.initialize(k, SQRT_PRICE_1_1);
        modifyLiquidityRouter.modifyLiquidity(k, ModifyLiquidityParams(-120000, 120000, 20_000 ether, 0), "");
        hook.fundReserve(currency0, 1000 ether);
        hook.fundReserve(currency1, 1000 ether);
        // Honest martingale flow every block: the honest gain is zero.
        for (uint256 i = 0; i < 600; i++) {
            vm.roll(block.number + 1);
            bool z = uint256(keccak256(abi.encode("flow", i))) & 1 == 1;
            vm.startPrank(arb);
            _swapFree(k, z, -5 ether);
            vm.stopPrank();
        }
        assertEq(hook.kappaOf(id), 0, "precondition: honest gain is zero");
    }

    function _log(string memory tag) internal view {
        console2.log(tag);
        console2.log("  noise U (units)", FlowVariance.noiseScale(hook.poolState(id).flowVarUnitsSq));
        console2.log("  sigma X64 (K=5)", HorizonVariance.sigmaX64(hook.poolStateAux(id).varKX32, 5));
        console2.log(
            "  VR X32 (K=5)",
            HorizonVariance.varianceRatioX32(hook.poolStateAux(id).varKX32, hook.poolState(id).varOneX32, 5)
        );
        console2.log("  kappaX64", hook.kappaOf(id));
    }

    function test_quietPoolWithoutSwapsKeepsGainOff() public {
        _warm();
        vm.roll(block.number + 800);
        vm.startPrank(arb);
        _swapFree(k, false, -1e6);
        vm.stopPrank();
        _log("control: quiet, no swaps for 800 blocks");
        assertEq(hook.kappaOf(id), 0, "control: idleness alone does not switch the gain on");
    }

    function test_SubUnitSwapsEveryBlockLeaveTheGainOff() public {
        _warm();
        _log("after honest warm-up");
        uint256 firstOn;
        for (uint256 i = 0; i < 800; i++) {
            vm.roll(block.number + 1);
            vm.startPrank(arb);
            _swapFree(k, false, -1e6);
            vm.stopPrank();
            if (firstOn == 0 && hook.kappaOf(id) > 0) firstOn = i + 1;
        }
        _log("after 800 blocks of one sub-unit swap each");
        console2.log("blocks until the gain switched on", firstOn);
        assertEq(hook.kappaOf(id), 0, "blocks of sub-unit swaps are not samples, so the gain stays off");

        // What it does to the next honest trader: a 5-ether exact-input buy.
        vm.roll(block.number + 1);
        uint256 r0 = hook.reserveOf(currency0);
        uint256 c0Before = currency0.balanceOf(arb);
        vm.startPrank(arb);
        _swapFree(k, false, -5 ether);
        vm.stopPrank();
        uint256 taken = hook.reserveOf(currency0) - r0;
        uint256 received = currency0.balanceOf(arb) - c0Before;
        console2.log("honest 5-ether buy: currency0 received (wei)", received);
        console2.log("honest 5-ether buy: currency0 taken by the hook (wei)", taken);
        assertEq(taken, 0, "and the next honest trader pays nothing to the reserve");
    }
}
