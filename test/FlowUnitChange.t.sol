// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {Deployers} from "v4-core-test/utils/Deployers.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";

import {VaneHookHarness} from "./utils/VaneHookHarness.sol";
import {Fixtures} from "./utils/Fixtures.sol";

/// The gain is belief per flow unit and the flow variance is flow units squared. Re-allowlisting
/// a pool at a different unit used to carry both over verbatim, so shrinking the unit a
/// thousandfold, which is the remedy `FlowUnmeasurable` points an operator at, multiplied what
/// every trader was charged per wei a thousandfold. Both are now converted to the new unit.
contract FlowUnitChangeTest is Test, Deployers {
    using PoolIdLibrary for PoolKey;

    VaneHookHarness internal hook;
    PoolKey internal k;
    PoolId internal id;

    function setUp() public {
        deployFreshManagerAndRouters();
        deployMintAndApprove2Currencies();
        uint160 flags = uint160(
            Hooks.BEFORE_INITIALIZE_FLAG | Hooks.AFTER_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG
                | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG | Hooks.AFTER_SWAP_RETURNS_DELTA_FLAG
        );
        address hookAddr = address(flags ^ (0x7E57 << 144));
        deployCodeTo(
            "VaneHookHarness.sol:VaneHookHarness", abi.encode(manager, Fixtures.config(), address(this)), hookAddr
        );
        hook = VaneHookHarness(hookAddr);
        k = PoolKey(currency0, currency1, 3000, 60, IHooks(hookAddr));
        id = k.toId();
        hook.allowPool(k);
        manager.initialize(k, SQRT_PRICE_1_1);
    }

    function testFuzz_AUnitChangePreservesTheGainPerWei(uint64 rawKappa, uint64 rawUnit) public {
        uint64 oldUnit = hook.flowUnitOf(id);
        uint64 newUnit = uint64(bound(rawUnit, 1e9, 1e18));
        uint64 kappaMax = uint64(Fixtures.config().kappaMaxX64);
        uint64 kappa = uint64(bound(rawKappa, 1, kappaMax));
        hook.setKappa(k, kappa);

        hook.allowPool(k, newUnit);

        uint256 expected = (uint256(kappa) * newUnit) / oldUnit;
        if (expected > kappaMax) expected = kappaMax;
        assertEq(hook.kappaOf(id), expected, "belief per new unit is belief per old unit times new/old");
        // Per wei the gain never grows: the conversion rounds down and the cap only lowers it.
        assertLe(hook.kappaOf(id) * uint256(oldUnit), uint256(kappa) * newUnit);
    }

    function test_AThousandfoldSmallerUnitCarriesAThousandfoldSmallerGain() public {
        hook.setKappa(k, 572_325);
        hook.allowPool(k, 1e9);
        assertEq(hook.kappaOf(id), 572, "the gain per wei is unchanged, not multiplied by 1000");
    }

    function test_AUnitChangeRescalesTheFlowVariance() public {
        hook.setFlowVar(k, 3_520_000);
        hook.allowPool(k, 1e13); // ten times larger: variance in units squared is 100 times smaller
        assertEq(hook.poolState(id).flowVarUnitsSq, 35_200);
    }

    function test_AVarianceTooLargeForTheNewUnitSaturates() public {
        hook.setFlowVar(k, type(uint64).max / 2);
        hook.allowPool(k, 1e9); // a thousand times smaller: the variance no longer fits
        assertEq(hook.poolState(id).flowVarUnitsSq, type(uint64).max, "held at the saturation sentinel");
    }

    function test_TheSameUnitLeavesTheGainAlone() public {
        hook.setKappa(k, 572_325);
        hook.setFlowVar(k, 3_520_000);
        hook.allowPool(k);
        assertEq(hook.kappaOf(id), 572_325);
        assertEq(hook.poolState(id).flowVarUnitsSq, 3_520_000);
    }
}
