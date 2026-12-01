"use client";

import { useMemo, useState } from "react";
import { HORIZONS, MOMENTA, SHIPPED, THETAS, heatCell, outOfBand, select, summarize, type SimRow } from "../../lib/simData";
import { Chip } from "../ui";

const f2 = (x: number) => x.toFixed(2);

function Seg<T extends number>({ label, values, value, onChange, fmt }: { label: string; values: T[]; value: T; onChange: (v: T) => void; fmt: (v: T) => string }) {
  const id = "seg-" + label.replace(/\W+/g, "-").toLowerCase();
  return (
    <div className="stack" style={{ gap: 6 }}>
      <span className="label" id={id}>
        {label}
      </span>
      <div className="seg" role="group" aria-labelledby={id}>
        {values.map((v) => (
          <button key={v} type="button" aria-pressed={v === value} onClick={() => onChange(v)}>
            {fmt(v)}
          </button>
        ))}
      </div>
    </div>
  );
}

export default function SimLab({ rows }: { rows: SimRow[] }) {
  const [m, setM] = useState(0.95);
  const [seed, setSeed] = useState(0);
  const [th, setTh] = useState(SHIPPED.thetaDiv);
  const [k, setK] = useState(SHIPPED.horizonK);

  const sel = useMemo(() => select(rows, th, k, m), [rows, th, k, m]);
  const shown = sel.filter((r) => seed === 0 || r[3] === seed);
  const s = summarize(shown);
  const ran = sel.length > 0;
  const heat = useMemo(() => THETAS.map((t) => HORIZONS.map((kk) => heatCell(rows, t, kk))), [rows]);
  const maxBar = 12;
  const shipped = th === SHIPPED.thetaDiv && k === SHIPPED.horizonK;

  return (
    <div className="stack g40">
      <div className="panel row-wrap" style={{ padding: "18px 20px", gap: 28, alignItems: "flex-end" }}>
        <Seg label="Momentum" values={MOMENTA} value={m} onChange={setM} fmt={(v) => String(v)} />
        <Seg label="Seed" values={[0, 1, 2, 3, 4, 5, 6]} value={seed} onChange={setSeed} fmt={(v) => (v === 0 ? "All" : String(v))} />
        <Seg label="Decay θ per block" values={THETAS} value={th} onChange={setTh} fmt={(v) => "1/" + v} />
        <Seg label="Horizon K" values={HORIZONS} value={k} onChange={setK} fmt={(v) => String(v)} />
      </div>

      <div className="split top">
        <div className="stack g16">
          <div className="row-wrap" style={{ justifyContent: "space-between" }}>
            <span className="mono" style={{ fontSize: 12 }} aria-live="polite">
              momentum {m} · θ 1/{th} · K {k} · {seed ? `seed ${seed}` : "all seeds"}
            </span>
            {shipped ? (
              <span className="pill" style={{ color: "var(--accent)" }}>
                Shipped parameters
              </span>
            ) : null}
          </div>
          {ran && s ? (
            <div className="cells" style={{ gridTemplateColumns: "repeat(auto-fit, minmax(150px, 1fr))" }}>
              <div className="cell">
                <div className="label">Arb profit vs plain</div>
                <div className="v">{s.lvr === 0 ? "unchanged" : "−" + f2(s.lvr) + "%"}</div>
                <div className="n">mean over {s.n} seed{s.n === 1 ? "" : "s"}</div>
              </div>
              <div className="cell">
                <div className="label">Reserve</div>
                <div className="v">{s.reserve === 0 ? "0" : "+" + f2(s.reserve)}<span className="u">ETH</span></div>
                <div className="n">the hook’s reserve change</div>
              </div>
              <div className="cell">
                <div className="label">Gain went live</div>
                <div className="v">
                  {s.live} of {s.n}
                </div>
                <div className="n">seeds where κ &gt; 0</div>
              </div>
              <div className="cell">
                <div className="label">VR(5)</div>
                <div className="v">{f2(s.vr)}</div>
                <div className="n">whole-run mean · 4 activates</div>
              </div>
            </div>
          ) : (
            <div className="sunk" style={{ padding: 18, borderStyle: "dashed" }}>
              <p className="small">{ran ? "This seed is the out-of-band run, reported separately." : "Not run. Momentum 0.8 was replayed only at the shipped parameters, θ 1/200 and K 5. The laboratory shows recorded replays and computes nothing new."}</p>
            </div>
          )}
          <div className="panel" style={{ padding: "18px 18px 10px" }}>
            <div className="label" style={{ marginBottom: 10 }}>
              LVR reduction by seed · %
            </div>
            <div style={{ display: "grid", gridTemplateColumns: "repeat(6, minmax(0,1fr))", gap: 14, height: 220, alignItems: "end", borderBottom: "1px solid var(--ink)" }} role="img" aria-label={`LVR reduction by seed at the selected parameters: ${[1, 2, 3, 4, 5, 6].map((sd) => {
              const r = sel.find((x) => x[3] === sd);
              return `seed ${sd} ${r ? (outOfBand(r) ? "out of band" : f2(r[4]) + "%") : "not run"}`;
            }).join(", ")}.`}>
              {[1, 2, 3, 4, 5, 6].map((sd) => {
                const r = sel.find((x) => x[3] === sd);
                const oob = !!r && outOfBand(r);
                const h = r && !oob ? Math.min(1, r[4] / maxBar) : 0;
                const on = seed === 0 || seed === sd;
                return (
                  <div key={sd} style={{ height: "100%", display: "flex", flexDirection: "column", justifyContent: "flex-end", gap: 6 }}>
                    <span className="mono" style={{ fontSize: 11, textAlign: "center", color: on ? "var(--ink)" : "var(--ink3)" }}>
                      {r ? (oob ? "out of band" : (r[4] > 0 ? "−" : "") + f2(r[4])) : "not run"}
                    </span>
                    <div style={{ height: `${h * 100}%`, minHeight: 1, background: on ? "var(--ink)" : "var(--rule2)", transition: "height 400ms var(--ease)" }} />
                  </div>
                );
              })}
            </div>
            <div style={{ display: "grid", gridTemplateColumns: "repeat(6, minmax(0,1fr))", gap: 14, paddingTop: 6 }}>
              {[1, 2, 3, 4, 5, 6].map((sd) => {
                const r = sel.find((x) => x[3] === sd);
                return (
                  <div key={sd} style={{ textAlign: "center" }}>
                    <div className="mono" style={{ fontSize: 11, color: "var(--ink2)" }}>
                      seed {sd}
                    </div>
                    <div className="mono" style={{ fontSize: 10, color: "var(--ink3)" }}>
                      {r ? (r[7] ? "gain on" : "gain zero") : ""}
                    </div>
                  </div>
                );
              })}
            </div>
          </div>
          {m === 0.95 ? <p className="small">Seed 5 at momentum 0.95 ran the price out of the pool’s liquidity band. It is excluded from every mean and reported separately: it is the run that found the empty-ticks bug.</p> : null}
        </div>

        <div className="stack g16">
          <div className="row-wrap" style={{ justifyContent: "space-between" }}>
            <span className="label">θ × K · mean LVR reduction, trending runs</span>
            <Chip kind="simulation" detail="11 runs a cell" />
          </div>
          <div style={{ display: "grid", gridTemplateColumns: "64px repeat(5, minmax(0,1fr))", gap: 3 }} role="group" aria-label="Heatmap of mean LVR reduction by decay rate and horizon. Select a cell to set θ and K.">
            <span />
            {HORIZONS.map((kk) => (
              <span key={kk} className="mono" style={{ fontSize: 11, color: "var(--ink2)", textAlign: "center", padding: "4px 0" }}>
                K {kk}
              </span>
            ))}
            {THETAS.map((t, i) => (
              <Row key={t} t={t} cells={heat[i]} th={th} k={k} onPick={(tt, kk) => (setTh(tt), setK(kk))} />
            ))}
          </div>
          <p className="small">The horizon is the lever, with an interior optimum: 5 blocks beats 3 and 10; 2 is nearly inert. Slower decay helps with diminishing returns: 1/400 edges 1/200 by about a quarter of a point, and 1/200 ships, at half the persistence. Against the placeholder values (θ 1/20, K 20), the mean reduction rose from 0.54% to 3.93%.</p>
          <ShippedTable rows={rows} />
          <p className="small">Across all {rows.filter((r) => r[2] !== 0.8).length} calibration replays: a random-walk price switched the gain on {rows.filter((r) => r[2] === 0 && r[7] === 1).length} times, no trending run left LVR worse than the plain pool, and no run lost reserve.</p>
        </div>
      </div>
    </div>
  );
}

function Row({ t, cells, th, k, onPick }: { t: number; cells: (number | null)[]; th: number; k: number; onPick: (t: number, k: number) => void }) {
  return (
    <>
      <span className="mono" style={{ fontSize: 11, color: "var(--ink2)", alignSelf: "center" }}>
        θ 1/{t}
      </span>
      {cells.map((v, j) => {
        const kk = HORIZONS[j];
        const a = v === null ? 0 : Math.min(1, v / 3.6);
        const on = t === th && kk === k;
        return (
          <button
            key={kk}
            type="button"
            onClick={() => onPick(t, kk)}
            aria-pressed={on}
            aria-label={`θ 1/${t}, K ${kk}: ${v === null ? "not run" : "mean reduction " + v.toFixed(2) + "%"}`}
            className="mono"
            style={{
              appearance: "none",
              border: 0,
              cursor: "pointer",
              height: 58,
              fontSize: 12,
              background: v === null ? "var(--sunk)" : `color-mix(in srgb, var(--accent) ${(8 + a * 46).toFixed(0)}%, var(--panel))`,
              color: v === null ? "var(--ink3)" : "var(--ink)",
              outline: on ? "2px solid var(--ink)" : undefined,
              outlineOffset: -2,
              position: "relative",
            }}
          >
            {v === null ? "not run" : "−" + v.toFixed(2) + "%"}
            {t === 200 && kk === 5 ? <span style={{ position: "absolute", top: 3, right: 5, fontSize: 9, letterSpacing: "0.08em" }}>SHIPPED</span> : null}
          </button>
        );
      })}
    </>
  );
}

function ShippedTable({ rows }: { rows: SimRow[] }) {
  return (
    <div className="rows" role="table" aria-label="Shipped parameters across trend strengths">
      <div className="r head" role="row" style={{ gridTemplateColumns: "84px repeat(4, minmax(0,1fr))" }}>
        <span role="columnheader">Shipped</span>
        <span role="columnheader" style={{ textAlign: "right" }}>VR(5)</span>
        <span role="columnheader" style={{ textAlign: "right" }}>Live</span>
        <span role="columnheader" style={{ textAlign: "right" }}>Arb profit</span>
        <span role="columnheader" style={{ textAlign: "right" }}>Reserve</span>
      </div>
      {MOMENTA.map((mm) => {
        const s = summarize(select(rows, SHIPPED.thetaDiv, SHIPPED.horizonK, mm))!;
        return (
          <div className="r mono" role="row" key={mm} style={{ gridTemplateColumns: "84px repeat(4, minmax(0,1fr))", fontSize: 13 }}>
            <span>m {mm}</span>
            <span style={{ textAlign: "right" }}>{s.vr.toFixed(2)}</span>
            <span style={{ textAlign: "right" }}>
              {s.live} of {s.n}
            </span>
            <span style={{ textAlign: "right" }}>{s.lvr === 0 ? "unchanged" : "−" + s.lvr.toFixed(2) + "%"}</span>
            <span style={{ textAlign: "right" }}>{s.reserve === 0 ? "0" : "+" + s.reserve.toFixed(2)}</span>
          </div>
        );
      })}
    </div>
  );
}
