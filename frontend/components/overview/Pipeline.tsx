"use client";

import { useState, useRef } from "react";

export interface Step {
  n: string;
  fn: string;
  name: string;
  where: string;
  role: string;
  fns: string;
  events: string;
  path: string;
  code: string;
  vane: boolean; // VANE code (true) or Uniswap v4 core (false)
}

export default function Pipeline({ steps }: { steps: Step[] }) {
  const [sel, setSel] = useState(2);
  const tabs = useRef<(HTMLButtonElement | null)[]>([]);
  const S = steps[sel];
  const onKey = (e: React.KeyboardEvent) => {
    if (e.key !== "ArrowRight" && e.key !== "ArrowLeft" && e.key !== "ArrowDown" && e.key !== "ArrowUp") return;
    e.preventDefault();
    const d = e.key === "ArrowRight" || e.key === "ArrowDown" ? 1 : -1;
    const n = (sel + d + steps.length) % steps.length;
    setSel(n);
    tabs.current[n]?.focus();
  };
  return (
    <div className="pipe">
      <div role="tablist" aria-label="Settlement steps" className="pipe-tabs" onKeyDown={onKey}>
        {steps.map((s, i) => (
          <button
            key={s.n}
            ref={(el) => {
              tabs.current[i] = el;
            }}
            type="button"
            role="tab"
            id={`step-${i}`}
            aria-selected={i === sel}
            aria-controls="step-panel"
            tabIndex={i === sel ? 0 : -1}
            onClick={() => setSel(i)}
            className="pipe-tab"
          >
            <span className="row-wrap" style={{ justifyContent: "space-between", width: "100%" }}>
              <span className="mono" style={{ fontSize: 11, color: "var(--accent)", letterSpacing: "0.12em" }}>
                {s.n}
              </span>
              {i < steps.length - 1 ? (
                <svg className="pipe-arrow" width="28" height="10" viewBox="0 0 28 10" aria-hidden="true">
                  <line x1="0" y1="5" x2="26" y2="5" stroke="var(--ink3)" strokeWidth="1" />
                  <path d="M21 1 L26 5 L21 9" fill="none" stroke="var(--ink3)" strokeWidth="1" />
                </svg>
              ) : null}
            </span>
            <span className="mono" style={{ fontSize: 15, fontWeight: 500 }}>
              {s.fn}
            </span>
            <span className="serif" style={{ fontSize: 21, fontWeight: 300, lineHeight: 1.2 }}>
              {s.name}
            </span>
            <span className="label" style={{ letterSpacing: "0.08em" }}>
              {s.where}
            </span>
          </button>
        ))}
      </div>
      <div role="tabpanel" id="step-panel" aria-labelledby={`step-${sel}`} className="pipe-panel">
        <div className="stack g16" style={{ padding: 26 }}>
          <p className="body" style={{ color: "var(--ink)" }}>
            {S.role}
          </p>
          <div>
            <div className="label">Functions</div>
            <div className="mono" style={{ fontSize: 12.5, lineHeight: 1.6, marginTop: 4, overflowWrap: "anywhere" }}>
              {S.fns}
            </div>
          </div>
          <div>
            <div className="label">Events</div>
            <div className="mono" style={{ fontSize: 12.5, lineHeight: 1.6, marginTop: 4, overflowWrap: "anywhere" }}>
              {S.events}
            </div>
          </div>
        </div>
        <figure className="code" style={{ border: 0, borderLeft: "1px solid var(--rule)" }}>
          <figcaption>
            <span>{S.path}</span>
            <span style={{ color: "var(--ink3)" }}>{S.vane ? "excerpt · unedited · on chain" : "Uniswap v4 core · not VANE code"}</span>
          </figcaption>
          <pre>{S.code}</pre>
        </figure>
      </div>
    </div>
  );
}
