"use client";

// The hero instrument. The pointer is wind: its net horizontal motion in a block is that
// block's order flow. Back-and-forth motion cancels within the block, or across blocks
// leaves a variance ratio below 4, and the vane stays at rest. Sustained motion one way
// raises the ratio past 4, the gain switches on at the next reading, and the vane turns.
// Illustrative: no swap is submitted, nothing is read from or sent to a chain.
//
// Performance: the model steps once per illustrative block; the vane's spring and the
// streamlines are written straight to the SVG from one animation frame, never through
// React state. Both stop when the instrument is off screen or the tab is hidden.

import { useCallback, useEffect, useRef, useState } from "react";
import { Defs, DrumShell, Mast, PEN_BASE, PenPost, Rose } from "../vane/parts";
import { HEAD, PY, RCX, RCY, SE, SHAFT, TAIL, VIEW_H, VIEW_W, needle, phiForTicks, plate, pts, rosePt, shadow, tracePath, RIN, DCX, RD, DTY } from "../vane/geometry";
import { createModel, scriptedFlow, seeded, stepBlock, type WindModel } from "../../lib/windModel";
import { publishTrace } from "../../lib/traceStore";
import { Chip } from "../ui";

const BLOCK_MS = 480; // 1 block ≈ 12 s, shown 25x faster
const ID = "hero";
const CW: [number, number] = [96, 708]; // the counterweight
const ENGRAVE_U0 = (430 - 278) * 0.9, ENGRAVE_U1 = (520 - 278) * 0.9;
const LINE_YS = [150, 205, 330, 400, 470, 545];

type Script = { kind: "steady" | "gusts"; left: number; i: number } | null;
type Hud = { block: number; delta: number; kappa: number; vr: number; reserve: number; readings: number };
type Ev = { withBelief: boolean; take: number; n: number } | null;

function statusLine(h: Hud): string {
  if (h.kappa > 0 && Math.abs(h.delta) >= 3) return "A steady wind: the gain is on and the vane has turned. The amber quote runs ahead of the curve.";
  if (h.kappa > 0) return "The gain is on, decaying toward zero as the wind drops.";
  if (h.vr > 4) return "The variance ratio is above 4. The gain switches on at the next reading.";
  return "At rest. The variance ratio is below 4, so the gain is zero: nothing to correct.";
}

function streamPath(px: number, py: number, wind: number, delta: number): string {
  let d = "";
  const sign = wind >= 0 ? 1 : -1;
  const mag = Math.min(1, Math.abs(wind) + 0.2);
  for (let k = 0; k < LINE_YS.length; k++) {
    for (let j = 0; j <= 28; j++) {
      const x = -10 + j * 30;
      let y = LINE_YS[k];
      const bump = Math.exp(-((x - px) ** 2) / (2 * 110 * 110)) * Math.exp(-((LINE_YS[k] - py) ** 2) / (2 * 80 * 80));
      y += -bump * 26 * sign * mag + Math.sin(x / 140 + k) * (2 + 3 * Math.abs(wind)) - ((x - RCX) * delta) / 100 * 0.05;
      d += (j ? " L" : " M") + x.toFixed(0) + " " + y.toFixed(1);
    }
  }
  return d.trim();
}

export default function WindHero() {
  const rng = useRef(seeded(11));
  const model = useRef<WindModel | null>(null);
  if (!model.current) model.current = createModel(rng.current);
  const sim = useRef({ phi: 0, drawn: 0, vphi: 0, wind: 0, px: -999, py: -999, lastX: null as number | null, touched: false, reduce: false, running: false, script: null as Script });

  const wrap = useRef<HTMLDivElement>(null);
  const r = {
    head: useRef<SVGPolygonElement>(null),
    tail: useRef<SVGPolygonElement>(null),
    shaft: useRef<SVGPolygonElement>(null),
    engrave: useRef<SVGLineElement>(null),
    shH: useRef<SVGPolygonElement>(null),
    shT: useRef<SVGPolygonElement>(null),
    shS: useRef<SVGPolygonElement>(null),
    needle: useRef<SVGPolygonElement>(null),
    curve: useRef<SVGPathElement>(null),
    quote: useRef<SVGPathElement>(null),
    arm: useRef<SVGLineElement>(null),
    pen: useRef<SVGCircleElement>(null),
    stream: useRef<SVGPathElement>(null),
    tick: useRef<SVGLineElement>(null),
  };

  const m0 = model.current;
  const [hud, setHud] = useState<Hud>({ block: m0.block, delta: 0, kappa: 0, vr: m0.vr, reserve: m0.reserve, readings: 0 });
  const [ev, setEv] = useState<Ev>(null);
  const [status, setStatus] = useState(statusLine({ block: m0.block, delta: 0, kappa: 0, vr: 1, reserve: 5000, readings: 0 }));
  const [mode, setMode] = useState<"calm" | "steady" | "gusts" | "pointer">("calm");

  const drawVane = useCallback((phi: number) => {
    const c = Math.cos(phi), s = Math.sin(phi);
    r.head.current?.setAttribute("points", pts(plate(HEAD, phi)));
    r.tail.current?.setAttribute("points", pts(plate(TAIL, phi)));
    r.shaft.current?.setAttribute("points", pts(plate(SHAFT, phi)));
    r.shH.current?.setAttribute("points", pts(shadow(HEAD, phi)));
    r.shT.current?.setAttribute("points", pts(shadow(TAIL, phi)));
    r.shS.current?.setAttribute("points", pts(shadow(SHAFT, phi)));
    r.needle.current?.setAttribute("points", pts(needle(phi)));
    const e = r.engrave.current;
    if (e) {
      e.setAttribute("x1", (RCX + ENGRAVE_U0 * c).toFixed(1));
      e.setAttribute("y1", (PY + ENGRAVE_U0 * s * SE).toFixed(1));
      e.setAttribute("x2", (RCX + ENGRAVE_U1 * c).toFixed(1));
      e.setAttribute("y2", (PY + ENGRAVE_U1 * s * SE).toFixed(1));
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const drawTraces = useCallback((m: WindModel) => {
    const all = [...m.curve, ...m.quote];
    const lo = Math.min(...all), hi = Math.max(...all);
    const pad = Math.max(8, (hi - lo) * 0.15);
    const c = tracePath(m.curve, lo - pad, hi + pad);
    const q = tracePath(m.quote, lo - pad, hi + pad);
    r.curve.current?.setAttribute("d", c.d);
    r.quote.current?.setAttribute("d", q.d);
    r.arm.current?.setAttribute("x2", (q.last[0] + 3).toFixed(1));
    r.arm.current?.setAttribute("y2", q.last[1].toFixed(1));
    r.pen.current?.setAttribute("cx", q.last[0].toFixed(1));
    r.pen.current?.setAttribute("cy", q.last[1].toFixed(1));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  // initial paint, identical on server and client
  const init = (() => {
    const m = m0;
    const all = [...m.curve, ...m.quote];
    const lo = Math.min(...all), hi = Math.max(...all);
    const pad = Math.max(8, (hi - lo) * 0.15);
    return { c: tracePath(m.curve, lo - pad, hi + pad), q: tracePath(m.quote, lo - pad, hi + pad) };
  })();

  useEffect(() => {
    const st = sim.current;
    const m = model.current!;
    try {
      st.reduce = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    } catch {
      st.reduce = false;
    }
    let raf = 0;
    let timer: ReturnType<typeof setInterval> | null = null;
    let lastCategory = "";
    let evTimer: ReturnType<typeof setTimeout> | null = null;

    const frame = () => {
      const target = phiForTicks(m.delta);
      if (st.reduce) {
        st.phi = target;
      } else {
        st.vphi += (target - st.phi) * 0.07;
        st.vphi *= 0.8;
        st.phi += st.vphi;
      }
      if (Math.abs(st.phi - st.drawn) > 1e-4) {
        drawVane(st.phi);
        st.drawn = st.phi;
      }
      st.wind *= 0.96;
      if (!st.reduce && (Math.abs(st.wind) > 0.01 || st.px > -500 || Math.abs(m.delta) > 0.5)) {
        r.stream.current?.setAttribute("d", streamPath(st.px, st.py, st.wind, m.delta));
      }
      raf = st.running ? requestAnimationFrame(frame) : 0;
    };

    const block = () => {
      let extra = 0;
      const sc = st.script;
      if (sc && sc.left > 0) {
        extra = scriptedFlow(sc.kind, sc.i);
        sc.i++;
        sc.left--;
        st.wind = extra * 1.3;
        st.px = 300;
        st.py = sc.kind === "steady" ? 300 : 360;
        if (sc.left === 0) {
          st.script = null;
          st.px = -999;
          setMode("calm");
        }
      }
      const e = stepBlock(m, rng.current, extra);
      drawTraces(m);
      if (st.reduce) drawVane(phiForTicks(m.delta));
      const h: Hud = { block: m.block, delta: m.delta, kappa: m.kappa, vr: m.vr, reserve: m.reserve, readings: m.readings };
      setHud(h);
      const cat = statusLine(h);
      if (cat !== lastCategory) {
        lastCategory = cat;
        setStatus(cat);
      }
      if (Math.abs(e.flow) > 0.25 && Math.abs(m.delta) > 3) {
        setEv({ withBelief: e.withBelief, take: e.take, n: m.block });
        if (evTimer) clearTimeout(evTimer);
        evTimer = setTimeout(() => setEv(null), 1400);
      }
      const t = r.tick.current;
      if (t && !st.reduce && typeof t.animate === "function") t.animate([{ opacity: 0.9 }, { opacity: 0 }], { duration: 420, easing: "ease-out" });
      publishTrace(m.curve, m.quote, st.touched);
    };

    const start = () => {
      if (st.running) return;
      st.running = true;
      raf = requestAnimationFrame(frame);
      timer = setInterval(block, BLOCK_MS);
    };
    const stop = () => {
      st.running = false;
      if (raf) cancelAnimationFrame(raf);
      raf = 0;
      if (timer) clearInterval(timer);
      timer = null;
    };

    let visible = true;
    const io = new IntersectionObserver(([en]) => {
      visible = en.isIntersecting;
      if (visible && !document.hidden) start();
      else stop();
    });
    if (wrap.current) io.observe(wrap.current);
    const onVis = () => (document.hidden || !visible ? stop() : start());
    document.addEventListener("visibilitychange", onVis);
    publishTrace(m.curve, m.quote, false);
    return () => {
      stop();
      io.disconnect();
      document.removeEventListener("visibilitychange", onVis);
      if (evTimer) clearTimeout(evTimer);
    };
  }, [drawTraces, drawVane]);

  const onMove = (e: React.PointerEvent<HTMLDivElement>) => {
    const st = sim.current, m = model.current!;
    const box = e.currentTarget.getBoundingClientRect();
    const k = VIEW_W / box.width;
    const x = (e.clientX - box.left) * k, y = (e.clientY - box.top) * k;
    if (st.lastX !== null) {
      const dx = x - st.lastX;
      m.acc += dx;
      st.wind = Math.max(-1.6, Math.min(1.6, st.wind * 0.85 + dx * 0.06));
      st.touched = true;
    }
    st.lastX = x;
    st.px = x;
    st.py = y;
    if (st.script) st.script = null;
    if (mode !== "pointer") setMode("pointer");
  };
  const onLeave = () => {
    sim.current.lastX = null;
    sim.current.px = -999;
    setMode((md) => (md === "pointer" ? "calm" : md));
  };
  const onKey = (e: React.KeyboardEvent<HTMLDivElement>) => {
    if (e.key !== "ArrowRight" && e.key !== "ArrowLeft") return;
    e.preventDefault();
    const st = sim.current, m = model.current!;
    const dx = e.key === "ArrowRight" ? 130 : -130;
    m.acc += dx;
    st.wind = Math.max(-1.6, Math.min(1.6, st.wind + dx * 0.008));
    st.px = 300;
    st.py = 330;
    st.touched = true;
  };
  const play = (kind: "steady" | "gusts" | "calm") => {
    const st = sim.current;
    if (kind === "calm") {
      st.script = null;
      st.px = -999;
      setMode("calm");
      return;
    }
    st.script = { kind, left: 24, i: 0 };
    st.touched = true;
    setMode(kind);
  };

  const ticks = Math.round(hud.delta);
  const dStr = (ticks > 0 ? "+" : ticks < 0 ? "−" : "") + Math.abs(ticks);
  const pct = (hud.delta < 0 ? "−" : "+") + (Math.abs(hud.delta) / 100).toFixed(2);
  const vrPos = Math.min(1, hud.vr / 6);
  const head0 = plate(HEAD, 0), tail0 = plate(TAIL, 0), shaft0 = plate(SHAFT, 0);
  const [tx1, ty1] = rosePt(-58, RIN + 2), [tx2, ty2] = rosePt(-58, RIN + 28);
  const [sx, sy] = rosePt(100, RIN + 14);

  return (
    <div className="hero-inst">
      <div className="row-wrap" style={{ justifyContent: "space-between" }}>
        <div className="row-wrap" role="group" aria-label="Illustrative wind" style={{ gap: 8 }}>
          <button type="button" className={"tool" + (mode === "gusts" ? " on" : "")} aria-pressed={mode === "gusts"} onClick={() => play("gusts")}>
            Gusts that cancel
          </button>
          <button type="button" className={"tool" + (mode === "steady" ? " on" : "")} aria-pressed={mode === "steady"} onClick={() => play("steady")}>
            Steady wind
          </button>
          <button type="button" className={"tool" + (mode === "calm" ? " on" : "")} aria-pressed={mode === "calm"} onClick={() => play("calm")}>
            Calm
          </button>
        </div>
        <Chip kind="illustrative" detail="no swap is submitted" />
      </div>

      <div
        ref={wrap}
        className="instrument"
        tabIndex={0}
        onPointerMove={onMove}
        onPointerLeave={onLeave}
        onKeyDown={onKey}
        aria-describedby="hero-how"
        aria-label="Illustrative wind instrument. Move the pointer across it, or press the left and right arrow keys, to make wind."
      >
        <svg viewBox={`0 0 ${VIEW_W} ${VIEW_H}`} role="img" aria-label="A brass weather vane on a mast above a compass rose graduated in ticks from minus 100 to plus 100. Behind it a barograph drum draws the curve price in ink and the shifted quote in amber. Gusts that cancel leave the vane at rest; a steady wind turns it and the amber quote runs ahead of the curve.">
          <Defs id={ID} />
          <DrumShell id={ID} />
          <path ref={r.curve} d={init.c.d} fill="none" stroke="var(--trace)" strokeWidth="1.3" strokeLinejoin="round" strokeOpacity="0.85" />
          <path ref={r.quote} d={init.q.d} fill="none" stroke="var(--accent)" strokeWidth="1.7" strokeLinejoin="round" />
          <PenPost id={ID} />
          <line ref={r.arm} x1={PEN_BASE[0]} y1={PEN_BASE[1]} x2={init.q.last[0] + 3} y2={init.q.last[1]} stroke="#7a5622" strokeWidth="2.4" strokeLinecap="round" />
          <circle ref={r.pen} cx={init.q.last[0]} cy={init.q.last[1]} r="2.6" fill="var(--accent)" />
          <path ref={r.stream} d={streamPath(-999, -999, 0, 0)} fill="none" stroke="var(--ink)" strokeOpacity="0.16" strokeWidth="0.8" />
          <Rose id={ID} />
          <line ref={r.tick} x1={tx1} y1={ty1} x2={tx2} y2={ty2} stroke="var(--accent)" strokeWidth="2.4" opacity="0" />
          <polygon ref={r.needle} points={pts(needle(0))} fill="var(--accent)" stroke="#5a2a06" strokeWidth="0.6" />
          <g fill="var(--shadow-ink)">
            <polygon ref={r.shH} points={pts(shadow(HEAD, 0))} />
            <polygon ref={r.shT} points={pts(shadow(TAIL, 0))} />
            <polygon ref={r.shS} points={pts(shadow(SHAFT, 0))} />
          </g>
          {/* the counterweight: the reserve */}
          <g aria-hidden="true">
            <ellipse cx={CW[0]} cy={CW[1] + 30} rx="34" ry="10" fill={`url(#contact-${ID})`} />
            <rect x={CW[0] - 20} y={CW[1] - 6} width="40" height="34" fill={`url(#brassH-${ID})`} />
            <ellipse cx={CW[0]} cy={CW[1] + 28} rx="20" ry={20 * SE} fill="#4c3413" />
            <ellipse cx={CW[0]} cy={CW[1] - 6} rx="20" ry={20 * SE} fill={`url(#ringTop-${ID})`} stroke="#5a3f18" strokeWidth="0.7" />
            <text x={CW[0]} y={CW[1] + 56} textAnchor="middle" fill="var(--ink2)" style={{ fontFamily: "var(--mono)", fontSize: 10.5, letterSpacing: 1.2 }}>
              COUNTERWEIGHT
            </text>
            <text x={CW[0]} y={CW[1] + 70} textAnchor="middle" fill="var(--ink2)" style={{ fontFamily: "var(--mono)", fontSize: 10.5, letterSpacing: 1.2 }}>
              the reserve
            </text>
          </g>
          {/* value moving to or from the counterweight */}
          <path d={`M${RCX} 300 L${RCX} ${RCY - 6} L${CW[0] + 22} ${CW[1] - 4}`} fill="none" stroke="#a87b36" strokeWidth="1.6" strokeDasharray="5 4" style={{ opacity: ev ? 1 : 0, transition: "opacity 600ms" }} />
          <path
            d={ev && ev.withBelief ? `M${CW[0] + 34} ${CW[1] - 12} l-12 4 l10 7` : `M${RCX - 10} ${RCY - 40} l10 -12 l10 12`}
            fill="none"
            stroke="#a87b36"
            strokeWidth="1.6"
            style={{ opacity: ev ? 1 : 0, transition: "opacity 600ms" }}
          />
          <Mast id={ID} />
          <polygon ref={r.shaft} points={pts(shaft0)} fill={`url(#brassV-${ID})`} stroke="#3e2a0e" strokeWidth="0.6" />
          <polygon ref={r.head} points={pts(head0)} fill={`url(#brassV-${ID})`} stroke="#3e2a0e" strokeWidth="0.9" />
          <polygon ref={r.tail} points={pts(tail0)} fill={`url(#brassV-${ID})`} stroke="#3e2a0e" strokeWidth="0.9" />
          <line ref={r.engrave} x1={RCX + ENGRAVE_U0} y1={PY} x2={RCX + ENGRAVE_U1} y2={PY} stroke="#fbe9bd" strokeOpacity="0.55" strokeWidth="0.9" />
          <circle cx={RCX} cy={PY} r="22.5" fill={`url(#hub-${ID})`} stroke="#3e2a0e" strokeWidth="0.8" />
          <circle cx={RCX} cy={PY} r="8" fill="none" stroke="#fff4d0" strokeOpacity="0.2" strokeWidth="0.6" />
          <circle cx={RCX} cy={PY} r="14" fill="none" stroke="#fff4d0" strokeOpacity="0.2" strokeWidth="0.6" />
          <g aria-hidden="true" style={{ fontFamily: "var(--mono)", fontSize: 10.5, letterSpacing: 1.2 }}>
            <text x={DCX - RD} y={DTY - 62} fill="var(--ink2)">BAROGRAPH · PRICE IN TICKS</text>
            <line x1={DCX - RD} y1={DTY - 46} x2={DCX - RD + 14} y2={DTY - 46} stroke="var(--trace)" strokeWidth="1.3" />
            <text x={DCX - RD + 20} y={DTY - 42} fill="var(--ink2)">curve</text>
            <line x1={DCX - RD + 70} y1={DTY - 46} x2={DCX - RD + 84} y2={DTY - 46} stroke="var(--accent)" strokeWidth="1.7" />
            <text x={DCX - RD + 90} y={DTY - 42} fill="var(--ink2)">quote · P·e^δ</text>
            <text x={sx - 8} y={sy - 24} textAnchor="end" fill="var(--ink2)">STOP +100</text>
            <text x="24" y="44" fill="var(--ink)" style={{ opacity: ev ? 1 : 0, transition: "opacity 600ms" }}>
              {ev ? (ev.withBelief ? "WITH THE BELIEF · TRADER PAYS THE OFFSET → RESERVE" : "AGAINST THE BELIEF · RESERVE PAYS · VANE SWINGS BACK") : ""}
            </text>
            <text x="24" y="60" fill="var(--accent)" style={{ opacity: ev ? 1 : 0, transition: "opacity 600ms" }}>
              {ev ? `${ev.take >= 0 ? "+" : "−"}${Math.abs(ev.take).toFixed(2)} to the reserve, illustrative units` : ""}
            </text>
          </g>
        </svg>
      </div>

      <div className="hud" aria-label="Instrument readings, illustrative">
        <div>
          <div className="label">Block</div>
          <div className="v">{String(hud.block).padStart(4, "0")}</div>
        </div>
        <div>
          <div className="label">Belief δ · ticks</div>
          <div className="v" style={{ color: "var(--accent)" }}>
            {dStr} <small>{pct}%</small>
          </div>
        </div>
        <div>
          <div className="label">Gain κ</div>
          <div className="v">
            {hud.kappa > 0 ? "On" : "Zero"} <small>{hud.kappa > 0 ? `${hud.kappa.toFixed(1)} bp/unit` : ""}</small>
          </div>
        </div>
        <div>
          <div className="label">Variance ratio</div>
          <div className="v">{hud.vr.toFixed(2)}</div>
          <div className="vrbar" aria-hidden="true">
            <i style={{ width: `${(vrPos * 100).toFixed(1)}%` }} />
            <b />
          </div>
          <div className="note" style={{ fontSize: 9.5, marginTop: 3 }}>
            ACTIVATES ABOVE 4
          </div>
        </div>
      </div>
      <p className="small" aria-live="polite" style={{ minHeight: "3em" }}>
        {status}
      </p>
      <p className="note" id="hero-how">
        MOVE THE POINTER ACROSS THE INSTRUMENT, OR FOCUS IT AND USE ← →: → BUY FLOW, ← SELL FLOW. 1 BLOCK ≈ 12 S, SHOWN 25× FASTER. SIMPLIFIED MODEL OF THE HOOK: κ = ¼·MAX(0, √VR − 2)/D, RE-READ EVERY 5 BLOCKS; DECAY SHOWN 10× FASTER THAN θ = 1/200.
      </p>
    </div>
  );
}

