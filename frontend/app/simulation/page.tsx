import type { Metadata } from "next";
import SimLab from "../../components/sim/SimLab";
import { Chip, Eyebrow } from "../../components/ui";
import type { SimRow } from "../../lib/simData";
import sim from "../../generated/sim.json";

export const metadata: Metadata = {
  title: "Simulation",
  description: "The laboratory: 306 replays of the compiled VANE hook against Kyle-model order flow, next to a plain pool. Every number is a recorded replay; no funds moved.",
};

export default function SimulationPage() {
  return (
    <main>
      <div className="wrap split" style={{ paddingTop: 56, paddingBottom: 40, alignItems: "end" }}>
        <div className="stack g16">
          <Eyebrow>The laboratory</Eyebrow>
          <h1 className="display" style={{ fontSize: "clamp(40px, 5vw, 58px)", lineHeight: 1.04 }}>
            {sim.calibrationReplays} replays of <em>the compiled hook.</em>
          </h1>
          <p className="lede">The replay engine runs the deployed bytecode inside an EVM, next to a plain Uniswap pool on identical liquidity, and drives both with Kyle-model order flow. Nothing about the mechanism is reimplemented. Arbitrage profit marked at the fundamental is exactly LVR.</p>
        </div>
        <div className="stack g12" style={{ alignItems: "flex-start" }}>
          <Chip kind="simulation" detail="compiled hook · Kyle-model flow · no funds moved" />
          <p className="mono" style={{ margin: 0, fontSize: 12, lineHeight: 1.8, color: "var(--ink2)" }}>
            {sim.blocks} blocks · {sim.liquidityEther?.toLocaleString("en-US")} ether liquidity · {sim.feeTierPct?.toFixed(2)}% fee · σ {sim.sigma}
            <br />3 trend strengths × 6 seeds × 17 (θ, K) combinations
            <br />+ 6 runs at momentum 0.8, shipped parameters only
            <br />
            <a href="https://github.com/PrazwalR/Vane/tree/main/sim">sim/ · Rust + revm ↗</a> · <a href="https://github.com/PrazwalR/Vane/blob/main/frontend/generated/sim.json">results · sim.json ↗</a>
          </p>
        </div>
      </div>
      <section className="wrap" style={{ paddingBottom: 72 }} aria-label="Laboratory">
        <SimLab rows={sim.rows as SimRow[]} />
      </section>
    </main>
  );
}
