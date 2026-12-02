import type { Metadata } from "next";
import Link from "next/link";
import deployments from "../../generated/deployments.json";
import status from "../../generated/status.json";
import sim from "../../generated/sim.json";
import { FINDINGS } from "../../lib/findings";
import { select, summarize, type SimRow } from "../../lib/simData";
import { Eyebrow, Pill } from "../../components/ui";

export const metadata: Metadata = {
  title: "Research",
  description: "The VANE write-up: the problem, the mechanism, estimation, status, the incident register and prior art.",
};

const REPO = "https://github.com/PrazwalR/Vane";
const SEPOLIA = deployments["11155111"];
const ROWS = sim.rows as SimRow[];
const SIM_RESULTS = [0, 0.8, 0.9, 0.95].map((m) => {
  const s = summarize(select(ROWS, 200, 5, m))!;
  return {
    momentum: m.toFixed(2),
    vr: s.vr.toFixed(2),
    live: `${s.live} of ${s.n}`,
    lvr: s.lvr === 0 ? "unchanged" : `−${s.lvr.toFixed(2)}% (${s.n > 1 ? `−${s.lvrMin.toFixed(2)}% to ` : ""}−${s.lvrMax.toFixed(2)}%)`,
    reserve: s.reserve === 0 ? "0" : `+${s.reserve.toFixed(2)} ETH`,
  };
});

const TOC: [string, string][] = [
  ["problem", "The problem"],
  ["mechanism", "The mechanism"],
  ["live", "Live state"],
  ["estimation", "Estimation"],
  ["status", "Status"],
  ["register", "Incident register"],
  ["prior-art", "Prior art"],
];

export default function Docs() {
  return (
    <main className="wrap docs">
      <aside>
        <div className="label" style={{ marginBottom: 12 }}>
          Contents
        </div>
        <nav aria-label="Research sections">
          {TOC.map(([id, t], i) => (
            <a key={id} href={`#${id}`}>
              <span>{String(i + 1).padStart(2, "0")}</span>
              {t}
            </a>
          ))}
        </nav>
        <div className="stack g8" style={{ marginTop: 28 }}>
          <a className="textlink" href={`${REPO}#readme`}>
            README ↗
          </a>
          <a className="textlink" href={`${REPO}/blob/main/REVIEWER-GUIDE.md`}>
            Reviewer guide ↗
          </a>
          <a className="textlink" href={`${REPO}/blob/main/REVIEWER-GUIDE.md#audit`}>
            Audit record ↗
          </a>
        </div>
      </aside>
      <article>
          <header className="stack g20" style={{ paddingBottom: 40, borderBottom: "1px solid var(--rule)" }}>
            <Eyebrow>Research</Eyebrow>
            <h1 className="display" style={{ fontSize: "clamp(36px, 4.4vw, 50px)", lineHeight: 1.08 }}>
              A Uniswap v4 hook that gives a pool a posterior.
            </h1>
            <blockquote className="quote" style={{ borderLeft: "2px solid var(--accent)" }}>
              A weather vane cannot see the wind. It reveals the wind by turning.
            </blockquote>
            <p style={{ margin: 0 }}>
              A pool cannot see information. VANE makes it reveal information by turning — inferring the informed signal from the deflection of its own order flow, and correcting its quote accordingly. No oracle, no auction, no operator, and no off-chain
              co-processor.
            </p>
          </header>

          <section id="problem">
            <p className="kicker">
              <b>01</b> · The problem
            </p>
            <h2>The pool under-reacts, and gets worse as it deepens</h2>
            <p>
              Every automated market maker does two jobs with one mechanism. <strong>Settlement</strong> — who gets what, at what ratio — which the curve does well. And <strong>price discovery</strong> — updating beliefs when a trade carries information — which
              the curve does by accident, and always by too little.
            </p>
            <p>
              When a trader buys because they know something, a human market maker moves their quote <em>past</em> where the trade landed, because the trade was evidence. An AMM moves exactly the trade distance along its curve and stops. The difference is
              money left on the table, and an arbitrageur collects it a block later.
            </p>
            <p>
              Price impact for a concentrated-liquidity position is <code>λ_amm = 2/D</code> where <code>D = L·√P</code>. The informationally efficient impact from Kyle (1985) is <code>λ* = σ/(2U)</code>. Setting them equal gives an optimal depth:
            </p>
            <div className="eq" style={{ margin: "22px 0" }}>
              <div className="row">
                <span>D* = 4U / σ</span>
              </div>
              <div className="cap">Fixed by the market — the ratio of noise volume to volatility — not by how much capital was deposited. The two coincide only by accident, and for deep pairs the pool sits far above D*.</div>
            </div>
            <p>Loss-versus-rebalancing scales with the liquidity sitting in the pool. So the incentive to attract capital runs directly against price-discovery quality. That follows from multiplying two published results that have coexisted for years.</p>
          </section>

          <section id="mechanism">
            <p className="kicker">
              <b>02</b> · The mechanism
            </p>
            <h2>Settlement stays on the curve. Discovery moves to a belief.</h2>
            <div className="eq" style={{ margin: "0 0 22px" }}>
              <div className="row">
                <span>P_effective = P_curve · e^δ</span>
              </div>
              <div className="row">
                <span>dδ = κ·dq − θ·δ·dt</span>
              </div>
              <div className="row">
                <span>κ = λ* − λ_amm = σ/(2U) − 2/D</span>
              </div>
              <div className="cap">Note that κ grows with depth. The correction scales with the disease, which is the property you want and almost never get.</div>
            </div>
            <h3>Oracle-free</h3>
            <p>Every other mitigation needs an exogenous price — a feed, an auction, a validator set. VANE derives the correction from order flow, because that is what Kyle’s model is: extracting the informed signal from aggregate flow when the true value is unobservable.</p>
            <h3>Signed, not a fee</h3>
            <p>
              When the belief is positive a buyer pays slightly more <strong>and a seller receives slightly more</strong>. Both sides trade at a shifted price. A fee is unsigned and takes from everyone; this is a quote that moves in a direction. The side the
              hook pays is bounded by the pool’s own fee, so the favourable leg can at best break even against the market.
            </p>
            <h3>Every trade pays for the belief it moves</h3>
            <p>
              The belief moves with flow, so a swap is priced at the <em>average</em> belief across its own walk, not at the belief it happened to find. What the hook collects and pays is then the change in a potential, and it telescopes: any sequence of trades
              that returns the belief to where it started nets to zero, however it is split. The only way to be paid is to walk back a belief someone else paid to build.
            </p>
            <div className="eq" style={{ margin: "22px 0" }}>
              <div className="row">
                <span>take = G(x₁) − G(x₀),  G(x) = ∫₀ˣ clamp(t) dt</span>
              </div>
              <div className="cap">That holds against a trader who also supplies the pool’s liquidity in the same transaction and so gets the fee back, which is the case that defeated every argument resting on the fee.</div>
            </div>
            <h3>One price a transaction cannot move</h3>
            <p>
              Flow is measured in the quote token, so an offset paid in the other token has to be converted. It is converted at the price the block <em>opened</em> at, which the hook reads before the block’s first swap executes, and never at a rate the
              trader’s own transaction produced. Because whoever controls a block boundary could still pick that opening price, the conversion is also bounded by a slow average of earlier blocks’ openings, which the current block cannot touch.
            </p>
          </section>

          <section id="live">
            <p className="kicker">
              <b>03</b> · Live state
            </p>
            <h2>Read from the deployed contract</h2>
            <p>
              The hook is deployed on Ethereum Sepolia. Its belief, gain, reserves, estimator and every swap are read by your browser on the <Link href="/live">Live</Link> view, every fifteen seconds, not baked into the page when it was built.
            </p>
            <div className="scroll-x">
            <table>
              <tbody>
                <tr>
                  <th scope="row">Network</th>
                  <td className="n">Sepolia</td>
                </tr>
                <tr>
                  <th scope="row">Hook flags</th>
                  <td className="n">0x{SEPOLIA.hookFlags.toString(16).toUpperCase()}</td>
                </tr>
                <tr>
                  <th scope="row">Fee tier</th>
                  <td className="n">{(SEPOLIA.fee / 10000).toFixed(2)}%</td>
                </tr>
                <tr>
                  <th scope="row">Tick spacing</th>
                  <td className="n">{SEPOLIA.tickSpacing}</td>
                </tr>
                <tr>
                  <th scope="row">Hook</th>
                  <td className="n">
                    <a className="hash" href={`https://sepolia.etherscan.io/address/${SEPOLIA.vaneHook}#code`}>
                      {SEPOLIA.vaneHook}
                    </a>
                  </td>
                </tr>
              </tbody>
            </table>
            </div>
            <p style={{ marginTop: 16 }}>
              Built from commit <a href={`${REPO}/commit/${SEPOLIA.commit}`}>{SEPOLIA.commit}</a>. Fixes made after that commit are in the source but not in this deployment.
            </p>
          </section>

          <section id="estimation">
            <p className="kicker">
              <b>04</b> · Estimation
            </p>
            <h2>Two estimators and a control loop</h2>
            <h3>Ticks are already log prices</h3>
            <p>
              A tick is defined by <code>P = 1.0001^tick</code>, so a difference of ticks <em>is</em> a log return scaled by a constant. Every variance estimate is integer arithmetic on <code>int24</code> values — no logarithm, no exponential, no precision
              loss. The constant enters exactly once, at the end.
            </p>
            <h3>Route A — Kyle’s variance identity</h3>
            <p>In equilibrium, informed and noise flow contribute <em>exactly equally</em> to order-flow variance, so the noise scale is the root of half the observed variance, taken from flow the pool already sees.</p>
            <h3>Volatility from the horizon, never per block</h3>
            <p>
              A pool that under-reacts shows a small short-horizon volatility; arbitrage reveals the fundamental only over several blocks. Deriving it per block understates the volatility, shrinks the gain toward zero, and fails <em>silently in the direction of doing nothing</em> — the most likely way for this design to look like it works while doing nothing.
            </p>
            <h3>Route B, removed</h3>
            <p>An autocovariance cross-check meant to catch Route A misjudging the informed share. In every simulated regime it never identified a noise scale, so all it ever did was cut the gain to a quarter, at 8,000 gas on the first swap of every block. That quarter is now a stated parameter, and the cross-check is gone.</p>
            <h3>Route C — variance-ratio control</h3>
            <p>Under efficient pricing, variance scales linearly with horizon. The pool measures whether its own price is a martingale and tunes its own gain until it is. This is model-free: it needs only the definition of an efficient price.</p>
          </section>

          <section id="status">
            <p className="kicker">
              <b>05</b> · Status
            </p>
            <h2>Where the work stands</h2>
            <table>
              <tbody>
                <tr>
                  <th scope="row">Tests</th>
                  <td className="n">
                    {status.tests} in {status.testSuites} suites, + {status.rustTests} replay-engine tests
                  </td>
                </tr>
                <tr>
                  <th scope="row">Coverage</th>
                  <td className="n">
                    {status.lineCoveragePct}% line · {status.branchCoveragePct}% branch
                  </td>
                </tr>
                <tr>
                  <th scope="row">Static analysis</th>
                  <td className="n">{status.slitherFindings} slither findings</td>
                </tr>
                <tr>
                  <th scope="row">Runtime size</th>
                  <td className="n">{(status.runtimeBytes / 1024).toFixed(1)} KB</td>
                </tr>
              </tbody>
            </table>
            <p style={{ marginTop: 16 }}>
              The signed offset and its v4 accounting, both variance estimators, depth and open-loop gain, the leaky controller, the reserve and its graceful degradation, and a validated deploy path are implemented and tested — including {status.statefulInvariants} stateful invariants at 65,536 randomised calls each, and {status.rustTests} tests covering the replay engine that measures it.
            </p>
            <h3>What the replay simulator measured</h3>
            <p>The simulator executes the compiled hook inside an EVM against Kyle-model order flow, next to a plain pool on identical liquidity, for {sim.blocks} blocks. Arbitrage profit marked at the fundamental is loss-versus-rebalancing, so a smaller number is LPs losing less.</p>
            <div className="scroll-x">
              <table>
                <thead>
                  <tr>
                    <th>Trend strength</th>
                    <th>Variance ratio</th>
                    <th>Gain live</th>
                    <th>Arbitrage profit vs plain pool</th>
                    <th>Reserve</th>
                  </tr>
                </thead>
                <tbody>
                  {SIM_RESULTS.map((r) => (
                    <tr key={r.momentum}>
                      <td className="n">{r.momentum}</td>
                      <td className="n">{r.vr}</td>
                      <td className="n">{r.live}</td>
                      <td className="n">{r.lvr}</td>
                      <td className="n">{r.reserve}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
            <p style={{ marginTop: 16 }}>
              Where the price is a near-martingale the gain is zero, which is correct: there is nothing to correct. Once the price trends hard enough the gain switches on where the algebra puts it, arbitrage profit falls, and the reserve grows, paid for by the
              flow that trends the price. The decay rate and horizon were chosen by sweeping them across {sim.calibrationReplays} such replays; the horizon is the lever, and five blocks beat both three and ten. The full sweep is in the <Link href="/simulation">laboratory</Link>.
            </p>
            <div className="callout">
              <span className="label">Not production ready</span>
              <p>
                This is research code. Under volatility generated by the pool’s own flow the open-loop gain is <strong>identically zero</strong>, because the AMM’s impact function ties the two estimates it compares together at a ratio of one half, so a
                correction only arises where the variance ratio exceeds four. The decay rate and horizon are calibrated against one simulated market only. Worst-case gas is {status.worstCaseGasOverhead.toLocaleString("en-US")} against a {status.gasBudget.toLocaleString("en-US")} budget, on a checkpoint forced onto a paid swap. Nothing here has been audited by a third party.
              </p>
            </div>
          </section>

          <section id="register">
            <p className="kicker">
              <b>06</b> · Audit
            </p>
            <h2>Incident register</h2>
            <p>Every finding below was reproduced with a failing test first, then fixed, then kept as a regression. The open rows are listed with the same weight as the closed ones.</p>
            <div className="scroll-x">
              <table>
                <thead>
                  <tr>
                    <th>Finding</th>
                    <th>Severity</th>
                    <th>State</th>
                  </tr>
                </thead>
                <tbody>
                  {FINDINGS.map((f) => (
                    <tr key={f.what}>
                      <td>{f.what}</td>
                      <td>{f.severity ? <Pill label={f.severity} /> : "—"}</td>
                      <td>
                        <Pill label={f.state} />
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
            <p style={{ marginTop: 16 }}>
              The belief-never-forms row is the instructive one. Two audit passes measured the symptom — the belief never moved, and the tests had to set the gain by hand — and both concluded the parameters needed re-deriving. It was not the parameters. No
              parameter choice could have fixed it, because the extra division discards the result’s entire scale regardless of magnitude.
            </p>
            <p>
              The two newest criticals share a lesson. Both were closed by the same argument rather than by another bound: make what the hook collects and pays the change in a potential, and denominate it in a price nobody inside the transaction can move. Each
              is kept as a regression with its assertion inverted, and the conversion fix is checked by reverting it and watching the fuzz campaign find the drain again.
            </p>
          </section>

          <section id="prior-art" style={{ borderBottom: 0 }}>
            <p className="kicker">
              <b>07</b> · Prior art
            </p>
            <h2>What this does not claim</h2>
            <p>
              <a href="https://arxiv.org/abs/2310.09413">ZeroSwap</a> and <a href="https://arxiv.org/abs/2406.13794">Adaptive Curves</a> share the oracle-free goal and the motivation, and Adaptive Curves has a v4 hook. So VANE claims neither “first
              oracle-free adaptive AMM” nor “first adaptive v4 hook”. Both are built on Glosten-Milgrom; Kyle appears in each only as a bibliography entry, and neither derives an optimal depth or matches price impact. Adaptive Curves reshapes the bonding curve
              and depends on an off-chain machine-learning co-processor.
            </p>
            <p>What it does claim is narrower:</p>
            <ul>
              <li>
                Matching Kyle’s impact coefficient by closing the gap between pool depth and <code>D* = 4U/σ</code>
              </li>
              <li>Settling through a signed offset that moves buyers and sellers in opposite directions, rather than reshaping the curve</li>
              <li>
                Computed entirely on chain, with no oracle <strong>and no co-processor</strong>
              </li>
            </ul>
            <p className="mono" style={{ fontSize: 12, color: "var(--ink2)" }}>
              <a href={REPO}>Source on GitHub</a> · MIT licensed · Research code, not audited for production use.
            </p>
          </section>
      </article>
    </main>
  );
}
