# VANE

**A Uniswap v4 hook that gives a pool a posterior.**

> A weather vane cannot see the wind. It reveals the wind by turning.

A pool cannot see information. VANE makes it reveal information by turning — inferring
the informed signal from the deflection of its own order flow, and correcting its quote
accordingly. No oracle, no auction, and no off-chain co-processor. One owner key allowlists
pools and funds the reserve the hook pays from; see [Trust](#trust).

**Live on Sepolia**

| | |
|---|---|
| Site | [vane.prazwal.xyz](https://vane.prazwal.xyz): the idea, a [live dashboard](https://vane.prazwal.xyz/live) read from the chain in your browser, the [simulation results](https://vane.prazwal.xyz/simulation) and the [full write-up](https://vane.prazwal.xyz/docs) |
| Hook | [`0x151175138414903693C76B5546D2Ffe1cdB638c4`](https://sepolia.etherscan.io/address/0x151175138414903693C76B5546D2Ffe1cdB638c4#code), source verified |
| Pool | VANE-A / VANE-B, 0.3% fee, id `0x78daa8f7ede2ff8835999a283c70e9c6606e23f50555996b42d4dbb54d9ed726` |
| Reviewing? | [REVIEWER-GUIDE.md](REVIEWER-GUIDE.md): what to read in which order, where each claim is proved, and how to check it yourself |
| Audit | [The audit record](REVIEWER-GUIDE.md#audit): eight parallel reviews, every finding that could move money fixed and kept as a test |
| Reproduce | `forge test` (317 tests) · `./scripts/deploy-sepolia.sh` deploys and configures a fresh hook · `./scripts/demo-flow.sh` sends the trending flow the live demo uses |

A testnet has no traders, so the live pool moves only when `scripts/demo-flow.sh` trades it.
VANE does nothing without trending flow: that is the design, explained below.

## The problem

Every constant-function AMM does two jobs with one mechanism. **Settlement** — who gets
what, at what ratio — which the curve does well. And **price discovery** — updating
beliefs when a trade carries information — which the curve does by accident, and always
by too little.

A Glosten-Milgrom market maker, after an informative buy, moves its quote *past* where
the fill landed, because the buy was evidence. An AMM moves exactly the fill distance
along the curve and stops. The gap is free money, and the next arbitrageur collects it.

Worse, the gap grows with deposits. Price impact for a concentrated-liquidity position is
`lambda_amm = 2/D` where `D = L*sqrt(P)`, while the informationally efficient impact from
Kyle (1985) is `lambda* = sigma/(2U)`. Setting them equal gives an optimal depth

```
D* = 4U / sigma
```

fixed by the market, not by how much capital LPs deposited. For deep pairs `D >> D*`, so
the pool under-reacts — and LVR scales with the liquidity in the pool. **The AMM's
capital-formation incentive is directly opposed to its price-discovery quality.**

## The mechanism

The curve keeps settlement. A hook-maintained belief offset does discovery:

```
P_effective = P_curve * e^delta
d(delta)    = kappa * dq - theta * delta * dt
kappa       = lambda* - lambda_amm = sigma/(2U) - 2/D
```

Three properties this buys:

**Oracle-free.** Every other LVR mitigation needs an exogenous price. VANE derives the
correction endogenously from order flow, because that is what Kyle's model *is*:
extracting the informed signal from aggregate flow when the true value is unobservable.

**Signed, not a fee.** When `delta > 0` the buyer pays more *and the seller receives
more*. Both sides trade at a shifted price, which a fee, being unsigned, cannot do. The side
the hook pays is bounded by the pool's own fee, so the favourable leg can at best break even
against the market; the side it collects on is bounded only by `deltaMax`.

**Every trade pays for the belief it moves.** The belief moves with flow, so a swap is
priced at the *average* belief across its own walk rather than at the belief it found. What
the hook collects and pays is then the change in a potential, `G(x1) - G(x0)` with `G` the
antiderivative of the clamped belief, and it telescopes: a sequence of trades that returns
the belief to where it started nets to zero, however it is split. The only way to be paid
is to walk back a belief somebody else paid to build. This holds against a trader who also
supplies the pool's liquidity in the same transaction and so gets the fee back, which is the
case that defeated every fee-based argument.

## Settlement, and the attacks that shaped it

The 2026-10-11 audit produced two reproductions that took value out of the reserve in one
transaction. Both are now regression tests (`test/AtomicHarvest.t.sol`) with their
assertions inverted.

- **The free first leg.** The belief used to move only at block boundaries, and a block's
  first swap was priced before it moved. So that swap created a belief at no cost, and the
  same actor traded back against it before the block ended, with JIT liquidity returning the
  fee. With no manual state at all, 400 blocks of real flow and one transaction paid the
  attacker 141 ether. Pricing each swap along its own walk closes it: the same transaction
  now loses the attacker 175.
- **The conversion leak.** Flow is measured in currency1, so a currency0 offset has to be
  converted. At the swap's own execution rate, that is a price the trader sets: push the
  pool up with your own liquidity, buy into the belief so the hook collects currency0 while
  it is expensive, sell back for currency1, and put the price back. A fuzz campaign driven
  at that shape found single transactions paying the attacker 35 ether. Currency0 offsets
  are now converted at the price the block *opened* at, bounded against the execution rate
  in the hook's favour. To read that price before anything in the block can move it, the
  block rollover runs in `beforeSwap`, which also aligns every measurement window with a
  block.

Three smaller holes went with them. A belief that outlives a falling gain is revised down
in proportion, because what walks it back is the gain: at a gain of zero it would never
shrink and could be sold into indefinitely. Swaps below one flow unit move the belief by
nothing, so they are now priced at nothing rather than at their notional. And the dust
threshold applies only to payouts, since a symmetric one was a free band worth
`dust^2 / (2 kappa)` a loop.

That left one residual: a party that controls the last transaction of one block and the
first of the next can choose the opening price itself. Push the pool up in block N with
exact-output buys, which settle exactly in currency1, hold the price across the boundary,
and harvest in block N+1 against an inflated reference. A fuzz campaign found it taking
0.138 ether out of the reserve. Conversions are now also bounded against a slow average of
opening prices, and the average deliberately excludes the current block's opening: folding
it in let the attacker move the very reference they were checked against, which still
leaked 0.00014 ether.

**Holding a price, against arbitrage.** A slow average can be dragged by holding a false
price long enough, so the test that matters gives the attacker that chance and charges them
for it the way a market would: an arbitrageur trades the price back as the first
transaction of every block, the attacker pushes it up again as the last, for up to 200
blocks, then harvests with JIT liquidity. Fuzzed over pool depths down to 0.1% of the
default, it first found an 18.3-ether drain in a shallow pool, where holding a price 22%
high cost 0.11 ether a block and dragged the average 12% in 61 blocks. The money was not
in the average. With both references dragged up, a collection fell back to the swap's own
execution rate, and a 199,000-ether JIT-backed build moved that rate 3.9% for free.
Three changes close it:

- **Only measured flow is priced.** The belief walk prices at most 2^32 flow units of net
  flow per block, where the flow variance saturates and the gain is withheld anyway. One
  block is then worth at most the fee times about 4,295 ether at the default flow unit, a
  scale the operator sets per pool, rather than whatever JIT liquidity can carry.
- **The execution-rate fallback is fee-free**, so the fee is not a free part of the error.
- **The average weights each block by 1/64**, so a false price has to survive about 44
  consecutive boundaries, each one open to arbitrage, to move it halfway. Each opening's
  pull is also clamped at `maxTickDelta`, because "halfway" bounds a fraction of a deviation
  that nothing else bounded: one opening pushed through empty ticks to the maximum tick used
  to move the average 13,863 ticks, a factor of four in price.

With those, 2,000 fuzz runs across depths, tiers, gains and holding periods find nothing,
and removing the flow bound alone brings the 18.3-ether drain back.

**A pool whose price leaves its liquidity.** The calibration sweep found the last one. A
strong trend ran a pool past its liquidity band, so the price sat at the minimum tick and
the next block opened at a price near 1e-38. Converted there, a buy's currency0 collection
came to about 10^62, and the arithmetic behind it returned zero for anything past int128 —
the safe answer for a payout, and a free belief for a collection. The arbitrageur's buy
jumped the price through the empty ticks for nothing, the sell back was paid 235 ether, and
it happened three times. Collections are now computed at full width, so the true amount is
seen, and capped at 2% of the swap's own currency0 leg, twice the largest belief, which an
honest swap never reaches. A capped swap moves the belief only by the share of its walk it
actually paid for, so the cap cannot be used to build belief cheaply either. The same shape
had also made such buys revert, because the collection exceeded the currency0 they received,
which left the pool unable to climb back into its band. Honest traders pay for
the average only while the price genuinely trends: a currency0 offset is then sized at a
stale price, overcharged by the offset times the price's drift from its recent average. The
bias always favours the reserve.

**The 26 November audit** ([full record](REVIEWER-GUIDE.md#audit)). Eight parallel reviews against the evm-audit checklists found
five issues that moved money, each with a reproduction that now runs in the suite with its
assertions inverted:

- **A capped collection kept the whole walk.** The credit for a capped currency0 take was
  applied to the raw flow accumulator, and the belief reads it through the 2^32-unit bound,
  so a swap past the bound kept all of its priced walk for a third of its price: +12 ether a
  pass, repeatable in one block. The credit now applies to the priced walk.
- **A loop across currencies multiplied a stale reference.** After a genuine move between
  blocks every reference the hook has, the opening, the average and an execution rate JIT can
  pin, still sits at the old price, and the one-fee payout haircut covers only one fee of
  drift. A loop that collected in currency0 and was paid in currency1 returned the accumulator
  to where it started, so the per-block flow bound never bounded the loop count: 20 ether out
  of the reserve in one block on a 3% candle. In a block, the hook now pays in a currency
  only if it has not collected in the other. A loop in one currency telescopes whatever the
  reference, and a withheld payout still walks the belief, so it is never a free build.
- **One extreme opening dragged the average fourfold**, as above.
- **Prices with no liquidity behind them trained the estimators.** Before a pool's first LP a
  price moves for nothing, and one free excursion switched the gain on in a martingale market,
  charging every honest trade about 1%; a stream of dust swaps did the same by decaying the
  flow variance faster than the horizon variance. A block whose flow measured zero units is
  no longer a sample, and only the owner can initialize a pool.
- **Changing a pool's flow unit kept the gain in the old unit**, so shrinking it a
  thousandfold, the remedy `FlowUnmeasurable` points at, multiplied every charge per wei a
  thousandfold. The gain and the flow variance are now converted to the new unit.

It also found that funding the reserve with a token that returns nothing (USDT) always
reverted, and one that returns `false` was funded and could never be withdrawn; that the
default reserve target, 100e18 wei, scaled every payout in a six-decimal currency to zero;
and that a withdrawal could be stranded on the hook. All are fixed. What remains open is in
[Status](#status).

## Estimating the inputs on chain

Everything is computed inside the hook in integer arithmetic, against a target of 45,000
gas per swap. Measured with each swap in its own transaction — in one long test
transaction every slot the setup touched counts as warm, which understated the opening swap
of a block by almost half — the hook costs:

| Path | Gas |
|---|---:|
| Swap, no belief | 21,648 |
| First swap of an ordinary block | 27,375 |
| Swap paid or charged by an active belief | 41,282 |
| Horizon checkpoint | 42,114 |
| Paid first swap of a block, checkpoint due | 47,369 |
| Checkpoint forced onto a paid swap, currency1 | 61,970 |
| Checkpoint on a collection in currency0 | 62,039 |
| Checkpoint forced onto a paid swap, currency0 | 64,698 |

The paid opening swap fit the target until the 26 November audit. Splitting a walk at zero
belief, tracking how far each block's flow has walked, and discounting liquidity added in the
same transaction cost about 2,600 gas on it, and each closes an attack, so they stay.
Profiled: the rollover in `beforeSwap` is 19.7k, of which 10.4k is four storage accesses it
cannot avoid; `afterSwap` is 25.9k, of which 10.1k is the PoolManager's own `balanceOf` and
`burn` for the payout, and the remaining settlement arithmetic is spread across a dozen steps,
none over 500. Getting back under 45,000 would take restructuring the settlement path rather
than trimming it. The last three rows are rare: a checkpoint runs once every five blocks and is
deferred past a paid swap for at most one more horizon, so the forced rows are reachable only by
opening every block on the paying side.

The checkpoint row was itself wrong until the horizon was recalibrated: its test ran exactly
one horizon of history, which put the checkpoint inside the history, so it had always
measured an ordinary sampling swap under the checkpoint's name.

The rollover writes three storage words a block, and everything else on the swap path reads
one slot of per-pool settings. A checkpoint that falls due on a swap that may be paid waits
for a later block's opening swap, because the two together exceeded the budget, and the
wait is bounded at one extra horizon. The last row is the bound being hit: reachable only by
opening every block for an extra horizon with a swap on the paying side, and paid by the
swap that forces it.

**Ticks are log prices.** `ln P = tick * ln(1.0001)`, so a tick difference *is* a log
return up to a constant. Every variance estimate is integer arithmetic — no `ln`, no
`exp`, no precision loss.

**Route A — Kyle's variance identity.** In equilibrium informed and noise flow contribute
exactly equally to order-flow variance, so `U = sqrt(E[y^2]/2)` from flow the pool
already sees.

**sigma from the horizon, never per block.** A pool that under-reacts shows a small
short-horizon volatility; arbitrage reveals the fundamental only over `k` blocks, so
`sigma^2 = Var(r_k)/k`. Deriving it from per-block variance understates `sigma`, shrinks
`kappa` toward zero, and fails *silently in the direction of doing nothing* — the single
most likely way for this design to look like it works while doing nothing. A regression
test builds a trending series and asserts the horizon estimate exceeds the per-block one
by `sqrt(k)`.

**Route B, removed.** An autocovariance cross-check, `U^2 = Var(y) - Cov1^2/Cov2`, meant to
catch Route A misjudging the informed share and shrink the gain when the two disagreed. In
every regime the replay simulator produced it never identified a noise scale, so all it ever
did was apply its unidentified penalty, a constant quarter, at 8,000 gas on the first swap
of every block. It is replaced by that quarter, stated: `gainScaleX32`.

**Route C — variance-ratio control.** Under efficient pricing variance scales linearly
with horizon, so `VR(k) = Var(r_k)/(k*Var(r_1))` should be 1. The pool measures whether
its own price is a martingale and tunes its own price-discovery gain until it is. This is
model-free: it needs only the definition of an efficient price.

## Status

M0 through M5 are implemented and tested: the signed offset and its v4 accounting, both
variance estimators, depth and open-loop `kappa`, the leaky variance-ratio controller,
the fixed gain scale that replaced Route B, the reserve and its graceful degradation, and a validated
deploy path. 317 Solidity tests plus 15 covering the replay engine, including fuzz,
stateful invariants, threat-model regressions and the audit's reproductions; slither
reports nothing.

**M6 exists, and its result is negative.** The Rust replay simulator in `sim/` executes
the compiled hook inside `revm` against Kyle-model order flow. It found that under
volatility generated by the pool's own flow, the open-loop gain is **identically zero**:

```
sigma = lambda_amm * U = (2/D) * U   =>   lambda* = 1/D = lambda_amm / 2 < lambda_amm
```

Sigma and U are not two readings of the market — the AMM's impact function ties them
together, at a ratio of exactly one half, independently of depth, volatility, fee tier and
noise volume. Confirmed across 15 configurations spanning four orders of magnitude of
depth, with measured `D/D*` in [0.50, 0.71].

The same algebra names the escape: over `k` blocks a trending price gives
`sigma_k = sigma_1 * sqrt(k * VR)` while `U_k = U_1 * sqrt(k)`, so a correction exists
only where **VR > 4**. Tested by making the fundamental trend, the gain turns on where the
algebra puts it: zero at VR(5) = 3.08, live at 3.79.

**And past activation it now acts.** Until the settlement rework the belief peaked at about
half of its own dust threshold, so no offset was ever applied and the reserve never moved.
With collections no longer gated by dust and every swap paying for its own walk, it does.

**Calibrated.** The decay rate `theta` and horizon `K` were placeholders. `sim/calibrate.sh`
swept them across 306 replays of 400 blocks: three trend strengths and six seeds for each of
17 combinations, `theta` in {1/100, 1/50, 1/20} against `K` in {5, 10, 20}, then
`theta` in {1/400, 1/200, 1/100} against `K` in {2, 3, 5} once the optimum sat on an edge.
The horizon is the lever, and it has an interior optimum: five blocks beats three and ten,
and two is nearly inert. Slower decay helps with diminishing returns; 1/200 is within 6% of
the best tried, and half as persistent as 1/400. Those ship. Against the previous placeholders
(1/20, 20 blocks) the mean reduction in arbitrage profit across trending runs rises from
0.54% to 3.93%. The whole grid was replayed again against the audited hook on 27 November;
the figures here are from that run, and every one moved up, because a block no longer pays
twice for ground it has already walked. At the shipped values, six seeds per row:

| momentum | VR(5) | gain live | arbitrage profit vs plain | reserve |
|---:|---:|---:|---:|---:|
| 0.0  | 1.28 | 0 of 6 | unchanged | 0 |
| 0.8  | 3.22 | 5 of 6 | **-0.24%** (to -0.93%) | +0.10 ETH |
| 0.9  | 3.86 | 6 of 6 | **-1.79%** (-0.20% to -4.04%) | +1.29 ETH |
| 0.95 | 4.25 | 5 of 5 | **-6.49%** (-0.74% to -11.2%) | +8.71 ETH |

Arbitrage profit marked at the fundamental is LVR, so this is LVR falling, paid for by the
flow that trends the price and not by the reserve. Across all 306 replays a martingale price
switched the gain on zero times, no trending run left LVR worse than the plain pool, and no
run lost reserve. One 0.95 seed ran the price out of the pool's liquidity band, where the
arbitrage metric stops meaning anything; it is left out of that row, and it is the run that
found the empty-tick collection bug above.

A note on the test suite, because it changed what "organic" means here. The tests used to
warm the estimators with flow that flips direction every block, and that produced a gain
only because a block's first swap was counted in the previous block's sample: each window
held one swap each way, the measured flow cancelled, and the estimator read near-zero noise
against real volatility. Aligning the windows with blocks removed that artifact, which was
also a way to inflate the gain on purpose, and the warm-ups now trend.

Open, therefore: whether to make `VR > 4` an explicit precondition and scope the claim to
pools that genuinely trend. The decay rate and horizon are calibrated against this one
simulated market; the remaining parameters in `script/VaneParameters.sol` are documented
placeholders, and a real pool's flow, depth and fee tier would want its own sweep.

A second round on 28 November closed what the audit had left open:

- **Liquidity added in the same transaction no longer counts.** Under flash accounting a
  position added and removed around a swap costs nothing, and counted as the pool's own it let
  anyone trade against themselves: a 43,000-ether wash held the gain at zero for the price of
  gas, a position held across every checkpoint dialled the depth and so the gain, and a
  balancing swap could zero any block's flow to skip its sample. `beforeAddLiquidity` now
  records liquidity added in the transaction (in transient storage, returning no delta, so it
  cannot block an LP), and swaps and checkpoints discount it. Across transactions the same
  position needs real capital, of the order of the whole wash.
- **`FlowUnmeasurable` is a diagnosis.** It is raised at a checkpoint, only when swaps moved
  currency1 while the horizon measured no flow at all, and clears itself once flow is
  measured; a dust swap on a healthy pool no longer raises it.
- **The flow unit spans all of uint64**, so a two-decimal or a 24-decimal quote token has a
  unit that measures it.
- **The noise scale is exact**, not rounded to whole flow units, which had overstated the gain
  by up to twice on pools with little flow per block.
- **Re-allowlisting a live pool keeps its belief.** Only a pool returning from `disallowPool`
  starts from zero, so the owner cannot turn a pending payout into a charge.
- **Collections round up** by a wei, `deltaMax` is held to 5%, the horizon to 32,767 blocks,
  the checkpoint age is wrap-safe, a token whose `decimals()` misbehaves can still be
  allowlisted, and the execution-rate fallback allows for a protocol fee.
- **The opening average follows faster trends.** Each opening's pull is clamped at four times
  `maxTickDelta`, 125 ticks at the shipped value, so a trend has to move more than about 1.25%
  a block before collections are sized at a lagging price; one opening at the maximum tick
  still costs the attacker 79 ether against nothing from the reserve.

What remains, none of which pays an attacker:

- **The estimator assumes the pool trades in nearly every block.** Its one-block price samples
  are taken per block that trades, while a checkpoint compares the move over five elapsed
  blocks, so every block without a swap pulls the variance ratio down. Measured on a fork of the
  Sepolia pool: with a swap in every block the gain switches on after about 210 blocks of
  trending flow; with one block in ten empty, after about 260; with one in seven, never. That
  fails safe, the gain simply stays off, but it confines VANE to pools that trade every block.
  The fix is to normalise each sample by the blocks it spans, which changes the calibration.

- **Gas.** The paid first swap of a block costs 47,369 against the 45,000 target; see below.
- **A belief front-run is a sandwich.** Raising the belief before someone's swap makes it pay
  more, and walking it back afterwards is paid, under the fee clamp; a trader's slippage limit
  bounds it, as it bounds any sandwich.
- **Reserve levers are instant.** The owner can withdraw the reserve or raise a target in the
  same block as a swap. Both only remove a bonus paid from the owner's own capital; neither can
  price a trader below the curve.

## Trust

| | |
|---|---|
| **Owner** | One key, set at deployment. It allowlists pools and their flow unit, sets reserve targets, and funds and withdraws the reserve. Ownership moves in two steps and cannot be renounced. |
| **What it cannot do** | Touch LP principal (the one liquidity permission, `beforeAddLiquidity`, only records an amount and returns no delta), pause or block swaps, upgrade the code (no proxy; every parameter is immutable), reset a live pool's belief, or initialize anything not allowlisted. |
| **Who can block a trader** | Nobody: `disallowPool` switches the offset off, never the pool. The owner can withdraw the reserve, which ends payouts, never the curve price. |
| **If the owner disappears** | Pools keep working, LPs exit as on any v4 pool, payouts continue until the reserve runs out, and collections accumulate as claims nobody can withdraw. |
| **The owner as a trader** | Collections go to the reserve the owner withdraws, so its own trades pay itself. |
| **Site** | A static Next.js site. The live view reads the hook from the visitor's browser through public Sepolia RPCs (publicnode, then 1rpc), which see the visitor's IP; the contract can be read directly without the site. |

For anything beyond a testnet the owner should be a multisig, with a timelock on the setters.

## Layout

```
src/
  VaneHook.sol              orchestration only, no arithmetic
  config/VaneConfig.sol     every tunable, validated at construction
  libraries/
    Q64x64.sol              fixed point, the tick constants
    DepthLib.sol            D = L*sqrt(P) from live pool state
    FlowVariance.sol        E[y^2] and U                          Route A
    HorizonVariance.sol     Var(r_1), Var(r_k), sigma, VR
    VarianceRatio.sol       the leaky controller                  Route C
    KappaLib.sol            kappa = lambda* - lambda_amm
    BeliefState.sol         belief update, decay, reserve scaling
    OffsetDelta.sol         belief -> BeforeSwapDelta
    PoolStateLib.sol        packed state, documented bit budgets
script/                     address mining, deploy, pool init
scripts/                    the Sepolia deploy, the demo flow generator, the status figures
test/                       unit, fuzz, integration, threat model, gas
sim/                        the replay simulator: the compiled hook in revm
frontend/                   the site at vane.prazwal.xyz, reading the hook from the chain
```

`VaneHook.sol` contains no arithmetic. Every formula lives in a pure library that is
unit-testable and fuzzable without a `PoolManager`. That is what makes the math auditable.

## Build

```
forge install
forge build
forge test
```

Deployment mines an address carrying exactly six permission flags (`0x38C4`), because v4
reads a hook's permissions from the low 14 bits of its own address:

```
cp .env.example .env      # fill in POOL_MANAGER, DEPLOYER_PRIVATE_KEY
forge script script/DeployVane.s.sol --rpc-url $RPC_URL --broadcast
forge script script/InitializePool.s.sol --rpc-url $RPC_URL --broadcast
```

Two things learned redeploying to Sepolia in November 2026:

- **Forge's gas estimates can be far too low.** Forge simulates with the Cancun schedule in
  `foundry.toml`, and Sepolia now charges about 1,540 gas per byte of deployed code against
  Cancun's 200, so creations ran out of gas at forge's estimate. The hook alone takes 37.8M.
  Ordinary calls are underestimated too: `allowPool` used 146,676 gas against forge's 88,201
  and reverted. Send each transaction with `cast send --gas-limit` set from the node's own
  `eth_estimateGas` (`cast estimate`), with some headroom.
- **Mine the salt off chain.** Mining inside a forked script costs an RPC round trip per
  candidate address, long enough for a public node to stop serving the forked block. Print
  the init code hash with `script/PrintCtorArgs.s.sol`, mine with
  `cast create2 --ends-with 38c4 --init-code-hash <hash>`, and pass the salt as `VANE_SALT`
  to `script/TestnetDeploy.s.sol`. That script is resumable: rerun with the same salt and
  `TOKEN0`/`TOKEN1`, and every step that already landed is skipped.
  `scripts/deploy-sepolia.sh` runs the whole sequence, with these gas rules, and is resumable
  the same way.

## Prior art

**ZeroSwap** (arXiv:2310.09413) and **Adaptive Curves** (arXiv:2406.13794) share the
oracle-free goal and the motivation, and Adaptive Curves has a v4 hook, so VANE claims
neither "first oracle-free adaptive AMM" nor "first adaptive v4 hook". Both are
Glosten-Milgrom; Kyle appears in each only as a bibliography entry, and neither derives an
optimal depth or matches price impact. Adaptive Curves reshapes the bonding curve to
`x^theta * y^(1-theta)` and depends on an off-chain ML co-processor.

What VANE claims is narrower and specific: matching Kyle's `lambda` by closing the gap
between pool depth and `D* = 4U/sigma`; settling through a signed offset that moves buyers
and sellers in opposite directions rather than reshaping the curve; computed entirely on
chain, with no oracle **and no co-processor**.

## References

- Kyle, *Continuous Auctions and Insider Trading*, Econometrica 53(6), 1985
- Glosten & Milgrom, *Bid, Ask and Transaction Prices*, JFE 14(1), 1985
- Roll, *A Simple Implicit Measure of the Effective Bid-Ask Spread*, JF 39(4), 1984
- Lo & MacKinlay, *Stock Market Prices Do Not Follow Random Walks*, RFS 1(1), 1988
- Milionis, Moallemi, Roughgarden, Zhang, *Automated Market Making and
  Loss-Versus-Rebalancing*, arXiv:2208.06046

## Licence

MIT.
