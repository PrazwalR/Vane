"use client";

import { useState } from "react";
import { Chip } from "../ui";

export interface Regime {
  m: number;
  seeds: { seed: number; vr: number; live: boolean; outOfBand: boolean }[];
  vr: string;
  live: string;
  lvr: string;
  reserve: string;
  note: string;
}

export default function RegimeLab({ regimes, footnote }: { regimes: Regime[]; footnote: string }) {
  const [m, setM] = useState(0.9);
  const R = regimes.find((r) => r.m === m) ?? regimes[0];
  const X = (vr: number) => 110 + (Math.min(5, vr) / 5) * 400;
  return (
    <div className="split top">
      <div className="stack g12">
        <div className="row-wrap" style={{ justifyContent: "space-between" }}>
          <div className="row-wrap" style={{ gap: 12 }}>
            <span className="label" id="mom-label">
              Momentum
            </span>
            <div className="seg" role="group" aria-labelledby="mom-label">
              {regimes.map((r) => (
                <button key={r.m} type="button" aria-pressed={r.m === m} onClick={() => setM(r.m)}>
                  {r.m}
                </button>
              ))}
            </div>
          </div>
          <Chip kind="simulation" detail="6 seeds · 400 blocks · θ 1/200 · K 5" />
        </div>
        <div className="panel" style={{ padding: 16 }}>
          <svg viewBox="0 0 640 210" width="100%" role="img" aria-label={`Whole-run variance ratio for each seed at momentum ${m}, against the activation line at 4. ${R.seeds.filter((s) => s.live).length} filled markers: the gain switched on.`} style={{ display: "block" }}>
            <line x1="110" x2="510" y1="178" y2="178" stroke="var(--ink)" strokeWidth="1" />
            {[0, 1, 2, 3, 4, 5].map((v) => (
              <g key={v}>
                <line x1={X(v)} x2={X(v)} y1="178" y2="172" stroke="var(--ink)" strokeWidth="1" />
                <text x={X(v)} y="193" textAnchor="middle" fill="var(--ink3)" style={{ fontFamily: "var(--mono)", fontSize: 10 }}>
                  {v}
                </text>
              </g>
            ))}
            <rect x={X(4)} y="26" width={X(5) - X(4)} height="152" fill="var(--accent)" fillOpacity="0.06" />
            <line x1={X(4)} x2={X(4)} y1="22" y2="178" stroke="var(--accent)" strokeWidth="1.4" />
            <text x={X(4) + 6} y="18" fill="var(--accent)" style={{ fontFamily: "var(--mono)", fontSize: 10.5 }}>
              VR = 4 · the gain can switch on
            </text>
            <text x="20" y="18" fill="var(--ink3)" style={{ fontFamily: "var(--mono)", fontSize: 10.5 }}>
              VR(5), WHOLE RUN
            </text>
            {R.seeds.map((s, i) => (
              <g key={s.seed}>
                <text x="20" y={42 + i * 22} fill="var(--ink2)" style={{ fontFamily: "var(--mono)", fontSize: 10.5 }}>
                  seed {s.seed}
                </text>
                {s.outOfBand ? (
                  <text x="110" y={42 + i * 22} fill="var(--ink3)" style={{ fontFamily: "var(--mono)", fontSize: 10 }}>
                    out of band · reported separately
                  </text>
                ) : (
                  <>
                    <line x1="110" x2={X(s.vr)} y1={38 + i * 22} y2={38 + i * 22} stroke="var(--rule2)" strokeWidth="1" />
                    <circle cx={X(s.vr)} cy={38 + i * 22} r="5" fill={s.live ? "var(--ink)" : "var(--panel)"} stroke="var(--ink)" strokeWidth="1.4" />
                    <text x={s.vr > 4.3 ? X(s.vr) - 10 : X(s.vr) + 10} y={42 + i * 22} textAnchor={s.vr > 4.3 ? "end" : "start"} fill="var(--ink)" style={{ fontFamily: "var(--mono)", fontSize: 10 }}>
                      {s.vr.toFixed(2)}
                    </text>
                  </>
                )}
              </g>
            ))}
            <g style={{ fontFamily: "var(--mono)", fontSize: 10 }}>
              <circle cx="530" cy="182" r="4" fill="var(--ink)" />
              <text x="540" y="185" fill="var(--ink2)">gain on</text>
              <circle cx="530" cy="196" r="4" fill="var(--panel)" stroke="var(--ink)" strokeWidth="1.2" />
              <text x="540" y="199" fill="var(--ink2)">gain zero</text>
            </g>
          </svg>
        </div>
        <p className="body" style={{ color: "var(--ink)" }} aria-live="polite">
          {R.note}
        </p>
        <p className="small">{footnote}</p>
      </div>
      <div className="stack g20">
        <div className="rows" role="table" aria-label="The shipped parameters across trend strengths">
          <div className="r head" role="row" style={{ gridTemplateColumns: "76px repeat(4, minmax(0,1fr))" }}>
            <span role="columnheader">Momentum</span>
            <span role="columnheader" style={{ textAlign: "right" }}>
              VR(5)
            </span>
            <span role="columnheader" style={{ textAlign: "right" }}>
              Gain live
            </span>
            <span role="columnheader" style={{ textAlign: "right" }}>
              Arb profit
            </span>
            <span role="columnheader" style={{ textAlign: "right" }}>
              Reserve
            </span>
          </div>
          {regimes.map((r) => (
            <div className="r mono" role="row" key={r.m} style={{ gridTemplateColumns: "76px repeat(4, minmax(0,1fr))", fontSize: 13.5, background: r.m === m ? "var(--sunk)" : undefined, paddingLeft: 6, paddingRight: 6 }}>
              <span>{r.m}</span>
              <span style={{ textAlign: "right" }}>{r.vr}</span>
              <span style={{ textAlign: "right" }}>{r.live}</span>
              <span style={{ textAlign: "right" }}>{r.lvr}</span>
              <span style={{ textAlign: "right" }}>{r.reserve}</span>
            </div>
          ))}
        </div>
        <div className="sunk stack g8" style={{ padding: 18 }}>
          <span className="label">Why zero is exact · by algebra</span>
          <div className="mono" style={{ fontSize: 14, lineHeight: 1.9 }}>
            σ = λ<sub>amm</sub>·U = (2/D)·U
            <br />
            λ* = σ/2U = 1/D = λ<sub>amm</sub>/2
            <br />⇒ κ = 0, at every depth
          </div>
          <p className="small">When the pool’s own flow makes its volatility, the efficient impact is exactly half the pool’s. Over a horizon a trend scales σ by √VR, so λ* = √VR/D exceeds 2/D only when VR &gt; 4.</p>
        </div>
      </div>
    </div>
  );
}
