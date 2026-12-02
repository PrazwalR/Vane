# VANE: reviewer's guide

This guide is the map: what to read, in what order, where each claim is proved, and how to check it yourself.
The [README](README.md) is the design write-up. Everything referenced here is in this repository, and none
of it needs the website.

## The project in one paragraph

VANE is a Uniswap v4 hook that reads its pool's own order flow, infers when the price is genuinely trending,
and shifts the quote by a signed belief δ: `P_effective = P_curve · e^δ`, capped at 1%. In a trend the next
buyer pays slightly more and the next seller receives slightly more, paid from a reserve the hook holds, so
informed flow pays for the information it carries and LPs lose less to arbitrage (LVR). There is no oracle and
no off-chain service. In a random market the gain is exactly zero and the hook does nothing.

## The live deployment

| | |
|---|---|
| Hook | [`0x151175138414903693C76B5546D2Ffe1cdB638c4`](https://sepolia.etherscan.io/address/0x151175138414903693C76B5546D2Ffe1cdB638c4#code) on Sepolia, source verified, permission flags `0x38C4`, created in block 12,251,516 |
| Pool | VANE-A / VANE-B, 0.3% fee, id `0x78daa8f7ede2ff8835999a283c70e9c6606e23f50555996b42d4dbb54d9ed726` |
| Site | [vane.prazwal.xyz](https://vane.prazwal.xyz). [/live](https://vane.prazwal.xyz/live) reads the hook from the chain in your browser |
| Every address | [`deployments.json`](deployments.json) |

To read the hook without the site:

```
H=0x151175138414903693C76B5546D2Ffe1cdB638c4
P=0x78daa8f7ede2ff8835999a283c70e9c6606e23f50555996b42d4dbb54d9ed726
R=https://ethereum-sepolia-rpc.publicnode.com
cast call $H "beliefOf(bytes32)(int256)" $P --rpc-url $R     # δ, Q64.64
cast call $H "kappaOf(bytes32)(uint256)" $P --rpc-url $R      # the gain κ, Q64.64
cast call $H "allowlisted(bytes32)(bool)" $P --rpc-url $R
```

A testnet has no traders, so the pool moves only when [`scripts/demo-flow.sh`](scripts/demo-flow.sh) trades
it. That script sends ordinary swaps through Uniswap's public test router from a normal wallet. It has no
special access: it cannot set the belief or the gain.

## Each claim and where it is proved

| Claim | Proof | Run |
|---|---|---|
| A sequence of trades that returns the belief to where it started pays nothing, however it is split | [`BeliefState.walkAverage`](src/libraries/BeliefState.sol#L41); `testFuzz_AClosedLoopNetsToZero` and `testFuzz_OutAndBackIsFree` in [`test/BeliefWalk.t.sol`](test/BeliefWalk.t.sol#L73) | `forge test --match-path test/BeliefWalk.t.sol` |
| No transaction can take value out of the reserve | [`test/AtomicHarvest.t.sol`](test/AtomicHarvest.t.sol): the 141-ether attack now costs the attacker 175. [`test/EconomicFuzz.t.sol`](test/EconomicFuzz.t.sol): 16,000 random sequences, no reserve loss | `forge test --match-path test/AtomicHarvest.t.sol -vv` |
| The offset is signed, not a fee | `test_Sign_OffsetIsSignedNotAFee` in [`test/SignConvention.t.sol`](test/SignConvention.t.sol) | `forge test --match-path test/SignConvention.t.sol` |
| The belief forms from flow alone and moves the execution price | [`test/OrganicBelief.t.sol`](test/OrganicBelief.t.sol#L98) | `forge test --match-path test/OrganicBelief.t.sol` |
| The belief and gain stay in bounds, the hook never mints claims it cannot back, the pool always swaps | [`test/invariant/VaneInvariants.t.sol`](test/invariant/VaneInvariants.t.sol#L134), 512 runs × 128 calls | `forge test --match-path "test/invariant/*"` |
| The gain is zero in a random market and switches on only above a variance ratio of 4 | README, [Status](README.md#status); [`test/Controller.t.sol`](test/Controller.t.sol); 102 random-walk replays, gain on in none | the simulator, below |
| LVR falls 0.24%, 1.79% and 6.49% on average at increasing trend strengths, and no run loses reserve | 306 replays of the compiled hook, reduced in [`frontend/generated/sim.json`](frontend/generated/sim.json) | `./sim/calibrate.sh` |
| Every audit finding that could move money is fixed and kept as a test | [Audit](#audit), below | `forge test` |
| It fits the contract size limit | 24,213 bytes, 363 under EIP-170 | `forge build --sizes src` |
| Gas per path, as in the README's table | [`test/Gas.t.sol`](test/Gas.t.sol), [`.gas-snapshot`](.gas-snapshot) | `forge snapshot --check` |

## Reading path

About ninety minutes, in this order.

**1. The README** (25 min). Read [The problem](README.md#the-problem), [The mechanism](README.md#the-mechanism),
[Settlement, and the attacks that shaped it](README.md#settlement-and-the-attacks-that-shaped-it),
[Status](README.md#status) and [Trust](README.md#trust).

**2. The hook, following one swap** (30 min). [`src/VaneHook.sol`](src/VaneHook.sol) only orchestrates; every
formula lives in a library.

| Step | Where | What happens |
|---|---|---|
| A pool is born | [`beforeInitialize`](src/VaneHook.sol#L531), [`afterInitialize`](src/VaneHook.sol#L543) | Only the owner may initialize an allowlisted key; the estimators are seeded |
| A swap arrives | [`beforeSwap`](src/VaneHook.sol#L579) | On the first swap of a block, the rollover runs before anything can move the price |
| The block rolls over | [`_advanceBlock`](src/VaneHook.sol#L785) | Nets the last block's flow, commits its walk, decays the belief, takes a variance sample |
| The opening price is recorded | [`_foldOpening`](src/VaneHook.sol#L895) | Folds this block's opening into a slow average, each pull clamped |
| A checkpoint falls due | [`_horizonDue`](src/VaneHook.sol#L1020), [`_stepHorizon`](src/VaneHook.sol#L908) | Every 5 blocks: the variances, the variance-ratio controller, and the new gain κ |
| The depth is read | [`_manipulationResistantLiquidity`](src/VaneHook.sol#L1043) | The smaller of the resident liquidity at this checkpoint and the last, so liquidity added in the same transaction, or only for the checkpoint, does not count |
| The swap settles | [`afterSwap`](src/VaneHook.sol#L596), [`_recordSwap`](src/VaneHook.sol#L665) | Measures the swap's flow and moves the belief along its walk |
| The offset is applied | [`_applyOffset`](src/VaneHook.sol#L1102) | Prices the swap at the average belief across its own walk |
| Collecting or paying | [`_take`](src/VaneHook.sol#L1175), [`_payout`](src/VaneHook.sol#L1200), [`_crossingWalk`](src/VaneHook.sol#L1151) | A walk across zero is split; a payout is clamped by the pool fee |
| The bounds | [`_capTake`](src/VaneHook.sol#L1256), [`_clampPayout`](src/VaneHook.sol#L1282) | A take is capped at 2% of the swap's currency0 leg |
| Converting currencies | [`_referenceTick`](src/VaneHook.sol#L1357), [`_toCurrency0`](src/VaneHook.sol#L1375) | Prices a currency0 offset at a reference the trader cannot set |
| Settling | [`_settleOrTake`](src/VaneHook.sol#L1454) | ERC-6909 claims: mint to collect, burn to pay |
| Liquidity is added | [`beforeAddLiquidity`](src/VaneHook.sol#L1483) | Records liquidity added in this transaction in transient storage; returns no delta |
| The owner | [`_allowPool`](src/VaneHook.sol#L248), [`fundReserve`](src/VaneHook.sol#L360), [`withdrawReserve`](src/VaneHook.sol#L400) | Allowlists pools and their flow unit; funds and withdraws the reserve |

**3. The maths** (20 min). Each library is pure and is unit-tested and fuzzed without a PoolManager.

| Library | What it computes |
|---|---|
| [`BeliefState.sol`](src/libraries/BeliefState.sol) | [`update`](src/libraries/BeliefState.sol#L12), [`decay`](src/libraries/BeliefState.sol#L7), [`walkAverage`](src/libraries/BeliefState.sol#L41) (the potential that makes loops telescope), [`revise`](src/libraries/BeliefState.sol#L74) (a falling gain shrinks the belief) |
| [`KappaLib.sol`](src/libraries/KappaLib.sol) | `κ = λ* − λ_amm`, with `λ* = σ/2U` and `λ_amm = 2/D` |
| [`FlowVariance.sol`](src/libraries/FlowVariance.sol) | `E[y²]` and the noise scale `U = √(E[y²]/2)` (Kyle's variance identity) |
| [`HorizonVariance.sol`](src/libraries/HorizonVariance.sol) | `Var(r_1)`, `Var(r_k)`, `σ` from the horizon, and the variance ratio |
| [`VarianceRatio.sol`](src/libraries/VarianceRatio.sol) | The leaky controller that keeps the gain off unless the price trends |
| [`DepthLib.sol`](src/libraries/DepthLib.sol) | `D = L·√P` and the target depth `D* = 4U/σ` |
| [`OffsetDelta.sol`](src/libraries/OffsetDelta.sol) | The belief turned into a token amount |
| [`Q64x64.sol`](src/libraries/Q64x64.sol) | Fixed point, square roots, EWMAs |
| [`PoolStateLib.sol`](src/libraries/PoolStateLib.sol) | Per-pool state packed into two words, with its bit budget documented |
| [`VaneConfig.sol`](src/config/VaneConfig.sol) | Every parameter, validated at construction ([`validate`](src/config/VaneConfig.sol#L77)); shipped values in [`script/VaneParameters.sol`](script/VaneParameters.sol) |

**4. The tests** (15 min). 317 tests in 41 suites, grouped by what they protect.

| Protects | Files in `test/` |
|---|---|
| The mechanism | `BeliefWalk`, `SignConvention`, `OrganicBelief`, `BeliefFeeBound`, `Exploit` |
| Against attacks, including every audit reproduction | `AtomicHarvest`, `EconomicFuzz`, `StaleReference`, `CapOverCredit`, `ExtremeOpening`, `ZeroCrossing`, `JitWash`, `CheckpointDepth`, `PoolBirth`, `ZeroFlowBlocks`, `FlowUnitChange`, `TokenFunding`, `ReserveTargetDecimals`, `RemainingFixes`, `SaturationDoS` |
| The estimators and the gain | `Variance`, `Controller`, `Integration`, `Saturation`, `DepthAndConfig` |
| Invariants and casts | `invariant/VaneInvariants` (driven by `invariant/VaneHandler.sol`), `Invariants`, `CastSafety` |
| The reserve, the owner and tokens | `ReserveSolvency`, `ReserveOwnership`, `Hardening`, `AccessControl`, `TokenAssumptions`, `Decimals` |
| Configuration and deployment | `ConfigValidation`, `ConfigRoundTrip`, `Deploy`, `TestnetDeployResume` |
| Gas | `Gas`, `Micro` |

The attack tests build on [`test/utils/FlashAttackers.sol`](test/utils/FlashAttackers.sol), which runs a whole
attack inside one PoolManager unlock, including liquidity added and removed around the swaps.

**5. The simulator** (optional). [`sim/`](sim) runs the compiled hook inside `revm` against Kyle-model order
flow. Nothing about the mechanism is reimplemented in Rust, so every number comes from the same bytecode that
is deployed. A VANE pool and a plain control pool share identical liquidity and the same noise flow; each gets
the arbitrage its own quote invites. The pools are built in Solidity
([`test/sim/SimStateDump.t.sol`](test/sim/SimStateDump.t.sol)) and dumped to disk; Rust
([`sim/src/main.rs`](sim/src/main.rs), [`flow.rs`](sim/src/flow.rs), [`evm.rs`](sim/src/evm.rs)) replays them.
It measures arbitrage profit marked at the fundamental, which is LVR, the variance ratio of each pool's
ticks, and the hook's reserve.

**6. The site** (optional). [`frontend/`](frontend) is a static Next.js site with no backend. Nothing on it is
typed by hand except the gas table and the code excerpts copied from `src/`.
[`lib/chain.ts`](frontend/lib/chain.ts) reads the hook in the visitor's browser: one batch of eth_calls every
15 seconds, and event logs from the deploy block. The simulation view is built from
[`generated/sim.json`](frontend/generated/sim.json), the test and coverage figures from
[`generated/status.json`](frontend/generated/status.json), which CI fails on if it drifts from the toolchain.

## How it was built

1. **Theory first.** An AMM's price impact `2/D` is fixed by deposits, while Kyle's efficient impact `σ/2U` is
   fixed by the market, so deep pools under-react. The correction `κ = λ* − λ_amm` needs `σ` and `U`, which the
   pool has to estimate from its own ticks and flow. Every formula was written as a pure library first, so the
   hook only orchestrates.
2. **The hook.** A signed offset settled through `afterSwapReturnDelta` and ERC-6909 claims, the two variance
   estimators, the depth and the gain, the variance-ratio controller, and a reserve that degrades gracefully.
3. **A negative result.** The Rust simulator, running the compiled bytecode, found the open-loop gain is
   identically zero when the pool's own flow creates the volatility, and that a correction exists only where
   the variance ratio exceeds 4. An unidentifiable cross-check (Route B) was removed for the same reason.
4. **Attacks shaped settlement.** An 11 October review found one transaction could build a belief and harvest
   it for 141 ether. Pricing every swap at the average belief across its own walk fixed it, and the follow-ups
   (conversion leaks, held prices, empty ticks) are in the README.
5. **Calibration.** 306 replays chose the decay (1/200 per block) and the horizon (5 blocks), and found the
   empty-tick bug.
6. **The audit,** 26–28 November: eight parallel reviews, every finding reproduced, fixed and kept as a test,
   below. Fitting the fixes meant removing the hook's unused callbacks to stay under the 24 KB limit.
7. **Sepolia.** A resumable deploy script ([`scripts/deploy-sepolia.sh`](scripts/deploy-sepolia.sh)), a
   dashboard that reads the chain, and a flow generator for the demo, which found the estimator's one
   remaining limit: it needs a swap in nearly every block.

## Audit

The audit ran 26–28 November 2026, before submission. Every finding rated Medium or above was first reproduced
with a passing proof of concept, then fixed, then kept in `test/` with its assertions inverted, so the suite
fails if the attack ever works again.

**Method.** The ethskills `audit` pipeline ran eight parallel domain reviews, each walking one
evm-audit-skills checklist: general, precision-math, erc20, defi-amm, oracles, flashloans, dos and
access-control. It was paired with the `ethskills:security` pre-deploy checklist and an `ethskills:crops`
trust review. Each fix was checked by re-running the same proof of concept against the new code. The three
reviews that resumed after the first round of fixes (defi-amm, flashloans, dos) re-ran their proofs and audited
the fixes themselves, which found FL-5 and FL-2.

**Result.** All 317 Solidity tests pass (they were 265). Deep fuzz passes at 10,000 runs and the stateful
invariants at 512×128 with no reverts. Slither reports nothing. Line coverage is 98.5%, branch coverage 85.4%
and function coverage 99.1%. The runtime is 24,213 bytes, 363 under EIP-170. The 306-replay calibration was
rerun against the final hook: the gain never switched on in any of the 102 random-walk runs, no run lost
reserve, and no trending run did worse than a plain pool. A 16,000-run economic fuzz (every quadrant, random
price limits, JIT, block boundaries with an arbitrageur, two pools sharing a reserve) finds no reserve loss,
and a 6,000-run differential fuzz finds no swap that the hook reverts and a plain pool accepts.

### Fixed in the first round

| Id | Severity | Finding | Fix | Regression |
|---|---|---|---|---|
| V-01 | High | A capped currency0 take re-scaled the raw accumulator, so past 2^32 units the belief kept the whole priced walk: +12 ether a pass, repeatable in one transaction | Credit applied in priced space | `test/CapOverCredit.t.sol` |
| V-02 | High | The flow bound limited net flow, not gross, so loops that collected in currency0 and were paid in currency1 repeated, taking 20 ether in one block on a 3% candle | No payout in the other currency over ground this block already walked (a per-block walk envelope) | `test/StaleReference.t.sol`, `test/SignConvention.t.sol` |
| V-03 | High | One opening at the maximum tick moved the average 13,863 ticks, 4x in price, worth +182 ether to the attacker | Each opening's pull clamped | `test/ExtremeOpening.t.sol` |
| V-04 | High | Price moves with no liquidity behind them trained the estimators, so the gain switched on in a random market and charged about 1% a trade; anyone could initialize an allowlisted key | Only the owner initializes; a zero-flow block is not a sample | `test/PoolBirth.t.sol`, `test/AccessControl.t.sol` |
| V-05 | High | A flow-unit change kept κ and the flow variance in the old unit, up to 1000x the charge per wei | Both converted to the new unit | `test/FlowUnitChange.t.sol` |
| V-07 | Medium | Sub-unit swaps decayed some estimators faster than others, inflating the variance ratio and κ | Closed by V-04's zero-flow rule | `test/ZeroFlowBlocks.t.sol` |
| V-08 | Medium | USDT-style tokens could never fund the reserve, and tokens returning `false` were stranded | Inline safe transfer and a received-amount check | `test/TokenFunding.t.sol` |
| V-09 | Medium | The default reserve target, 100e18 raw units, scaled 6- and 8-decimal payouts to zero | Unset targets derived from `decimals()` | `test/ReserveTargetDecimals.t.sol` |
| FL-2 | Medium | A walk crossing zero belief bypassed the payout's fee clamp | Walk split at zero | `test/ZeroCrossing.t.sol` |
| FL-5 | Medium | Introduced by the first V-02 fix: one dust take withheld every payout in the other currency for the block | Replaced by the envelope rule | `test/SignConvention.t.sol` |
| V-14 | Info | A withdrawal could strand funds on the hook or the PoolManager | Rejected | `test/TokenFunding.t.sol` |
| DOS-4 | Info | The V-04 re-anchor could wrap int24 | Clamped | |
| CROPS | Info | No licence file; the README said "no operator" | MIT licence; a Trust section in the README | |

### Fixed in the second round (28 November)

| Id | Severity | Finding | Fix | Regression |
|---|---|---|---|---|
| FL-4 / DOS-1 | Medium | Liquidity added and removed around a swap in one transaction (a JIT wash) held the gain at zero for the price of gas | Same-transaction liquidity is recorded in transient storage and discounted from swap flow | `test/JitWash.t.sol` |
| ORC-2 / V-06 | Medium | JIT liquidity at every checkpoint dialled the depth, and so κ | Checkpoint depth reads resident liquidity only | `test/CheckpointDepth.t.sol` |
| FL-6 | Low | JIT could zero a block's net flow to skip its sample | Same discount | covered by `JitWash` |
| AMM-2 | Low | The clamped average lagged trends faster than about 0.3% a block | Clamp widened to four times `maxTickDelta`; the extreme-opening attack still loses 79 ether | `test/ExtremeOpening.t.sol`, `test/AtomicHarvest.t.sol` |
| GEN-3 / AC-2 | Low | Any dust swap raised `FlowUnmeasurable` | Diagnosed at the checkpoint, and clears itself | `test/Decimals.t.sol`, `test/PoolBirth.t.sol` |
| TOK-3 | Low | The flow unit was limited to [1e9, 1e18] | The whole uint64 range | `test/RemainingFixes.t.sol` |
| MATH-2 | Low | The noise scale was floored to whole units | Exact square root | `test/RemainingFixes.t.sol` |
| AC-4 | Low | Re-allowlisting a live pool reset its belief, turning a payout into a charge | The belief is kept unless the pool returns from `disallowPool` | `test/RemainingFixes.t.sol` |
| decimals() | Low | A malformed `decimals()` reverted `allowPool` | Plain staticcall with length and range checks | `test/RemainingFixes.t.sol` |
| MATH-3, MATH-4, GEN-4 | Info | Collections rounded down; `deltaMax` allowed up to 0.5; a non-wrapping checkpoint age; an unbounded horizon | +1 wei; held to 5%; wrapping age; horizon at most 32,767 blocks | `test/RemainingFixes.t.sol` |
| AMM-3 | Info | The protocol fee was left in the execution-rate fallback | Removed on whichever side keeps the rate in the hook's favour | |

### Still open

None of these pays an attacker.

| Item | Why |
|---|---|
| Gas: the paid first swap of a block costs 47,369 against a 45,000 target | The cost of four security fixes; getting under would take restructuring settlement |
| A belief front-run sandwiches a swap | Inherent to adding price impact; bounded by the trader's slippage limit, like any sandwich |
| Reserve levers are instant | They remove only an owner-funded bonus and can never price a trader below the curve; a multisig and timelock are recommended |
| The estimator needs a swap in nearly every block | Empty blocks pull the variance ratio down: on a Sepolia fork the gain switched on after 210 blocks with no gaps, about 260 with one block in ten empty, never with one in seven. It fails safe; the fix is to normalise each sample by the blocks it spans |

## Check it yourself

```
forge install
forge build --sizes src          # VaneHook: 24,213 bytes
forge test                       # 317 tests
forge snapshot --check           # gas, against .gas-snapshot
forge coverage --report summary
slither .                        # configured by slither.config.json
```

The simulator:

```
forge test --match-path test/sim/SimStateDump.t.sol    # writes sim/state/
cd sim && cargo build --release
./target/release/vane-sim --blocks 400 --trace 80
```

Pool shape comes from the environment (`SIM_LIQUIDITY`, `SIM_FEE`, `SIM_SPACING`, `SIM_FLOW_UNIT`,
`SIM_RANGE`) and flow from arguments (`--sigma`, `--noise-rate`, `--noise-size`, `--momentum`; `--json` for one
line per run). `sim/sweep.sh` and `sim/scan_depth.sh` are the regime and depth sweeps. `sim/calibrate.sh` reruns
the calibration grid, a few minutes:

```
THETA_DIVS="100 50 20" HORIZONS="5 10 20" MOMENTA="0.0 0.9 0.95" SEEDS="1 2 3 4 5 6" ./sim/calibrate.sh
```

The site:

```
cd frontend && pnpm install
pnpm test && pnpm typecheck && pnpm build
```

CI ([`.github/workflows/ci.yml`](.github/workflows/ci.yml)) runs all of this on every push: formatting, the size
check, the tests, deep fuzz, the invariants, a coverage gate, the gas snapshot, the published figures, the
simulator replay, slither, and a secrets scan.

## Repository map

```
README.md              the design write-up
REVIEWER-GUIDE.md      this file
src/                   the hook, its libraries and its configuration
test/                  317 tests; utils/ holds the harness and the flash attackers
script/                Foundry deploy scripts and the shipped parameters
scripts/               deploy-sepolia.sh, demo-flow.sh, collect-status.sh
sim/                   the replay simulator (Rust and revm)
frontend/              the site at vane.prazwal.xyz
deployments.json       the live Sepolia addresses
.github/               CI and the secrets-scan configuration
```
