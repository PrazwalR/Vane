// A still instrument: the same vane, rose and drum as the hero, at a given belief. Used by
// the acts, the closing scene and the live dial. Renders on the server; no motion.
import type { ReactNode } from "react";
import { Defs, DrumShell, Mast, PEN_BASE, PenPost, Rose, Streamlines } from "./parts";
import { HEAD, PY, RCX, RCY, SHAFT, TAIL, VIEW_H, VIEW_W, needle, phiForTicks, plate, pts, shadow, tracePath, H_PLAN } from "./geometry";

export function VaneBody({ id, phi }: { id: string; phi: number }) {
  const S = 0.9;
  const u0 = (430 - 278) * S, u1 = (520 - 278) * S;
  const SE = Math.sin((24 * Math.PI) / 180);
  return (
    <g>
      <polygon points={pts(plate(SHAFT, phi))} fill={`url(#brassV-${id})`} stroke="#3e2a0e" strokeWidth="0.6" />
      <polygon points={pts(plate(HEAD, phi))} fill={`url(#brassV-${id})`} stroke="#3e2a0e" strokeWidth="0.9" />
      <polygon points={pts(plate(TAIL, phi))} fill={`url(#brassV-${id})`} stroke="#3e2a0e" strokeWidth="0.9" />
      <line
        x1={RCX + u0 * Math.cos(phi)}
        y1={PY + u0 * Math.sin(phi) * SE}
        x2={RCX + u1 * Math.cos(phi)}
        y2={PY + u1 * Math.sin(phi) * SE}
        stroke="#fbe9bd"
        strokeOpacity="0.55"
        strokeWidth="0.9"
      />
      <circle cx={RCX} cy={PY} r={22.5} fill={`url(#hub-${id})`} stroke="#3e2a0e" strokeWidth="0.8" />
      {[6, 10, 14, 18].map((r) => (
        <circle key={r} cx={RCX} cy={PY} r={r} fill="none" stroke="#fff4d0" strokeOpacity="0.18" strokeWidth="0.6" />
      ))}
    </g>
  );
}

export function VaneShadow({ phi }: { phi: number }) {
  const top: [number, number] = [RCX + 0.16 * H_PLAN * 0.78, RCY + 0.16 * H_PLAN * 0.62 * Math.sin((24 * Math.PI) / 180)];
  return (
    <g fill="var(--shadow-ink)">
      <polygon points={pts(shadow(HEAD, phi))} />
      <polygon points={pts(shadow(TAIL, phi))} />
      <polygon points={pts(shadow(SHAFT, phi))} />
      <line x1={RCX} y1={RCY} x2={top[0]} y2={top[1]} stroke="var(--shadow-ink)" strokeWidth="5" />
    </g>
  );
}

export function Needle({ phi }: { phi: number }) {
  return <polygon points={pts(needle(phi))} fill="var(--accent)" stroke="#5a2a06" strokeWidth="0.6" />;
}

export interface SceneProps {
  id: string;
  ticks?: number; // belief in ticks; sets the vane's angle
  wind?: "steady" | "gusts" | "none";
  drum?: { curve: number[]; quote: number[] } | null;
  label: string; // accessible description of what the picture shows
  legend?: boolean;
  children?: ReactNode; // annotations drawn over the scene, in scene coordinates
  ghost?: boolean; // angle unknown: the vane drawn as a dashed outline
}

export default function VaneScene({ id, ticks = 0, wind = "none", drum = null, label, legend = true, children, ghost = false }: SceneProps) {
  const phi = phiForTicks(ticks);
  let traces: ReactNode = null;
  if (drum && drum.curve.length > 1) {
    const all = [...drum.curve, ...drum.quote];
    const lo = Math.min(...all), hi = Math.max(...all);
    const pad = Math.max(8, (hi - lo) * 0.15);
    const c = tracePath(drum.curve, lo - pad, hi + pad);
    const q = tracePath(drum.quote, lo - pad, hi + pad);
    traces = (
      <g>
        <path d={c.d} fill="none" stroke="var(--trace)" strokeWidth="1.3" strokeLinejoin="round" strokeOpacity="0.85" />
        <path d={q.d} fill="none" stroke="var(--accent)" strokeWidth="1.7" strokeLinejoin="round" />
        <PenPost id={id} />
        <line x1={PEN_BASE[0]} y1={PEN_BASE[1]} x2={q.last[0] + 3} y2={q.last[1]} stroke="#7a5622" strokeWidth="2.4" strokeLinecap="round" />
        <circle cx={q.last[0]} cy={q.last[1]} r="2.6" fill="var(--accent)" />
      </g>
    );
  }
  return (
    <svg viewBox={drum ? `0 0 ${VIEW_W} ${VIEW_H}` : "40 100 700 690"} width="100%" role="img" aria-label={label} style={{ display: "block", overflow: "hidden", height: "auto" }}>
      <Defs id={id} />
      {drum ? <DrumShell id={id} /> : null}
      {traces}
      <Streamlines mode={wind} />
      <g opacity={ghost ? 0.45 : 1}>
        <Rose id={id} legend={legend} />
      </g>
      {ghost ? null : <Needle phi={phi} />}
      {ghost ? null : <VaneShadow phi={phi} />}
      <g opacity={ghost ? 0.45 : 1}>
        <Mast id={id} />
      </g>
      {ghost ? (
        <g fill="none" stroke="var(--ink3)" strokeWidth="1.6" strokeDasharray="6 5">
          <polygon points={pts(plate(HEAD, 0))} />
          <polygon points={pts(plate(TAIL, 0))} />
          <polygon points={pts(plate(SHAFT, 0))} />
          <circle cx={RCX} cy={PY} r="22" />
        </g>
      ) : (
        <VaneBody id={id} phi={phi} />
      )}
      {children}
    </svg>
  );
}

/** A mono annotation inside a scene. */
export function SceneLabel({ x, y, children, anchor = "start", color = "var(--ink2)", size = 10.5 }: { x: number; y: number; children: ReactNode; anchor?: "start" | "middle" | "end"; color?: string; size?: number }) {
  return (
    <text x={x} y={y} textAnchor={anchor} fill={color} style={{ fontFamily: "var(--mono)", fontSize: size, letterSpacing: 1.2 }}>
      {children}
    </text>
  );
}
