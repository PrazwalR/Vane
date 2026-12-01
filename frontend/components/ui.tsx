import type { ReactNode } from "react";
import Link from "next/link";

export type Kind = "measured" | "simulation" | "illustrative" | "worked";
const KIND: Record<Kind, string> = { measured: "Measured", simulation: "Simulation", illustrative: "Illustrative", worked: "Worked example" };

/** The shape carries the kind before the colour does: survives greyscale and colour blindness. */
export function KindShape({ kind }: { kind: Kind }) {
  if (kind === "measured")
    return (
      <svg width="8" height="8" viewBox="0 0 8 8" aria-hidden="true">
        <circle cx="4" cy="4" r="3.5" fill="currentColor" />
      </svg>
    );
  if (kind === "simulation")
    return (
      <svg width="8" height="8" viewBox="0 0 8 8" aria-hidden="true">
        <rect x="0.75" y="0.75" width="6.5" height="6.5" fill="none" stroke="currentColor" strokeWidth="1.5" />
      </svg>
    );
  if (kind === "illustrative")
    return (
      <svg width="9" height="9" viewBox="0 0 9 9" aria-hidden="true">
        <path d="M4.5 0.8 L8.2 4.5 L4.5 8.2 L0.8 4.5 Z" fill="none" stroke="currentColor" strokeWidth="1.2" strokeDasharray="1.6 1.2" />
      </svg>
    );
  return (
    <svg width="9" height="8" viewBox="0 0 9 8" aria-hidden="true">
      <path d="M1 0.9 L8 4 L1 7.1 Z" fill="none" stroke="currentColor" strokeWidth="1.3" />
    </svg>
  );
}

/** A number-kind chip. `live` marks a value read from the chain just now (verdigris). */
export function Chip({ kind, detail, live = false }: { kind: Kind; detail?: ReactNode; live?: boolean }) {
  return (
    <span className={"chip" + (live ? " live" : "")}>
      <KindShape kind={kind} />
      <span>{KIND[kind]}</span>
      {detail ? <span className="d">· {detail}</span> : null}
    </span>
  );
}

export function Ruler({ width = 96 }: { width?: number }) {
  const n = 17;
  const step = (width - 2) / (n - 1);
  const ticks = [];
  for (let i = 0; i < n; i++) {
    const h = i % 8 === 0 ? 9 : i % 4 === 0 ? 6 : 3.5;
    ticks.push(<line key={i} x1={1 + i * step} y1="10" x2={1 + i * step} y2={10 - h} stroke="currentColor" strokeWidth="1" />);
  }
  return (
    <svg width={width} height="11" viewBox={`0 0 ${width} 11`} aria-hidden="true">
      <line x1="0" y1="10.5" x2={width} y2="10.5" stroke="currentColor" strokeWidth="1" />
      {ticks}
    </svg>
  );
}

export function Eyebrow({ children, act }: { children: ReactNode; act?: string }) {
  return (
    <div className="eyebrow">
      <Ruler />
      {act ? (
        <>
          <span className="num">{act}</span>
          <span className="sep">/</span>
        </>
      ) : null}
      <span>{children}</span>
    </div>
  );
}

export function Eq({ rows, caption }: { rows: [ReactNode, ReactNode?][]; caption?: ReactNode }) {
  return (
    <div className="eq">
      {rows.map(([a, b], i) => (
        <div className="row" key={i}>
          <span>{a}</span>
          {b ? <span className="cap">{b}</span> : null}
        </div>
      ))}
      {caption ? <div className="cap">{caption}</div> : null}
    </div>
  );
}

export function Readout({
  label,
  value,
  unit,
  kind = "measured",
  detail,
  note,
  live = false,
  big = false,
  dim = false,
}: {
  label: ReactNode;
  value: ReactNode;
  unit?: ReactNode;
  kind?: Kind;
  detail?: ReactNode;
  note?: ReactNode;
  live?: boolean;
  big?: boolean;
  dim?: boolean;
}) {
  return (
    <div className="cell">
      <div className="label">{label}</div>
      <div className={"v" + (big ? " big" : "") + (live ? " live" : "") + (dim ? " dim" : "")}>
        {value}
        {unit ? <span className="u">{unit}</span> : null}
      </div>
      {note ? <div className="n">{note}</div> : null}
      <div>
        <Chip kind={kind} detail={detail} live={live} />
      </div>
    </div>
  );
}

const PILL: Record<string, { color: string; shape: ReactNode }> = {
  Critical: { color: "var(--crit)", shape: <path d="M4 0.5 L7.5 7.5 L0.5 7.5 Z" fill="none" stroke="currentColor" strokeWidth="1.2" /> },
  High: { color: "var(--warn)", shape: <rect x="1" y="1" width="6" height="6" fill="none" stroke="currentColor" strokeWidth="1.2" /> },
  Medium: { color: "var(--ink2)", shape: <circle cx="4" cy="4" r="3" fill="none" stroke="currentColor" strokeWidth="1.2" /> },
  Fixed: { color: "var(--ok)", shape: <path d="M1 4 L3.5 6.5 L7.5 1.5" fill="none" stroke="currentColor" strokeWidth="1.4" /> },
  Open: { color: "var(--warn)", shape: <circle cx="4" cy="4" r="3" fill="none" stroke="currentColor" strokeWidth="1.2" strokeDasharray="2 1.5" /> },
};

export function Pill({ label }: { label: keyof typeof PILL | string }) {
  const p = PILL[label] ?? PILL.Medium;
  return (
    <span className="pill" style={{ color: p.color }}>
      <svg width="8" height="8" viewBox="0 0 8 8" aria-hidden="true">
        {p.shape}
      </svg>
      {label}
    </span>
  );
}

export function Btn({ href, children, primary = false, arrow = true }: { href: string; children: ReactNode; primary?: boolean; arrow?: boolean }) {
  const ext = href.startsWith("http");
  const inner = (
    <>
      {children}
      {arrow ? <span aria-hidden="true">{ext ? "↗" : "→"}</span> : null}
    </>
  );
  if (ext)
    return (
      <a className={"btn" + (primary ? " primary" : "")} href={href} rel="noreferrer">
        {inner}
      </a>
    );
  return (
    <Link className={"btn" + (primary ? " primary" : "")} href={href}>
      {inner}
    </Link>
  );
}
