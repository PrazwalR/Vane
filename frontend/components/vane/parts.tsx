// The instrument's static parts. Each takes an `id` so several instruments can share a page
// without their gradient ids colliding. They render once; only the vane itself moves.
import { memo } from "react";
import { CE, DCX, DH, DTY, PAPER_B, PAPER_T, PY, RCX, RCY, RD, RIN, RR, RYD, SE, SPEAR, drumPt, pts, rosePt } from "./geometry";

export const Defs = memo(function Defs({ id }: { id: string }) {
  return (
    <defs>
      <linearGradient id={`brassV-${id}`} x1="0" y1="0" x2="0" y2="1">
        <stop offset="0" style={{ stopColor: "var(--brass-hi)" }} />
        <stop offset="0.22" stopColor="#d9b26c" />
        <stop offset="0.5" stopColor="#a87b36" />
        <stop offset="0.78" stopColor="#7e5a24" />
        <stop offset="1" stopColor="#553a16" />
      </linearGradient>
      <linearGradient id={`brassH-${id}`} x1="0" y1="0" x2="1" y2="0">
        <stop offset="0" stopColor="#4c3413" />
        <stop offset="0.28" stopColor="#a77b38" />
        <stop offset="0.4" style={{ stopColor: "var(--brass-hi)" }} />
        <stop offset="0.52" stopColor="#c39650" />
        <stop offset="0.8" stopColor="#7a5622" />
        <stop offset="1" stopColor="#3f2b10" />
      </linearGradient>
      <linearGradient id={`ringTop-${id}`} x1="0" y1="0" x2="1" y2="1">
        <stop offset="0" stopColor="#ecd7a4" />
        <stop offset="0.35" stopColor="#c9a461" />
        <stop offset="0.6" stopColor="#e3c78b" />
        <stop offset="1" stopColor="#9c7535" />
      </linearGradient>
      <linearGradient id={`ringSide-${id}`} x1="0" y1="0" x2="1" y2="0">
        <stop offset="0" stopColor="#5a3f18" />
        <stop offset="0.35" stopColor="#9a7232" />
        <stop offset="0.5" stopColor="#c49a55" />
        <stop offset="0.7" stopColor="#8a6429" />
        <stop offset="1" stopColor="#4a3312" />
      </linearGradient>
      <radialGradient id={`hub-${id}`} cx="0.36" cy="0.32" r="0.75">
        <stop offset="0" style={{ stopColor: "var(--brass-hi)" }} />
        <stop offset="0.45" stopColor="#b98c45" />
        <stop offset="1" stopColor="#4f3613" />
      </radialGradient>
      <radialGradient id={`contact-${id}`} cx="0.5" cy="0.5" r="0.5">
        <stop offset="0" stopColor="#16150f" style={{ stopOpacity: "var(--contact)" }} />
        <stop offset="0.7" stopColor="#16150f" stopOpacity="0.07" />
        <stop offset="1" stopColor="#16150f" stopOpacity="0" />
      </radialGradient>
      <linearGradient id={`drumShade-${id}`} x1="0" y1="0" x2="1" y2="0">
        <stop offset="0" stopColor="#000" stopOpacity="0.16" />
        <stop offset="0.18" stopColor="#000" stopOpacity="0.02" />
        <stop offset="0.38" stopColor="#fff" stopOpacity="0.3" />
        <stop offset="0.7" stopColor="#000" stopOpacity="0.05" />
        <stop offset="1" stopColor="#000" stopOpacity="0.32" />
      </linearGradient>
    </defs>
  );
});

const ENGRAVE = "#2d1f0b";

export const Rose = memo(function Rose({ id, legend = true, labels = true }: { id: string; legend?: boolean; labels?: boolean }) {
  const grads = [];
  for (let v = -100; v <= 100; v += 5) {
    const th = ((180 - 0.6 * v) * Math.PI) / 180;
    const major = v % 25 === 0;
    const r1 = RIN + 3;
    const r2 = RIN + (v % 50 === 0 ? 24 : major ? 17 : 10);
    grads.push(
      <line key={"g" + v} x1={r1 * Math.cos(th)} y1={-r1 * Math.sin(th)} x2={r2 * Math.cos(th)} y2={-r2 * Math.sin(th)} stroke={ENGRAVE} strokeWidth={major ? 2 : 1.2} />,
    );
  }
  for (let v = -100; v <= 100; v += 10) {
    const th = (-0.6 * v * Math.PI) / 180;
    grads.push(
      <line key={"m" + v} x1={(RIN + 3) * Math.cos(th)} y1={-(RIN + 3) * Math.sin(th)} x2={(RIN + 8) * Math.cos(th)} y2={-(RIN + 8) * Math.sin(th)} stroke={ENGRAVE} strokeWidth="1" strokeOpacity="0.6" />,
    );
  }
  const spokes = [];
  for (let a = 0; a < 360; a += 15) {
    const r = (a * Math.PI) / 180;
    spokes.push(<line key={a} x1={30 * Math.cos(r)} y1={30 * Math.sin(r)} x2={RIN * Math.cos(r)} y2={RIN * Math.sin(r)} stroke="var(--ink3)" strokeWidth="0.6" strokeOpacity="0.22" />);
  }
  const rt = RR - 10, rb = RR - 24;
  const P = (r: number, deg: number) => [r * Math.cos((deg * Math.PI) / 180), -r * Math.sin((deg * Math.PI) / 180)];
  const [f0x, f0y] = P(rt, 244), [f1x, f1y] = P(rt, 334), [b0x, b0y] = P(rb, 112), [b1x, b1y] = P(rb, 30);
  return (
    <g>
      <ellipse cx={RCX} cy={RCY + 16} rx={RR + 40} ry={(RR + 40) * SE + 10} fill={`url(#contact-${id})`} />
      <path d={`M${RCX - RR} ${RCY} A${RR} ${RR * SE} 0 0 0 ${RCX + RR} ${RCY} L${RCX + RR} ${RCY + 11} A${RR} ${RR * SE} 0 0 1 ${RCX - RR} ${RCY + 11} Z`} fill={`url(#ringSide-${id})`} />
      <g transform={`translate(${RCX} ${RCY}) scale(1 ${SE.toFixed(4)})`}>
        <circle r={RR} fill={`url(#ringTop-${id})`} />
        <circle r={RIN} fill="var(--rose-face)" />
        <circle r={RIN} fill="none" stroke="#6b4d1e" strokeWidth="2.2" strokeOpacity="0.55" />
        <circle r={RR - 2} fill="none" stroke="#fff3cf" strokeWidth="1.2" strokeOpacity="0.6" />
        {[70, 140, 200].map((r) => (
          <circle key={r} r={r} fill="none" stroke="var(--ink3)" strokeWidth="0.8" strokeOpacity="0.35" />
        ))}
        {spokes}
        {grads}
        {legend ? (
          <>
            <path id={`front-${id}`} d={`M${f0x} ${f0y} A${rt} ${rt} 0 0 0 ${f1x} ${f1y}`} fill="none" />
            <text style={{ fontFamily: "var(--mono)" }} fontSize="13" letterSpacing="3.2" fill={ENGRAVE}>
              <textPath href={`#front-${id}`}>BELIEF δ IN TICKS · P = 1.0001^tick</textPath>
            </text>
            <path id={`back-${id}`} d={`M${b0x} ${b0y} A${rb} ${rb} 0 0 1 ${b1x} ${b1y}`} fill="none" />
            <text style={{ fontFamily: "var(--mono)" }} fontSize="12" letterSpacing="3" fill={ENGRAVE}>
              <textPath href={`#back-${id}`}>CAP ±100 TICKS ≈ ±1%  ·  θ = 1/200</textPath>
            </text>
          </>
        ) : null}
      </g>
      {labels
        ? [-100, -50, 0, 50, 100].map((v) => {
            const [x, y] = rosePt(v, RIN - 20);
            return (
              <text key={v} x={x + 6} y={y + 4} style={{ fontFamily: "var(--mono)" }} fontSize="11" fill="var(--ink2)">
                {v > 0 ? "+" + v : v < 0 ? "−" + -v : "0"}
              </text>
            );
          })
        : null}
      {[-100, 100].map((v) => {
        const [x, y] = rosePt(v, RIN + 14);
        return (
          <g key={v}>
            <rect x={x - 3.5} y={y - 16} width="7" height="16" fill={`url(#brassH-${id})`} />
            <ellipse cx={x} cy={y - 16} rx="3.5" ry="1.5" fill="#f2dca6" />
            <ellipse cx={x} cy={y} rx="3.5" ry="1.5" fill="#4c3413" />
          </g>
        );
      })}
      <ellipse cx={RCX} cy={RCY + 4} rx="26" ry={26 * SE} fill="#4c3413" />
      <ellipse cx={RCX} cy={RCY} rx="26" ry={26 * SE} fill={`url(#hub-${id})`} />
    </g>
  );
});

export const Mast = memo(function Mast({ id }: { id: string }) {
  const top = PY - 150;
  return (
    <g>
      <rect x={RCX - 4} y={top + 20} width="8" height={RCY - top - 20} fill={`url(#brassH-${id})`} />
      <rect x={RCX - 7} y={PY + 22} width="14" height="10" fill={`url(#brassH-${id})`} />
      <ellipse cx={RCX} cy={PY + 22} rx="7" ry="2.4" fill="#f0d9a2" />
      <polygon points={pts(SPEAR)} fill={`url(#brassH-${id})`} stroke="#4c3413" strokeWidth="0.8" />
    </g>
  );
});

export const DrumShell = memo(function DrumShell({ id }: { id: string }) {
  const verts = [];
  for (let a = -90; a <= 90; a += 6) {
    const x = DCX + RD * Math.sin((a * Math.PI) / 180);
    const c = RYD * Math.cos((a * Math.PI) / 180);
    const major = a % 30 === 0;
    verts.push(<line key={a} x1={x} y1={PAPER_T + c} x2={x} y2={PAPER_B + c} stroke="var(--grid)" strokeWidth={major ? 1 : 0.6} />);
  }
  const hz = [];
  for (let i = 0; i <= 8; i++) {
    const h = (i * (PAPER_B - PAPER_T)) / 8;
    let d = "";
    for (let a = -90; a <= 90; a += 6) {
      const [x, y] = drumPt(a, h);
      d += (a === -90 ? "M" : " L") + x.toFixed(1) + " " + y.toFixed(1);
    }
    hz.push(<path key={i} d={d} fill="none" stroke="var(--grid)" strokeWidth={i % 4 === 0 ? 1 : 0.6} />);
  }
  const body = `M${DCX - RD} ${DTY} L${DCX - RD} ${DTY + DH} A${RD} ${RYD} 0 0 0 ${DCX + RD} ${DTY + DH} L${DCX + RD} ${DTY} Z`;
  const band = (y: number) => `M${DCX - RD} ${y} L${DCX - RD} ${y + 12} A${RD} ${RYD} 0 0 0 ${DCX + RD} ${y + 12} L${DCX + RD} ${y} A${RD} ${RYD} 0 0 1 ${DCX - RD} ${y} Z`;
  return (
    <g>
      <ellipse cx={DCX + 10} cy={DTY + DH + RYD + 8} rx={RD + 30} ry={RYD + 10} fill={`url(#contact-${id})`} />
      <path d={body} fill="var(--drum-paper)" />
      {verts}
      {hz}
      <path d={body} fill={`url(#drumShade-${id})`} />
      <path d={band(DTY)} fill={`url(#ringSide-${id})`} />
      <path d={band(DTY + DH - 12)} fill={`url(#ringSide-${id})`} />
      <ellipse cx={DCX} cy={DTY} rx={RD} ry={RYD} fill={`url(#ringTop-${id})`} stroke="#5a3f18" strokeWidth="0.8" />
      <ellipse cx={DCX} cy={DTY} rx="10" ry={10 * SE} fill="#4c3413" />
      {[20, 34, 48, 62, 76].map((r) => (
        <ellipse key={r} cx={DCX} cy={DTY} rx={r} ry={r * SE} fill="none" stroke="#fff3cf" strokeOpacity="0.22" strokeWidth="0.6" />
      ))}
    </g>
  );
});

export function PenPost({ id }: { id: string }) {
  return <rect x={DCX + RD + 18} y={DTY + DH - 30} width="8" height="70" fill={`url(#brassH-${id})`} />;
}
export const PEN_BASE: [number, number] = [DCX + RD + 22, DTY + DH - 26];

/** Fixed streamlines for still pictures: a steady wind, cancelling gusts, or none. */
export function Streamlines({ mode }: { mode: "steady" | "gusts" | "none" }) {
  if (mode === "none") return null;
  if (mode === "steady") {
    return (
      <g fill="none" stroke="var(--ink)" strokeOpacity="0.2" strokeWidth="0.8">
        {[150, 205, 320, 395, 470, 540].map((y, i) => {
          const bend = y < PY + 40 ? 18 : 10;
          return (
            <g key={y}>
              <path d={`M-10 ${y + 10} C 180 ${y + 6} 260 ${y - bend} ${RCX - 40} ${y - bend * 0.9} S ${RCX + 220} ${y + bend * 0.4} 830 ${y - 6}`} />
              <path d={`M${120 + i * 37} ${y + 7 - 0.5 * bend} l9 -1.4 l-9 -1.6`} strokeOpacity="0.32" />
            </g>
          );
        })}
      </g>
    );
  }
  // gusts: short segments that point both ways and cancel
  let s = 7;
  const r = () => ((s = (s * 16807) % 2147483647) / 2147483647);
  const segs = [];
  for (let i = 0; i < 26; i++) {
    const x = 20 + r() * 740, y = 120 + r() * 440, L = 40 + r() * 50, dir = i % 2 ? 1 : -1;
    segs.push(<path key={i} d={`M${x.toFixed(0)} ${y.toFixed(0)} q ${((dir * L) / 2).toFixed(0)} ${(r() * 20 - 10).toFixed(0)} ${(dir * L).toFixed(0)} ${(r() * 12 - 6).toFixed(0)}`} />);
  }
  return (
    <g fill="none" stroke="var(--ink)" strokeOpacity="0.2" strokeWidth="0.8">
      {segs}
    </g>
  );
}

export { CE };
