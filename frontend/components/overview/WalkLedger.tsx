"use client";

import { useState } from "react";
import { CAP_X, clampBelief, take, type Trade } from "../../lib/walk";
import { Chip } from "../ui";

const W = 620, H = 300, X0 = 50, X1 = W - 20, Y0 = 30, Y1 = H - 40, XMIN = -8, XMAX = 8;
const X = (x: number) => X0 + ((X1 - X0) * (x - XMIN)) / (XMAX - XMIN);
const Y = (v: number) => (Y0 + Y1) / 2 - ((Y1 - Y0) / 2) * (v / 120);
const fmt = (n: number) => (n > 0 ? "+" : n < 0 ? "−" : "") + Math.abs(n).toFixed(0);
const pos = (n: number) => (n > 0 ? "+" : n < 0 ? "−" : "") + Math.abs(n);

const START: Trade[] = [
  { x0: 0, x1: 3 },
  { x0: 3, x1: 6 },
  { x0: 6, x1: 2 },
];

export default function WalkLedger() {
  const [trades, setTrades] = useState<Trade[]>(START);
  const x = trades.length ? trades[trades.length - 1].x1 : 0;
  const start = trades.length ? trades[0].x0 : 0;
  const closed = trades.length > 0 && x === start;
  const sum = trades.reduce((s, t) => s + take(t.x0, t.x1), 0);
  const last = trades[trades.length - 1];

  const add = (dx: number) => {
    const x1 = Math.max(XMIN, Math.min(XMAX, x + dx));
    if (x1 === x) return;
    setTrades((ts) => [...ts, { x0: x, x1 }].slice(-8));
  };
  const close = () => {
    if (!closed && trades.length) setTrades((ts) => [...ts, { x0: x, x1: start }].slice(-9));
  };

  let area = "";
  if (last) {
    const a = Math.min(last.x0, last.x1), b = Math.max(last.x0, last.x1);
    area = `M${X(a)} ${Y(0)}`;
    for (let k = 0; k <= 30; k++) {
      const xx = a + ((b - a) * k) / 30;
      area += ` L${X(xx).toFixed(1)} ${Y(clampBelief(xx)).toFixed(1)}`;
    }
    area += ` L${X(b)} ${Y(0)} Z`;
  }
  const lastTake = last ? take(last.x0, last.x1) : 0;

  return (
    <div className="split top">
      <div className="stack g12">
        <div className="row-wrap" style={{ justifyContent: "space-between" }}>
          <span className="label">Build a sequence · close the loop</span>
          <Chip kind="worked" detail="20 bp per unit, cap 100 bp" />
        </div>
        <div className="panel" style={{ padding: "16px 12px 8px" }}>
          <svg viewBox={`0 0 ${W} ${H}`} width="100%" role="img" aria-label={`The clamped belief against the walk. The walk is at ${pos(x)}. The last trade's swept area is ${lastTake >= 0 ? "solid amber: the trader paid" : "hatched: the reserve paid"}.`} style={{ display: "block" }}>
            <defs>
              <pattern id="hatchPay" width="6" height="6" patternUnits="userSpaceOnUse" patternTransform="rotate(-45)">
                <rect width="6" height="6" fill="var(--ink)" fillOpacity="0.04" />
                <line x1="0" y1="0" x2="0" y2="6" stroke="var(--ink)" strokeOpacity="0.5" strokeWidth="1.1" />
              </pattern>
            </defs>
            {Array.from({ length: XMAX - XMIN + 1 }, (_, i) => XMIN + i).map((v) => (
              <g key={v}>
                <line x1={X(v)} x2={X(v)} y1={Y0} y2={Y1} stroke="var(--grid)" strokeWidth={v % 4 === 0 ? 1.1 : 0.6} />
                {v % 2 === 0 ? (
                  <text x={X(v)} y={Y1 + 16} textAnchor="middle" fill="var(--ink3)" style={{ fontFamily: "var(--mono)", fontSize: 10 }}>
                    {pos(v)}
                  </text>
                ) : null}
              </g>
            ))}
            {[-100, -50, 0, 50, 100].map((v) => (
              <g key={v}>
                <line x1={X0} x2={X1} y1={Y(v)} y2={Y(v)} stroke={v === 0 ? "var(--ink3)" : "var(--grid)"} strokeWidth={v === 0 ? 0.9 : 0.6} />
                <text x={X0 - 8} y={Y(v) + 4} textAnchor="end" fill="var(--ink3)" style={{ fontFamily: "var(--mono)", fontSize: 10 }}>
                  {pos(v)}
                </text>
              </g>
            ))}
            <path d={area} fill={lastTake >= 0 ? "var(--accent)" : "url(#hatchPay)"} fillOpacity={lastTake >= 0 ? 0.22 : 1} stroke="var(--accent)" strokeWidth="0.8" />
            <path d={`M${X(XMIN)} ${Y(-100)} L${X(-CAP_X)} ${Y(-100)} L${X(CAP_X)} ${Y(100)} L${X(XMAX)} ${Y(100)}`} fill="none" stroke="var(--ink)" strokeWidth="1.8" />
            <text x={X(CAP_X) + 6} y={Y(100) - 8} fill="var(--ink2)" style={{ fontFamily: "var(--mono)", fontSize: 10.5 }}>
              clamped at the ±1% cap
            </text>
            <line x1={X(start)} x2={X(start)} y1={Y0} y2={Y1} stroke="var(--accent)" strokeWidth="1" strokeDasharray="3 3" />
            <circle cx={X(x)} cy={Y(clampBelief(x))} r="5" fill="var(--accent)" stroke="var(--ground)" strokeWidth="2" />
            <text x={X1} y={Y1 + 30} textAnchor="end" fill="var(--ink3)" style={{ fontFamily: "var(--mono)", fontSize: 10 }}>
              WALK x · FLOW UNITS × κ →
            </text>
            <text x={X0 - 8} y={Y0 - 12} fill="var(--ink3)" style={{ fontFamily: "var(--mono)", fontSize: 10 }}>
              clamp(x) · BP
            </text>
          </svg>
        </div>
        <div className="row-wrap" role="group" aria-label="Add a trade" style={{ gap: 8 }}>
          <button type="button" className="tool" onClick={() => add(1)}>
            Buy +1
          </button>
          <button type="button" className="tool" onClick={() => add(3)}>
            Buy +3
          </button>
          <button type="button" className="tool" onClick={() => add(-1)}>
            Sell −1
          </button>
          <button type="button" className="tool" onClick={() => add(-3)}>
            Sell −3
          </button>
          <button type="button" className="tool on" onClick={close} disabled={closed}>
            Close the loop
          </button>
          <button type="button" className="tool" onClick={() => setTrades([])}>
            Reset
          </button>
        </div>
        <p className="note">G(x) = ∫₀ˣ clamp(t) dt · INSIDE THE CAP G = 10x² · BEYOND IT G = 250 + 100(|x| − 5) · UNITS: BP × FLOW UNITS</p>
      </div>
      <div className="stack g12">
        <div className="rows" role="table" aria-label="Ledger of trades">
          <div className="r head" role="row" style={{ gridTemplateColumns: "34px 60px minmax(0,1fr) 92px 104px" }}>
            <span role="columnheader">#</span>
            <span role="columnheader">Side</span>
            <span role="columnheader">Walk x₀ → x₁</span>
            <span role="columnheader" style={{ textAlign: "right" }}>
              G(x₁)−G(x₀)
            </span>
            <span role="columnheader" style={{ textAlign: "right" }}>
              Who pays
            </span>
          </div>
          {trades.map((t, i) => {
            const tk = take(t.x0, t.x1);
            return (
              <div className="r mono" role="row" key={i} style={{ gridTemplateColumns: "34px 60px minmax(0,1fr) 92px 104px", fontSize: 13 }}>
                <span style={{ color: "var(--ink3)" }}>{i + 1}</span>
                <span>{t.x1 > t.x0 ? "buy" : "sell"}</span>
                <span>
                  {pos(t.x0)} → {pos(t.x1)}
                </span>
                <span style={{ textAlign: "right" }}>{fmt(tk)}</span>
                <span style={{ textAlign: "right", color: "var(--ink2)", fontSize: 11.5 }}>{tk > 0 ? "trader pays" : tk < 0 ? "reserve pays" : "—"}</span>
              </div>
            );
          })}
        </div>
        <div className="row-wrap" style={{ justifyContent: "space-between", alignItems: "baseline" }}>
          <span className="label">Net, from the first trade’s start</span>
          <span className="mono" style={{ fontSize: 34, fontWeight: 500 }} aria-live="polite">
            {fmt(sum)}
          </span>
        </div>
        <p className="small" style={{ color: closed ? "var(--ok)" : "var(--ink2)" }} aria-live="polite">
          {closed ? "Loop closed. The belief is back where it started, and the net is exactly zero." : trades.length ? `The walk is at ${pos(x)}. Close the loop to bring it back to ${pos(start)}.` : "Add a trade to start a walk."}
        </p>
      </div>
    </div>
  );
}
