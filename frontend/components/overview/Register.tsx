"use client";

import { useState } from "react";
import type { Finding } from "../../lib/findings";
import { Pill } from "../ui";

type F = "all" | "open" | "Critical" | "High" | "Medium";

function Figure({ text, figure }: { text: string; figure?: string }) {
  if (!figure || !text.includes(figure)) return <>{text}</>;
  const i = text.indexOf(figure);
  return (
    <>
      {text.slice(0, i)}
      <span className="mono" style={{ fontWeight: 500, fontSize: "0.94em" }}>
        {figure}
      </span>
      {text.slice(i + figure.length)}
    </>
  );
}

export default function Register({ findings }: { findings: Finding[] }) {
  const [f, setF] = useState<F>("all");
  const shown = findings.filter((x) => (f === "all" ? true : f === "open" ? x.state === "Open" : x.severity === f));
  const n = (k: F) => findings.filter((x) => (k === "all" ? true : k === "open" ? x.state === "Open" : x.severity === k)).length;
  const opts: [F, string][] = [
    ["all", "All"],
    ["open", "Open"],
    ["Critical", "Critical"],
    ["High", "High"],
    ["Medium", "Medium"],
  ];
  return (
    <div className="stack g16">
      <div className="seg" role="group" aria-label="Filter the register">
        {opts.map(([k, l]) => (
          <button key={k} type="button" aria-pressed={f === k} onClick={() => setF(k)}>
            {l} {n(k)}
          </button>
        ))}
      </div>
      <div className="rows" role="table" aria-label="Incident register">
        <div className="r head reg" role="row">
          <span role="columnheader">Severity</span>
          <span role="columnheader">Finding</span>
          <span role="columnheader" style={{ textAlign: "right" }}>
            State
          </span>
        </div>
        {shown.map((x) => (
          <div className="r reg" role="row" key={x.what}>
            <span role="cell">{x.severity ? <Pill label={x.severity} /> : <span className="mono" style={{ color: "var(--ink3)", fontSize: 11 }}>—</span>}</span>
            <span role="cell" style={{ fontSize: 15, lineHeight: 1.55 }}>
              <Figure text={x.what} figure={x.figure} />
            </span>
            <span role="cell" style={{ textAlign: "right" }}>
              <Pill label={x.state} />
            </span>
          </div>
        ))}
      </div>
    </div>
  );
}
