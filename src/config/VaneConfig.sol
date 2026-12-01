// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

struct VaneConfig {


    uint64 thetaX64;

    uint64 varLambdaX32;

    uint64 flowLambdaX32;

    uint16 horizonK;

    uint64 controllerGainX32;

    uint64 controllerLeakX32;

    uint64 controllerDeadbandX32;

    uint64 kappaMaxX64;

    uint64 deltaMaxX64;

    uint64 deltaDustX64;

    int24 maxTickDelta;

    uint64 flowUnit;

    uint128 reserveTargetDefault;

    /// A fixed scale on Route A's open-loop gain, in X32: 1/4 is `ONE_X32 / 4`.
    ///
    /// This replaces Route B, the autocovariance cross-check, which was meant to catch Route
    /// A misjudging the informed share and shrink the gain when the two disagreed. In every
    /// regime the replay simulator produced it never identified a noise scale, so all it
    /// ever did was apply its unidentified penalty: a constant one quarter. It did that at
    /// a cost of 8,000 gas on the first swap of every block, which alone put a paid opening
    /// swap over budget. The quarter is kept, explicitly, so the gain is unchanged.
    uint64 gainScaleX32;
}

library VaneConfigLib {
    uint256 internal constant ONE_X32 = 1 << 32;
    uint256 internal constant ONE_X64 = 1 << 64;

    /// The whole uint64 range. The bounds were [1e9, 1e18] wei of currency1, absolute, so a quote
    /// token with four or fewer decimals, or a very low unit value, had no unit that measured
    /// its flow. Every product the unit enters stays in range across it: a walk is at most
    /// 2^33 units, so walkedWei < 2^97, and depth is liquidity times a price over the unit.
    uint64 internal constant MIN_FLOW_UNIT = 1;

    uint64 internal constant MAX_FLOW_UNIT = type(uint64).max;

    int24 internal constant MAX_ALLOWED_TICK_DELTA = 8000;

    error Vane__ThetaOutOfRange();
    error Vane__VarLambdaOutOfRange();
    error Vane__FlowLambdaOutOfRange();
    error Vane__HorizonTooShort();
    error Vane__HorizonTooLong();
    error Vane__ControllerGainZero();
    error Vane__ControllerGainTooLarge();
    error Vane__ControllerLeakZero();
    error Vane__ControllerLeakTooLarge();
    error Vane__DeadbandTooLarge();
    error Vane__KappaMaxZero();
    error Vane__DeltaMaxZero();
    error Vane__DeltaMaxTooLarge();
    error Vane__DeltaDustNotBelowMax();
    error Vane__MaxTickDeltaOutOfRange();
    error Vane__FlowUnitOutOfRange();
    error Vane__ReserveTargetZero();
    error Vane__GainScaleOutOfRange();

    function validate(VaneConfig memory c) internal pure {
        if (c.thetaX64 == 0 || uint256(c.thetaX64) >= ONE_X64) revert Vane__ThetaOutOfRange();

        if (c.varLambdaX32 == 0 || uint256(c.varLambdaX32) >= ONE_X32) {
            revert Vane__VarLambdaOutOfRange();
        }
        if (c.flowLambdaX32 == 0 || uint256(c.flowLambdaX32) >= ONE_X32) {
            revert Vane__FlowLambdaOutOfRange();
        }

        if (c.horizonK < 2) revert Vane__HorizonTooShort();
        // The checkpoint age is stored in 16 bits and a deferred checkpoint runs at twice the
        // horizon, so the horizon must leave that reachable.
        if (c.horizonK > 32_767) revert Vane__HorizonTooLong();

        if (c.controllerGainX32 == 0) revert Vane__ControllerGainZero();

        if (uint256(c.controllerGainX32) > ONE_X32 / 10) revert Vane__ControllerGainTooLarge();

        if (c.controllerLeakX32 == 0) revert Vane__ControllerLeakZero();

        if (uint256(c.controllerLeakX32) >= ONE_X32) revert Vane__ControllerLeakTooLarge();

        if (uint256(c.controllerDeadbandX32) >= ONE_X32) revert Vane__DeadbandTooLarge();

        if (c.kappaMaxX64 == 0) revert Vane__KappaMaxZero();
        if (c.deltaMaxX64 == 0) revert Vane__DeltaMaxZero();
        // 5%. The payout is priced from a second-order expansion of e^d, and the take side's
        // understates 1 - e^-d by 4.7% at the int64 limit of 0.5; within 5% the error is below
        // 0.01%, and the haircut covers it.
        if (c.deltaMaxX64 > uint64(ONE_X64 / 20)) revert Vane__DeltaMaxTooLarge();
        if (c.deltaDustX64 >= c.deltaMaxX64) revert Vane__DeltaDustNotBelowMax();

        if (c.maxTickDelta <= 0 || c.maxTickDelta > MAX_ALLOWED_TICK_DELTA) {
            revert Vane__MaxTickDeltaOutOfRange();
        }

        validateFlowUnit(c.flowUnit);

        if (c.reserveTargetDefault == 0) revert Vane__ReserveTargetZero();

        // Zero would switch the mechanism off for good; above one it would amplify a gain
        // whose estimate is already the optimistic reading of Kyle's model.
        if (c.gainScaleX32 == 0 || uint256(c.gainScaleX32) > ONE_X32) revert Vane__GainScaleOutOfRange();
    }

    function validateFlowUnit(uint64 flowUnit) internal pure {
        if (flowUnit < MIN_FLOW_UNIT || flowUnit > MAX_FLOW_UNIT) {
            revert Vane__FlowUnitOutOfRange();
        }
    }

    function loopGainX32(VaneConfig memory c) internal pure returns (uint256) {
        return (uint256(c.controllerGainX32) << 32) / uint256(c.controllerLeakX32);
    }
}
