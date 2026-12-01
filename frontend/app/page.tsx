import type { Metadata } from "next";
import WindHero from "../components/hero/WindHero";
import LiveStrip from "../components/overview/LiveStrip";
import Scrub from "../components/overview/Scrub";
import ActRail from "../components/overview/ActRail";
import WalkLedger from "../components/overview/WalkLedger";
import RegimeLab, { type Regime } from "../components/overview/RegimeLab";
import Pipeline from "../components/overview/Pipeline";
import Register from "../components/overview/Register";
import FinalScene from "../components/overview/FinalScene";
import VaneScene from "../components/vane/VaneScene";
import { FeeVsBelief, HarvestBars, ReferenceChart, UnderReaction } from "../components/overview/charts";
import { Btn, Chip, Eq, Eyebrow, Pill } from "../components/ui";
import { FINDINGS } from "../lib/findings";
import { GAS, STEPS } from "../lib/excerpts";
import { select, summarize, outOfBand, type SimRow } from "../lib/simData";
import status from "../generated/status.json";
import sim from "../generated/sim.json";

export const metadata: Metadata = { title: { absolute: "VANE — a pool cannot see the wind" } };

const ROWS = sim.rows as SimRow[];
const pct = (x: number) => (x === 0 ? "unchanged" : "−" + x.toFixed(2) + "%");
const NOTES: Record<number, string> = {
  0: "A random walk. The gain never switched on, in any seed. Nothing to correct, so nothing is done.",
  0.8: "A weak trend. The gain switches on at readings where the hook’s own horizon estimate crosses 4. The effect is small, and never negative.",
  0.9: "A clear trend. The gain is live in every seed; arbitrage profit falls and the reserve grows.",
  0.95: "A steady wind. Up to −11.2% in one seed. Seed 5 ran the price out of the liquidity band and is reported separately: it found the empty-ticks bug.",
};
const REGIMES: Regime[] = [0, 0.8, 0.9, 0.95].map((m) => {
  const rs = select(ROWS, 200, 5, m);
  const s = summarize(rs)!;
  return {
    m,
    seeds: rs.map((r) => ({ seed: r[3], vr: r[6], live: r[7] === 1, outOfBand: outOfBand(r) })),
    vr: s.vr.toFixed(2),
    live: `${s.live} of ${s.n}`,
    lvr: pct(s.lvr),
    reserve: s.reserve === 0 ? "0" : "+" + s.reserve.toFixed(2) + " ETH",
    note: NOTES[m],
  };
});
const strongest = REGIMES[3];

const MAP: [string, string][] = [
  ["The wind, invisible", "Informed order flow, which no one observes directly"],
  ["The vane’s angle", "The belief δ, a signed offset capped at ±1%"],
  ["How freely the vane swings", "The gain κ"],
  ["The vane easing back to rest", "The decay θ, 1/200 per block"],
  ["The fixed mast and its base", "The curve, which keeps settlement"],
  ["Gusts that cancel out", "Random-walk flow: nothing to correct, so the vane must not turn"],
  ["A steady wind", "A trending price, variance ratio above 4: the only thing that turns it"],
  ["The counterweight", "The hook’s reserve, which collects and pays the offsets"],
  ["Taking a reading", "The horizon checkpoint every 5 blocks, where the gain is re-estimated"],
];

function ActHead({ n, label, children, lede, id }: { n: string; label: string; children: React.ReactNode; lede: React.ReactNode; id: string }) {
  return (
    <div className="act-head">
      <Eyebrow act={n}>{label}</Eyebrow>
      <h2 className="h2" id={id}>
        {children}
      </h2>
      <p className="lede">{lede}</p>
    </div>
  );
}

function Fig({ n, unit, what, after }: { n: string; unit: string; what: string; after: string }) {
  return (
    <div className="cell" style={{ gap: 10 }}>
      <div className="v">
        {n}
        <span className="u">{unit}</span>
      </div>
      <div style={{ fontSize: 14, lineHeight: 1.5 }}>{what}</div>
      <div className="small">{after}</div>
      <div className="row-wrap" style={{ gap: 6 }}>
        <Chip kind="measured" detail="fuzz campaign" />
        <Pill label="Fixed" />
      </div>
    </div>
  );
}

export default function Overview() {
  return (
    <main>
      <ActRail />
      {/* ---------- the opening ---------- */}
      <section id="hero" aria-labelledby="hero-title" className="wrap hero" style={{ paddingLeft: "clamp(16px, 3vw, 40px)", paddingRight: "clamp(16px, 3vw, 40px)" }}>
        <div className="hero-copy">
          <Eyebrow>A Uniswap v4 hook · Ethereum Sepolia</Eyebrow>
          <h1 id="hero-title" className="display h1">
            A pool cannot see the wind.
            <br />
            <em>VANE makes it turn.</em>
          </h1>
          <p className="lede" style={{ maxWidth: "30em" }}>
            A Uniswap v4 hook that reads the informed signal in a pool’s own order flow and shifts its quote, on chain, with no oracle.
          </p>
          <div className="row-wrap">
            <Btn href="/live" primary>
              See it live
            </Btn>
            <Btn href="/docs">Read the research</Btn>
            <a className="textlink" href="https://github.com/PrazwalR/Vane" rel="noreferrer" style={{ marginLeft: 8 }}>
              GitHub ↗
            </a>
          </div>
          <blockquote className="quote" style={{ marginTop: 18 }}>
            A weather vane cannot see the wind. It reveals the wind by turning.
          </blockquote>
        </div>
        <WindHero />
      </section>
      <LiveStrip simCut={strongest.lvr} />

      {/* ---------- Act I ---------- */}
      <section id="act-1" className="act" aria-labelledby="act1-t">
        <div className="wrap stack" style={{ gap: 44 }}>
          <div className="headrow">
            <ActHead n="I" label="The under-reaction" id="act1-t" lede="When an informed trader buys, the pool moves its price by the trade’s own distance along the curve and stops. That is always too little. An arbitrageur takes the difference out of the liquidity providers. The loss has a name: LVR, loss-versus-rebalancing.">
              The pool moves too little.
              <br />
              <em>Deeper pools are worse.</em>
            </ActHead>
            <div style={{ flex: "0 1 380px" }}>
              <Eq rows={[["λ_amm = 2 / D", "pool impact"], ["λ* = σ / 2U", "Kyle 1985"], ["D* = 4U / σ", "set by the market"]]} caption="D = L·√P, the pool’s depth. Above D*, the pool under-reacts." />
            </div>
          </div>
          <Scrub className="drum">
            <div className="paper">
              <UnderReaction id="a" frac={0.42} title="SHALLOW POOL · MOVES 42% OF THE WAY" />
            </div>
          </Scrub>
          <div className="split">
            <Scrub className="drum">
              <div className="paper">
                <UnderReaction id="b" frac={0.12} height={300} labels={false} title="SAME TRADES, FOUR TIMES THE DEPTH · MOVES 12%" />
              </div>
            </Scrub>
            <div className="stack g16">
              <p className="serif" style={{ margin: 0, fontSize: 26, fontWeight: 300, lineHeight: 1.3 }}>
                Depth shrinks the pool’s impact. It does not shrink the efficient one.
              </p>
              <p className="body">
                λ<sub>amm</sub> = 2/D falls as capital arrives; λ* = σ/2U does not care how much was deposited. Optimal depth D* = 4U/σ is fixed by volatility and noise volume. Deep pools sit far above it, so the gap, and the loss, grow with the
                liquidity in the pool.
              </p>
              <div className="row-wrap">
                <Chip kind="illustrative" detail="stylised blocks" />
              </div>
            </div>
          </div>
        </div>
      </section>

      {/* ---------- Act II ---------- */}
      <section id="act-2" className="act" aria-labelledby="act2-t">
        <div className="wrap stack" style={{ gap: 48 }}>
          <ActHead n="II" label="The belief" id="act2-t" lede="VANE keeps a small, signed offset, the belief, inferred from the pool’s own order flow, and shifts the quote in that direction. No oracle, no auction, no operator, no off-chain co-processor. Computed on chain, in integer arithmetic, inside the swap.">
            Settlement stays on the curve.
            <br />
            <em>Discovery moves to a belief.</em>
          </ActHead>
          <div className="split">
            <div className="stack g8">
              <Chip kind="illustrative" detail="δ = +40 ticks" />
              <VaneScene id="act2" ticks={40} label="The vane turned to plus 40 ticks. The needle on the rose reads the same angle: the quote sits 40 basis points above the curve." />
            </div>
            <div className="stack g20">
              <Eq rows={[["P_effective = P_curve · e^δ", "the quote"], ["dδ = κ·dq − θ·δ·dt", "how it moves"], ["κ = λ* − λ_amm", "the gain"]]} caption="Three lines, one mechanism." />
              <h3 className="h2" style={{ fontSize: "clamp(30px, 3.2vw, 42px)" }}>
                Signed, <em>not a fee.</em>
              </h3>
              <div className="panel" style={{ padding: "18px 18px 8px" }}>
                <FeeVsBelief />
              </div>
            </div>
          </div>
          <div className="cells" style={{ gridTemplateColumns: "repeat(auto-fit, minmax(260px, 1fr))" }}>
            <div className="cell">
              <div className="label">Buyer of 10 VANE-B</div>
              <div className="v">
                10.0401<span className="u">A · curve 10.0000</span>
              </div>
              <div>
                <Chip kind="worked" detail="δ = +40 bp, fee excluded" />
              </div>
            </div>
            <div className="cell">
              <div className="label">Seller of 10 VANE-B</div>
              <div className="v">
                10.0401<span className="u">A · curve 10.0000</span>
              </div>
              <div>
                <Chip kind="worked" detail="e^0.004 = 1.004008" />
              </div>
            </div>
            <div className="cell" style={{ background: "var(--sunk)" }}>
              <div className="label">A 0.30% fee, for contrast</div>
              <div className="v" style={{ fontSize: 20, color: "var(--ink2)" }}>
                pays 10.030 · gets 9.970
              </div>
              <div className="n">A fee takes from both sides. The belief moves the price both sides trade at.</div>
            </div>
          </div>
          <div className="split top" style={{ gridTemplateColumns: "minmax(0, 0.8fr) minmax(0, 1.6fr)" }}>
            <div className="stack g12">
              <span className="label">The instrument, read</span>
              <p className="serif" style={{ margin: 0, fontSize: 28, fontWeight: 300, lineHeight: 1.25 }}>
                Every part of the drawing is a part of the hook. Nothing is decoration.
              </p>
            </div>
            <dl className="rows" style={{ margin: 0 }}>
              {MAP.map(([a, b]) => (
                <div className="r" key={a} style={{ gridTemplateColumns: "minmax(0,0.9fr) minmax(0,1.3fr)" }}>
                  <dt className="serif" style={{ fontSize: 18, fontStyle: "italic", fontWeight: 300 }}>
                    {a}
                  </dt>
                  <dd style={{ margin: 0, fontSize: 15, color: "var(--ink2)", lineHeight: 1.5 }}>{b}</dd>
                </div>
              ))}
            </dl>
          </div>
        </div>
      </section>

      {/* ---------- Act III ---------- */}
      <section id="act-3" className="act" aria-labelledby="act3-t">
        <div className="wrap stack" style={{ gap: 44 }}>
          <ActHead n="III" label="Paying for the walk" id="act3-t" lede="A swap is priced at the average belief across its own walk, not at the belief it happened to find. What the hook collects or pays is the change in a potential, take = G(x₁) − G(x₀). Any sequence of trades that returns the belief to where it started nets to zero. The only way to be paid is to walk back a belief someone else paid to build.">
            Every trade pays
            <br />
            <em>for the belief it moves.</em>
          </ActHead>
          <WalkLedger />
          <div className="panel stack g12" style={{ padding: 22 }}>
            <div className="row-wrap" style={{ justifyContent: "space-between" }}>
              <span className="label">The attack this closed</span>
              <Chip kind="measured" detail="test/AtomicHarvest.t.sol" />
            </div>
            <div className="split">
              <p className="body" style={{ color: "var(--ink)" }}>
                One transaction built a belief for free and harvested it, from 400 blocks of real flow and no manual state. A block’s first swap was priced before the belief it created, and same-transaction liquidity returned the fee. Priced along
                its own walk, the same transaction now loses the attacker money. Kept as a regression with its assertion inverted.
              </p>
              <HarvestBars />
            </div>
          </div>
        </div>
      </section>

      {/* ---------- Act IV ---------- */}
      <section id="act-4" className="act" aria-labelledby="act4-t">
        <div className="wrap stack" style={{ gap: 44 }}>
          <div className="headrow">
            <ActHead n="IV" label="The reference nobody can move" id="act4-t" lede="Offsets in the non-quote token are converted at the price the block opened at, read before the block’s first swap, and bounded by a slow, lagged average of earlier openings. Never at a rate the trader’s own transaction produced.">
              One price a transaction
              <br />
              <em>cannot move.</em>
            </ActHead>
            <div style={{ flex: "0 1 380px" }}>
              <Eq rows={[["avg ← avg + (open[n−1] − avg) / 64", "per block"], ["collect at min(open, avg)", "hook takes"], ["pay at max(open, avg)", "hook pays"]]} caption="src/VaneHook.sol · _foldOpening, _referenceTick" />
            </div>
          </div>
          <div className="stack g8">
            <Chip kind="illustrative" detail="the 18.3-ether attack, redrawn" />
            <Scrub className="drum">
              <div className="paper">
                <ReferenceChart />
              </div>
            </Scrub>
          </div>
          <div className="cells" style={{ gridTemplateColumns: "repeat(auto-fit, minmax(240px, 1fr))" }}>
            <Fig n="35" unit="ether / tx" what="Collections converted at the swap’s own execution rate: push the price with your own liquidity, collect while it is high." after="Now converted at the block’s opening price." />
            <Fig n="0.138" unit="ether" what="Whoever controlled one block boundary could choose the opening price." after="Now also bounded by the average, which excludes the current block (0.00014 ether when it did not)." />
            <Fig n="18.3" unit="ether" what="A price held 22% high for 61 blocks against an arbitrageur dragged the average 12% in a shallow pool." after="Now only measured flow is priced, the fallback is fee-free, the weight is 1/64." />
            <Fig n="235" unit="ether × 3" what="A price that ran past its liquidity opened near the minimum tick; a guard returned zero and built belief for free." after="Now computed at full width and capped at 2% of the swap’s currency0 leg." />
          </div>
        </div>
      </section>

      {/* ---------- Act V ---------- */}
      <section id="act-5" className="act" aria-labelledby="act5-t">
        <div className="wrap stack" style={{ gap: 44 }}>
          <ActHead n="V" label="Knowing when to stay still" id="act5-t" lede="Under volatility the pool’s own flow creates, the gain is exactly zero, by algebra. VANE acts only when the price genuinely trends, at a variance ratio above 4. Stillness is the mechanism being right.">
            Where the price is a random walk, <em>VANE does nothing. That is correct.</em>
          </ActHead>
          <div className="split" style={{ alignItems: "stretch" }}>
            {[
              { t: "Gusts that cancel", vr: "1", ticks: 0, wind: "gusts" as const, a: "The vane does not move.", b: "Flow that reverses carries no information. The gain stays zero; the quote stays on the curve." },
              { t: "A steady wind", vr: "4+", ticks: 66, wind: "steady" as const, a: "Only this turns the vane.", b: "Variance grows faster than the horizon: the price trends. The gain switches on at the next reading." },
            ].map((s) => (
              <figure key={s.t} className="panel" style={{ margin: 0, display: "flex", flexDirection: "column" }}>
                <div className="row-wrap" style={{ justifyContent: "space-between", padding: "14px 20px", borderBottom: "1px solid var(--rule)" }}>
                  <span className="serif" style={{ fontSize: 24, fontWeight: 300, fontStyle: "italic" }}>
                    {s.t}
                  </span>
                  <span className="mono" style={{ fontSize: 12, color: "var(--ink2)" }}>
                    VR ≈ <span style={{ fontSize: 20, fontWeight: 500, color: "var(--ink)" }}>{s.vr}</span>
                  </span>
                </div>
                <div style={{ padding: "8px clamp(8px, 2vw, 30px) 0" }}>
                  <VaneScene id={"sky-" + s.wind} ticks={s.ticks} wind={s.wind} legend={false} label={s.t === "A steady wind" ? "A steady wind: parallel streamlines, the vane turned toward plus." : "Gusts that cancel: short streamlines pointing both ways, the vane at rest at zero."} />
                </div>
                <figcaption className="stack g8" style={{ padding: "12px 20px 18px" }}>
                  <span style={{ fontSize: 15 }}>{s.a}</span>
                  <span className="small">{s.b}</span>
                </figcaption>
              </figure>
            ))}
          </div>
          <div className="row-wrap">
            <Chip kind="illustrative" detail="the two skies" />
            <span className="small">Below, every number is from the replay simulator.</span>
          </div>
          <RegimeLab
            regimes={REGIMES}
            footnote="VR(5) here is the whole-run average of the pool’s price. The hook decides at each 5-block reading from its own running estimate, so a run can switch on with an average a little below 4."
          />
        </div>
      </section>

      {/* ---------- Act VI ---------- */}
      <section id="act-6" className="act" aria-labelledby="act6-t">
        <div className="wrap stack" style={{ gap: 44 }}>
          <ActHead n="VI" label="How a swap settles" id="act6-t" lede="Built from the real code. Select a step to see what it does, where it runs, and the lines that do it. Pure libraries hold the arithmetic; the hook only orchestrates.">
            Four steps, inside one swap.
          </ActHead>
          <Pipeline steps={STEPS} />
          <div className="row-wrap">
            <Chip kind="measured" detail="excerpts · src/ · unedited" />
          </div>
        </div>
      </section>

      {/* ---------- Act VII ---------- */}
      <section id="act-7" className="act" aria-labelledby="act7-t">
        <div className="wrap stack" style={{ gap: 44 }}>
          <div className="headrow">
            <ActHead n="VII" label="The register" id="act7-t" lede="Every row was reproduced with a failing test first, fixed, and kept as a regression test. Most fixes were checked again by reverting them and watching the test catch the bug. Open rows sit at the top, as present as the fixed ones.">
              Everything that broke,
              <br />
              <em>and what fixed it.</em>
            </ActHead>
            <Chip kind="measured" detail={`test suite · ${status.generatedAt}`} />
          </div>
          <Register findings={FINDINGS} />
          <div className="cells c4">
            {[
              [String(status.tests), `Solidity tests in ${status.testSuites} suites, all passing`, "measured · ci"],
              [String(status.rustTests), "Replay-engine tests, in Rust", "measured · ci"],
              [`${status.statefulInvariants} × 65,536`, "Stateful invariants, calls each", "512 runs × 128 calls"],
              [String(status.slitherFindings), "slither findings", "static analysis"],
              [`${status.lineCoveragePct}%`, "Line coverage", "measured · lcov"],
              [`${status.branchCoveragePct}%`, "Branch coverage", "measured · lcov"],
              [status.runtimeBytes.toLocaleString("en-US"), "Runtime bytes, under the 24,576 limit", "measured · forge"],
              [String(sim.calibrationReplays), "Calibration replays", "simulation"],
            ].map(([n, l, s]) => (
              <div className="cell" key={l}>
                <div className="v big">{n}</div>
                <div style={{ fontSize: 14.5 }}>{l}</div>
                <div className="label" style={{ letterSpacing: "0.08em" }}>
                  {s}
                </div>
              </div>
            ))}
          </div>
          <div className="split top" style={{ gridTemplateColumns: "minmax(0,1.6fr) minmax(0,1fr)" }}>
            <div className="stack g8">
              <div className="row-wrap" style={{ justifyContent: "space-between" }}>
                <span className="label">Gas the hook adds to a swap</span>
                <span className="mono" style={{ fontSize: 11, color: "var(--accent)" }}>
                  │ budget {status.gasBudget.toLocaleString("en-US")}
                </span>
              </div>
              <div className="rows">
                {GAS.map(([name, g]) => {
                  const over = g > status.gasBudget;
                  return (
                    <div className="r" key={name} style={{ gridTemplateColumns: "minmax(0,1.1fr) minmax(0,1.4fr) 76px", alignItems: "center" }}>
                      <span style={{ fontSize: 14.5 }}>{name}</span>
                      <span style={{ position: "relative", height: 14 }} aria-hidden="true">
                        <span style={{ position: "absolute", left: 0, top: 3, height: 8, width: `${(g / 62000) * 100}%`, background: over ? "repeating-linear-gradient(135deg, var(--warn) 0 3px, transparent 3px 6px)" : "var(--ink2)", border: over ? "1px solid var(--warn)" : 0 }} />
                        <span style={{ position: "absolute", left: `${(status.gasBudget / 62000) * 100}%`, top: -4, bottom: -4, width: 1, background: "var(--accent)" }} />
                      </span>
                      <span className="mono" style={{ textAlign: "right", fontSize: 14, color: over ? "var(--warn)" : "var(--ink)" }}>
                        {g.toLocaleString("en-US")}
                        {over ? <span className="sr-only"> (over budget)</span> : null}
                      </span>
                    </div>
                  );
                })}
              </div>
              <p className="note">FROM THE README GAS TABLE · MEASURED ACROSS SEPARATE TRANSACTIONS AT STEADY STATE</p>
            </div>
            <div className="sunk stack g12" style={{ padding: 24 }}>
              <span className="label">Stated plainly</span>
              <p className="serif" style={{ margin: 0, fontSize: 26, fontWeight: 300, lineHeight: 1.3 }}>
                Research code on a testnet. Not audited by a third party.
              </p>
              <p className="small">Deployed on Ethereum Sepolia with test tokens only. One path is over its gas budget, and it is the one an attacker would have to pay for. Nothing here is production-ready.</p>
            </div>
          </div>
        </div>
      </section>

      {/* ---------- the vane at rest ---------- */}
      <section id="final" aria-labelledby="final-t" style={{ padding: "clamp(64px, 8vw, 110px) 0" }}>
        <div className="wrap split">
          <div className="stack g28">
            <Eyebrow>At rest</Eyebrow>
            <h2 id="final-t" className="display" style={{ fontSize: "clamp(48px, 6.4vw, 84px)", lineHeight: 1 }}>
              It turns when
              <br />
              <em>the wind is real.</em>
            </h2>
            <p className="lede">VANE is a Uniswap v4 hook that infers a signed belief from a pool’s own order flow and moves its quote by it, on chain, and does nothing at all when the flow carries no trend.</p>
            <div className="row-wrap">
              <Btn href="/live" primary>
                See it live
              </Btn>
              <Btn href="/simulation">Open the laboratory</Btn>
              <Btn href="/docs">Read the research</Btn>
              <a className="textlink" href="https://github.com/PrazwalR/Vane" rel="noreferrer">
                GitHub ↗
              </a>
            </div>
          </div>
          <FinalScene />
        </div>
      </section>
    </main>
  );
}
