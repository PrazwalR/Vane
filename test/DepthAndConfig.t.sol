// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test, console2} from "forge-std/Test.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";

import {DepthLib} from "../src/libraries/DepthLib.sol";
import {KappaLib} from "../src/libraries/KappaLib.sol";
import {VaneConfig, VaneConfigLib} from "../src/config/VaneConfig.sol";
import {VaneParameters} from "../script/VaneParameters.sol";

contract ConfigHarness {
    function validate(VaneConfig memory c) external pure {
        VaneConfigLib.validate(c);
    }
}

contract DepthAndConfigTest is Test {
    ConfigHarness internal harness;

    function setUp() public {
        harness = new ConfigHarness();
    }

    uint256 internal constant ONE_X32 = 1 << 32;
    uint256 internal constant ONE_X64 = 1 << 64;

    uint64 internal constant UNIT_FLOW = 1;

    function _validConfig() internal pure returns (VaneConfig memory c) {
        c = VaneParameters.config();
    }

    function test_Depth_AtUnitPriceEqualsLiquidity() public pure {
        uint160 sqrtPrice1 = uint160(1) << 96;
        uint128 liquidity = 1_000_000;

        uint256 d = DepthLib.depthX64(liquidity, sqrtPrice1, UNIT_FLOW);

        console2.log("depth at P=1 (Q64.64):", d);
        assertEq(d, uint256(liquidity) << 64, "depth must equal L at unit price");
    }

    function testFuzz_Depth_LinearInLiquidity(uint96 rawL, uint8 mult) public pure {
        uint128 l = uint128(bound(uint256(rawL), 1, type(uint96).max));
        uint256 m = bound(uint256(mult), 2, 10);
        uint160 sqrtPrice = uint160(1) << 96;

        uint256 d1 = DepthLib.depthX64(l, sqrtPrice, UNIT_FLOW);
        uint256 dm = DepthLib.depthX64(uint128(l * m), sqrtPrice, UNIT_FLOW);

        assertEq(dm, d1 * m, "depth must scale linearly with liquidity");
    }

    function test_Depth_ScalesWithSqrtPrice() public pure {
        uint128 l = 1_000_000;
        uint160 sqrtP1 = uint160(1) << 96;
        uint160 sqrtP4 = uint160(2) << 96;

        uint256 d1 = DepthLib.depthX64(l, sqrtP1, UNIT_FLOW);
        uint256 d4 = DepthLib.depthX64(l, sqrtP4, UNIT_FLOW);

        assertEq(d4, 2 * d1, "quadrupling price must double depth");
    }

    function test_Depth_ZeroLiquidityReturnsZeroNotRevert() public pure {
        assertEq(DepthLib.depthX64(0, uint160(1) << 96, UNIT_FLOW), 0, "zero liquidity gives zero depth");
        assertEq(DepthLib.depthX64(1000, 0, UNIT_FLOW), 0, "zero price gives zero depth");
    }

    /// `assertGe(d, 0)` on a uint256 cannot fail, so the test verified only that the call
    /// returned. Depth is monotone in both of its inputs and zero exactly when either is
    /// zero; those are properties an implementation can actually get wrong.
    function testFuzz_Depth_IsMonotoneAndNeverOverflows(uint128 liquidity, uint160 rawSqrtPrice) public pure {
        uint160 sqrtPrice = uint160(bound(uint256(rawSqrtPrice), TickMath.MIN_SQRT_PRICE, TickMath.MAX_SQRT_PRICE));
        uint256 d = DepthLib.depthX64(liquidity, sqrtPrice, UNIT_FLOW);

        if (liquidity == 0) {
            assertEq(d, 0, "no liquidity is no depth");
            return;
        }

        assertEq(DepthLib.depthX64(0, sqrtPrice, UNIT_FLOW), 0, "no liquidity is no depth");
        assertEq(DepthLib.depthX64(liquidity, 0, UNIT_FLOW), 0, "no price is no depth");
        assertEq(DepthLib.depthX64(liquidity, sqrtPrice, 0), 0, "no flow unit is no depth");

        // Monotone in liquidity: half the liquidity cannot buy more depth.
        assertLe(DepthLib.depthX64(liquidity / 2, sqrtPrice, UNIT_FLOW), d, "depth must rise with liquidity");

        // Monotone in the flow unit, inversely: a larger divisor cannot raise depth.
        assertLe(DepthLib.depthX64(liquidity, sqrtPrice, UNIT_FLOW * 2), d, "depth must fall as flowUnit grows");
    }

    function test_TargetDepth_MatchesClosedForm() public pure {
        uint256 U = 5 * ONE_X64;
        uint256 sigma = ONE_X64 / 50;

        uint256 dStar = DepthLib.targetDepthX64(U, sigma);

        assertApproxEqRel(dStar, 1000 * ONE_X64, 0.001e18, "D* must equal 4U/sigma");
    }

    function test_UnderReaction_MatchesKappaSign() public pure {
        uint256 U = 5 * ONE_X64;
        uint256 sigma = ONE_X64 / 50;
        uint256 dStar = DepthLib.targetDepthX64(U, sigma);

        uint256 deep = dStar * 2;
        uint256 shallow = dStar / 2;

        assertTrue(DepthLib.isUnderReacting(deep, U, sigma), "a deep pool under-reacts");
        assertFalse(DepthLib.isUnderReacting(shallow, U, sigma), "a shallow pool does not");

        uint256 kappaDeep = KappaLib.kappaX64(deep, sigma, U, type(uint64).max);
        uint256 kappaShallow = KappaLib.kappaX64(shallow, sigma, U, type(uint64).max);

        assertGt(kappaDeep, 0, "under-reacting pool must have positive kappa");
        assertEq(kappaShallow, 0, "over-reacting pool must have kappa clamped to zero");
    }

    function test_Config_ValidConfigPasses() public pure {
        VaneConfigLib.validate(_validConfig());
    }

    function test_Config_RevertsOnZeroLeak() public {
        VaneConfig memory c = _validConfig();
        c.controllerLeakX32 = 0;
        vm.expectRevert(VaneConfigLib.Vane__ControllerLeakZero.selector);
        harness.validate(c);
    }

    function test_Config_RevertsOnExcessiveGain() public {
        VaneConfig memory c = _validConfig();
        c.controllerGainX32 = uint64(ONE_X32 / 2);
        vm.expectRevert(VaneConfigLib.Vane__ControllerGainTooLarge.selector);
        harness.validate(c);
    }

    function test_Config_RevertsOnFlowUnitOutOfRange() public {
        VaneConfig memory c = _validConfig();

        // Every nonzero uint64 is a valid unit since the range was widened; zero is the only
        // invalid one.
        c.flowUnit = 0;
        vm.expectRevert(VaneConfigLib.Vane__FlowUnitOutOfRange.selector);
        harness.validate(c);

        c.flowUnit = 1;
        harness.validate(c);
        c.flowUnit = type(uint64).max;
        harness.validate(c);
    }

    function test_Config_RevertsOnShortHorizon() public {
        VaneConfig memory c = _validConfig();
        c.horizonK = 1;
        vm.expectRevert(VaneConfigLib.Vane__HorizonTooShort.selector);
        harness.validate(c);
    }

    function test_Config_RevertsOnThetaOutOfRange() public {
        VaneConfig memory c = _validConfig();
        c.thetaX64 = 0;
        vm.expectRevert(VaneConfigLib.Vane__ThetaOutOfRange.selector);
        harness.validate(c);
    }

    function test_Config_RevertsOnDustAboveMax() public {
        VaneConfig memory c = _validConfig();
        c.deltaDustX64 = c.deltaMaxX64;
        vm.expectRevert(VaneConfigLib.Vane__DeltaDustNotBelowMax.selector);
        harness.validate(c);
    }

    function test_Config_RevertsOnTickDeltaOutOfRange() public {
        VaneConfig memory c = _validConfig();
        c.maxTickDelta = 0;
        vm.expectRevert(VaneConfigLib.Vane__MaxTickDeltaOutOfRange.selector);
        harness.validate(c);

        c.maxTickDelta = 9000;
        vm.expectRevert(VaneConfigLib.Vane__MaxTickDeltaOutOfRange.selector);
        harness.validate(c);
    }

    function test_Config_NoFieldSilentlyTruncatesToZero() public pure {
        VaneConfig memory c = _validConfig();

        assertGt(c.thetaX64, 0, "theta must survive its cast");
        assertGt(c.varLambdaX32, 0, "var lambda must survive its cast");
        assertGt(c.flowLambdaX32, 0, "flow lambda must survive its cast");
        assertGt(c.kappaMaxX64, 0, "kappa max must survive its cast");
        assertGt(c.deltaMaxX64, 0, "delta max must survive its cast");
        assertGt(c.reserveTargetDefault, 0, "reserve target must survive its cast");

        assertEq(uint64(ONE_X64), 0, "1.0 in Q64.64 truncates to zero in a uint64");
        assertGt(uint64(ONE_X32), 0, "1.0 in Q32.32 fits a uint64");
    }

    function test_Config_LoopGainIsVisible() public pure {
        VaneConfig memory c = _validConfig();
        assertEq(VaneConfigLib.loopGainX32(c), ONE_X32, "equal eta and rho give unit gain");

        c.controllerLeakX32 = uint64(ONE_X32 / 1000);
        assertApproxEqRel(VaneConfigLib.loopGainX32(c), 10 * ONE_X32, 0.01e18, "smaller leak means larger gain");
    }

    function testFuzz_Config_ValidRangesAlwaysPass(
        uint64 rawTheta,
        uint64 rawVarLambda,
        uint16 rawK,
        uint64 rawGain,
        uint64 rawLeak
    ) public pure {
        VaneConfig memory c = _validConfig();
        c.thetaX64 = uint64(bound(uint256(rawTheta), 1, ONE_X64 - 1));
        c.varLambdaX32 = uint64(bound(uint256(rawVarLambda), 1, ONE_X32 - 1));
        c.horizonK = uint16(bound(uint256(rawK), 2, 32_767));
        c.controllerGainX32 = uint64(bound(uint256(rawGain), 1, ONE_X32 / 10));
        c.controllerLeakX32 = uint64(bound(uint256(rawLeak), 1, ONE_X32 - 1));

        VaneConfigLib.validate(c);
    }
}
