// The four steps of a swap, for Act VI. Code excerpts are copied unedited from src/ (an
// elided run of lines is marked "// …"); if the contract changes, update them here.

export const STEPS = [
  {
    n: "01",
    fn: "beforeSwap",
    name: "The block rollover",
    where: "On chain · VaneHook",
    vane: true,
    role: "At the first swap of a new block: commits the belief the last block walked to, decays it by θ, folds the previous block’s opening tick into the slow average, and runs the 5-block checkpoint, unless this swap may be paid, in which case the checkpoint waits at most one extra horizon.",
    fns: "beforeSwap · _advanceBlock · _foldOpening · _horizonDue",
    events: "BeliefUpdated (at checkpoints)",
    path: "src/VaneHook.sol",
    code: `        PoolId id = key.toId();
        bytes32 word = _state[id];
        if (uint32(block.number) != PoolStateLib.lastBlockOf(word)) {
            PoolState memory s = PoolStateLib.unpackState(word);
            PoolStateAux memory a = PoolStateLib.unpackAux(_aux[id], s.lastBlock);
            _advanceBlock(id, s, a, params.zeroForOne);
            _state[id] = PoolStateLib.packState(s);
            _aux[id] = PoolStateLib.packAux(a, s.lastBlock);
        }`,
  },
  {
    n: "02",
    fn: "swap",
    name: "The swap, on the curve",
    where: "On chain · Uniswap v4 PoolManager",
    vane: false,
    role: "The PoolManager executes the trade on the concentrated-liquidity curve, unchanged. The curve keeps settlement; VANE does not reshape it. The hook reads the result in afterSwap.",
    fns: "PoolManager.swap (Uniswap v4 core)",
    events: "Swap(id, sender, amount0, amount1, sqrtPriceX96, liquidity, tick, fee)",
    path: "v4-core · IPoolManager",
    code: `event Swap(
    PoolId indexed id,
    address indexed sender,
    int128 amount0,
    int128 amount1,
    uint160 sqrtPriceX96,
    uint128 liquidity,
    int24 tick,
    uint24 fee
);`,
  },
  {
    n: "03",
    fn: "afterSwap",
    name: "Measure, walk, price, settle",
    where: "On chain · VaneHook",
    vane: true,
    role: "Measures the swap’s flow in whole flow units, at most 2³² per block. Walks the belief and prices the walk’s average. Converts currency0 offsets at the reference. Bounds any payout by the pool fee and the reserve, and settles through the PoolManager’s ERC-6909 claims.",
    fns: "afterSwap · _recordSwap · BeliefState.walkAverage · _referenceTick · _clampPayout · _capToReserve · _settleOrTake",
    events: "ERC-6909 Transfer · PayoutTruncated · FlowUnmeasurable",
    path: "src/VaneHook.sol",
    code: `    int256 private constant PRICED_FLOW_BOUND = int256(1) << 32;

    function _priced(int64 accum) private pure returns (int256 v) {
        v = int256(accum);
        // One unsigned comparison for the common case: v + B lies in [0, 2B] exactly when
        // |v| <= B. An int64 plus 2^32 cannot overflow.
        unchecked {
            if (uint256(v + PRICED_FLOW_BOUND) > uint256(2 * PRICED_FLOW_BOUND)) {
                v = v > 0 ? PRICED_FLOW_BOUND : -PRICED_FLOW_BOUND;
            }
        }
    }`,
  },
  {
    n: "04",
    fn: "_stepHorizon",
    name: "Taking a reading",
    where: "On chain · every ≥ 5 blocks",
    vane: true,
    role: "σ from the 5-block horizon variance, the noise scale U from Route A, depth D from manipulation-resistant liquidity. The open-loop gain is λ* − λ_amm, scaled by ¼, then the variance-ratio controller moves it. A saturated estimator sets the gain to zero.",
    fns: "_stepHorizon · HorizonVariance.sigmaX64 · FlowVariance.noiseScale · DepthLib.depthX64 · KappaLib.kappaX64 · VarianceRatio.step",
    events: "BeliefUpdated · FlowEstimateSaturated",
    path: "src/VaneHook.sol",
    code: `        uint256 sigmaX64 = HorizonVariance.sigmaX64(a.varKX32, horizon);
        uint256 noiseA = FlowVariance.noiseScale(s.flowVarUnitsSq);

        uint256 depth = DepthLib.depthX64(_manipulationResistantLiquidity(id), sqrtPriceX96, flowUnitOf(id));

        // …
        uint256 openLoop =
            (KappaLib.kappaX64(depth, sigmaX64, noiseA * Q64x64.ONE_X64_U, KAPPA_MAX_X64) * uint256(GAIN_SCALE_X32))
                >> 32;`,
  },
];

// From the README gas table (forge, measured at steady state across separate transactions).
export const GAS = [
  ["Swap, no belief", 21648],
  ["First swap of an ordinary block", 27375],
  ["Swap paid or charged by an active belief", 41282],
  ["Horizon checkpoint", 42114],
  ["Paid first swap of a block, checkpoint due", 47369],
  ["Checkpoint forced onto a paid swap · rare, attacker-paid", 61970],
  ["Same, paid in currency0", 64698],
] as const;
