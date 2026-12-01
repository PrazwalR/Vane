"use client";

// The instrument, reading the real chain. Read-only, no wallet. Every value carries one of
// three designed states: read (verdigris, with its freshness), nothing to read yet (a dash
// and the reason), or unreadable (hatched, "unread · not zero"). Zero is never shown for a
// value that could not be fetched.

import { useMemo } from "react";
import deployments from "../../generated/deployments.json";
import { useHistory, useSnapshot } from "./useChain";
import VaneScene, { SceneLabel } from "../vane/VaneScene";
import { Chip, Eyebrow, Readout } from "../ui";
import { beliefBp, beliefTicks, gainBpPerEther, hookTakes, noiseScaleTokens, q32, tokens, DEPLOY_BLOCK, type History, type Snapshot } from "../../lib/chain";
import { ago, fmtInt, short } from "../../lib/format";

const D = deployments["11155111"];
const ETHERSCAN = "https://sepolia.etherscan.io";

function Unread({ label, loading }: { label: string; loading: boolean }) {
  return (
    <div className="cell unread">
      <div className="label">{label}</div>
      <div className="v dim">—</div>
      <div className="n">{loading ? "Reading the deployed contract…" : "Could not read."}</div>
      <div>
        <span className="unread-tag">{loading ? "Reading" : "Unread · not zero"}</span>
      </div>
    </div>
  );
}

function H3({ children, chip }: { children: React.ReactNode; chip?: React.ReactNode }) {
  return (
    <div className="row-wrap" style={{ justifyContent: "space-between", borderBottom: "1px solid var(--ink)", paddingBottom: 10 }}>
      <h2 className="h3">{children}</h2>
      {chip}
    </div>
  );
}

function PriceChart({ hist }: { hist: History }) {
  const sw = hist.swaps.slice(-60);
  if (!sw.length) {
    return (
      <div className="panel" style={{ borderStyle: "dashed", padding: 28, textAlign: "center" }}>
        <p className="small">No swaps since deploy at block {fmtInt(DEPLOY_BLOCK)}. The first swap will draw the first point.</p>
      </div>
    );
  }
  const W = 820, H = 260, x0 = 60, x1 = W - 130, y0 = 34, y1 = H - 46;
  const b0 = sw[0].block - 2, b1 = sw[sw.length - 1].block + 2;
  // tick before each block's first swap: the block's opening reference
  const opens: { block: number; tick: number }[] = [];
  let prev = hist.initTick ?? sw[0].tick;
  let lastBlock = -1;
  for (const s of sw) {
    if (s.block !== lastBlock) {
      opens.push({ block: s.block, tick: prev });
      lastBlock = s.block;
    }
    prev = s.tick;
  }
  const ticks = [...sw.map((s) => s.tick), ...opens.map((o) => o.tick), hist.initTick ?? 0];
  let lo = Math.min(...ticks), hi = Math.max(...ticks);
  if (hi - lo < 20) {
    const mid = (hi + lo) / 2;
    lo = mid - 15;
    hi = mid + 15;
  }
  const X = (b: number) => x0 + ((x1 - x0) * (b - b0)) / Math.max(1, b1 - b0);
  const Y = (t: number) => y0 + ((y1 - y0) * (hi + 3 - t)) / (hi - lo + 6);
  const start = hist.initTick ?? sw[0].tick;
  let d = `M${X(b0)} ${Y(start)} L${X(sw[0].block)} ${Y(start)}`;
  let p = start;
  for (const s of sw) {
    d += ` L${X(s.block)} ${Y(p)} L${X(s.block)} ${Y(s.tick)}`;
    p = s.tick;
  }
  d += ` L${X(b1)} ${Y(p)}`;
  const gridT = Array.from(new Set([Math.round(lo), Math.round((lo + hi) / 2), Math.round(hi)]));
  return (
    <svg viewBox={`0 0 ${W} ${H}`} width="100%" role="img" aria-label={`Price path of the live pool in ticks across its ${sw.length} most recent swaps, blocks ${fmtInt(sw[0].block)} to ${fmtInt(sw[sw.length - 1].block)}.`} style={{ display: "block" }}>
      <rect width={W} height={H} fill="var(--panel)" />
      {gridT.map((t) => (
        <g key={t}>
          <line x1={x0} x2={x1} y1={Y(t)} y2={Y(t)} stroke="var(--rule)" />
          <text x={x0 - 8} y={Y(t) + 4} textAnchor="end" fill="var(--ink3)" style={{ fontFamily: "var(--mono)", fontSize: 10 }}>
            {t}
          </text>
        </g>
      ))}
      <path d={d} fill="none" stroke="var(--verd)" strokeWidth="1.8" />
      {opens.map((o) => (
        <path key={o.block} d={`M${X(o.block)} ${Y(o.tick) - 8} l-3.5 -6 h7 Z`} fill="var(--ink)">
          <title>{`Block ${fmtInt(o.block)} opened at tick ${o.tick}`}</title>
        </path>
      ))}
      {sw.map((s) => (
        <circle key={s.tx + s.logIndex} cx={X(s.block)} cy={Y(s.tick)} r="3" fill="var(--verd)" />
      ))}
      <text x={x0} y={y0 - 14} fill="var(--ink3)" style={{ fontFamily: "var(--mono)", fontSize: 10, letterSpacing: 1 }}>
        TICK · ▼ BLOCK OPENING, READ BEFORE ITS FIRST SWAP
      </text>
      <text x={X(b0)} y={y1 + 18} fill="var(--ink3)" style={{ fontFamily: "var(--mono)", fontSize: 10 }}>
        {fmtInt(b0)}
      </text>
      <text x={X(b1)} y={y1 + 18} textAnchor="end" fill="var(--ink3)" style={{ fontFamily: "var(--mono)", fontSize: 10 }}>
        {fmtInt(b1)}
      </text>
      <text x={x1 + 10} y={Y(sw[sw.length - 1].tick) + 4} fill="var(--verd)" style={{ fontFamily: "var(--mono)", fontSize: 10.5 }}>
        tick after
      </text>
      <text x={x1 + 10} y={Y(sw[sw.length - 1].tick) + 18} fill="var(--ink2)" style={{ fontFamily: "var(--mono)", fontSize: 10 }}>
        each swap
      </text>
    </svg>
  );
}

function AvgLine({ snap }: { snap: Snapshot }) {
  const t = snap.openTickAvgEighths / 8;
  return (
    <p className="small">
      Slow opening-price average now: <span className="mono" style={{ color: "var(--verd)" }}>{t.toFixed(3)} ticks</span> (openTickAverageOf, eighths of a tick). Its history is not stored on chain, so it is shown as today’s value only.
    </p>
  );
}

export default function LiveDashboard() {
  const { snap, phase, error, now, retry } = useSnapshot();
  const { hist, phase: hPhase, error: hError } = useHistory(snap?.head ?? null);
  const loading = phase === "loading";
  const down = phase === "error" && !snap;
  const stale = phase === "error" && !!snap;
  const fresh = snap ? `read ${ago((now - snap.readAt) / 1000)}` : "";

  const takes = useMemo(() => (hist ? hookTakes(hist.claims, D.vaneHook) : new Map()), [hist]);
  const lastBelief = hist && hist.beliefs.length ? hist.beliefs[hist.beliefs.length - 1] : null;
  const vr = lastBelief ? q32(lastBelief.vrX32) : null;
  const lastSwap = hist && hist.swaps.length ? hist.swaps[hist.swaps.length - 1] : null;
  const lastSwapTime = lastSwap && hist ? hist.blockTimes.get(lastSwap.block) : undefined;

  const ticks = snap ? beliefTicks(snap.belief) : 0;
  const bp = snap ? beliefBp(snap.belief) : 0;
  const calm = !!snap && snap.kappa === 0n && snap.belief === 0n;
  const sinceCheckpoint = snap ? snap.head - snap.aux.checkpointBlock : 0;
  const K = snap?.config.horizonK ?? 5;

  const tick = (v: string, live = true) => <div className={"v" + (live ? " live" : "")}>{v}</div>;
  const cfg = snap?.config;
  const params: [string, string, string][] = cfg
    ? [
        ["Decay θ", `1/${Math.round(2 ** 64 / Number(cfg.thetaX64))} per block`, "How fast the belief fades when flow stops supporting it."],
        ["Horizon K", `${cfg.horizonK} blocks`, "Blocks between readings, where the gain is re-estimated."],
        ["Variance EWMA", q32(cfg.varLambdaX32).toFixed(2), "Memory of the volatility estimates, per block."],
        ["Gain cap", `${((Number(cfg.kappaMaxX64) / 2 ** 64) * 100).toPrecision(2)}% per flow unit`, "The most one unit of net flow can move the belief."],
        ["Belief cap", `±${((Number(cfg.deltaMaxX64) / 2 ** 64) * 100).toPrecision(2)}%`, "The vane’s stops. The quote never moves further."],
        ["Dust", `${((Number(cfg.deltaDustX64) / 2 ** 64) * 100).toPrecision(2)}%`, "Payouts smaller than this are not made."],
        ["Flow unit", `${Number(cfg.flowUnit).toExponential(0).replace("e+", " × 10^")} wei`, "The hook’s unit for order flow, in token1, set per pool."],
        ["Reserve target", `${tokens(cfg.reserveTargetDefault).toLocaleString("en-US")} (default)`, "Below target, payouts are scaled down."],
        ["Gain scale", q32(cfg.gainScaleX32) === 0.25 ? "¼" : q32(cfg.gainScaleX32).toFixed(3), "Where Route B used to stand; the data said a quarter."],
      ]
    : [];

  return (
    <div className="stack" style={{ gap: 0 }}>
      <div className="wrap stack g28" style={{ paddingTop: 48 }}>
        <div className="headrow" style={{ alignItems: "flex-end" }}>
          <div className="stack g12">
            <Eyebrow>Live · read-only · no wallet</Eyebrow>
            <h1 className="display" style={{ fontSize: "clamp(38px, 4.6vw, 54px)", lineHeight: 1.05 }}>
              The instrument, <em>reading Sepolia.</em>
            </h1>
          </div>
          <div className="row-wrap">
            <Chip kind="measured" detail="every value on this page" live />
            <button type="button" className="tool" onClick={retry}>
              Read again
            </button>
          </div>
        </div>
        {down ? (
          <div className="alert" role="alert">
            <svg width="14" height="14" viewBox="0 0 14 14" aria-hidden="true" style={{ marginTop: 3, flex: "none" }}>
              <path d="M7 1 L13 12.5 L1 12.5 Z" fill="none" stroke="var(--crit)" strokeWidth="1.3" />
              <line x1="7" y1="5.5" x2="7" y2="9" stroke="var(--crit)" strokeWidth="1.3" />
              <circle cx="7" cy="10.8" r="0.8" fill="var(--crit)" />
            </svg>
            <div>
              <b style={{ fontWeight: 600 }}>Could not reach Sepolia.</b> Tried publicnode, then 1rpc. Values are shown as unread, never as zero. Retrying every 15 s. <span className="mono" style={{ fontSize: 12, color: "var(--ink3)" }}>{error}</span>
            </div>
          </div>
        ) : null}
        {stale ? (
          <div className="alert" role="status" style={{ borderColor: "var(--warn)" }}>
            <div>
              <b style={{ fontWeight: 600 }}>The last read failed.</b> Showing the read from {ago((now - snap!.readAt) / 1000)}, at block {fmtInt(snap!.head)}. Retrying.
            </div>
          </div>
        ) : null}
        <div className="status" aria-label="Status">
          <div>
            <span className="label">Network</span>
            <span className="v">Sepolia · 11155111</span>
            <span className="s">test tokens only</span>
          </div>
          <div>
            <span className="label">Latest block</span>
            <span className={"v" + (snap ? " live" : "")}>{snap ? fmtInt(snap.head) : "—"}</span>
            <span className="s">{snap ? `${fresh} · ${snap.rpc.includes("publicnode") ? "publicnode" : "1rpc"}` : loading ? "reading…" : "unread"}</span>
          </div>
          <div>
            <span className="label">Pool</span>
            <span className={"v" + (snap ? " live" : "")}>{snap ? (snap.allowlisted ? "Allowlisted" : "Not allowlisted") : "—"}</span>
            <span className="s">{snap ? "allowlisted(poolId)" : "unread"}</span>
          </div>
          <div>
            <span className="label">Estimator</span>
            <span className={"v" + (snap ? " live" : "")} style={snap && (snap.state.saturated || snap.state.flowUnmeasurable) ? { color: "var(--warn)" } : undefined}>
              {snap ? (snap.state.saturated ? "Saturated" : snap.state.flowUnmeasurable ? "Unmeasurable" : "Healthy") : "—"}
            </span>
            <span className="s">{snap ? (snap.state.saturated ? "gain withheld until it clears" : snap.state.flowUnmeasurable ? "flow below one unit seen" : "not saturated · flow measurable") : "unread"}</span>
          </div>
          <div>
            <span className="label">Last swap</span>
            <span className={"v" + (lastSwap ? " live" : "")}>{lastSwap ? `block ${fmtInt(lastSwap.block)}` : hist ? "none yet" : "—"}</span>
            <span className="s">{lastSwap && snap ? `${fmtInt(snap.head - lastSwap.block)} blocks ago${lastSwapTime ? ` · ${ago(now / 1000 - lastSwapTime)}` : ""}` : hPhase === "error" ? "history unread" : hist ? "since deploy" : "reading…"}</span>
          </div>
          <div>
            <span className="label">Hook</span>
            <a className="v" href={`${ETHERSCAN}/address/${D.vaneHook}#code`} rel="noreferrer" style={{ textDecoration: "none" }}>
              {short(D.vaneHook)} ↗
            </a>
            <span className="s">source verified on Etherscan</span>
          </div>
        </div>
      </div>

      {/* the live vane and the calm state */}
      <section className="wrap split" style={{ paddingTop: 40, paddingBottom: 56 }} aria-label="The live vane">
        <div className="sunk" style={{ position: "relative", padding: "30px clamp(12px, 3vw, 40px) 10px", background: "linear-gradient(180deg, var(--ground), var(--sunk))" }}>
          <VaneScene
            id="live"
            ticks={snap ? ticks : 0}
            ghost={!snap}
            label={snap ? `The live vane, driven by beliefOf: ${ticks.toFixed(1)} ticks, ${(bp / 100).toFixed(2)} percent.${calm ? " At rest." : ""}` : "The vane drawn as a dashed outline: its angle is unknown until the chain is read."}
          >
            {!snap ? (
              <SceneLabel x={372} y={200} anchor="middle" color="var(--crit)" size={20}>
                {loading ? "READING…" : "ANGLE UNKNOWN"}
              </SceneLabel>
            ) : null}
          </VaneScene>
          <div style={{ position: "absolute", left: 20, top: 16 }} className="stack g8">
            <span className="label">The live vane · beliefOf(poolId)</span>
            <span className="mono" style={{ fontSize: 22, fontWeight: 500, color: snap ? "var(--verd)" : "var(--ink3)" }}>
              {snap ? `${ticks === 0 ? "0" : (ticks > 0 ? "+" : "−") + Math.abs(ticks).toFixed(1)} ticks · ${(bp / 100).toFixed(2)}%` : "—"}
            </span>
          </div>
          <span className="label hide-sm" style={{ position: "absolute", right: 20, top: 18, textAlign: "right" }}>
            Stops at ±100 ticks
            <br />≈ ±1%
          </span>
        </div>
        <div className="stack g20">
          {snap && calm ? (
            <>
              <div className="row-wrap">
                <span className="calm-tag">
                  <svg width="16" height="6" viewBox="0 0 16 6" aria-hidden="true">
                    <line x1="0" y1="3" x2="16" y2="3" stroke="currentColor" strokeWidth="1.4" />
                  </svg>
                  CALM
                </span>
                <span className="small">The most common state. It means the hook is right.</span>
              </div>
              <h2 className="h2" style={{ fontSize: "clamp(32px, 3.4vw, 44px)" }}>
                No trend, so nothing to correct.
              </h2>
              <p className="lede">
                {hist && hist.swaps.length ? `The pool has seen ${hist.swaps.length} swap${hist.swaps.length === 1 ? "" : "s"} since deploy. ` : ""}
                {vr !== null && vr > 0 ? (
                  <>
                    At the last reading the variance ratio was <span className="mono" style={{ color: "var(--verd)" }}>{vr.toFixed(3)}</span>, below the activation line at 4.{" "}
                  </>
                ) : null}
                Flow that cancels carries no information, so the gain is zero and the vane is at rest.
              </p>
              <p className="small">What would turn it: sustained one-way flow, enough that a 5-block reading sees variance grow faster than the horizon.</p>
            </>
          ) : snap ? (
            <>
              <span className="calm-tag" style={{ color: "var(--accent)", borderColor: "var(--accent)" }}>
                {snap.kappa > 0n ? "GAIN ON" : "BELIEF DECAYING"}
              </span>
              <h2 className="h2" style={{ fontSize: "clamp(32px, 3.4vw, 44px)" }}>
                {snap.kappa > 0n ? "The vane has turned." : "The gain is zero; the belief is easing back."}
              </h2>
              <p className="lede">The quote now sits {Math.abs(bp).toFixed(2)} bp {bp > 0 ? "above" : "below"} the curve: buyers pay {bp > 0 ? "slightly more" : "slightly less"}, and sellers receive {bp > 0 ? "slightly more" : "slightly less"}.</p>
            </>
          ) : (
            <>
              <h2 className="h2" style={{ fontSize: "clamp(32px, 3.4vw, 44px)" }}>
                {loading ? "Reading the deployed contract." : "The chain could not be read."}
              </h2>
              <p className="lede">{loading ? "One batch of calls to a public Sepolia endpoint, from your browser." : "Nothing below is a reading. It will fill in when an endpoint answers."}</p>
            </>
          )}
          <div className="cells" style={{ gridTemplateColumns: "repeat(2, minmax(0, 1fr))" }}>
            {snap ? <Readout label="Belief δ" value={bp === 0 ? "0" : bp.toFixed(3)} unit="bp" live detail={fresh} note="beliefOf · Q64.64 ÷ 2⁶⁴ × 10⁴" /> : <Unread label="Belief δ" loading={loading} />}
            {snap ? (
              <Readout label="Gain κ" value={snap.kappa === 0n ? "0" : gainBpPerEther(snap.kappa, snap.config.flowUnit).toFixed(3)} unit="bp per ETH of flow" live detail={fresh} note={snap.kappa === 0n ? "Zero because the variance ratio is below 4." : "kappaOf · per 1 ether of net flow"} />
            ) : (
              <Unread label="Gain κ" loading={loading} />
            )}
            <div className="cell">
              <div className="label">Variance ratio · last reading</div>
              {vr !== null && vr > 0 ? tick(vr.toFixed(3)) : <div className="v dim">—</div>}
              <div className="vrbar" aria-hidden="true">
                <i style={{ width: `${Math.min(100, ((vr ?? 0) / 6) * 100)}%`, background: "var(--verd)" }} />
                <b />
              </div>
              <div className="n">{vr !== null && vr > 0 ? `Activation above 4. From BeliefUpdated at block ${fmtInt(lastBelief!.block)}.` : hist ? (lastBelief ? "The first reading had no horizon yet: no signal, not mean reversion." : "No reading has been emitted yet.") : hPhase === "error" ? "History could not be read." : "Reading history…"}</div>
              <div>
                <Chip kind="measured" detail="BeliefUpdated" live={vr !== null && vr > 0} />
              </div>
            </div>
            {snap ? (
              <Readout label="Reserves" value={`${tokens(snap.reserve0).toLocaleString("en-US")} / ${tokens(snap.reserve1).toLocaleString("en-US")}`} unit="A / B" live detail="reserveOf" note={calm ? "With belief 0, nothing is collected or paid." : undefined} />
            ) : (
              <Unread label="Reserves" loading={loading} />
            )}
          </div>
        </div>
      </section>

      {/* history */}
      <section className="wrap split top" style={{ paddingBottom: 56 }} aria-label="History">
        <div className="stack g16">
          <H3 chip={<Chip kind="measured" detail={hist ? `${hist.swaps.length} swaps since deploy` : "eth_getLogs"} live={!!hist} />}>Price path</H3>
          {hist ? (
            <PriceChart hist={hist} />
          ) : (
            <div className={"panel" + (hPhase === "error" ? " unread" : "")} style={{ padding: 28, textAlign: "center", borderStyle: "dashed", borderColor: hPhase === "error" ? "var(--crit)" : undefined }}>
              <p className="small">{hPhase === "error" ? `History could not be fetched. ${hError ?? ""}` : snap ? "Reading events since the deploy block…" : "Waiting for the first read."}</p>
            </div>
          )}
          {snap ? <AvgLine snap={snap} /> : null}
          <p className="small">History is sparse by nature on a quiet testnet pool. The chart shows every swap it has and pads nothing.</p>
        </div>
        <div className="stack g16">
          <H3 chip={<Chip kind="measured" detail="BeliefUpdated" live={!!hist} />}>Readings</H3>
          {hist ? (
            hist.beliefs.length ? (
              <ol className="stack g12" style={{ listStyle: "none", margin: 0, padding: 0 }}>
                {hist.beliefs.slice(-6).reverse().map((b) => {
                  const v = q32(b.vrX32);
                  return (
                    <li key={b.block + b.tx} className="row-wrap" style={{ alignItems: "flex-start", gap: 12 }}>
                      <svg width="12" height="12" viewBox="0 0 12 12" aria-hidden="true" style={{ marginTop: 4 }}>
                        <circle cx="6" cy="6" r="5" fill="var(--verd)" />
                      </svg>
                      <div>
                        <div className="mono" style={{ fontSize: 13 }}>block {fmtInt(b.block)}</div>
                        <div className="mono" style={{ fontSize: 13, color: "var(--verd)" }}>
                          δ {beliefBp(b.deltaX64).toFixed(2)} bp · κ {b.kappaX64 === 0n ? "0" : gainBpPerEther(b.kappaX64, snap?.config.flowUnit ?? 10n ** 12n).toFixed(3)} · VR {v > 0 ? v.toFixed(3) : "—"}
                        </div>
                        <div className="small">{v === 0 ? "No horizon yet: no signal, not mean reversion." : v < 4 ? "Below 4: nothing to correct." : "Above 4: the gain can switch on."}</div>
                      </div>
                    </li>
                  );
                })}
                <li className="row-wrap" style={{ alignItems: "flex-start", gap: 12 }}>
                  <svg width="12" height="12" viewBox="0 0 12 12" aria-hidden="true" style={{ marginTop: 4 }}>
                    <circle cx="6" cy="6" r="4.5" fill="none" stroke="var(--ink3)" strokeWidth="1.2" strokeDasharray="2 1.6" />
                  </svg>
                  <div>
                    <div className="mono" style={{ fontSize: 13, color: "var(--ink2)" }}>next reading</div>
                    <div className="small">{snap ? (sinceCheckpoint >= K ? `Due. ${fmtInt(sinceCheckpoint)} blocks since the last one; a reading runs only when a swap arrives.` : `In ${K - sinceCheckpoint} block${K - sinceCheckpoint === 1 ? "" : "s"}, at the next swap.`) : "—"}</div>
                  </div>
                </li>
              </ol>
            ) : (
              <p className="small">No reading has been emitted for this pool yet.</p>
            )
          ) : (
            <p className="small">{hPhase === "error" ? "History unread." : "Reading…"}</p>
          )}
          <div style={{ marginTop: 8 }}>
            <H3>Reserve</H3>
          </div>
          <p className="small">
            {hist
              ? hist.funding.length
                ? `${hist.funding.filter((f) => !f.withdrawn).length} funding and ${hist.funding.filter((f) => f.withdrawn).length} withdrawal events since deploy, first at block ${fmtInt(hist.funding[0].block)}. ${hist.claims.length} ERC-6909 claim transfers touching the hook.`
                : "No funding events since deploy."
              : "—"}
          </p>
        </div>
      </section>

      <section className="wrap stack g16" style={{ paddingBottom: 56 }} aria-label="Recent swaps">
        <H3 chip={<Chip kind="measured" detail="PoolManager Swap events" live={!!hist} />}>Recent swaps</H3>
        {hist && hist.swaps.length ? (
          <div className="scroll-x">
            <div className="rows" role="table" aria-label="Recent swaps" style={{ minWidth: 860 }}>
              <div className="r head" role="row" style={{ gridTemplateColumns: "110px 110px 80px minmax(0,1fr) minmax(0,1fr) 64px 150px" }}>
                <span role="columnheader">Block</span>
                <span role="columnheader">Tx</span>
                <span role="columnheader">Side</span>
                <span role="columnheader">Paid</span>
                <span role="columnheader">Received</span>
                <span role="columnheader" style={{ textAlign: "right" }}>
                  Tick
                </span>
                <span role="columnheader" style={{ textAlign: "right" }}>
                  Hook took / paid
                </span>
              </div>
              {hist.swaps
                .slice(-12)
                .reverse()
                .map((s) => {
                  const sellA = s.amount0 < 0n;
                  const paid = sellA ? `${tokens(-s.amount0).toFixed(3)} A` : `${tokens(-s.amount1).toFixed(3)} B`;
                  const got = sellA ? `${tokens(s.amount1).toFixed(3)} B` : `${tokens(s.amount0).toFixed(3)} A`;
                  const t = takes.get(s.tx);
                  const took = t
                    ? [...t.entries()].map(([cur, v]) => `${v >= 0n ? "+" : "−"}${tokens(v < 0n ? -v : v).toFixed(4)} ${cur.toLowerCase() === D.token0.toLowerCase() ? "A" : "B"}`).join(" · ")
                    : "0";
                  return (
                    <div className="r mono" role="row" key={s.tx + s.logIndex} style={{ gridTemplateColumns: "110px 110px 80px minmax(0,1fr) minmax(0,1fr) 64px 150px", fontSize: 13 }}>
                      <span>{fmtInt(s.block)}</span>
                      <a href={`${ETHERSCAN}/tx/${s.tx}`} rel="noreferrer" style={{ color: "var(--ink2)" }}>
                        {s.tx.slice(0, 10)}…
                      </a>
                      <span>{sellA ? "↓ Sell A" : "↑ Buy A"}</span>
                      <span>{paid}</span>
                      <span>{got}</span>
                      <span style={{ textAlign: "right" }}>{s.tick}</span>
                      <span style={{ textAlign: "right", color: "var(--ink2)" }}>{took}</span>
                    </div>
                  );
                })}
            </div>
          </div>
        ) : (
          <p className="small">{hist ? "No swaps yet." : hPhase === "error" ? "History unread." : "Reading…"}</p>
        )}
      </section>

      <section className="wrap split top" style={{ paddingBottom: 56 }} aria-label="Estimator and parameters">
        <div className="stack g16">
          <H3 chip={<Chip kind="measured" detail="poolState · poolStateAux" live={!!snap} />}>Estimator</H3>
          <div className="cells" style={{ gridTemplateColumns: "repeat(2, minmax(0, 1fr))" }}>
            {snap ? <Readout label="Per-block variance" value={q32(snap.state.varOneX32).toFixed(2)} unit="ticks²" live detail="varOne · Q32.32" /> : <Unread label="Per-block variance" loading={loading} />}
            {snap ? <Readout label="Horizon variance" value={q32(snap.aux.varKX32).toFixed(2)} unit="ticks²" live detail="varK · Q32.32" /> : <Unread label="Horizon variance" loading={loading} />}
            {snap ? <Readout label="Noise scale U" value={`≈ ${noiseScaleTokens(snap.state.flowVarUnitsSq, snap.config.flowUnit).toFixed(1)}`} unit="VANE-B / block" live detail="Route A · √(E[y²]/2)" /> : <Unread label="Noise scale U" loading={loading} />}
            <div className="cell">
              <div className="label">Horizon progress</div>
              <div style={{ display: "flex", gap: 6 }} aria-label={snap ? `${Math.min(K, sinceCheckpoint)} of ${K} blocks` : "unread"}>
                {Array.from({ length: K }, (_, i) => (
                  <span key={i} style={{ flex: 1, height: 10, background: snap && i < Math.min(K, sinceCheckpoint) ? "var(--verd)" : "var(--sunk)", border: "1px solid var(--rule)" }} />
                ))}
              </div>
              <div className="n">{snap ? (sinceCheckpoint >= K ? `${K} of ${K} and past due. A reading runs only when a swap arrives.` : `${sinceCheckpoint} of ${K} blocks since the last reading.`) : "—"}</div>
              <div>
                <Chip kind="measured" detail={snap ? `checkpoint ${fmtInt(snap.aux.checkpointBlock)}` : "unread"} live={!!snap} />
              </div>
            </div>
          </div>
          <p className="small">Depth D against D* = 4U/σ is shown once a reading has a horizon volatility to divide by.</p>
        </div>
        <div className="stack g16">
          <H3 chip={<Chip kind="measured" detail="config()" live={!!snap} />}>Parameters</H3>
          {snap ? (
            <div className="rows" style={{ borderTop: 0 }}>
              {params.map(([a, b, c]) => (
                <div className="r param" key={a}>
                  <span style={{ fontSize: 14 }}>{a}</span>
                  <span className="mono" style={{ fontSize: 13.5, color: "var(--verd)" }}>
                    {b}
                  </span>
                  <span className="small">{c}</span>
                </div>
              ))}
            </div>
          ) : (
            <p className="small">{loading ? "Reading config()…" : "Unread."}</p>
          )}
        </div>
      </section>

      <section className="wrap stack g16" style={{ paddingBottom: 72 }} aria-label="Contracts">
        <H3>Contracts</H3>
        <Contracts />
        <p className="small">
          {D.commit ? (
            <>
              Built from commit <a href={`https://github.com/PrazwalR/Vane/commit/${D.commit}`}>{D.commit}</a>.
            </>
          ) : (
            <>
              Source verified on <a href={`https://sepolia.etherscan.io/address/${D.vaneHook}#code`}>Etherscan</a>.
            </>
          )}{" "}
          Hook permission flags 0x{D.hookFlags.toString(16).toUpperCase()}: beforeInitialize, afterInitialize, beforeAddLiquidity (records same-transaction liquidity only), beforeSwap, afterSwap, afterSwapReturnDelta. Fee
          tier {(D.fee / 10000).toFixed(2)}%, tick spacing {D.tickSpacing}. Event history is read with eth_getLogs in chunks from block {fmtInt(DEPLOY_BLOCK)}. Simulator evidence lives in the Simulation view and is never mixed in here.
        </p>
      </section>
    </div>
  );
}

function Contracts() {
  const rows: [string, string, boolean][] = [
    ["VANE hook", D.vaneHook, true],
    ["PoolManager · Uniswap v4", D.poolManager, false],
    ["Pool id", D.poolId, false],
    ["VANE-A · token0 · test token", D.token0, false],
    ["VANE-B · token1 · test token", D.token1, false],
    ["Swap router", D.swapRouter, false],
    ["Liquidity router", D.liquidityRouter, false],
  ];
  const copy = (v: string, btn: HTMLButtonElement) => {
    navigator.clipboard?.writeText(v).then(
      () => {
        btn.dataset.done = "1";
        btn.setAttribute("aria-label", "Copied");
        setTimeout(() => {
          delete btn.dataset.done;
          btn.setAttribute("aria-label", "Copy address");
        }, 1400);
      },
      () => undefined,
    );
  };
  return (
    <div className="rows" style={{ borderTop: "1px solid var(--rule)" }}>
      {rows.map(([n, a, v]) => (
        <div className="r contract" key={n}>
          <span style={{ fontSize: 14 }}>
            {n}
            {v ? (
              <span className="pill" style={{ color: "var(--ok)", marginLeft: 8, fontSize: 9.5, padding: "1px 6px" }}>
                Verified
              </span>
            ) : null}
          </span>
          <span className="hash">{a}</span>
          <button type="button" className="iconbtn copy" aria-label="Copy address" onClick={(e) => copy(a, e.currentTarget)}>
            <svg width="13" height="13" viewBox="0 0 13 13" aria-hidden="true">
              <rect x="4" y="4" width="8" height="8" fill="none" stroke="currentColor" strokeWidth="1.1" />
              <path d="M2 9 V1.5 H9" fill="none" stroke="currentColor" strokeWidth="1.1" />
            </svg>
          </button>
          <a className="textlink" href={n === "Pool id" ? `${ETHERSCAN}/address/${D.poolManager}` : `${ETHERSCAN}/address/${a}`} rel="noreferrer" style={{ textAlign: "right" }}>
            Etherscan ↗
          </a>
        </div>
      ))}
    </div>
  );
}
