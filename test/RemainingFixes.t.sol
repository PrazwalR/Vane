// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {Deployers} from "v4-core-test/utils/Deployers.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {ModifyLiquidityParams} from "v4-core/types/PoolOperation.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";

import {VaneHookHarness} from "./utils/VaneHookHarness.sol";
import {Fixtures} from "./utils/Fixtures.sol";
import {FlowVariance} from "../src/libraries/FlowVariance.sol";
import {Q64x64} from "../src/libraries/Q64x64.sol";
import {VaneConfig, VaneConfigLib} from "../src/config/VaneConfig.sol";

/// A token whose `decimals()` returns two words rather than one.
contract LongDecimalsToken {
    fallback() external {
        assembly {
            mstore(0, 6)
            mstore(0x20, 6)
            return(0, 0x40)
        }
    }
}

/// A token whose `decimals()` reverts.
contract RevertingDecimalsToken {
    fallback() external {
        revert("no decimals");
    }
}

contract ConfigProbe {
    function validate(VaneConfig memory c) external pure {
        VaneConfigLib.validate(c);
    }
}

/// The second round of the 26 November audit's fixes, each pinned directly.
contract RemainingFixesTest is Test, Deployers {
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
        address hookAddr = address(flags ^ (0x2F1A << 144));
        deployCodeTo(
            "VaneHookHarness.sol:VaneHookHarness", abi.encode(manager, Fixtures.config(), address(this)), hookAddr
        );
        hook = VaneHookHarness(hookAddr);
        k = PoolKey(currency0, currency1, 3000, 60, IHooks(hookAddr));
        id = k.toId();
        hook.allowPool(k);
        manager.initialize(k, SQRT_PRICE_1_1);
    }

    /// AC-4. Re-allowlisting a live pool, to change its flow unit or for any reason, no longer
    /// resets its belief: that reset was an instant owner lever on the next swap's payout.
    function test_ReallowlistingALivePoolKeepsItsBelief() public {
        hook.setBelief(k, int256(uint256(1 << 64)) / 200);
        int256 before = hook.beliefOf(id);
        hook.allowPool(k);
        assertEq(hook.beliefOf(id), before, "same unit: kept");
        hook.allowPool(k, 1e11);
        assertEq(hook.beliefOf(id), before, "new unit: kept, as the belief is in units of price");
    }

    /// A pool coming back from disallowPool still starts from no belief, as the accumulation
    /// that carried on while it was off was never priced.
    function test_ReallowlistingAfterADisallowClearsTheBelief() public {
        hook.setBelief(k, int256(uint256(1 << 64)) / 200);
        hook.disallowPool(k);
        hook.allowPool(k);
        assertEq(hook.beliefOf(id), 0);
    }

    /// MATH-2. The noise scale is exact, not rounded to whole flow units.
    function test_TheNoiseScaleIsExact() public pure {
        // flowVar 7: sqrt(3.5) = 1.8708; whole units read 1.
        uint256 exact = FlowVariance.noiseScaleX64(7);
        assertApproxEqRel(exact, (18708 * Q64x64.ONE_X64_U) / 10_000, 0.0001e18);
        assertEq(FlowVariance.noiseScaleX64(0), 0);
        // The largest input stays in range.
        assertGt(FlowVariance.noiseScaleX64(type(uint64).max), 0);
    }

    function testFuzz_TheNoiseScaleIsNeverBelowTheWholeUnitFloor(uint64 flowVar) public pure {
        assertGe(FlowVariance.noiseScaleX64(flowVar), FlowVariance.noiseScale(flowVar) * Q64x64.ONE_X64_U);
    }

    /// TOK-3. Every nonzero uint64 is a flow unit.
    function test_TheWholeFlowUnitRangeIsAccepted() public {
        hook.allowPool(k, 1);
        assertEq(hook.flowUnitOf(id), 1);
        hook.allowPool(k, type(uint64).max);
        assertEq(hook.flowUnitOf(id), type(uint64).max);
        vm.expectRevert(VaneConfigLib.Vane__FlowUnitOutOfRange.selector);
        hook.allowPool(k, 0);
    }

    /// GEN-4b. A horizon the 16-bit checkpoint age cannot carry to its deferral bound is refused.
    function test_AHorizonTooLongIsRefused() public {
        ConfigProbe probe = new ConfigProbe();
        VaneConfig memory c = Fixtures.config();
        c.horizonK = 32_767;
        probe.validate(c);
        c.horizonK = 32_768;
        vm.expectRevert(VaneConfigLib.Vane__HorizonTooLong.selector);
        probe.validate(c);
    }

    /// MATH-4. deltaMax is held to 5%, where the second-order pricing error is negligible.
    function test_DeltaMaxIsHeldToFivePercent() public {
        ConfigProbe probe = new ConfigProbe();
        VaneConfig memory c = Fixtures.config();
        c.deltaMaxX64 = uint64(uint256(1 << 64) / 20);
        probe.validate(c);
        c.deltaMaxX64 += 1;
        vm.expectRevert(VaneConfigLib.Vane__DeltaMaxTooLarge.selector);
        probe.validate(c);
    }

    /// A token whose decimals() returns malformed data, or reverts, no longer makes allowPool
    /// revert; the reserve target falls back to the configured default.
    function test_MalformedDecimalsDoNotBlockAllowlisting() public {
        _allowWith(address(new LongDecimalsToken()));
        _allowWith(address(new RevertingDecimalsToken()));
    }

    function _allowWith(address odd) internal {
        address other = Currency.unwrap(currency1);
        (address c0, address c1) = odd < other ? (odd, other) : (other, odd);
        PoolKey memory pk = PoolKey(Currency.wrap(c0), Currency.wrap(c1), 3000, 60, k.hooks);
        hook.allowPool(pk);
        assertTrue(hook.allowlisted(pk.toId()));
        assertEq(hook.targetFor(pk, Currency.wrap(odd)), Fixtures.config().reserveTargetDefault);
    }

    /// MATH-3. A collection rounds up, so a sequence of tiny collections cannot each round to
    /// nothing.
    function test_ACollectionIsNeverRoundedToNothing() public {
        modifyLiquidityRouter.modifyLiquidity(k, ModifyLiquidityParams(-600, 600, 1_000 ether, 0), "");
        hook.setBelief(k, int256(uint256(1 << 64)) / 200);
        vm.roll(block.number + 1);
        uint256 before = hook.reserveOf(currency0);
        // An exact-input buy of two flow units, collected in currency0.
        swap(k, false, -int256(2 * uint256(Fixtures.config().flowUnit)), "");
        assertGt(hook.reserveOf(currency0), before, "the smallest collection is at least one wei");
    }
}
