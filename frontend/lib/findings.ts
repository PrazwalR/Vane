// The incident register: one list, shown in Act VII of the Overview and in the Docs.
// Every row was reproduced with a failing test first, fixed, and kept as a regression.
// Open rows are listed with the same weight as the fixed ones. `figure` is the number a
// reader should be able to find in the tests or the README; it is set in mono on the page.

import status from "../generated/status.json";

export type Severity = "Critical" | "High" | "Medium" | null;
export type State = "Fixed" | "Open";

export interface Finding {
  what: string;
  severity: Severity;
  state: State;
  figure?: string;
}

const gas = (n: number) => n.toLocaleString("en-US");

export const FINDINGS: Finding[] = [
  {
    what:
      "The open-loop gain is identically zero under flow-induced volatility, by a factor of exactly two. A correction requires a variance ratio above four. This is the algebra, not a bug: in a random walk there is nothing to correct.",
    severity: null,
    state: "Open",
    figure: "VR > 4",
  },
  {
    what: `A checkpoint forced onto a paid swap costs ${gas(status.worstCaseGasOverhead)} gas against a ${gas(status.gasBudget)} target, reachable only by opening every block for an extra horizon on the paying side, so the attacker pays it. Since the audit's fixes the paid first swap of a block also runs over the target, at 47,369; getting it back would take restructuring the settlement path.`,
    severity: null,
    state: "Open",
    figure: gas(status.worstCaseGasOverhead),
  },
  {
    what:
      "The calibration is against one simulated market. The other parameters are documented placeholders, and a real pool's flow, depth and fee tier would want its own sweep.",
    severity: null,
    state: "Open",
  },
  {
    what:
      "Wash flow through the trader's own JIT liquidity counted as pool flow, so about 43,000 ether of it, nearly free under flash accounting, held the gain at zero for hundreds of blocks. Liquidity added in the transaction is now recorded by beforeAddLiquidity and discounted from every swap's flow.",
    severity: "Medium",
    state: "Fixed",
  },
  {
    what:
      "Liquidity added and removed around every checkpoint inflated the depth reading, so the gain could be dialled in a market with no information. The same-transaction discount applies to the checkpoint's reading too.",
    severity: "Medium",
    state: "Fixed",
  },
  {
    what:
      "In a trend faster than about 0.3% a block the clamped opening average fell further behind, sizing buyers' currency0 collections at a staler price, up to the 2% cap. The clamp is now four times wider, 125 ticks an opening, which still leaves the extreme-opening attack 79 ether out of pocket.",
    severity: null,
    state: "Fixed",
  },
  {
    what:
      "Smaller items from the same audit: FlowUnmeasurable is now diagnosed at a checkpoint instead of raised by any dust swap; the flow unit spans all of uint64; the noise scale is exact rather than whole units; re-allowlisting a live pool keeps its belief; collections round up; deltaMax is held to 5%; a token with a misbehaving decimals() can be allowlisted.",
    severity: null,
    state: "Fixed",
  },
  {
    what:
      "A capped currency0 collection was credited against the raw flow accumulator, but the belief reads it through the 2^32-unit bound, so a swap past the bound kept its whole priced walk for a third of its price: 12 ether a pass, repeatable inside one block. The credit now applies to the priced walk.",
    severity: "High",
    state: "Fixed",
    figure: "12 ether a pass",
  },
  {
    what:
      "After a genuine move between blocks every reference the hook has still sits at the old price, and a loop that collected in currency0 and was paid in currency1 returned the accumulator to where it started, so the per-block flow bound never bounded the loop count: 20 ether out of the reserve in one block on a 3% candle. The hook no longer pays, after collecting in the other currency, for ground the block has already walked.",
    severity: "High",
    state: "Fixed",
    figure: "20 ether",
  },
  {
    what:
      "One opening pushed through empty ticks to the maximum tick moved the opening average 13,863 ticks, a factor of four in price, and a harvest against it paid the attacker 182 ether after both boundaries it lost. Each opening's pull is now clamped at maxTickDelta.",
    severity: "High",
    state: "Fixed",
    figure: "182 ether",
  },
  {
    what:
      "Price moves with no liquidity behind them trained the estimators: one free excursion before a pool's first LP switched the gain on in a martingale market, and a stream of dust swaps did the same, charging every honest trade about 1%. Blocks whose flow measured nothing are no longer samples, and only the owner initializes a pool.",
    severity: "High",
    state: "Fixed",
    figure: "~1% a trade",
  },
  {
    what:
      "Re-allowlisting a pool at a smaller flow unit, the remedy the FlowUnmeasurable event points at, kept the gain in the old unit and multiplied every charge per wei by up to a thousand. The gain and the flow variance are now converted to the new unit.",
    severity: "High",
    state: "Fixed",
    figure: "1000x",
  },
  {
    what:
      "A swap whose walk crossed zero belief was priced at its average, near zero, so the payout's fee clamp never bound, and alternating such swaps walked a belief back for its whole unclamped potential. The walk is now split at zero.",
    severity: "Medium",
    state: "Fixed",
  },
  {
    what:
      "Funding the reserve with a token that returns nothing, as USDT does, always reverted, and one that returns false was funded and could never be withdrawn. The default reserve target, 100e18 wei, scaled every payout in a six-decimal currency to zero. Both fixed.",
    severity: "Medium",
    state: "Fixed",
  },
  {
    what:
      "Entire reserve stealable in one transaction. The offset was sized from the requested amount, which a price limit decouples from what actually executes.",
    severity: "Critical",
    state: "Fixed",
  },
  {
    what:
      "Large honest swaps bricked the swap path. Scaling the belief by reserve over target cannot bound the payout, because the reserve level cancels algebraically.",
    severity: "Critical",
    state: "Fixed",
  },
  {
    what:
      "The belief could never form. One extra division by the fixed-point scale truncated every update to zero, so the mechanism was inert at any parameter setting. Two audit passes blamed the parameters; it was one line.",
    severity: "Critical",
    state: "Fixed",
  },
  {
    what:
      "One transaction could build a belief for free and trade back against it. A block's first swap was priced before the belief it created, and liquidity supplied in the same transaction returned the fee: 141 ether out of the reserve, from a gain formed by real flow with no manual state. Priced along its own walk, the same transaction now loses the attacker 175.",
    severity: "Critical",
    state: "Fixed",
    figure: "141 ether",
  },
  {
    what:
      "Currency0 offsets were converted at a price the trader's own transaction set. Push the pool up with your own liquidity, collect at the inflated rate, put the price back: up to 35 ether out of the reserve per transaction.",
    severity: "Critical",
    state: "Fixed",
    figure: "35 ether",
  },
  {
    what: "Gain inflatable 2.16 times by liquidity added and removed inside one block.",
    severity: "High",
    state: "Fixed",
    figure: "2.16×",
  },
  {
    what: "Reserves had no withdrawal path and were permanently stranded, including on discovering a bug.",
    severity: "High",
    state: "Fixed",
  },
  {
    what:
      "Estimator saturation failed open. A clamped noise scale inflates the efficient impact coefficient, so the gain turned positive for no reason the market supplied — every activation in the first parameter sweep was this artefact rather than signal.",
    severity: "High",
    state: "Fixed",
  },
  {
    what:
      "A belief outlived a withdrawn gain. At a gain of zero it no longer shrank as it was traded against, so it could be sold into for as long as the reserve lasted: 0.75 ether on 250 of one-way flow.",
    severity: "High",
    state: "Fixed",
    figure: "0.75 ether",
  },
  {
    what:
      "A price held off the market for tens of blocks dragged the opening-price average, and in a shallow pool cheaply: an attacker re-pushing the price at the end of every block against an arbitrageur restoring it took 18.3 ether, harvesting through the swap's own execution rate. Fixed by pricing only the flow the estimator can measure, a fee-free execution rate and a 1/64 average.",
    severity: "High",
    state: "Fixed",
    figure: "18.3 ether",
  },
  {
    what:
      "A pool whose price ran past its liquidity opened the next block near the minimum tick. A currency0 collection converted there overflowed a guard that returned zero, so a buy through the empty ticks built belief for free and the sell back was paid 235 ether, three times. Collections are now computed at full width and capped at the swap's own leg, crediting only the belief that was paid for.",
    severity: "High",
    state: "Fixed",
    figure: "235 ether",
  },
  {
    what:
      "The second-estimator guard failed open under alternating flow, which is exactly the wash trader it exists to catch.",
    severity: "Medium",
    state: "Fixed",
  },
  {
    what:
      "The gas regression gate could never fail. The check was followed by an unconditional regenerate-and-pass, on the single metric tracked as the project's largest open finding.",
    severity: "Medium",
    state: "Fixed",
  },
  {
    what:
      "No deploy script could set a per-pool flow unit, so every pool silently inherited a global default — the parameter that, set too small, saturates the estimator and holds the gain at zero.",
    severity: "Medium",
    state: "Fixed",
  },
  {
    what:
      "Measurement windows straddled blocks. Flow that flipped direction every block cancelled inside a window while the price still moved, which inflated the gain on demand — and the test suite's own “organic” gain turned out to depend on it.",
    severity: "Medium",
    state: "Fixed",
  },
  {
    what:
      "Swaps smaller than one flow unit were paid on their notional while moving the belief by nothing, so the same payout could be taken again and again.",
    severity: "Medium",
    state: "Fixed",
  },
  {
    what: "On a dynamic-fee pool the payout bound read the fee field's flag as an 838% fee.",
    severity: "Medium",
    state: "Fixed",
    figure: "838%",
  },
  {
    what:
      "Whoever controlled the last transaction of one block and the first of the next could choose the opening price that currency0 offsets were converted at: 0.138 ether out of the reserve. Conversions are now also bounded by a slow average of opening prices that excludes the current block's.",
    severity: "Medium",
    state: "Fixed",
    figure: "0.138 ether",
  },
  {
    what:
      "Gas was measured in one long test transaction, where every slot the setup touched counts as warm. The first swap of a block really cost 45,194 against a 45,000 budget, not the 24,246 reported, and the worst case 79,738.",
    severity: "Medium",
    state: "Fixed",
    figure: "45,194",
  },
  {
    what:
      "Route B, the autocovariance cross-check, never identified a noise scale in any simulated regime, so it only ever applied a fixed quarter to the gain, at 8,000 gas a block. Removed; the quarter is now a stated parameter.",
    severity: null,
    state: "Fixed",
  },
  {
    what:
      "The decay rate and horizon were placeholders. Calibrated across 306 replays: a 5-block horizon (3 and 10 are both worse) and a decay of 1/200 a block, which raised the mean LVR reduction in trending runs from 0.54% to 3.93% against the audited hook.",
    severity: null,
    state: "Fixed",
    figure: "306 replays",
  },
];

export const counts = {
  all: FINDINGS.length,
  open: FINDINGS.filter((f) => f.state === "Open").length,
  critical: FINDINGS.filter((f) => f.severity === "Critical").length,
  high: FINDINGS.filter((f) => f.severity === "High").length,
  medium: FINDINGS.filter((f) => f.severity === "Medium").length,
};
