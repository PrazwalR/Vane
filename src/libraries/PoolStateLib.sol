// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

struct PoolState {
    int24 lastTick;
    uint32 lastBlock;
    uint64 varOneX32;
    /// EWMA of squared net per-block flow, in flow units squared. Deliberately NOT an
    /// X32 quantity: unlike varOneX32 and varKX32, the sample is not shifted before the
    /// EWMA, so this carries no fixed-point scale. It was named flowVarX32 for a while,
    /// which made the only unit convention in the codebase lie about its own value.
    uint64 flowVarUnitsSq;
    int64 deltaX64;
    bool saturated;
    /// Sticky record that this pool has seen a swap whose notional was too small to
    /// register as even one flow unit. The mirror image of `saturated`: that flag means
    /// the flow estimate overflowed, this one means it underflowed. Both make the estimate
    /// untrustworthy, but only this one is otherwise completely invisible — the gain simply
    /// stays at zero and nothing says why.
    bool flowUnmeasurable;
    /// The hook has collected currency0, or currency1, in the current block (`lastBlock`).
    /// Cleared at every block rollover. See `VaneHook._applyOffset`.
    bool took0;
    bool took1;
    /// A swap since the last checkpoint moved currency1 but measured no flow. Diagnosed at the
    /// checkpoint; see `VaneHook._stepHorizon`.
    bool subUnitSwap;
}

struct PoolStateAux {
    int24 checkpointTick;
    /// Stored as its distance below `PoolState.lastBlock`, in 16 bits and saturating, which
    /// is why packing needs the last block. Every reader only asks how long ago it was, and
    /// a gap of 65,535 blocks already exceeds any horizon, so saturating loses nothing.
    uint32 checkpointBlock;
    uint64 varKX32;
    uint64 kappaX64;
    /// This block's net flow in flow units. Stored in 40 bits: it saturates at
    /// `FlowVariance.ACCUM_BOUND`, far past the 2^32 units the walk prices and the variance
    /// can measure.
    int64 flowAccum;
    /// How far this block's priced flow has walked each way, in quanta of
    /// `ENVELOPE_QUANTUM` flow units, rounded outward: the walked range is within
    /// [-envLoQ * Q, envHiQ * Q]. Cleared at every rollover. See `VaneHook._applyOffset`.
    uint16 envHiQ;
    uint16 envLoQ;
    /// An average of the pool's opening ticks up to the previous block, in eighths of a
    /// tick. The reference currency0 conversions are bounded against; see
    /// `VaneHook._offsetAmount`. It lives here, in a word written once a block anyway,
    /// because a slot of its own cost 5,000 gas on the first swap of every block.
    int24 openTickAvgEighths;
}

library PoolStateLib {
    uint256 private constant MASK_24 = 0xFFFFFF;
    uint256 private constant MASK_32 = 0xFFFFFFFF;
    uint256 private constant MASK_64 = 0xFFFFFFFFFFFFFFFF;

    uint256 private constant OFFSET_LAST_BLOCK = 24;
    uint256 private constant OFFSET_VAR_ONE = 56;
    uint256 private constant OFFSET_FLOW_VAR = 120;
    uint256 private constant OFFSET_DELTA = 184;
    uint256 private constant OFFSET_SATURATED = 248;
    uint256 private constant OFFSET_FLOW_UNMEASURABLE = 249;
    uint256 private constant OFFSET_TOOK0 = 250;
    uint256 private constant OFFSET_TOOK1 = 251;
    uint256 private constant OFFSET_SUB_UNIT = 252;

    function packState(PoolState memory s) internal pure returns (bytes32 packed) {
        packed = bytes32(
            (uint256(uint24(s.lastTick)) & MASK_24) | ((uint256(s.lastBlock) & MASK_32) << OFFSET_LAST_BLOCK)
                | ((uint256(s.varOneX32) & MASK_64) << OFFSET_VAR_ONE)
                | ((uint256(s.flowVarUnitsSq) & MASK_64) << OFFSET_FLOW_VAR)
                | ((uint256(uint64(s.deltaX64)) & MASK_64) << OFFSET_DELTA)
                | ((s.saturated ? uint256(1) : uint256(0)) << OFFSET_SATURATED)
                | ((s.flowUnmeasurable ? uint256(1) : uint256(0)) << OFFSET_FLOW_UNMEASURABLE)
                | ((s.took0 ? uint256(1) : uint256(0)) << OFFSET_TOOK0)
                | ((s.took1 ? uint256(1) : uint256(0)) << OFFSET_TOOK1)
                | ((s.subUnitSwap ? uint256(1) : uint256(0)) << OFFSET_SUB_UNIT)
        );
    }

    /// The block a pool last rolled into, read without unpacking the rest of the word.
    /// beforeSwap runs on every swap and needs only this field to decide whether to roll.
    function lastBlockOf(bytes32 packed) internal pure returns (uint32) {
        return uint32((uint256(packed) >> OFFSET_LAST_BLOCK) & MASK_32);
    }

    function unpackState(bytes32 packed) internal pure returns (PoolState memory s) {
        uint256 raw = uint256(packed);
        s.lastTick = int24(uint24(raw & MASK_24));
        s.lastBlock = uint32((raw >> OFFSET_LAST_BLOCK) & MASK_32);
        s.varOneX32 = uint64((raw >> OFFSET_VAR_ONE) & MASK_64);
        s.flowVarUnitsSq = uint64((raw >> OFFSET_FLOW_VAR) & MASK_64);
        s.deltaX64 = int64(uint64((raw >> OFFSET_DELTA) & MASK_64));
        s.saturated = ((raw >> OFFSET_SATURATED) & 1) == 1;
        s.flowUnmeasurable = ((raw >> OFFSET_FLOW_UNMEASURABLE) & 1) == 1;
        s.took0 = ((raw >> OFFSET_TOOK0) & 1) == 1;
        s.took1 = ((raw >> OFFSET_TOOK1) & 1) == 1;
        s.subUnitSwap = ((raw >> OFFSET_SUB_UNIT) & 1) == 1;
    }

    uint256 private constant MASK_16 = 0xFFFF;
    uint256 private constant OFFSET_CHECKPOINT_AGE = 24;
    uint256 private constant OFFSET_VAR_K_AUX = 40;
    uint256 private constant OFFSET_KAPPA_AUX = 104;
    uint256 private constant OFFSET_FLOW_ACCUM_AUX = 168;
    uint256 private constant OFFSET_ENV_HI = 208;
    uint256 private constant OFFSET_ENV_LO = 220;
    uint256 private constant MASK_40 = 0xFFFFFFFFFF;
    uint256 private constant MASK_12 = 0xFFF;
    /// Flow units per envelope quantum: 2^21, so the priced range of +-2^32 units is 2,048
    /// quanta each way and fits 12 bits.
    int256 internal constant ENVELOPE_QUANTUM = int256(1) << 21;
    uint256 private constant OFFSET_OPEN_TICK_AVG = 232;

    function packAux(PoolStateAux memory a, uint32 lastBlock) internal pure returns (bytes32 packed) {
        uint256 age;
        unchecked {
            // Wrapping subtraction, matching how both blocks are truncated to 32 bits.
            age = uint256(uint32(lastBlock - a.checkpointBlock));
        }
        if (age > MASK_16) age = MASK_16;
        packed = bytes32(
            (uint256(uint24(a.checkpointTick)) & MASK_24) | (age << OFFSET_CHECKPOINT_AGE)
                | ((uint256(a.varKX32) & MASK_64) << OFFSET_VAR_K_AUX)
                | ((uint256(a.kappaX64) & MASK_64) << OFFSET_KAPPA_AUX)
                | ((uint256(uint64(a.flowAccum)) & MASK_40) << OFFSET_FLOW_ACCUM_AUX)
                | ((uint256(a.envHiQ) & MASK_12) << OFFSET_ENV_HI) | ((uint256(a.envLoQ) & MASK_12) << OFFSET_ENV_LO)
                | ((uint256(uint24(a.openTickAvgEighths)) & MASK_24) << OFFSET_OPEN_TICK_AVG)
        );
    }

    function unpackAux(bytes32 packed, uint32 lastBlock) internal pure returns (PoolStateAux memory a) {
        uint256 raw = uint256(packed);
        a.checkpointTick = int24(uint24(raw & MASK_24));
        unchecked {
            a.checkpointBlock = lastBlock - uint32((raw >> OFFSET_CHECKPOINT_AGE) & MASK_16);
        }
        a.varKX32 = uint64((raw >> OFFSET_VAR_K_AUX) & MASK_64);
        a.kappaX64 = uint64((raw >> OFFSET_KAPPA_AUX) & MASK_64);
        a.flowAccum = int64(int40(uint40((raw >> OFFSET_FLOW_ACCUM_AUX) & MASK_40)));
        a.envHiQ = uint16((raw >> OFFSET_ENV_HI) & MASK_12);
        a.envLoQ = uint16((raw >> OFFSET_ENV_LO) & MASK_12);
        a.openTickAvgEighths = int24(uint24((raw >> OFFSET_OPEN_TICK_AVG) & MASK_24));
    }
}
