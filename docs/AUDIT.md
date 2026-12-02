# VANE audit, 26–28 November 2026

This is the record of the audit run against VANE before its hookathon submission, and of what was done about
each finding. Every finding rated Medium or above was first reproduced with a passing proof of concept, then
fixed, then kept in `test/` with its assertions inverted, so the suite fails if the attack ever works again.

**Method.** The ethskills `audit` pipeline ran eight parallel domain reviews, each walking one evm-audit-skills
checklist: general, precision-math, erc20, defi-amm, oracles, flashloans, dos and access-control. It was paired
with the `ethskills:security` pre-deploy checklist and a `ethskills:crops` trust review. Every finding rated
Medium or above was reproduced with a passing PoC before it was fixed (the original proofs of concept are kept with the working notes; each one's inverted form is the regression test named below). Each fix was then
checked by re-running the same PoC against the new code. The three reviews that resumed after the first round of
fixes (defi-amm, flashloans, dos) re-ran their PoCs and audited the fixes themselves, which found FL-5 and FL-2.

**Result.** All 317 Solidity tests pass (they were 265). Deep fuzz passes at 10,000 runs and the
stateful invariants at 512×128 with 0 reverts. Slither reports 0. Line coverage is 98.5%, branch
coverage 85.4% and function coverage 99.1%. Runtime size is 24,213 bytes, 363 under EIP-170.
The 306-replay calibration was rerun against the final hook: the gain never switched on in any of
the 102 random-walk runs, no run lost reserve, and no trending run did worse than a plain pool.

Two fuzz campaigns cover the economic guarantee. A 16,000-run economic fuzz (every quadrant,
random price limits, JIT, block boundaries with an arbitrageur, two pools sharing a reserve) finds
no reserve loss. A 6,000-run differential fuzz finds no swap that the hook reverts and a plain pool
accepts.

**Deployed** to Sepolia at `0x151175138414903693C76B5546D2Ffe1cdB638c4` (flags `0x38C4`, created in block
12,251,516), pool `0x78daa8f7ede2ff8835999a283c70e9c6606e23f50555996b42d4dbb54d9ed726`, source verified on
Etherscan. All four swap types and a liquidity add and remove were run against the same code on chain. Earlier
deployments are superseded; `deployments.json` holds the current one.

## Fixed

| Id | Sev | Finding (sources) | Fix | Regression |
|---|---|---|---|---|
| V-01 | High | A capped currency0 take re-scaled the raw accumulator, so past 2^32 units the belief kept the whole priced walk: +12 ether a pass, repeatable in one tx (MATH-1, FL-1, AMM capped-credit) | Credit applied in priced space | test/CapOverCredit.t.sol |
| V-02 | High | Stale references plus loops: PRICED_FLOW_BOUND bounded net flow, not gross, so currency0-collect/currency1-pay loops repeated, taking 20 ether in one block on a 3% candle (ORC-1) | No cross-currency payout over ground this block already walked, using a per-block walk envelope plus took0/took1 | test/StaleReference.t.sol, test/SignConvention.t.sol |
| V-03 | High | `_foldOpening` deviation was unbounded: one opening at MAX_TICK moved the average 13,863 ticks, 4x in price, worth +182 ether to the attacker (ORC-4) | Each opening's pull clamped at maxTickDelta | test/ExtremeOpening.t.sol |
| V-04 | High | Price moves with no liquidity behind them trained the estimators, so the gain switched on in a martingale market and charged about 1% per trade. Anyone could initialize an allowlisted key (GEN-1, AC-3, AMM, DOS) | Only the owner initializes; a zero-flow block is not a sample and its move is re-anchored out of the horizon | test/PoolBirth.t.sol, test/AccessControl.t.sol |
| V-05 | High | A flow-unit change kept κ and flowVar in the old unit, up to 1000x per-wei charges (GEN-2, AC-1) | Both converted to the new unit, saturating | test/FlowUnitChange.t.sol |
| V-07 | Medium | Sub-unit swaps decayed U and varOne faster than varK, so VR and κ inflated without bound (ORC-3) | Closed by V-04's zero-flow rule | test/ZeroFlowBlocks.t.sol |
| V-08 | Medium | fundReserve went through v4's test CurrencySettler: USDT-style tokens could never fund, and false-returning tokens were stranded (TOK-1) | Inline safe transfer plus a received-amount check; swap settlement is mint/burn only | test/TokenFunding.t.sol |
| V-09 | Medium | The default target of 100e18 raw wei scaled 6- and 8-decimal payouts to zero (TOK-2) | Unset targets derived from decimals at allowPool | test/ReserveTargetDecimals.t.sol |
| FL-2 | Medium | A walk crossing zero belief bypassed the payout fee clamp (zigzag) | Walk split at zero: clamped payout toward zero, charged collection away from it | test/ZeroCrossing.t.sol |
| FL-5 | Medium | (Introduced by the first V-02 fix) one dust take withheld every other-currency payout for the block (also AMM-1, DOS-2) | Replaced by the envelope rule above | test/SignConvention.t.sol |
| V-14 | Info | withdrawReserve could strand funds on the hook or the manager (GEN-5, TOK-4) | Rejected | test/TokenFunding.t.sol |
| DOS-4 | Info | The V-04 re-anchor could wrap int24 | Clamped | — |
| GEN-4c | Info | Stale comment ("runs inside afterSwap") | README and comments updated | — |
| CROPS | Info | No LICENSE file; README said "no operator" | MIT LICENSE added; README has a Trust section | — |

## Fixed in the second round (28 November)

| Id | Sev | Finding | Fix | Regression |
|---|---|---|---|---|
| FL-4 / DOS-1 | Medium | A JIT wash held the gain at zero for gas | `beforeAddLiquidity` records same-tx liquidity in transient storage, block-tagged; swap flow is discounted by it | test/JitWash.t.sol |
| ORC-2 / V-06 | Medium | JIT at every checkpoint dialled depth, and so κ | Checkpoint depth reads resident liquidity only | test/CheckpointDepth.t.sol |
| FL-6 | Low | JIT could zero a block's net flow to skip its sample | Same discount: JIT-backed balancing flow measures as ~0 | covered by JitWash |
| AMM-2 | Low | Clamped average lagged trends faster than ~0.3%/block | Clamp widened to 4×maxTickDelta (125 ticks); the extreme-opening attack still loses 79 ether | test/ExtremeOpening.t.sol, test/AtomicHarvest.t.sol |
| GEN-3 / AC-2 | Low | Any dust swap raised FlowUnmeasurable | Diagnosed at the checkpoint (sub-unit swaps and zero measured flow), self-clearing | test/Decimals.t.sol, test/PoolBirth.t.sol |
| TOK-3 | Low | Absolute flow-unit range [1e9, 1e18] | Whole uint64 range | test/RemainingFixes.t.sol, test/Decimals.t.sol |
| MATH-2 | Low | Noise scale floored to whole units | Exact X64 square root | test/RemainingFixes.t.sol |
| AC-4 | Low | Owner re-allowlist reset a live belief (payout to charge) | Belief kept unless the pool returns from disallowPool | test/RemainingFixes.t.sol |
| MATH-3 | Info | Collections rounded down | +1 wei | test/RemainingFixes.t.sol |
| MATH-4 | Info | deltaMax admitted up to 0.5 | Held to 5% | test/RemainingFixes.t.sol |
| GEN-4a/b | Info | Non-wrapping checkpoint age; unbounded horizonK | Wrapping age; horizonK ≤ 32,767 | test/RemainingFixes.t.sol |
| AMM-3 | Info | Protocol fee left in the execution-rate fallback | MAX_PROTOCOL_FEE removed on whichever side keeps the rate hook-favourable | — |
| decimals() | Low | Malformed decimals() reverted allowPool | Plain staticcall with length and range checks | test/RemainingFixes.t.sol |

Space: these needed code the hook did not have room for (24,670 bytes against 24,576). The five
IHooks callbacks whose permission bits are unset, and which the PoolManager therefore never calls,
were removed with the IHooks inheritance; the hook is 24,213 bytes. CI now size-checks `src/`
only, because the test harness adds setters and need not deploy.

## Still open

| Item | Why |
|---|---|
| Gas: paid opening swap 47,369 against the 45k target | The cost of four security fixes; profiled, it would take restructuring settlement, not trimming |
| FL-3: a belief front-run sandwiches a swap | Inherent to adding price impact; bounded by the trader's slippage, like any sandwich |
| Reserve levers are instant (withdraw, raise a target) | Remove only an owner-funded bonus; never price a trader below the curve. Multisig plus timelock recommended |
| The estimator needs a swap in nearly every block (found while preparing the demo) | One-block samples are per block that trades, so empty blocks pull the variance ratio down: the gain switched on at block 210 with no gaps, about 260 with one block in ten empty, never with one in seven. Fails safe; the fix is to normalise each sample by the blocks it spans |
